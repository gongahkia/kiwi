local Json = require("kiwi.json")
local Socket = require("kiwi.platform.control_socket")
local WorkspaceEvents = require("kiwi.app.workspace_events")
local Schema = require("kiwi.app.control_schema")

local Client = {}
Client.__index = Client
Client.version = 1

function Client.connect(name)
  assert(type(name) == "string" and name ~= "", "a Kiwi control name is required")
  return setmetatable({ name = name, handlers = {} }, Client)
end

-- `timeout` is how long to wait for the reply, in seconds (default 2.5). Returns the result, or nil, a message
-- and one of Schema.errors' codes; no code when Kiwi could not be reached.
function Client:request(action, fields, timeout)
  local request = { version = Client.version, action = action }
  for key, value in pairs(fields or {}) do
    if key ~= "version" and key ~= "action" then request[key] = value end
  end
  local packet, reason = Socket.request(self.name, Json.encode(request), timeout)
  if not packet then return nil, reason end
  local ok, response = pcall(Json.decode, packet, true)
  if not ok or type(response) ~= "table" or response.version ~= Client.version then
    return nil, "invalid control response"
  end
  return response.result, response.error, response.code
end

function Client:list(window_id, options)
  return self:request("list", { window_id = window_id, profile = options and options.profile })
end

function Client:profiles(window_id)
  return self:request("profiles", { window_id = window_id })
end

function Client:new_window(cwd)
  local options = type(cwd) == "table" and cwd or { cwd = cwd }
  return self:request("new-window", { cwd = options.cwd, profile = options.profile })
end

function Client:new_tab(window_id, options)
  return self:request("new-tab", { window_id = window_id, cwd = options and options.cwd, profile = options and options.profile })
end

function Client:focus(pane_id)
  return self:request("focus", { pane_id = pane_id })
end

function Client:rename(pane_id, title)
  return self:request("rename", { pane_id = pane_id, title = title })
end

function Client:split(pane_id, direction, options)
  return self:request("split", { pane_id = pane_id, direction = direction,
    cwd = options and options.cwd, profile = options and options.profile })
end

function Client:close(pane_id)
  return self:request("close", { pane_id = pane_id })
end

-- Text is sent like a paste unless options.paste is false.
function Client:send_text(pane_id, text, options)
  return self:request("send-text", { pane_id = pane_id, text = text, paste = options and options.paste, enter = options and options.enter })
end

-- Lines count from the top of the screen; negative lines are scrollback.
function Client:get_text(pane_id, options)
  return self:request("get-text", { pane_id = pane_id,
    start_line = options and options.start_line, end_line = options and options.end_line })
end

-- Zoom a pane; zoomed is true, false or nil to toggle.
function Client:zoom_pane(pane_id, zoomed)
  return self:request("zoom-pane", { pane_id = pane_id, zoomed = zoomed })
end

function Client:focus_direction(pane_id, direction)
  return self:request("focus-direction", { pane_id = pane_id, direction = direction })
end

function Client:swap_pane(pane_id, direction)
  return self:request("swap-pane", { pane_id = pane_id, direction = direction })
end

function Client:resize_pane(pane_id, direction, cells)
  return self:request("resize-pane", { pane_id = pane_id, direction = direction, cells = cells })
end

-- The OSC 7501 records a pane's programs reported.
function Client:program_status(pane_id)
  return self:request("program-status", { pane_id = pane_id })
end

function Client:focus_tab(window_id, tab_id)
  return self:request("focus-tab", { window_id = window_id, tab_id = tab_id })
end

function Client:close_tab(window_id, tab_id)
  return self:request("close-tab", { window_id = window_id, tab_id = tab_id })
end

function Client:close_window(window_id)
  return self:request("close-window", { window_id = window_id })
end

function Client:undo_close(window_id)
  return self:request("undo-close", { window_id = window_id })
end

function Client:move_tab(window_id, tab_id, target_window_id, options)
  return self:request("move-tab", { window_id = window_id, tab_id = tab_id, target_window_id = target_window_id,
    target_tab_id = options and options.tab_id, before = options and options.before })
end

-- Any action by name, with a table of parameters. See `describe`.
function Client:call(action, params)
  params = type(params) == "table" and params or {}
  local spec = Schema.by_name[action]
  local wait = action == "events" and params.wait or spec and spec.seconds and spec.seconds(params)
  local fields = {}
  for key, value in pairs(params) do fields[key] = spec and spec.by_name[key] and spec.by_name[key].type == "array" and type(value) == "table" and Json.array(value) or value end
  return self:request(action, fields, type(wait) == "number" and wait + 2.5 or nil)
end

-- The API description, or one action's or event's JSON Schema.
function Client:describe(name)
  return self:request("describe", { name = name })
end

function Client:user_vars(pane_id)
  return self:request("user-vars", { pane_id = pane_id })
end

-- options.wait: seconds to wait for an event when none is ready.
-- options.kinds: only these event kinds.
function Client:events(after, options)
  local wait = options and options.wait
  if wait ~= nil and wait > 0 and after == nil then
    local current, reason = self:request("events")
    if not current then return nil, reason end
    after = current.cursor
  end
  local kinds = options and options.kinds
  if kinds then kinds = Json.array(kinds) end
  return self:request("events", { after = after, wait = wait, kinds = kinds }, wait and wait + 2.5 or nil)
end

function Client:on(kind, callback)
  assert(kind == "*" or WorkspaceEvents.kinds[kind], "unknown Kiwi workspace event")
  assert(type(callback) == "function", "a Lua event callback is required")
  local callbacks = self.handlers[kind] or {}
  callbacks[#callbacks + 1] = callback
  self.handlers[kind] = callbacks
  return self
end

-- Delivers new events to the `on` callbacks. With `wait`, blocks up to that
-- many seconds for the next event. A callback returning false stops `run`.
function Client:poll(after, wait)
  local cursor = after or self.cursor
  if cursor == nil then
    local current, reason = self:events()
    if not current then return nil, reason end
    cursor = current.cursor
  end
  local batch, reason = self:events(cursor, { wait = wait })
  if not batch then return nil, reason end
  self.cursor = batch.cursor
  local continue = true
  for _, event in ipairs(batch.events) do
    for _, kind in ipairs({ event.kind, "*" }) do
      for _, callback in ipairs(self.handlers[kind] or {}) do
        if callback(event, self) == false then continue = false end
      end
    end
  end
  return batch, nil, continue
end

-- Waits for events and calls the `on` callbacks until one returns false or
-- Kiwi exits. Returns true when a callback stopped it.
function Client:run(wait)
  repeat
    local batch, reason, continue = self:poll(nil, wait or 30)
    if not batch then return nil, reason end
    if not continue then return true end
  until false
end

-- Every other action, as client:command_output({ pane_id = 1 }).
for _, spec in ipairs(Schema.actions) do
  local method = spec.name:gsub("%-", "_")
  if Client[method] == nil then Client[method] = function(self, params) return self:call(spec.name, params) end end
end

return Client
