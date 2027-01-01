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
local Actions = require("kiwi.app.actions")

local Scripting = {}
Scripting.__index = Scripting

Scripting.maximum_source_bytes = 256 * 1024
Scripting.load_budget_seconds = 0.25
Scripting.callback_budget_seconds = 0.05
Scripting.maximum_calls_per_callback = 256
Scripting.maximum_handlers = 256
Scripting.maximum_actions = 64
Scripting.maximum_bindings = 64
Scripting.maximum_timers = 16
Scripting.minimum_interval_seconds = 1
Scripting.maximum_status = 8
Scripting.maximum_status_bytes = 80
Scripting.maximum_menus = 8
Scripting.maximum_menu_items = 128
Scripting.maximum_menu_depth = 3
Scripting.maximum_menu_title_bytes = 80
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
    handlers = {}, wildcard = {}, actions = {}, views = {}, bindings = {}, timers = {}, status = {}, menus = {}, menu_entries = {}, generation = 0, menu_generation = 0, menu_serial = 0,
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
  -- `kiwi.action(name, run)`, or a table with `run` and, if wanted, `title`, `description`, `key` and `menu`.
  kiwi.action = self:library(function(name, callback)
    local spec = type(callback) == "table" and callback or { run = callback }
    callback = spec.run
    for key in pairs(spec) do
      if key ~= "run" and key ~= "title" and key ~= "description" and key ~= "key" and key ~= "menu" and key ~= "palette" then error("kiwi.action has no field " .. tostring(key)) end
    end
    for field, maximum in pairs({ title = Actions.maximum_palette_title_bytes, description = Actions.maximum_palette_description_bytes }) do
      local text = spec[field]
      if text ~= nil and (type(text) ~= "string" or text == "" or #text > maximum or text:find("%c") or Schema.clean_text(text, maximum) ~= text) then
        error(field .. " must be one line of at most " .. maximum .. " bytes")
      end
    end
    for _, field in ipairs({ "menu", "palette" }) do if spec[field] ~= nil and type(spec[field]) ~= "boolean" then error(field .. " must be true or false") end end
    if type(name) ~= "string" or #name > Scripting.maximum_action_name_bytes or not name:match(Scripting.action_pattern) then
      error("action names use letters, digits, _ and -, at most 64 bytes")
    end
    if name:sub(1, 6) == "_menu-" then error("names that start with _menu- are Kiwi's own") end
    if type(callback) ~= "function" then error("kiwi.action needs a function") end
    if registry.actions[name] == nil then
      registry.action_count = registry.action_count + 1
      if registry.action_count > Scripting.maximum_actions then error("at most " .. Scripting.maximum_actions .. " actions") end
    end
    registry.actions[name] = { name = name, callback = callback, failures = 0, title = spec.title, description = spec.description,
      menu = spec.menu == true, palette = spec.palette ~= false and spec.title ~= nil }
    if spec.key ~= nil then registry.bind(spec.key, "lua:" .. name) end
  end)
  -- `kiwi.bind(key, action)`: a key for any action, written as in the configuration, which wins over this.
  function registry.bind(key, action)
    if type(key) ~= "string" or type(action) ~= "string" then error("kiwi.bind needs a key and an action") end
    if #registry.bindings >= Scripting.maximum_bindings then error("at most " .. Scripting.maximum_bindings .. " key bindings") end
    local ok, parsed = pcall(Actions.parse, key .. " = " .. action, 0)
    if not ok then error((tostring(parsed):gsub("^.*configuration line 0 ", "kiwi.bind "))) end
    registry.bindings[#registry.bindings + 1], self.generation = parsed, self.generation + 1
  end
  kiwi.bind = self:library(registry.bind)
  kiwi.menu = self:library(function(title, items) return self:define_menu(registry, title, items) end)
  -- `kiwi.every(seconds, run)` calls a function again and again.
  kiwi.every = self:library(function(seconds, callback)
    if type(seconds) ~= "number" or seconds ~= seconds or seconds < Scripting.minimum_interval_seconds or seconds > 86400 then error("kiwi.every needs 1 to 86400 seconds") end
    if type(callback) ~= "function" then error("kiwi.every needs a function") end
    if #registry.timers >= Scripting.maximum_timers then error("at most " .. Scripting.maximum_timers .. " timers") end
    registry.timers[#registry.timers + 1] = { seconds = seconds, callback = callback, failures = 0, due = self.control.clock() + seconds }
  end)
  -- `kiwi.status(text, options)` puts a piece of text before the window title; nil takes it away. Options:
  -- `name`, for more than one piece, and `pane_id`, for a pane's window only while that pane is active.
  kiwi.status = self:library(function(text, options)
    options = options or {}
    if type(options) ~= "table" then error("kiwi.status options must be a table") end
    local name = options.name or "status"
    if type(name) ~= "string" or #name > 32 then error("a status name has at most 32 bytes") end
    if options.pane_id ~= nil and type(options.pane_id) ~= "number" then error("pane_id must be a number") end
    if text ~= nil and type(text) ~= "string" then error("kiwi.status needs text or nil") end
    local pieces = registry.status
    for index, piece in ipairs(pieces) do
      if piece.name == name and piece.pane_id == options.pane_id then table.remove(pieces, index); break end
    end
    if text == nil or text == "" then return end
    if #pieces >= Scripting.maximum_status then error("at most " .. Scripting.maximum_status .. " status texts") end
    pieces[#pieces + 1] = { name = name, pane_id = options.pane_id, text = Schema.clean_text(text:gsub("%c", " "), Scripting.maximum_status_bytes) }
    table.sort(pieces, function(a, b) if a.name ~= b.name then return a.name < b.name end return (a.pane_id or 0) < (b.pane_id or 0) end)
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
  return { handlers = {}, wildcard = {}, actions = {}, views = {}, bindings = {}, timers = {}, status = {}, menus = {}, menu_entries = {}, count = 0, action_count = 0 }
end

-- Loads the configured script, or unloads it when `source` is nil. A script
-- that fails to load leaves the previous one running, like configuration.
function Scripting:configure(path, source)
  if source == self.source and path == self.path then return true end
  if source == nil then
    self.path, self.source = nil, nil
    self.handlers, self.wildcard, self.actions, self.views, self.bindings, self.timers, self.status = {}, {}, {}, {}, {}, {}, {}
    self.menus, self.menu_entries, self.menu_generation = {}, {}, self.menu_generation + 1
    self.generation = self.generation + 1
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
  self.bindings, self.timers, self.status, self.generation = registry.bindings, registry.timers, registry.status, self.generation + 1
  self.menus, self.menu_entries, self.menu_generation = registry.menus, registry.menu_entries, self.menu_generation + 1
  self.control:record_event({ kind = "script-loaded" })
  -- Events from before the script (re)loaded are not replayed.
  self.queue, self.queue_head, self.queue_tail = {}, 1, 0
  return true
end

function Scripting:has_action(name)
  return self.actions[name] ~= nil
end

-- The actions with what a palette or menu shows of them, by name.
function Scripting:action_list()
  local list = {}
  for name, entry in pairs(self.actions) do list[#list + 1] = { name = name, title = entry.title, description = entry.description, menu = entry.menu, palette = entry.palette } end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list
end

-- Adds the script's actions to palette entries or context menu items.
function Scripting:palette(entries, shortcuts)
  local listed = {}
  for _, entry in ipairs(entries) do listed[entry.action] = true end
  for _, entry in ipairs(self:action_list()) do
    local action = "lua:" .. entry.name
    if entry.palette and not listed[action] then entries[#entries + 1] = { action = action, title = entry.title, description = entry.description or "From your Lua script.", shortcut = shortcuts and shortcuts[action] } end
  end
  return entries
end
function Scripting:menu(items)
  local first = true
  for _, entry in ipairs(self:action_list()) do
    if entry.menu then
      if first then items[#items + 1], first = "separator", false end
      items[#items + 1] = { action = "lua:" .. entry.name, title = entry.title or entry.name, enabled = true }
    end
  end
  return items
end

-- The script's key bindings, then the configuration's, which so win.
function Scripting:keys(configured)
  local all = {}
  for _, parsed in ipairs(self.bindings) do all[#all + 1] = parsed end
  for _, menu in ipairs(self.menus) do for _, parsed in ipairs(menu.bindings) do all[#all + 1] = parsed end end
  for _, parsed in ipairs(configured) do all[#all + 1] = parsed end
  return all
end

-- The title with the script's pieces before it.
function Scripting:title(title, pane_id)
  local parts = {}
  for _, piece in ipairs(self.status) do if not piece.pane_id or piece.pane_id == pane_id then parts[#parts + 1] = piece.text end end
  return #parts > 0 and table.concat(parts, " · ") .. " — " .. title or title
end

-- `kiwi.menu(title, items)` puts a menu in the menu bar, replaces the one it made before under that title, or takes it
-- away for nil. A title Kiwi has already, such as File, gets the items as a section of their own. An item is "separator"
-- or a table: `title`, then `run` (a function), `action` (any action a key can have) or `items` (a submenu), and if
-- wanted `key`, `enabled` and `checked`.
local builtin_menus = { File = true, Edit = true, View = true, Window = true, Help = true }
local item_fields = { title = true, run = true, action = true, items = true, key = true, enabled = true, checked = true }
function Scripting:define_menu(registry, title, items)
  local function check_title(text, what)
    local maximum = Scripting.maximum_menu_title_bytes
    if type(text) ~= "string" or text == "" or #text > maximum or text:find("%c") or Schema.clean_text(text, maximum) ~= text then error(what .. " needs a title of one line, at most " .. maximum .. " bytes", 0) end
  end
  check_title(title, "a menu")
  if title == "Kiwi" then error("the Kiwi menu takes no items of a script; use another title", 0) end
  if items ~= nil and type(items) ~= "table" then error("kiwi.menu needs a list of items, or nil to take the menu away", 0) end
  local place, others = nil, 0
  for index, menu in ipairs(registry.menus) do if menu.title == title then place = index else others = others + menu.count end end
  local menu = { title = title, items = {}, bindings = {}, entries = {}, keys = {}, count = 0, builtin = builtin_menus[title] }
  local function build(source, target, depth)
    if depth > Scripting.maximum_menu_depth then error("menus go at most " .. Scripting.maximum_menu_depth .. " levels deep", 0) end
    for _, item in ipairs(source) do
      menu.count = menu.count + 1
      if others + menu.count > Scripting.maximum_menu_items then error("at most " .. Scripting.maximum_menu_items .. " menu items", 0) end
      if item == "separator" then target[#target + 1] = { separator = true }
      else
        if type(item) ~= "table" then error("a menu item is a table or \"separator\"", 0) end
        check_title(item.title, "a menu item")
        local label = "menu item " .. item.title
        for field in pairs(item) do if not item_fields[field] then error(label .. " has no field " .. tostring(field), 0) end end
        for _, field in ipairs({ "enabled", "checked" }) do if item[field] ~= nil and type(item[field]) ~= "boolean" then error(label .. ": " .. field .. " must be true or false", 0) end end
        if (item.run and 1 or 0) + (item.action and 1 or 0) + (item.items and 1 or 0) ~= 1 then error(label .. " needs one of run, action or items", 0) end
        local built = { title = item.title, enabled = item.enabled ~= false, checked = item.checked == true }
        if item.items then
          if type(item.items) ~= "table" or item.key ~= nil then error(label .. ": items must be a list, and a submenu has no key", 0) end
          built.items = {}
          build(item.items, built.items, depth + 1)
        else
          if item.key ~= nil and type(item.key) ~= "string" then error(label .. ": key must be text, such as cmd+shift+d", 0) end
          if item.run then
            if type(item.run) ~= "function" then error(label .. ": run must be a function", 0) end
            -- Named after its key, so that a menu that only changes what it shows leaves the keys of every window alone.
            local name
            if item.key then name = "_menu-key-" .. item.key:lower():gsub("[^a-z0-9]+", "-"):sub(1, 50)
            else self.menu_serial = self.menu_serial + 1; name = "_menu-item-" .. self.menu_serial end
            menu.entries[name] = { callback = item.run, failures = 0, item = built }
            built.action = "lua:" .. name
          else
            if type(item.action) ~= "string" or not (Actions.known(item.action)) then error(label .. ": unknown action " .. tostring(item.action), 0) end
            built.action = item.action
          end
          if item.key then
            local ok, parsed = pcall(Actions.parse, item.key .. " = " .. built.action, 0)
            if not ok or parsed.clear then error(label .. ": " .. (tostring(parsed):gsub("^.*configuration line 0 ", "its key ")), 0) end
            for _, used in ipairs(menu.keys) do if used == item.key .. "=" .. built.action or item.run and used:match("^(.-)=lua:_menu%-key") == item.key then error(label .. ": another item has the key " .. item.key, 0) end end
            if built.enabled then menu.keys[#menu.keys + 1], menu.bindings[#menu.bindings + 1] = item.key .. "=" .. built.action, parsed end -- a greyed item's key is free
          end
        end
        target[#target + 1] = built
      end
    end
  end
  if items then build(items, menu.items, 1) end
  local before = place and registry.menus[place]
  if items and not place and #registry.menus >= Scripting.maximum_menus then error("at most " .. Scripting.maximum_menus .. " menus", 0) end
  for index, other in ipairs(registry.menus) do
    if index ~= place then for name in pairs(menu.entries) do if other.entries[name] then error("another menu has the key of " .. menu.entries[name].item.title, 0) end end end
  end
  for name in pairs(before and before.entries or {}) do registry.menu_entries[name] = nil end
  for name, entry in pairs(menu.entries) do registry.menu_entries[name] = entry end
  if not items or #menu.items == 0 then
    if place then table.remove(registry.menus, place) end
  else registry.menus[place or #registry.menus + 1] = menu end
  if table.concat(before and before.keys or {}, "\n") ~= table.concat(menu.keys, "\n") then self.generation = self.generation + 1 end
  self.menu_generation = self.menu_generation + 1
end

-- The menus as the main menu shows them, with the keys that count there.
function Scripting:main_menu(shortcuts)
  local Json = require("kiwi.json")
  local function shown(items)
    local list = Json.array({})
    for index, item in ipairs(items) do
      local entry = item.action and self.menu_entries[item.action:sub(5)]
      local key = item.enabled and shortcuts[item.action]
      if item.separator then list[index] = {}
      elseif item.items then list[index] = { title = item.title, checked = item.checked, items = shown(item.items) }
      else list[index] = { title = item.title, action = item.action, checked = item.checked, enabled = item.enabled and not (entry and entry.disabled), key = key and key.key or nil, modifiers = key and key.modifiers or nil } end
    end
    return list
  end
  local menus = Json.array({})
  for index, menu in ipairs(self.menus) do menus[index] = { title = menu.title, items = shown(menu.items) } end
  return menus
end

-- Key bindings and palette entries queue actions; they run from the main
-- loop so a script never runs inside a window's event handling.
function Scripting:queue_action(name, context)
  if name:sub(1, 6) == "_menu-" and not self.menu_entries[name] then return false end -- the menu changed meanwhile
  if not self.actions[name] and not self.menu_entries[name] then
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
  if self:pending() then return 0 end
  for _, timer in ipairs(self.timers) do
    if not timer.disabled then timeout = math.min(timeout, math.max(0, timer.due - self.control.clock())) end
  end
  return timeout
end

function Scripting:run()
  if self.source == nil then return end
  local actions = self.pending_actions
  self.pending_actions = {}
  for _, request in ipairs(actions) do
    local entry = self.actions[request.name] or self.menu_entries[request.name]
    if entry then
      self:invoke(entry, entry.item and "menu item " .. entry.item.title or "action " .. request.name, request.context)
      if entry.disabled then self.menu_generation = self.menu_generation + 1 end
    end
  end
  for _, timer in ipairs(self.timers) do
    local now = self.control.clock()
    if not timer.disabled and now >= timer.due then
      timer.due = now + timer.seconds
      self:invoke(timer, "timer")
    end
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
