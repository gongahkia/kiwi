-- The program in a pinned command's pane. It runs the command in the user's shell on a PTY of its
-- own, shows the output and a short footer, and runs it again when files change. It reports each
-- run with shell-integration marks, so folding, comparing and copying work on its output.
local ffi = require("ffi")
local Filesystem = require("kiwi.platform.filesystem")
local Compare = require("kiwi.app.command_compare")
local Pin = require("kiwi.app.pin")
local Pty = require("kiwi.process.pty")
local TreeWatch = require("kiwi.platform.tree_watch")
local Width = require("kiwi.terminal.width")
local Utf8 = require("kiwi.terminal.utf8")

ffi.cdef[[
int ioctl(int fd, unsigned long request, ...);
long read(int fd, void *buffer, unsigned long count);
]]

local Runner = { kept_bytes = 1024 * 1024 }
Runner.__index = Runner
local escape = "\27"

-- What a line of output says once drawn: no escapes, and only what the last carriage return left.
function Runner.plain(output)
  output = output:gsub("\27%][^\7\27]*\7", ""):gsub("\27%][^\7\27]*\27\\", ""):gsub("\27[P^_].-\27\\", "")
    :gsub("\27%[[0-?]*[ -/]*[@-~]", ""):gsub("\27[ -/]*[0-~]", ""):gsub("\r+\n", "\n")
  local lines = {}
  for line in (output .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line:match("([^\r]*)\r*$"):gsub("[%z\1-\8\11-\31\127]", "") end
  return table.concat(lines, "\n"):gsub("%s+$", "")
end

-- The part of a text that fits, and how wide it is.
function Runner.fit(text, columns)
  local kept, width = {}, 0
  local full = false
  local decoder = Utf8.Decoder.new(function(point, glyph)
    if point < 32 or point == 127 then glyph, point = " ", 32 end
    local cells = Width.columns({ point })
    if full or width + cells > columns then full = true; return end
    kept[#kept + 1], width = glyph, width + cells
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  if full and columns > 1 then
    while width >= columns and #kept > 0 do kept[#kept], width = nil, width - 1 end
    kept[#kept + 1] = "…"
  end
  return table.concat(kept), width
end

local function git_root(directory)
  while directory do
    local file = io.open(directory .. "/.git")
    if file then file:close(); return true end
    if directory == "/" then return false end
    directory = directory:match("^(.+)/[^/]*$") or "/"
  end
end

local function shell_quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end

-- Which of these paths git ignores, or nil when it cannot say.
function Runner.git_ignored(directory, paths)
  local ignored = {}
  for first = 1, math.min(#paths, 512), 64 do
    local arguments = {}
    for index = first, math.min(first + 63, #paths) do arguments[#arguments + 1] = shell_quote(paths[index]) end
    local pipe = io.popen("printf '%s\\0' " .. table.concat(arguments, " ") .. " | git -C " .. shell_quote(directory) .. " check-ignore -z --stdin 2>/dev/null", "r")
    if not pipe then return nil end
    for path in pipe:read("*a"):gmatch("([^%z]+)%z") do ignored[path] = true end
    pipe:close()
  end
  return ignored
end

-- A login and interactive shell has the PATH, aliases and functions the user typed the command with.
-- What its startup files print comes before the mark and is not shown.
local mark = "\27]1337;KiwiPin\7"
local function command(shell, line) return { shell, "-l", "-i", "-c", "/usr/bin/printf '\\033]1337;KiwiPin\\007'; " .. line } end

-- options: definition, last = { status, at }, restored (wait to be asked), clock, native.
function Runner.new(options)
  local definition = assert(Pin.validate(options.definition))
  local self = setmetatable({ definition = definition, clock = options.clock, last = options.last, restored = options.restored,
    directory = Filesystem.realpath(definition.directory), footer = {} }, Runner)
  local wide = self.directory == "/" or self.directory == os.getenv("HOME")
  self.schedule = Pin.Schedule.new({ automatic = definition.automatic and not wide, unsure = Pin.risky(definition.command) })
  self.in_git = self.directory and git_root(self.directory)
  if wide then self.note = "This folder is too large to watch"
  elseif self.directory then
    local problem
    self.watch, problem = TreeWatch.new(options.native, self.directory, 0.1)
    if not self.watch then self.note, self.schedule.paused = problem, "asked" end
  else self.note = "The folder is gone"; self.schedule.paused = "asked" end
  return self
end

function Runner:size()
  local size = ffi.new("KiwiWinsize")
  if ffi.C.ioctl(1, ffi.cast("unsigned long", 0x40087468), size) ~= 0 or size.ws_col == 0 then return 80, 24 end -- TIOCGWINSZ
  return size.ws_col, size.ws_row
end

local function write(bytes) io.stdout:write(bytes); io.stdout:flush() end

function Runner:erase_footer()
  if #self.footer == 0 then return "" end
  local columns, rows = self:size(), 0
  for _, width in ipairs(self.footer) do rows = rows + math.max(1, math.ceil(width / columns)) end
  self.footer = {}
  return "\r" .. (rows > 1 and escape .. "[" .. rows - 1 .. "A" or "") .. escape .. "[J"
end

function Runner:footer_lines()
  local schedule, lines = self.schedule, {}
  local function add(text, style) lines[#lines + 1] = { text, style } end
  if self.last then
    local at, status = os.date("%H:%M:%S", self.last.at), self.last.status
    local took = self.last.seconds and (" in " .. (self.last.seconds < 60 and ("%.1f s"):format(self.last.seconds) or ("%d:%02d"):format(math.floor(self.last.seconds / 60), self.last.seconds % 60))) or ""
    if status == 0 then add("✓ Done at " .. at .. took, "32")
    elseif self.last.signal then add("✗ Stopped at " .. at .. took, "31")
    else add("✗ Exit " .. tostring(status or "unknown") .. " at " .. at .. took, "31") end
  end
  if self.changes then for _, change in ipairs(self.changes) do add(change[1], change[2] == "removed" and "31" or change[2] == "added" and "32" or "2") end end
  local place = (self.definition.directory:match("[^/]+$") or "/")
  if self.note then add(self.note .. ", so it runs only when you press r", "33")
  elseif schedule.unsure then
    add("This can change or delete things", "33") -- a pin is about 40 columns wide
    add("Run it when a file changes?", "33")
    add(self.definition.command:gsub("%s+", " "), "1")
  elseif schedule.paused == "loop" then
    local names = schedule.loop
    add("Paused: every run changes " .. (names[1] or "files") .. (#names > 1 and " and " .. #names - 1 .. " more" or ""), "33")
  elseif schedule.paused then add("Paused", "33")
  elseif not self.ran then add("Runs " .. (self.last and "again " or "") .. "when a file changes", "2")
    if not self.last then add(self.definition.command:gsub("%s+", " "), "1") end -- otherwise it is above
  else add("Watching " .. place .. (self.cause and "; last change " .. self.cause or ""), "2") end
  add(self.note and "r run   q close" or schedule.unsure and "y yes   r run once   q close"
    or schedule.paused == "loop" and "i ignore  p go on  r run  q close"
    or schedule.paused and "p watch   r run   q close" or "r run   p pause   q close", "2")
  return lines
end

function Runner:draw_footer()
  local parts, columns = { self:erase_footer() }, self:size()
  for index, line in ipairs(self:footer_lines()) do
    local text, width = Runner.fit(line[1], columns - 1)
    parts[#parts + 1] = (index > 1 and "\r\n" or "") .. escape .. "[" .. line[2] .. "m" .. text .. escape .. "[0m"
    self.footer[index] = width
  end
  write(table.concat(parts))
end

function Runner:start(manual)
  self.schedule:start(manual)
  self.ran = true
  local columns, rows = self:size()
  -- Earlier runs move up into the history, so the pane shows only this one.
  local used = rows
  if self.previous then
    used = 2
    for line in (self.definition.command .. "\n" .. self.previous .. "\n"):gmatch("([^\n]*)\n") do used = used + math.max(1, math.ceil(#line / columns)) end
  end
  write(self:erase_footer() .. escape .. "[0m" .. escape .. "[" .. rows .. ";1H" .. ("\n"):rep(math.min(rows, used)) .. escape .. "[H" .. escape .. "[J"
    .. Pin.header(self.definition))
  self.preamble, self.output, self.kept, self.cut, self.alternate, self.midline, self.started = "", {}, 0, false, false, false, self.clock()
  local shell = os.getenv("SHELL")
  if not shell or shell:sub(1, 1) ~= "/" then shell = "/bin/sh" end
  local ok, child = pcall(Pty.spawn, command(shell, self.definition.command), columns, rows,
    { PAGER = "cat", GIT_PAGER = "cat" }, { cwd = self.definition.directory }) -- a pager would wait for keys
  if ok then self.child, self.child_columns, self.child_rows = child, columns, rows
  else write(tostring(child):gsub("\n", "\r\n") .. "\r\n"); self:finish({ kind = "exit", code = 127 }) end
end

function Runner:finish(status)
  local now = self.clock()
  local code = status.kind == "exit" and status.code or status.kind == "signal" and 128 + status.signal or nil
  local text = not self.cut and Runner.plain(table.concat(self.output)) or nil
  self.changes = nil
  if self.previous and text then self.changes = Compare.summary(self.previous, text) or { { "Same output as last time" } } end
  self.previous, self.output, self.child = text, nil, nil
  self.last = { status = code, signal = status.kind == "signal", at = os.time(), seconds = now - self.started }
  self.schedule:finish(now)
  -- Undo what a killed program may have left on.
  write((self.alternate and escape .. "[?1049l" or "") .. escape .. "[0m" .. escape .. "[?1000;1002;1003;1006;2004l" .. escape .. "[?7h" .. escape .. "7" .. escape .. "[r" .. escape .. "8"
    .. (self.midline and "\r\n" or "") .. escape .. "]133;D" .. (code and ";" .. math.min(code, 255) or "") .. "\7" .. escape .. "[?25l")
  self:draw_footer()
end

function Runner:pump()
  local child = self.child
  local bytes = child:read_available(65536)
  if self.preamble and #bytes > 0 then
    self.preamble = self.preamble .. bytes
    local _, last = self.preamble:find(mark, 1, true)
    if last then bytes, self.preamble, self.started = self.preamble:sub(last + 1), nil, self.clock()
    else bytes, self.preamble = "", self.preamble:sub(-Runner.kept_bytes) end
  end
  if #bytes > 0 then self:show(bytes) end
  local columns, rows = self:size()
  if columns ~= self.child_columns or rows ~= self.child_rows then
    self.child_columns, self.child_rows = columns, rows
    child:resize(columns, rows)
  end
  child:flush()
  local status = child:poll_exit()
  if status and (child.eof or child.last_read_bytes == 0) then -- something it left behind can hold the PTY open
    child:shutdown()
    if self.preamble then self:show(self.preamble) end -- the shell never got to the command, so say why
    self:finish(status)
  end
end

function Runner:show(bytes)
  for state in bytes:gmatch("\27%[%?1049([hl])") do self.alternate = state == "h" end
  if self.kept + #bytes > Runner.kept_bytes then self.cut, self.output, self.kept = true, {}, 0
  elseif not self.cut then self.output[#self.output + 1], self.kept = bytes, self.kept + #bytes end
  write(bytes)
  self.midline = bytes:gsub("\27%[[0-?]*[ -/]*[@-~]", ""):sub(-1) ~= "\n"
end

function Runner:stop()
  if self.child then self.child:shutdown() end
end

-- Keys work at once, without Return. While the command runs, anything else goes to it.
function Runner:key(bytes)
  local schedule = self.schedule
  if self.child and bytes ~= "r" and bytes ~= "p" and bytes ~= "q" then self.child:enqueue(bytes); self.child:flush(); return end
  local key = bytes:sub(1, 1)
  if key == "q" or key == "\3" or key == "\4" then self:stop(); self.done = true
  elseif key == "r" or key == "\r" or key == " " then
    if self.child then
      self.child:shutdown()
      self:finish({ kind = "signal", signal = 15 })
    end
    self:start(true)
  elseif self.note then return
  elseif key == "y" and schedule.unsure then schedule.unsure = nil
  elseif key == "i" then schedule:disown()
  elseif key == "p" and not schedule.unsure then
    schedule:toggle()
    write(escape .. "]1337;SetUserVar=kiwi_pin=" .. (schedule.paused and "cGF1c2Vk" or "d2F0Y2hpbmc=") .. "\7") -- "paused" or "watching", for a saved pin
  else return end
  if not self.child and not self.done then self:draw_footer() end
end

function Runner:files_changed()
  local paths, missed = self.watch:take()
  local names = Pin.relevant(self.directory, paths, self.in_git and function(kept) return Runner.git_ignored(self.directory, kept) end or nil)
  if missed then names[#names + 1] = "many files" end
  if self.schedule:changed(names, self.clock()) then self.cause = self.schedule.name end
end

function Runner:run()
  local input, polls = ffi.new("uint8_t[4096]"), ffi.new("KiwiPollFd[3]")
  if self.last or self.restored or self.schedule.unsure or self.schedule.paused then self:draw_footer() else self:start(true) end
  while not self.done do
    local now, count = self.clock(), 1
    if self.schedule:begin(now) then self:start()
    elseif self.schedule.paused == "loop" and self.shown_loop ~= self.schedule.loop then self:draw_footer() end
    self.shown_loop = self.schedule.loop
    polls[0].fd = 0
    if self.watch then polls[count].fd, count = self.watch.fd, count + 1 end
    if self.child then polls[count].fd, count = self.child.fd, count + 1 end
    for index = 0, count - 1 do polls[index].events, polls[index].revents = 1, 0 end -- POLLIN
    local wait = self.child and 0.1 or self.schedule:wait(now)
    ffi.C.poll(polls, count, wait and math.ceil(wait * 1000) or -1)
    if polls[0].revents ~= 0 then
      local bytes = tonumber(ffi.C.read(0, input, 4096))
      if bytes <= 0 then self:stop(); break end -- the pane closed
      self:key(ffi.string(input, bytes))
    end
    if self.watch and polls[1].revents ~= 0 then self:files_changed() end
    if self.child then self:pump() end
  end
  if self.watch then self.watch:destroy() end
end

-- The argument is the JSON that Runner.command makes.
function Runner.main(argument)
  local value = assert(require("kiwi.json").decode(argument), "invalid pin")
  local native = ffi.load(os.getenv("KIWI_SURFACE_LIB") or (os.getenv("KIWI_ROOT") or ".") .. "/.build/native/libkiwi_surface.dylib")
  os.execute("stty raw -echo")
  local runner = Runner.new({ definition = value.definition, last = value.last, restored = value.restored, native = native,
    clock = require("kiwi.bench.process_metrics").monotonic_seconds })
  runner:run()
  write(runner:erase_footer() .. escape .. "[?25h")
end

return Runner
