local Json = require("kiwi.json")
local Socket = require("kiwi.platform.control_socket")
local WorkspaceEvents = require("kiwi.app.workspace_events")

local Client = {}
Client.__index = Client
Client.version = 1

function Client.connect(name)
  assert(type(name) == "string" and name ~= "", "a Kiwi control name is required")
  return setmetatable({ name = name, handlers = {} }, Client)
end

function Client:request(action, fields)
  local request = { version = Client.version, action = action }
  for key, value in pairs(fields or {}) do
    if key ~= "version" and key ~= "action" then request[key] = value end
  end
  local packet, reason = Socket.request(self.name, Json.encode(request))
  if not packet then return nil, reason end
  local ok, response = pcall(Json.decode, packet, true)
  if not ok or type(response) ~= "table" or response.version ~= Client.version then
    return nil, "invalid control response"
  end
  return response.result, response.error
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
  return self:request("send-text", { pane_id = pane_id, text = text, paste = options and options.paste })
end

-- Lines count from the top of the screen; negative lines are scrollback.
function Client:get_text(pane_id, options)
  return self:request("get-text", { pane_id = pane_id,
    start_line = options and options.start_line, end_line = options and options.end_line })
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

function Client:move_tab(window_id, tab_id, target_window_id, options)
  return self:request("move-tab", { window_id = window_id, tab_id = tab_id, target_window_id = target_window_id,
    target_tab_id = options and options.tab_id, before = options and options.before })
end

function Client:events(after)
  return self:request("events", { after = after })
end

function Client:on(kind, callback)
  assert(WorkspaceEvents.kinds[kind], "unknown Kiwi workspace event")
  assert(type(callback) == "function", "a Lua event callback is required")
  local callbacks = self.handlers[kind] or {}
  callbacks[#callbacks + 1] = callback
  self.handlers[kind] = callbacks
  return self
end

function Client:poll(after)
  local batch, reason = self:events(after or self.cursor)
  if not batch then return nil, reason end
  self.cursor = batch.cursor
  for _, event in ipairs(batch.events) do
    for _, callback in ipairs(self.handlers[event.kind] or {}) do callback(event, self) end
  end
  return batch
end

return Client
