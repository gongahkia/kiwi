local Json = require("kiwi.json")
local Dispatcher = require("kiwi.app.product_action_dispatcher")
local Launch = require("kiwi.session.launch")
local WorkspaceEvents = require("kiwi.app.workspace_events")
local Schema = require("kiwi.app.control_schema")
local Metrics = require("kiwi.bench.process_metrics")
local Features = require("kiwi.app.control_features")

local Control = {}
Control.__index = Control
Control.version = 1
local event_capacity = 1024
Control.event_capacity = event_capacity
Control.maximum_waiting = 8

function Control.new(manager, transport)
  return setmetatable({
    manager = manager, transport = transport, pane_ids = setmetatable({}, { __mode = "k" }),
    window_actions = Dispatcher.new({
      application = manager, configuration_path = function() return manager.options and manager.options.config end,
    }),
    next_pane_id = 0, sequence = 0, history = {}, workspace_dirty = true,
    clock = Metrics.monotonic_seconds, waiting = 0, flushed_sequence = 0, listeners = {}, event_capacity = event_capacity,
    pane_seen = setmetatable({}, { __mode = "k" }), looking = 0, access = Schema.access("full"),
  }, Control)
end

function Control:pane_id(session)
  if not self.pane_ids[session] then
    self.next_pane_id = self.next_pane_id + 1
    self.pane_ids[session] = self.next_pane_id
  end
  return self.pane_ids[session]
end

function Control:record_event(event)
  assert(WorkspaceEvents.kinds[event.kind], "unknown Kiwi event kind")
  self.sequence = self.sequence + 1
  event.sequence = self.sequence
  self.history[(self.sequence - 1) % event_capacity + 1] = event
  for _, listener in ipairs(self.listeners) do listener(event) end
end

-- Called for every recorded event, in order, after it is in the history.
function Control:add_listener(listener)
  self.listeners[#self.listeners + 1] = listener
end

local text_limits = { title = 256, cwd = 4096, host = 256, name = 64, value = 1024, message = 2048, app = 32, id = 128 }

-- Terminal events for one pane. `fields` holds the event's own fields;
-- strings are cut to their documented limits and made valid UTF-8.
function Control:publish(kind, window_id, session, fields)
  local pane_id = self.pane_ids[session]
  if not pane_id then return end
  local event = {}
  if type(fields) == "number" then fields = { exit_status = fields } end
  for key, value in pairs(fields or {}) do
    if type(value) == "string" then value = Schema.clean_text(value, text_limits[key] or 256) end
    event[key] = value
  end
  -- Set last, so fields reported by a program cannot replace them.
  event.kind, event.window_id, event.pane_id = kind, window_id, pane_id
  self:record_event(event)
end

-- Window events that carry no pane.
function Control:publish_window(kind, window_id)
  self:record_event({ kind = kind, window_id = window_id })
end

function Control:event_at(sequence) return self.history[(sequence - 1) % event_capacity + 1] end

function Control:sync_workspace()
  if not self.workspace_dirty then return end
  self.workspace_dirty = false
  local current = WorkspaceEvents.capture(self.manager.controllers, function(session) return self:pane_id(session) end)
  WorkspaceEvents.publish_changes(self.workspace_state, current, function(kind, window_id, tab_id, pane_id, extra)
    local event = { kind = kind, window_id = window_id, tab_id = tab_id, pane_id = pane_id }
    for key, value in pairs(extra or {}) do event[key] = value end
    self:record_event(event)
  end)
  self.workspace_state = current
end

local function integer(value)
  return type(value) == "number" and value >= 0 and value <= 9007199254740991 and value % 1 == 0
end

local function text(value, maximum)
  return type(value) == "string" and #value <= maximum and not value:find("%c")
end

local function line_number(value)
  return value == nil or (type(value) == "number" and value % 1 == 0 and math.abs(value) <= 1000000)
end

-- Input fits the 64 KiB request and output the 192 KiB reply after JSON
-- escaping of ordinary text.
Control.maximum_input_bytes = 24576
Control.maximum_text_bytes = 128 * 1024

function Control:events(after, kinds)
  if after == nil then return { cursor = self.sequence, events = Json.array({}), missed = 0 } end
  if not integer(after) or after > self.sequence then return nil, "invalid event cursor" end
  local wanted
  if kinds then
    wanted = {}
    for _, kind in ipairs(kinds) do
      if not WorkspaceEvents.kinds[kind] then return nil, "unknown event kind: " .. tostring(kind) end
      wanted[kind] = true
    end
  end
  local oldest = math.max(1, self.sequence - event_capacity + 1)
  local events = Json.array({})
  for sequence = math.max(oldest, after + 1), self.sequence do
    local event = self.history[(sequence - 1) % event_capacity + 1]
    if not wanted or wanted[event.kind] then events[#events + 1] = event end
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

function Control:list(window_id, profile_name)
  local windows = Json.array({})
  local native_tabs, groups = {}, {}
  for _, controller in ipairs(self.manager.controllers) do
    local membership = controller.adapter and controller.adapter.native_tab
    if membership then
      local group, index, count, selected = membership()
      if group then
        groups[group] = math.min(groups[group] or controller.id, controller.id)
        native_tabs[controller.id] = { group = group, index = index, count = count, selected = selected }
      end
    end
  end
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = (not window_id or controller.id == window_id) and controls(controller)
    if adapter then
      local workspace = adapter.workspace()
      local tabs, by_id = Json.array({}), {}
      for _, tab in ipairs(workspace.tabs) do
        local info = { id = tab.id, panes = Json.array({}), active = tab.id == workspace.active_tab_id,
          zoomed = tab.zoomed == true }
        tabs[#tabs + 1], by_id[tab.id] = info, info
      end
      for _, pane in pairs(workspace.panes) do
        local profile = pane.session.profile and pane.session.profile.name
        if not profile_name or profile == profile_name then
          local tab = by_id[pane.tab_id]
          local info = adapter.describe_pane(pane.session)
          info.id = self:pane_id(pane.session)
          info.active = workspace:tab(pane.tab_id).active_pane_id == pane.id
          info.profile = profile
          tab.panes[#tab.panes + 1] = info
        end
      end
      for index = #tabs, 1, -1 do
        if profile_name and #tabs[index].panes == 0 then table.remove(tabs, index)
        else table.sort(tabs[index].panes, function(a, b) return a.id < b.id end) end
      end
      if not profile_name or #tabs > 0 then
        local native_tab = native_tabs[controller.id]
        if native_tab then
          native_tab.group_window_id, native_tab.group = groups[native_tab.group], nil
        end
        windows[#windows + 1] = { id = controller.id, tabs = tabs, native_tab = native_tab }
      end
    end
  end
  return { windows = windows }
end

function Control:profile_source(window_id)
  if window_id then return controls(self.manager:controller(window_id)), window_id end
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controls(controller)
    if adapter then return adapter, controller.id end
  end
end

local function launch_intent(request, adapter)
  if request.cwd ~= nil and (not text(request.cwd, 2048) or request.cwd:sub(1, 1) ~= "/") then
    return nil, "invalid working directory"
  end
  local profile_name = request.profile
  if profile_name == nil then return { cwd = request.cwd } end
  if not Launch.valid_profile_name(profile_name) then return nil, "invalid profile name" end
  if adapter and adapter.profiles then
    for _, profile in ipairs(adapter.profiles()) do
      if profile.name == profile_name then return { profile = profile, cwd = request.cwd } end
    end
  end
  return nil, "unknown profile: " .. profile_name
end

local tab_actions = { ["focus-tab"] = "focus_tab", ["close-tab"] = "close_tab", ["move-tab"] = "move_tab" }

function Control:tab_action(request)
  local source_id, tab_id = request.window_id, request.tab_id
  local source_controller = integer(source_id) and self.manager:controller(source_id)
  local source = controls(source_controller)
  if not source then return nil, "unknown window" end
  if not integer(tab_id) or not source.workspace():tab(tab_id) then return nil, "unknown tab" end
  local action = tab_actions[request.action]
  if action ~= "move_tab" then
    local completed, reason = source[action](tab_id)
    if not completed then return nil, reason end
    if action == "focus_tab" and source.request_focus then source.request_focus() end
    return { window_id = source_id, tab_id = tab_id }
  end

  local target_id, anchor = request.target_window_id, request.target_tab_id
  local target_controller = integer(target_id) and self.manager:controller(target_id)
  local target = controls(target_controller)
  if not target then return nil, "unknown target window" end
  if anchor ~= nil and (not integer(anchor) or not target.workspace():tab(anchor)) then return nil, "unknown target tab" end
  local before = request.before
  if before ~= nil and (type(before) ~= "boolean" or anchor == nil) then
    return nil, "before requires a target tab and a boolean value"
  end
  if not source.move_native_tab or not target.move_native_tab then return nil, "window does not use AppKit tabs" end
  local moved, reason = source.move_native_tab(target_controller.window, anchor ~= nil, before == true)
  if not moved then return nil, reason end
  return { window_id = source_id, tab_id = tab_id }
end

function Control:handle(request)
  local spec, invalid, code = Schema.validate(request)
  if not spec then return nil, invalid, code end
  local action = request.action
  if spec.poll and not spec.run then return nil, action .. " can only be used from outside; use kiwi.on", "unavailable" end
  if spec.run then return spec.run(self, request) end
  if action == "describe" then return Schema.describe(request.name, Json.array) end
  if action == "list" or action == "profiles" then
    if request.window_id ~= nil and not integer(request.window_id) then return nil, "invalid window ID" end
    if action == "list" then
      if request.profile ~= nil and not Launch.valid_profile_name(request.profile) then return nil, "invalid profile name" end
      return self:list(request.window_id, request.profile)
    end
    local adapter, window_id = self:profile_source(request.window_id)
    if not adapter or not adapter.profiles then return nil, "unknown window" end
    local profiles = Json.array({})
    for _, profile in ipairs(adapter.profiles()) do
      profiles[#profiles + 1] = { name = profile.name, label = profile.label, directory = profile.directory, theme = profile.theme }
    end
    return { profiles = profiles, window_id = window_id }
  end
  if action == "events" then
    if request.wait ~= nil and request.after == nil then return nil, "wait needs after" end
    return self:events(request.after, request.kinds)
  end
  if tab_actions[action] then return self:tab_action(request) end
  if action == "close-window" then
    local adapter = integer(request.window_id) and controls(self.manager:controller(request.window_id))
    if not adapter then return nil, "unknown window" end
    local closed, reason = adapter.close_window()
    if not closed then return nil, reason end
    return { window_id = request.window_id }
  end
  if action == "undo-close" then
    local adapter = integer(request.window_id) and controls(self.manager:controller(request.window_id))
    if not adapter then return nil, "unknown window" end
    if not adapter.undo_close then return nil, "undo close is unavailable" end
    local restored, reason = adapter.undo_close()
    if not restored then return nil, reason end
    if restored == true then return { window_id = reason } end -- an AppKit tab opens as its own window
    local pane = adapter.workspace():active_pane()
    return { window_id = request.window_id, tab_id = pane.tab_id, pane_id = self:pane_id(pane.session) }
  end
  if action == "new-window" then
    local intent, reason = launch_intent(request, self:profile_source())
    if not intent then return nil, reason end
    local started, id = self.window_actions:perform_window_action("new-window",
      { kind = "standalone", initial_cwd = intent.cwd, profile = intent.profile })
    if not started then return nil, id end
    return { window_id = id }
  end
  if action == "new-tab" then
    local adapter = integer(request.window_id) and controls(self.manager:controller(request.window_id))
    if not adapter then return nil, "unknown window" end
    local intent, reason = launch_intent(request, adapter)
    if not intent then return nil, reason end
    local opened
    opened, reason = adapter.perform("new-tab", intent)
    if not opened then return nil, reason end
    if adapter.native_tab_request then return { window_id = reason } end
    local pane = adapter.workspace():active_pane()
    return { tab_id = pane.tab_id, pane_id = self:pane_id(pane.session) }
  end
  if action ~= "focus" and action ~= "rename" and action ~= "split" and action ~= "close"
    and action ~= "send-text" and action ~= "get-text" and action ~= "user-vars"
    and action ~= "zoom-pane" and action ~= "focus-direction" and action ~= "swap-pane" and action ~= "resize-pane"
    and action ~= "program-status" then
    return nil, "unknown control action"
  end
  local adapter, pane
  if integer(request.pane_id) then adapter, pane = self:find_pane(request.pane_id) end
  if not pane then return nil, "unknown pane" end
  if action == "send-text" then
    local input = request.text
    if type(input) ~= "string" or input == "" or #input > Control.maximum_input_bytes then
      return nil, "text must be 1 to " .. Control.maximum_input_bytes .. " bytes"
    end
    if request.paste ~= nil and type(request.paste) ~= "boolean" then return nil, "paste must be a boolean" end
    if not adapter.send_text then return nil, "this window cannot receive text" end
    local sent, reason = adapter.send_text(pane.id, input, request.paste ~= false)
    if not sent then return nil, reason end
    if request.enter then
      local entered; entered, reason = adapter.send_text(pane.id, "\r", false)
      if not entered then return nil, reason end
      sent = sent + entered
    end
    return { pane_id = request.pane_id, bytes = sent }
  end
  if action == "get-text" then
    if not line_number(request.start_line) or not line_number(request.end_line) then
      return nil, "line numbers must be integers within one million of the screen"
    end
    if not adapter.get_text then return nil, "this window cannot report text" end
    local result, reason = adapter.get_text(pane.id, request.start_line, request.end_line, Control.maximum_text_bytes)
    if not result then return nil, reason end
    result.pane_id = request.pane_id
    return result
  end
  if action == "user-vars" then
    if not adapter.user_vars then return nil, "this window cannot report user variables" end
    local vars = {}
    for name, value in pairs(adapter.user_vars(pane.id) or {}) do vars[name] = Schema.clean_text(value, 1024) end
    return { pane_id = request.pane_id, vars = vars }
  end
  if action == "program-status" then
    if not adapter.program_status then return nil, "this window cannot report program status" end
    return { pane_id = request.pane_id, records = Json.array(adapter.program_status(pane.id) or {}) }
  end
  if action == "rename" then
    if not text(request.title, 160) then return nil, "invalid pane title" end
    adapter.rename(pane.id, request.title ~= "" and request.title or nil)
    self.workspace_dirty = true
    return { pane_id = request.pane_id }
  end
  if action == "zoom-pane" or action == "focus-direction" or action == "swap-pane" or action == "resize-pane" then
    return self:pane_layout(request, adapter, pane)
  end
  local intent, reason
  if action == "split" then
    if request.direction ~= "right" and request.direction ~= "down" then return nil, "split direction must be right or down" end
    intent, reason = launch_intent(request, adapter)
    if not intent then return nil, reason end
  end
  local focused
  focused, reason = adapter.focus(pane.id)
  if not focused then return nil, reason end
  if action == "focus" and adapter.request_focus then adapter.request_focus() end
  if action == "split" then
    local opened
    opened, reason = adapter.perform("split-" .. request.direction, intent)
    if not opened then return nil, reason end
    return { pane_id = self:pane_id(adapter.workspace():active_pane().session) }
  end
  if action == "close" then
    local closed
    closed, reason = adapter.perform("close-pane", { final = true })
    if not closed then return nil, reason end
  end
  return { pane_id = request.pane_id }
end

-- zoom-pane, focus-direction, swap-pane and resize-pane: focus the pane, then act on it.
function Control:pane_layout(request, adapter, pane)
  if not adapter.pane_layout then return nil, "this window cannot change its layout" end
  local workspace = adapter.workspace()
  local tab = workspace:tab(pane.tab_id)
  local action = request.action
  if action == "zoom-pane" then
    local wanted = request.zoomed
    if tab.zoomed and tab.active_pane_id ~= pane.id then
      -- Focusing another pane unzooms the tab; zoom it again on that pane.
      wanted = wanted == nil and true or wanted
    end
    local focused, reason = adapter.focus(pane.id)
    if not focused then return nil, reason end
    if wanted == nil or wanted ~= (tab.zoomed == true) then
      local changed
      changed, reason = adapter.pane_layout("toggle-pane-zoom")
      if changed == nil then return nil, reason end
      self.workspace_dirty = true
    end
    return { pane_id = request.pane_id, zoomed = tab.zoomed == true }
  end
  local focused, reason = adapter.focus(pane.id)
  if not focused then return nil, reason end
  if action == "focus-direction" then
    local changed
    changed, reason = adapter.pane_layout("focus-pane-" .. request.direction)
    if changed == nil then return nil, reason end
    local active = self:pane_id(workspace:active_pane().session)
    return { pane_id = active, moved = active ~= request.pane_id }
  end
  if action == "swap-pane" then
    local swapped
    swapped, reason = adapter.pane_layout("swap-pane-" .. request.direction)
    if swapped == nil then return nil, reason end
    return { pane_id = request.pane_id, swapped = swapped == true }
  end
  local changed
  changed, reason = adapter.pane_layout("resize-pane-" .. request.direction, request.cells or 2)
  if changed == nil then return nil, reason end
  return { pane_id = request.pane_id, resized = changed == true }
end

local function encode_reply(self, response)
  response.error = Schema.clean_text(response.error, 2048) -- it may quote what the client sent
  local encoded = Json.encode(response)
  local maximum = self.transport and self.transport.maximum_reply or math.huge
  if #encoded > maximum and response.result and response.result.windows then
    for _, window in ipairs(response.result.windows) do
      for _, tab in ipairs(window.tabs) do
        for _, pane in ipairs(tab.panes) do
          pane.cwd, pane.title = nil, nil
          if pane.status then pane.status.message, pane.status.title = nil, nil end
        end
      end
    end
    response.result.metadata_omitted = true
    encoded = Json.encode(response)
  end
  if #encoded > maximum then
    return Json.encode({ version = Control.version, error = "workspace result exceeds the packet limit", code = "too-large" })
  end
  return encoded
end

-- One socket request. `client` is the transport's per-connection table and
-- holds the decoded request while an `events` read waits. Returns the reply,
-- or nil and the time to give up when the request should wait for events.
function Control:respond(packet, client)
  client = client or {}
  local decoded, request = true, client.request
  if request == nil then decoded, request = pcall(Json.decode, packet, true) end
  decoded = decoded and type(request) == "table"
  local valid = decoded and Schema.validate(request)
  local denied = valid and self:denied(valid, request, client.access)
  if denied then return Json.encode({ version = Control.version, error = denied, code = "denied" }) end
  if valid and valid.poll then return self:hold(valid, request, client) end
  if decoded and request.action == "events" and request.wait and request.wait > 0
    and Schema.validate(request) and integer(request.after) and request.after <= self.sequence then
    local now = self.clock()
    if not client.request then
      if self.waiting >= Control.maximum_waiting then
        return Json.encode({ version = Control.version, error = "too many clients are waiting for events", code = "busy" })
      end
      client.request, client.wait_until = request, now + request.wait
      self.waiting = self.waiting + 1
    end
    local batch = self:events(request.after, request.kinds)
    if batch and #batch.events == 0 and batch.missed == 0 and now < client.wait_until then
      -- Nothing matching yet; advance the cursor so later checks skip what was seen.
      request.after = batch.cursor
      return nil, client.wait_until
    end
    self.waiting = self.waiting - 1
    client.request = nil
    return encode_reply(self, { version = Control.version, result = batch })
  end
  local ok, result, reason, code
  if decoded then ok, result, reason, code = pcall(self.handle, self, request) end
  self:sync_workspace()
  if decoded and not ok then
    io.stderr:write("Kiwi workspace control failed: ", tostring(result), "\n")
  end
  local response = { version = Control.version }
  if ok and result ~= nil then response.result = result
  else
    response.error = decoded and (ok and reason or "workspace action failed") or "invalid control request"
    response.code = not decoded and "invalid-request" or not ok and "internal" or code or Schema.code(reason)
  end
  return encode_reply(self, response)
end

-- `access` is narrower or wider than the socket's for who does not come through it, such as AppleScript.
function Control:denied(action, request, access)
  for _, permission in pairs({ Schema.needs(action, request) }) do
    if not (access or self.access)[permission] then return action.name .. " needs the " .. permission .. " permission, and this Kiwi was started without it" end
  end
end

-- An action that may take a while, such as `wait`. Like `respond`, returns nil and a time while it has no
-- result; what happens in panes is looked at when the main loop turns, at most 20 times a second.
Control.look_interval = 0.05
function Control:hold(spec, request, client)
  local now = self.clock()
  if not client.request then
    if self.waiting >= Control.maximum_waiting then
      return Json.encode({ version = Control.version, error = "too many clients are waiting", code = "busy" })
    end
    client.request, client.wait_until, client.memory, client.looks = request, now + spec.seconds(request), {}, true
    self.waiting, self.looking = self.waiting + 1, self.looking + 1
  end
  local ok, result, reason, code = pcall(spec.poll, self, client.request, client.memory)
  if ok and result == "wait" then
    if now < client.wait_until then return nil, client.wait_until end
    if client.memory.finish then result = client.memory.finish()
    else result, reason, code = nil, spec.late and spec.late(self, client.request) or "nothing happened within the time", "timeout" end
  end
  self:forget_waiting(client)
  if not ok then
    io.stderr:write("Kiwi workspace control failed: ", tostring(result), "\n")
    result, reason, code = nil, "workspace action failed", "internal"
  end
  return encode_reply(self, { version = Control.version, result = result, error = result == nil and reason or nil, code = result == nil and (code or Schema.code(reason)) or nil })
end

-- Output reaches a pane without an event, so a waiting `wait` must be looked at again.
function Control:timeout(timeout)
  if self.look_at then timeout = math.min(timeout, math.max(0, self.look_at - self.clock())) end
  return self.transport and self.transport:timeout(timeout) or timeout
end

-- The transport dropped a waiting client (it disconnected or timed out).
function Control:forget_waiting(client)
  if client and client.request then
    if client.looks then self.looking = self.looking - 1 end
    client.request, client.looks, client.memory = nil, nil, nil
    self.waiting = self.waiting - 1
  end
end

function Control:drain()
  self:sync_workspace()
  if self.transport then
    self.transport:drain(function(packet, client) return self:respond(packet, client) end,
      function(client) self:forget_waiting(client) end)
  end
  self:flush()
end

-- After the loop's controllers ran: answer waiting event reads and run Lua
-- hooks for anything new. Cheap when nothing happened.
function Control:flush()
  self:sync_workspace()
  if self.transport or self.manager.scripting then Features.observe(self) end
  local now = self.looking > 0 and self.clock()
  local look = now and now >= (self.looked_at or 0) + Control.look_interval
  self.look_at = now and not look and self.looked_at + Control.look_interval or nil
  if look then self.looked_at = now end
  if self.sequence == self.flushed_sequence and not look then return end
  self.flushed_sequence = self.sequence
  if self.transport and self.waiting > 0 and self.transport.retry then
    self.transport:retry(function(packet, client) return self:respond(packet, client) end,
      function(client) self:forget_waiting(client) end)
  end
end

return Control
