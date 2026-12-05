local Json = require("kiwi.json")
local Dispatcher = require("kiwi.app.product_action_dispatcher")

local Control = {}
Control.__index = Control
Control.version = 1
local event_capacity = 256

function Control.new(manager, transport)
  return setmetatable({
    manager = manager, transport = transport, pane_ids = setmetatable({}, { __mode = "k" }),
    window_actions = Dispatcher.new({
      application = manager, configuration_path = function() return manager.options and manager.options.config end,
    }),
    next_pane_id = 0, sequence = 0, history = {},
  }, Control)
end

function Control:pane_id(session)
  if not self.pane_ids[session] then
    self.next_pane_id = self.next_pane_id + 1
    self.pane_ids[session] = self.next_pane_id
  end
  return self.pane_ids[session]
end

function Control:publish(kind, window_id, session, exit_status)
  local pane_id = self.pane_ids[session]
  if not pane_id then return end
  self.sequence = self.sequence + 1
  self.history[(self.sequence - 1) % event_capacity + 1] = {
    sequence = self.sequence, kind = kind, window_id = window_id, pane_id = pane_id, exit_status = exit_status,
  }
end

local function integer(value)
  return type(value) == "number" and value >= 0 and value <= 9007199254740991 and value % 1 == 0
end

local function text(value, maximum)
  return type(value) == "string" and #value <= maximum and not value:find("%c")
end

function Control:events(after)
  if after == nil then return { cursor = self.sequence, events = Json.array({}), missed = 0 } end
  if not integer(after) or after > self.sequence then return nil, "invalid event cursor" end
  local oldest = math.max(1, self.sequence - event_capacity + 1)
  local events = Json.array({})
  for sequence = math.max(oldest, after + 1), self.sequence do
    events[#events + 1] = self.history[(sequence - 1) % event_capacity + 1]
  end
  return { cursor = self.sequence, events = events, missed = math.max(0, oldest - after - 1) }
end

local function controls(controller)
  return controller and controller.adapter and controller.adapter.control
end

function Control:find_pane(id)
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controls(controller)
    if adapter then
      for _, pane in pairs(adapter.workspace().panes) do
        if self:pane_id(pane.session) == id then return adapter, pane end
      end
    end
  end
end

function Control:list(window_id)
  local windows = Json.array({})
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = (not window_id or controller.id == window_id) and controls(controller)
    if adapter then
      local workspace = adapter.workspace()
      local tabs, by_id = Json.array({}), {}
      for _, tab in ipairs(workspace.tabs) do
        local info = { id = tab.id, panes = Json.array({}), active = tab.id == workspace.active_tab_id }
        tabs[#tabs + 1], by_id[tab.id] = info, info
      end
      for _, pane in pairs(workspace.panes) do
        local tab = by_id[pane.tab_id]
        local info = adapter.describe_pane(pane.session)
        info.id = self:pane_id(pane.session)
        info.active = workspace:tab(pane.tab_id).active_pane_id == pane.id
        tab.panes[#tab.panes + 1] = info
      end
      for _, tab in ipairs(tabs) do table.sort(tab.panes, function(a, b) return a.id < b.id end) end
      windows[#windows + 1] = { id = controller.id, tabs = tabs }
    end
  end
  return { windows = windows }
end

function Control:handle(request)
  if type(request) ~= "table" or request.version ~= Control.version then return nil, "unsupported control protocol version" end
  local action = request.action
  if action == "list" then
    if request.window_id ~= nil and not integer(request.window_id) then return nil, "invalid window ID" end
    return self:list(request.window_id)
  end
  if action == "events" then return self:events(request.after) end
  if action == "new-window" then
    if request.cwd ~= nil and not text(request.cwd, 2048) then return nil, "invalid working directory" end
    local started, id = self.window_actions:perform_window_action("new-window", { kind = "standalone", initial_cwd = request.cwd })
    if not started then return nil, id end
    return { window_id = id }
  end
  if action == "new-tab" then
    local adapter = integer(request.window_id) and controls(self.manager:controller(request.window_id))
    if not adapter then return nil, "unknown window" end
    local opened, reason = adapter.perform("new-tab")
    if not opened then return nil, reason end
    local pane = adapter.workspace():active_pane()
    return { tab_id = pane.tab_id, pane_id = self:pane_id(pane.session) }
  end
  if action ~= "focus" and action ~= "rename" and action ~= "split" and action ~= "close" then
    return nil, "unknown control action"
  end
  local adapter, pane
  if integer(request.pane_id) then adapter, pane = self:find_pane(request.pane_id) end
  if not pane then return nil, "unknown pane" end
  if action == "rename" then
    if not text(request.title, 160) then return nil, "invalid pane title" end
    adapter.rename(pane.id, request.title ~= "" and request.title or nil)
    return { pane_id = request.pane_id }
  end
  if action == "split" and request.direction ~= "right" and request.direction ~= "down" then
    return nil, "split direction must be right or down"
  end
  local focused, reason = adapter.focus(pane.id)
  if not focused then return nil, reason end
  if action == "focus" and adapter.request_focus then adapter.request_focus() end
  if action == "split" then
    local opened
    opened, reason = adapter.perform("split-" .. request.direction)
    if not opened then return nil, reason end
    return { pane_id = self:pane_id(adapter.workspace():active_pane().session) }
  end
  if action == "close" then
    local closed
    closed, reason = adapter.perform("close-pane")
    if not closed then return nil, reason end
  end
  return { pane_id = request.pane_id }
end

function Control:drain()
  self.transport:drain(function(packet)
    local decoded, request = pcall(Json.decode, packet, true)
    local ok, result, reason
    if decoded then ok, result, reason = pcall(self.handle, self, request) end
    if decoded and not ok then
      io.stderr:write("Kiwi workspace control failed: ", tostring(result), "\n")
    end
    local response = { version = Control.version }
    if ok and result ~= nil then response.result = result
    else response.error = decoded and (ok and reason or "workspace action failed") or "invalid control request" end
    local encoded = Json.encode(response)
    if #encoded > self.transport.maximum_reply and response.result and response.result.windows then
      for _, window in ipairs(response.result.windows) do
        for _, tab in ipairs(window.tabs) do
          for _, pane in ipairs(tab.panes) do pane.cwd, pane.title = nil, nil end
        end
      end
      response.result.metadata_omitted = true
      encoded = Json.encode(response)
    end
    if #encoded > self.transport.maximum_reply then
      return Json.encode({ version = Control.version, error = "workspace result exceeds the packet limit" })
    end
    return encoded
  end)
end

return Control
