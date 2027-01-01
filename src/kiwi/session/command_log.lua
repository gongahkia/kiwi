-- The commands that finished in Kiwi's panes, for the palette's recent commands and for
-- Command Stats. In memory until Kiwi quits, unless `command-history = saved`: then also in
-- one file on this Mac that only this user can read. Commands typed after a space, and ones
-- that look as if they hold a secret, are never recorded.
--
-- The file: a first line with the version, then a line per command, oldest first:
--   start (Unix time) TAB seconds TAB exit status or - TAB f (full-screen program) or - TAB directory TAB command
-- with \\, \n, \t and \r written for those characters.
local ffi = require("ffi")
local Filesystem = require("kiwi.platform.filesystem")
local LayoutStore = require("kiwi.session.layout_store")
local LocalDirectory = require("kiwi.process.local_directory")
local ShellIntegration = require("kiwi.terminal.shell_integration")
require("kiwi.session.project_store") -- declares flock

pcall(ffi.cdef, "int64_t lseek(int file_descriptor, int64_t offset, int whence);")
pcall(ffi.cdef, "int ftruncate(int file_descriptor, int64_t length);")

local Log = { maximum_entries = 10000, slack = 500, maximum_command = 4096, maximum_directory = 2048, maximum_bytes = 64 * 1024 * 1024,
  header = "kiwi-command-history 1" }
Log.__index = Log

local day = 86400

function Log.path() -- next to the saved window layout
  local layout = LayoutStore.path()
  return layout and (layout:gsub("[^/]*$", "") .. "command-history")
end

-- `options`: path, now() (Unix time)
function Log.new(options)
  options = options or {}
  return setmetatable({ file = options.path or Log.path(), now = options.now or os.time, mode = "session", days = 90, entries = {}, revision = 0 }, Log)
end

local secret_words = { "password", "passwd", "passphrase", "token", "secret", "apikey", "api_key", "api-key", "credential", "credentials", "private_key", "private-key",
  "access_key", "access-key", "_pass", "_pwd", "pgpassword" }
local secret_shapes = { "gh[pousr]_%w%w%w%w%w%w%w%w", "github_pat_%w", "glpat%-%w", "%f[%w]sk%-[%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-][%w_-]", "%f[%w][sr]k_live_%w", "%f[%w]xox[abeoprs]%-%w",
  "%f[%w]A[KS]IA[%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d][%u%d]", "%f[%w]AIza[%w_-][%w_-][%w_-][%w_-]", "%f[%w]eyJ[%w_-]+%.", "%-%-%-%-%-BEGIN", "%f[%w]hf_%w%w%w%w%w%w%w%w", "%f[%w]npm_%w%w%w%w%w%w%w%w" }

-- A value given in the command itself, not read from a variable, a command or a file.
local function literal(text, from)
  local rest = text:sub(from):gsub("^[\"']", "")
  return rest ~= "" and not rest:find("^[%s$`<&|;]") and not rest:find("^%-")
end

-- Whether a command looks as if it holds a password, token or key. Errs towards yes.
function Log.secret(command)
  local lower = command:lower()
  for _, word in ipairs(secret_words) do
    local at = 1
    while true do
      local first, last = lower:find(word, at, true)
      if not first then break end
      at = last + 1
      local quoted = lower:match("^[\"']?()", at)
      local value = lower:match("^%s*[:=]%s*()", quoted)
      if value and literal(lower, value) then return true end
      value = lower:match("^%s+()", at)
      if value and lower:sub(1, first):find("%-%-?[%w_-]*$") and literal(lower, value) then return true end -- --token abc
    end
  end
  for _, shape in ipairs(secret_shapes) do if command:find(shape) then return true end end
  if lower:find("authorization%s*:") or lower:find("%f[%w]bearer%s+[^%s$\"']") or lower:find("%f[%w]pass%s*=%s*[^%s$]") then return true end
  if lower:find("%a[%w+.-]*://[^%s/@:]*:[^%s/@$][^%s/@]*@") then return true end -- https://user:password@host
  if lower:find("%f[%w]sshpass%s.-%-p") or lower:find("%f[%w]mysql%w*%s.-%s%-p[^%s]") or lower:find("%f[%w]mysql%w*%s+%-p[^%s]") then return true end
  if lower:find("%f[%w]curl%s") and (command:find("%s%-u%s*[\"']?[^%s:]+:[^%s$]") or lower:find("%s%-%-user[%s=]+[\"']?[^%s:]+:[^%s$]")) then return true end
  if (lower:find("%f[%w]echo%s") or lower:find("%f[%w]printf%s") or lower:find("<<<", 1, true)) and (lower:find("password-stdin", 1, true) or command:find("%f[%w]sudo%s+%-S")) then return true end
  for run in command:gmatch("[%w+=]+") do -- a long random-looking word
    if #run >= 32 and run:find("%l") and run:find("%u") and select(2, run:gsub("%d", "")) >= 3 then return true end
  end
  return false
end

local escapes = { ["\\"] = "\\\\", ["\n"] = "\\n", ["\t"] = "\\t", ["\r"] = "\\r" }
local originals = { ["\\"] = "\\", n = "\n", t = "\t", r = "\r" }
local function escape(text) return (text:gsub("[\\\n\t\r]", escapes)) end
local function original(text) return text:find("\\", 1, true) and (text:gsub("\\(.)", originals)) or text end

local function line_of(entry)
  return ("%d\t%.3f\t%s\t%s\t%s\t%s\n"):format(entry.at, entry.seconds, entry.status or "-", entry.full_screen and "f" or "-", escape(entry.directory), escape(entry.command))
end

local function read(path)
  local file, _, code = io.open(path, "rb")
  if not file then
    if code == 2 then return {} end
    return nil, "the command history cannot be read"
  end
  local text, problem = file:read(Log.maximum_bytes)
  file:close()
  if problem then return nil, "the command history cannot be read" end
  text = text or ""
  local first, rest = text:match("^([^\n]*)\n()")
  if first ~= Log.header then return nil, "the command history is damaged or from a newer Kiwi" end
  local entries = {}
  for at, seconds, status, full_screen, directory, command in text:sub(rest):gmatch("(%d+)\t([%d.]+)\t([%d-]+)\t([f-])\t([^\t\n]*)\t([^\t\n]+)\n") do
    entries[#entries + 1] = { at = tonumber(at), seconds = tonumber(seconds) or 0, status = tonumber(status), full_screen = full_screen == "f" or nil,
      directory = original(directory), command = original(command) }
  end
  return entries
end

local function prune(self, entries)
  local oldest, kept = self.days > 0 and self.now() - self.days * day or 0, {}
  for index = math.max(1, #entries - Log.maximum_entries + 1), #entries do
    if entries[index].at >= oldest then kept[#kept + 1] = entries[index] end
  end
  return kept
end

local function make_folder(path)
  local current = ""
  for part in path:match("^(.*)/"):gmatch("[^/]+") do current = current .. "/" .. part; ffi.C.mkdir(current, 0x1c0) end
end

-- Several Kiwis can share the file, so each write holds a lock beside it.
local function locked(self, run)
  local flags = 0x0200 + 0x1000000 + 2 -- O_CREAT | O_CLOEXEC | O_RDWR
  local function open() return ffi.C.open(self.file .. ".lock", flags, ffi.new("int", 0x180)) end
  local descriptor = open()
  if descriptor < 0 and ffi.errno() == 2 then make_folder(self.file); descriptor = open() end -- also when it was deleted meanwhile
  if descriptor < 0 then return nil, "the command history's folder cannot be written" end
  ffi.C.flock(descriptor, 2)
  local ok, result, reason = pcall(run)
  ffi.C.close(descriptor)
  if not ok then return nil, tostring(result) end
  return result, reason
end

local function rewrite(self, entries)
  local parts = { Log.header .. "\n" }
  for index, entry in ipairs(entries) do parts[index + 1] = line_of(entry) end
  return LayoutStore.replace_file(self.file, table.concat(parts))
end

local function append(self, entry)
  return locked(self, function()
    if Filesystem.kind(self.file) ~= "file" then return rewrite(self, { entry }) end
    local descriptor = ffi.C.open(self.file, 0x0008 + 0x1000000 + 1) -- O_APPEND | O_CLOEXEC | O_WRONLY
    if descriptor < 0 then return nil, "the command history cannot be written" end
    local line = line_of(entry)
    local size = ffi.C.lseek(descriptor, 0, 2) -- SEEK_END
    local count = tonumber(ffi.C.write(descriptor, line, #line))
    if count > 0 and count < #line then ffi.C.ftruncate(descriptor, size) end -- a full disk took half a line, which would spoil the next one
    ffi.C.close(descriptor)
    if count ~= #line then return nil, "the command history could not be written" end
    return true
  end)
end

local function failed(self, reason)
  if reason and self.problem ~= reason then io.stderr:write("Kiwi command history: ", reason, "\n") end
  self.problem = reason
end

-- Reads what was saved, drops what is too old or too much, and keeps what this launch recorded.
local function load(self)
  if self.loaded or self.mode ~= "saved" or not self.file then return end
  self.loaded = true
  local own = self.entries
  local done, reason = locked(self, function()
    local entries, problem = read(self.file)
    if not entries then return nil, problem end
    local total = #entries
    for _, entry in ipairs(own) do entries[#entries + 1] = entry end
    self.entries = prune(self, entries)
    self.revision = self.revision + 1
    if #self.entries == total and #own == 0 then return true end
    return rewrite(self, self.entries)
  end)
  failed(self, not done and reason or nil)
  self.broken = not done or nil
end

-- mode: "off", "session" or "saved". days: how long commands are kept, 0 for no limit.
function Log:configure(mode, days)
  if mode == self.mode and days == self.days then return end
  local changed = mode ~= self.mode
  self.mode, self.days = mode, days
  if mode == "off" then self.entries = {} end
  if changed then self.loaded, self.broken = nil, nil end
  self.revision = self.revision + 1
end

-- Oldest first.
function Log:list() load(self); return self.entries end

-- A region of kiwi.terminal.command_regions that has just finished.
function Log:observe(region, state)
  local command, seconds = region.command_text, region.started_at and region.finished_at and region.finished_at - region.started_at
  if self.mode == "off" or not command or not seconds then return false end -- only what the shell reported, not what the screen shows
  local directory = region.cwd_id and state.shell.directories[region.cwd_id]
  local path = directory and (ShellIntegration.local_path(directory, LocalDirectory.hostname()) or directory.host .. ":" .. directory.path)
  return self:add({ command = command, directory = path, seconds = math.max(0, seconds), status = region.exit_status, full_screen = region.full_screen })
end

function Log:add(entry)
  if self.mode == "off" or entry.command:find("^%s") or entry.command:find("%z") or #entry.command > Log.maximum_command or Log.secret(entry.command) then return false end
  local command = entry.command:gsub("%s+$", "")
  if command == "" then return false end
  load(self)
  local directory = entry.directory or ""
  if #directory > Log.maximum_directory then directory = "" end
  local stored = { at = math.floor(self.now() - entry.seconds), seconds = entry.seconds, status = entry.status, full_screen = entry.full_screen or nil, directory = directory, command = command }
  self.entries[#self.entries + 1] = stored
  self.revision = self.revision + 1
  if self.mode == "saved" and self.file and not self.broken then
    local done, reason = append(self, stored)
    failed(self, not done and reason or nil)
  end
  if #self.entries > Log.maximum_entries + Log.slack then
    self.entries = prune(self, self.entries)
    if self.mode == "saved" and self.file and not self.broken then
      locked(self, function() -- from the file, for other Kiwis' commands
        local entries = read(self.file)
        return entries and rewrite(self, prune(self, entries))
      end)
    end
  end
  return true
end

-- Forgets everything, the file too, whatever the setting is now.
function Log:clear()
  self.entries, self.revision, self.broken = {}, self.revision + 1, nil
  if self.file and Filesystem.kind(self.file) then
    local done, reason = locked(self, function() return os.remove(self.file) end)
    if not done then return nil, reason end
  end
  return true
end

-- Whether the file exists, even when it is not in use.
function Log:saved() return self.file ~= nil and Filesystem.kind(self.file) == "file" end

-- The latest different commands, newest first: { command, directory, at, status, count }.
-- `accept(entry)` may leave some out.
function Log:recent(limit, accept)
  local entries, seen, result = self:list(), {}, {}
  for index = #entries, 1, -1 do
    local entry = entries[index]
    local known = seen[entry.command]
    if known then known.count = known.count + 1
    elseif #result < limit and (not accept or accept(entry)) then
      known = { command = entry.command, directory = entry.directory, at = entry.at, status = entry.status, count = 1 }
      seen[entry.command], result[#result + 1] = known, known
    end
  end
  return result
end

return Log
