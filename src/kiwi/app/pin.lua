-- A pinned command: what it is, which changes run it again and when. No drawing,
-- no clock and no processes; pin_runner.lua has those.
local Tuning = require("kiwi.tuning")
local Pin = { version = 1, maximum_command_bytes = 1024, maximum_directory_bytes = 2048,
  longest_wait = 2, after_run = 1, maximum_repeats = 3, longest_interval = 86400 }

local function text(value, maximum) return type(value) == "string" and #value > 0 and #value <= maximum and not value:find("%z") end

-- A definition is plain data, so it can be saved as JSON and checked again when read back:
-- { version, command, directory, automatic }. Only the person at the keyboard makes one.
-- With `every` it runs each so many seconds instead of when files change. With `file` it follows that
-- file and runs nothing; its command is what an older Kiwi would run instead.
function Pin.definition(command, directory)
  return Pin.validate({ version = Pin.version, command = command, directory = directory, automatic = true })
end

function Pin.watching(command, directory, every)
  return Pin.validate({ version = Pin.version, command = command, directory = directory, automatic = true, every = every })
end

function Pin.following(file)
  if not text(file, Pin.maximum_directory_bytes) then return nil, "a pin follows one file" end
  return Pin.validate({ version = Pin.version, command = "tail -F '" .. file:gsub("'", "'\\''") .. "'", directory = file:match("^(.+)/[^/]*$") or "/", automatic = true, file = file })
end

local function interval(value) return type(value) == "number" and value >= 1 and value <= Pin.longest_interval and value % 1 == 0 end

function Pin.validate(value)
  if type(value) ~= "table" or value.version ~= Pin.version then return nil, "unknown pin version" end
  if not text(value.command, Pin.maximum_command_bytes) or not value.command:find("%S") or value.command:find("[^%C\n\t]") then
    return nil, "a pin needs a command"
  end
  if not text(value.directory, Pin.maximum_directory_bytes) or value.directory:sub(1, 1) ~= "/" then return nil, "a pin needs a folder" end
  if value.automatic ~= nil and type(value.automatic) ~= "boolean" then return nil, "a pin is automatic or not" end
  if value.every ~= nil and (not interval(value.every) or value.file ~= nil) then return nil, "a pin runs every 1 to 86400 seconds" end
  if value.file ~= nil and (not text(value.file, Pin.maximum_directory_bytes) or value.file:sub(1, 1) ~= "/" or value.file:find("%c")) then return nil, "a pin follows one file" end
  return { version = Pin.version, command = value.command, directory = value.directory, automatic = value.automatic ~= false, every = value.every, file = value.file }
end

function Pin.percent(text) return (text:gsub("[^%w%-%._~/]", function(byte) return ("%%%02X"):format(byte:byte()) end)) end

-- What starts a run on screen, with the shell-integration marks around the command.
function Pin.header(definition)
  return "\27]7;file://" .. Pin.percent(definition.directory) .. "\7\27]133;A\7\27[1m$ \27]133;B\7" .. definition.command:gsub("\n", "\r\n")
    .. "\27[0m\r\n\27]133;C;cmdline_url=" .. Pin.percent(definition.command) .. "\7"
end

-- An earlier run as terminal output, from plain text.
function Pin.replay(definition, text, status)
  text = text:gsub("^\n", ""):gsub("%s+$", ""):gsub("[%z\1-\8\11-\31\127]", "")
  return Pin.header(definition) .. text:gsub("\n", "\r\n") .. (text ~= "" and "\r\n" or "") .. "\27]133;D" .. (status and ";" .. status or "") .. "\7"
end

-- The program and arguments for a pane that shows a pin. `last` is { status, at } when its output is already on screen.
-- A `restored` one, from a project, runs nothing until a file changes or the user asks.
function Pin.command(definition, last, interpreter, main, restored)
  return { interpreter, main, "pin", require("kiwi.json").encode({ definition = definition, last = last, restored = restored }) }
end

-- How a pane that shows a pin was told to look, added when it starts.
function Pin.with_settings(command, configuration)
  if type(command) ~= "table" or command[3] ~= "pin" or not command[4] then return command end
  local Json = require("kiwi.json")
  local value = Json.decode(command[4])
  if type(value) ~= "table" then return command end
  value.settings = { highlight = configuration.watch_highlight, chart = configuration.watch_chart, pause_hidden = configuration.watch_pause_hidden }
  return { command[1], command[2], command[3], Json.encode(value) }
end

-- The definition to save for a pane, with the pause and the interval the user chose there.
function Pin.saved(definition, user_vars)
  local automatic = definition.automatic
  if user_vars and user_vars.kiwi_pin == "paused" then automatic = false elseif user_vars and user_vars.kiwi_pin == "watching" then automatic = true end
  local every = definition.every and user_vars and tonumber(user_vars.kiwi_pin_every) or nil
  return { version = Pin.version, command = definition.command, directory = definition.directory, automatic = automatic,
    every = every and interval(every) and every or definition.every, file = definition.file }
end

-- What Kiwi's command views ask about before they run it, by program and subcommand.
local risky
local flagged = { branch = true, tag = true } -- these only list unless a flag says otherwise
local function load_risky()
  risky = {}
  local function add(keys)
    for _, key in ipairs(keys or {}) do
      if key.confirm and key.command then
        local words = {}
        for word in key.command:gmatch("%S+") do
          if word:find("^[{]") then break end
          if word:sub(1, 1) ~= "-" then words[#words + 1] = word end
        end
        if words[1] then risky[#risky + 1] = words end
      end
    end
  end
  add(require("kiwi.app.output_items").keys)
  for _, module in ipairs({ "kiwi.app.git_views", "kiwi.app.cli_views" }) do
    for _, view in ipairs(require(module).views) do add(view.keys) end
  end
end

local skipped = { sudo = true, env = true, time = true, nohup = true, xargs = true, command = true, builtin = true, exec = true, nocorrect = true, noglob = true }
local function risky_words(words)
  local first = 1
  while words[first] and (skipped[words[first]] or words[first]:find("^%-") or words[first]:find("^[%a_][%w_]*=")) do first = first + 1 end
  if not words[first] then return false end
  local program = words[first]:match("[^/]*$")
  local names, deletes = { program }, false
  for index = first + 1, #words do
    local word = words[index]
    if word:sub(1, 1) ~= "-" then names[#names + 1] = word
    elseif word:find("^%-%a*[dD]") or word == "--delete" then deletes = true end
  end
  for _, wanted in ipairs(risky) do
    local at = 1
    for _, name in ipairs(names) do if name == wanted[at] then at = at + 1 elseif at == 1 then break end end
    if at > #wanted and (not flagged[wanted[2]] or deletes) then return true end
  end
  return false
end

-- Whether a command may delete or change things, as the command views judge it. Quoted text is
-- read as commands too, so `sh -c 'rm x'` counts; a harmless mention can count as well.
function Pin.risky(command)
  if not risky then load_risky() end
  for part in (command:gsub("[\"'`(){}$\\]", ";") .. ";"):gmatch("([^;&|\n]*)[;&|\n]") do
    local words = {}
    for word in part:gmatch("%S+") do words[#words + 1] = word end
    if risky_words(words) then return true end
  end
  return false
end

-- Never the reason for a run, wherever they are.
local always = { [".git"] = true, [".hg"] = true, [".svn"] = true, [".jj"] = true, node_modules = true, __pycache__ = true, [".DS_Store"] = true }
-- Build output, as a guess for a folder that is not in a git repository. There, git knows.
local usual = { build = true, dist = true, target = true, out = true, coverage = true, [".build"] = true, [".cache"] = true, [".next"] = true,
  [".venv"] = true, venv = true, [".tox"] = true, [".gradle"] = true, [".pytest_cache"] = true, [".mypy_cache"] = true, [".ruff_cache"] = true, DerivedData = true }
local function temporary(name) -- what editors write while saving
  return name:find("~$") or name:find("^%.?#") or name:find("^%..*%.sw[a-z]$") or name == "4913" or name:find("%.tmp$") or name:find("^%.fseventsd") ~= nil
end

function Pin.relative(directory, path)
  local prefix = directory == "/" and "/" or directory .. "/"
  return #path > #prefix and path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or nil
end

-- The changed paths that matter, relative to the folder. `git_ignored(paths)` returns a set, or nil outside a repository.
function Pin.relevant(directory, paths, git_ignored)
  local kept, seen = {}, {}
  for _, path in ipairs(paths) do
    local relative = Pin.relative(directory, path)
    if relative and not seen[relative] then
      seen[relative] = true
      local skip = temporary(relative:match("[^/]*$"))
      for name in relative:gmatch("[^/]+") do if always[name] then skip = true; break end end
      if not skip then kept[#kept + 1] = relative end
    end
  end
  if #kept == 0 then return kept end
  local ignored = git_ignored and git_ignored(kept)
  local result = {}
  for _, relative in ipairs(kept) do
    local skip = ignored and ignored[relative]
    if not ignored then for name in relative:gmatch("[^/]+") do if usual[name] then skip = true; break end end end
    if not skip then result[#result + 1] = relative end
  end
  return result
end

-- When to run. One run at a time; changes wait for quiet, and for the run in progress.
local Schedule = {}
Schedule.__index = Schedule
Pin.Schedule = Schedule

function Schedule.new(options)
  return setmetatable({ paused = options.automatic == false and "asked" or nil, unsure = options.unsure or nil, every = options.every, own = {}, repeats = 0 }, Schedule)
end

function Schedule:changed(paths, now)
  local names = {}
  for _, path in ipairs(paths) do if not self.own[path] then names[#names + 1] = path end end
  if #names == 0 then return false end
  if self.running or self.finished and now < self.finished + Pin.after_run then
    -- Either the command wrote these or somebody saved meanwhile. A run that always does it is the command.
    self.written = self.written or {}
    for _, name in ipairs(names) do self.written[name] = true end
  else self.outside = true end
  self.first, self.latest, self.name = self.first or now, now, names[#names]
  return true
end

-- Seconds until a run is due, or nil when nothing waits.
function Schedule:wait(now)
  if self.running or self.paused or self.unsure or self.hidden then return nil end
  if self.every then -- from the start of the last run, but a slow command gets a rest and never runs twice at once
    return self.finished and math.max(0, self.started + self.every - now, self.finished + Pin.after_run - now) or 0
  end
  if not self.latest then return nil end
  local due = math.min(self.latest + Tuning.pin_delay, self.first + math.max(Pin.longest_wait, Tuning.pin_delay))
  if self.finished then due = math.max(due, self.finished + Pin.after_run) end
  return math.max(0, due - now)
end

local function sorted(set)
  local names = {}
  for name in pairs(set or {}) do names[#names + 1] = name end
  table.sort(names)
  return names
end

-- Whether an automatic run that is due should start. A command whose own writes keep starting it is paused.
function Schedule:begin(now)
  if self:wait(now) ~= 0 then return false end
  if self.every then self:start(false, now); return true end
  if not self.outside then
    if self.repeats >= Pin.maximum_repeats then
      self.paused, self.loop = "loop", sorted(self.written)
      return false
    end
    self.repeats = self.repeats + 1
  else self.repeats = 0 end
  self:start(false, now)
  return true
end

function Schedule:start(manual, now)
  self.started = now
  if manual then self.repeats = 0 end
  self.running, self.first, self.latest, self.outside, self.written, self.finished = true, nil, nil, nil, nil, nil
end
function Schedule:finish(now) self.running, self.finished = false, now end

function Schedule:toggle()
  if self.paused then self.paused, self.loop, self.repeats = nil, nil, 0
  else self.paused = "asked" end
end

-- Go on, but never again because of the files the command itself wrote.
function Schedule:disown()
  if self.paused ~= "loop" then return false end
  for _, name in ipairs(self.loop) do self.own[name] = true end
  self.paused, self.loop, self.repeats, self.first, self.latest, self.outside, self.written = nil, nil, 0, nil, nil, nil, nil
  return true
end

return Pin
