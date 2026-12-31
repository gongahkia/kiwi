-- In-app Lua hooks: the configuration's `script` file runs in a restricted
-- environment and can react to events (`kiwi.on`), define actions for key
-- bindings and the palette (`kiwi.action`), and drive Kiwi through the same
-- actions as the control socket (`kiwi.call`, `kiwi.send_text`, ...).
--
-- The script belongs to the same user as the configuration. The restrictions
-- keep the terminal responsive rather than contain a hostile script: there is
-- no file, process or network access that could block the UI thread, each
-- callback has a time budget, and errors are reported without stopping Kiwi.
local Schema = require("kiwi.app.control_schema")
local WorkspaceEvents = require("kiwi.app.workspace_events")
local CommandView = require("kiwi.app.command_view")

local Scripting = {}
Scripting.__index = Scripting

Scripting.maximum_source_bytes = 256 * 1024
Scripting.load_budget_seconds = 0.25
Scripting.callback_budget_seconds = 0.05
Scripting.maximum_calls_per_callback = 256
Scripting.maximum_handlers = 256
Scripting.maximum_actions = 64
Scripting.maximum_queued_events = 1024
Scripting.events_per_run = 256
Scripting.failures_before_disable = 5
Scripting.action_pattern = "^[A-Za-z_][A-Za-z0-9_-]*$"
Scripting.maximum_action_name_bytes = 64

-- An error the script cannot catch: the sandbox's pcall rethrows it.
local budget_error = setmetatable({}, { __tostring = function() return "script exceeded its time budget" end })

local function copy(value, depth)
  if type(value) ~= "table" then return value end
  depth = depth or 0
  if depth > 16 then return nil end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item, depth + 1) end
  return result
end

local function describe_error(reason)
  if reason == budget_error then return tostring(budget_error) end
  return tostring(reason)
end

function Scripting.new(control, options)
  options = options or {}
  local self = setmetatable({
    control = control,
    clock = options.clock or os.clock,
    report = options.report or function(message) io.stderr:write("Kiwi script: ", message, "\n") end,
    queue = {}, queue_head = 1, queue_tail = 0, dropped = 0, pending_actions = {},
    handlers = {}, wildcard = {}, actions = {}, views = {},
  }, Scripting)
  control:add_listener(function(event)
    if self.source == nil then return end
    if self.queue_tail - self.queue_head + 1 >= Scripting.maximum_queued_events then
      self.dropped = self.dropped + 1
      return
    end
    self.queue_tail = self.queue_tail + 1
    self.queue[self.queue_tail] = event
  end)
  return self
end

-- Runs `callback` with the budget armed. Library calls into Kiwi suspend the
-- budget so an abort can never interrupt a workspace change half-way.
function Scripting:guarded(seconds, callback, ...)
  local deadline = self.clock() + seconds
  self.deadline, self.calls = deadline, 0
  local clock = self.clock
  local function hook()
    if clock() > deadline then error(budget_error, 0) end
  end
  self.hook = hook
  debug.sethook(hook, "", 1000)
  local results = { pcall(callback, ...) }
  debug.sethook()
  self.hook, self.deadline = nil, nil
  return unpack(results, 1, table.maxn(results))
end

function Scripting:library(callback, in_views)
  return function(...)
    if self.in_view and not in_views then error("views cannot call Kiwi; return rows or a command", 2) end
    if self.deadline then
      if self.clock() > self.deadline then error(budget_error, 0) end
      self.calls = self.calls + 1
      if self.calls > Scripting.maximum_calls_per_callback then
        error("a callback may make at most " .. Scripting.maximum_calls_per_callback .. " Kiwi calls", 2)
      end
    end
    local hook = self.hook
    if hook then debug.sethook() end
    local results = { pcall(callback, ...) }
    if hook then debug.sethook(hook, "", 1000) end
    if not results[1] then error(results[2], 2) end
    return unpack(results, 2, table.maxn(results))
  end
end

local function shallow(module, omit)
  local result = {}
  for key, value in pairs(module) do
    if not (omit and omit[key]) then result[key] = value end
  end
  return result
end

function Scripting:environment(registry)
  local function guarded_pcall(callback, ...)
    local results = { pcall(callback, ...) }
    if not results[1] and results[2] == budget_error then error(budget_error, 0) end
    return unpack(results, 1, table.maxn(results))
  end
  local function guarded_xpcall(callback, handler, ...)
    local arguments = { ... }
    local results = { xpcall(function() return callback(unpack(arguments, 1, table.maxn(arguments))) end, function(reason)
      if reason == budget_error then return budget_error end
      return handler(reason)
    end) }
    if not results[1] and results[2] == budget_error then error(budget_error, 0) end
    return unpack(results, 1, table.maxn(results))
  end
  local function log(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[#parts + 1] = tostring((select(index, ...))) end
    self.report(table.concat(parts, " "):sub(1, 4096))
  end

  local kiwi = {
    version = Schema.version,
    platform = jit and jit.os or "unknown",
    events = {},
    actions = {},
  }
  for _, spec in ipairs(Schema.events) do kiwi.events[#kiwi.events + 1] = spec.name end
  for _, spec in ipairs(Schema.actions) do kiwi.actions[#kiwi.actions + 1] = spec.name end

  kiwi.log = self:library(log, true)
  kiwi.on = self:library(function(kind, callback)
    if kind ~= "*" and not WorkspaceEvents.kinds[kind] then error("unknown event: " .. tostring(kind)) end
    if type(callback) ~= "function" then error("kiwi.on needs a function") end
    if registry.count >= Scripting.maximum_handlers then error("at most " .. Scripting.maximum_handlers .. " event handlers") end
    registry.count = registry.count + 1
    local entry = { callback = callback, kind = kind, failures = 0 }
    if kind == "*" then registry.wildcard[#registry.wildcard + 1] = entry
    else
      registry.handlers[kind] = registry.handlers[kind] or {}
      table.insert(registry.handlers[kind], entry)
    end
  end)
  kiwi.action = self:library(function(name, callback)
    if type(name) ~= "string" or #name > Scripting.maximum_action_name_bytes or not name:match(Scripting.action_pattern) then
      error("action names use letters, digits, _ and -, at most 64 bytes")
    end
    if type(callback) ~= "function" then error("kiwi.action needs a function") end
    if registry.actions[name] == nil then
      registry.action_count = registry.action_count + 1
      if registry.action_count > Scripting.maximum_actions then error("at most " .. Scripting.maximum_actions .. " actions") end
    end
    registry.actions[name] = { callback = callback, failures = 0 }
  end)
  -- `kiwi.view(name, spec)` adds a way to act on a command's output; the same name replaces a built-in.
  kiwi.view = self:library(function(name, spec)
    local view = CommandView.validate(name, spec, true)
    view.failures = 0
    for index, existing in ipairs(registry.views) do
      if existing.name == name then registry.views[index] = view; return end
    end
    if #registry.views >= CommandView.maximum_views then error("at most " .. CommandView.maximum_views .. " views") end
    registry.views[#registry.views + 1] = view
  end)
  kiwi.quote = self:library(function(text)
    if type(text) ~= "string" then error("kiwi.quote needs text") end
    return CommandView.quote(text)
  end, true)
  local function call(action, params)
    if type(action) ~= "string" then error("kiwi.call needs an action name") end
    if params ~= nil and type(params) ~= "table" then error("action parameters must be a table") end
    local request = copy(params) or {}
    if action == "events" and request.wait then return nil, "Lua hooks cannot wait for events; use kiwi.on" end
    request.version, request.action = Schema.version, action
    local result, reason = self.control:handle(request)
    self.control:sync_workspace()
    return copy(result), reason
  end
  kiwi.call = self:library(call)
  for _, spec in ipairs(Schema.actions) do
    local name = spec.name
    kiwi[(name:gsub("%-", "_"))] = self:library(function(params) return call(name, params) end)
  end

  local function readonly(module)
    return setmetatable({}, { __index = module, __metatable = false,
      __newindex = function() error("library tables are read-only", 2) end })
  end
  local environment = {
    assert = assert, error = error, ipairs = ipairs, next = next, pairs = pairs, select = select,
    tonumber = tonumber, tostring = tostring, type = type, unpack = unpack, rawequal = rawequal,
    rawget = rawget, rawset = rawset, rawlen = rawlen, setmetatable = setmetatable,
    -- Only tables: the string metatable is shared with Kiwi's own code.
    getmetatable = function(value) if type(value) == "table" then return getmetatable(value) end end,
    pcall = guarded_pcall, xpcall = guarded_xpcall, print = kiwi.log,
    string = readonly(shallow(string, { dump = true })),
    table = readonly(shallow(table)),
    math = readonly(shallow(math)),
    bit = readonly(shallow(require("bit"))),
    os = readonly({ time = os.time, clock = os.clock, date = os.date, difftime = os.difftime }),
    kiwi = readonly(kiwi),
  }
  environment._G = environment
  return environment
end

local function new_registry()
  return { handlers = {}, wildcard = {}, actions = {}, views = {}, count = 0, action_count = 0 }
end

-- Loads the configured script, or unloads it when `source` is nil. A script
-- that fails to load leaves the previous one running, like configuration.
function Scripting:configure(path, source)
  if source == self.source and path == self.path then return true end
  if source == nil then
    self.path, self.source = nil, nil
    self.handlers, self.wildcard, self.actions, self.views = {}, {}, {}, {}
    self.queue, self.queue_head, self.queue_tail, self.pending_actions = {}, 1, 0, {}
    return true
  end
  if type(source) ~= "string" or #source > Scripting.maximum_source_bytes then
    return nil, "script must be at most " .. Scripting.maximum_source_bytes .. " bytes of Lua"
  end
  local registry = new_registry()
  local environment = self:environment(registry)
  local chunk, reason = load(source, "@" .. tostring(path or "script"), "t", environment)
  if not chunk then return nil, reason end
  -- Count hooks only see interpreted code; keep the script out of the JIT.
  if jit then jit.off(chunk, true) end
  local ok, failure = self:guarded(Scripting.load_budget_seconds, chunk)
  if not ok then return nil, describe_error(failure) end
  self.path, self.source = path, source
  self.handlers, self.wildcard, self.actions, self.views = registry.handlers, registry.wildcard, registry.actions, registry.views
  -- Events from before the script (re)loaded are not replayed.
  self.queue, self.queue_head, self.queue_tail = {}, 1, 0
  return true
end

function Scripting:has_action(name)
  return self.actions[name] ~= nil
end

-- Key bindings and palette entries queue actions; they run from the main
-- loop so a script never runs inside a window's event handling.
function Scripting:queue_action(name, context)
  if not self.actions[name] then
    self.report("no Lua action named " .. tostring(name))
    return false
  end
  if #self.pending_actions >= 16 then return false end
  self.pending_actions[#self.pending_actions + 1] = { name = name, context = context }
  return true
end

local function failed(self, entry, label, reason)
  entry.failures = entry.failures + 1
  self.report(label .. " failed: " .. describe_error(reason))
  if entry.failures >= Scripting.failures_before_disable then
    entry.disabled = true
    self.report(label .. " disabled after " .. Scripting.failures_before_disable .. " failures in a row; reload the configuration to re-enable it")
  end
end

function Scripting:invoke(entry, label, argument)
  if entry.disabled then return end
  local ok, reason = self:guarded(Scripting.callback_budget_seconds, entry.callback, copy(argument))
  if ok then entry.failures = 0 else failed(self, entry, label, reason) end
end

-- Views run while a key is handled, so they may only compute: `kiwi.log` and `kiwi.quote` work, nothing else does.
function Scripting:call_view(view, callback, ...)
  if self.deadline then return false, "a script is already running" end
  if view.disabled then return false, "this view is turned off after repeated failures" end
  local arguments = { ... }
  for index = 1, select("#", ...) do arguments[index] = copy(arguments[index]) end
  self.in_view = true
  local ok, value = self:guarded(Scripting.callback_budget_seconds, callback, unpack(arguments, 1, select("#", ...)))
  self.in_view = nil
  if ok then view.failures = 0; return true, copy(value) end
  failed(self, view, "view " .. view.name, value)
  return false, describe_error(value)
end

function Scripting:pending()
  return #self.pending_actions > 0 or self.queue_head <= self.queue_tail
end

function Scripting:timeout(timeout)
  return self:pending() and 0 or timeout
end

function Scripting:run()
  if self.source == nil then return end
  local actions = self.pending_actions
  self.pending_actions = {}
  for _, request in ipairs(actions) do
    local entry = self.actions[request.name]
    if entry then self:invoke(entry, "action " .. request.name, request.context) end
  end
  if self.dropped > 0 then
    self.report(self.dropped .. " events were not delivered to Lua handlers because too many were queued")
    self.dropped = 0
  end
  local stop = math.min(self.queue_tail, self.queue_head + Scripting.events_per_run - 1)
  for index = self.queue_head, stop do
    local event = self.queue[index]
    self.queue[index] = nil
    for _, entry in ipairs(self.handlers[event.kind] or {}) do self:invoke(entry, event.kind .. " handler", event) end
    for _, entry in ipairs(self.wildcard) do self:invoke(entry, "* handler", event) end
  end
  self.queue_head = stop + 1
  if self.queue_head > self.queue_tail then self.queue, self.queue_head, self.queue_tail = {}, 1, 0 end
  self.control:flush()
end

return Scripting
