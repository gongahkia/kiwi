local Assert = require("tests.assert")
local Control = require("kiwi.app.workspace_control")
local Json = require("kiwi.json")
local Dispatcher = require("kiwi.app.product_action_dispatcher")
local Workspace = require("kiwi.session.workspace")

local function setup()
  local left, right = Workspace.new(), Workspace.new()
  local original = assert(left:new_tab({ pid = 12, cwd = "/tmp" }))
  local other = assert(right:new_tab({ pid = 13 }))
  local windows = {}
  local function adapter(workspace)
    local kept
    local closes = require("kiwi.app.closed_panes").new({
      workspace = function() return workspace end,
      seconds = function() return 10 end,
      now = function() return 0 end,
      size = function() return 80, 24 end,
      busy = function() return false end,
      park = function() end,
      destroy = function() end,
      restore = function() end,
      restored = function(id) assert(workspace:focus_pane(id)) end,
    })
    local actions = Dispatcher.new({
      create_split = function(direction) return workspace:split(direction, { pid = 14 }) end,
      create_tab = function() return workspace:new_tab({ pid = 15 }) end,
      close_active_pane = function()
        kept = closes:close_pane(workspace:active_pane())
        return kept
      end,
    })
    return {
      control = {
        workspace = function() return workspace end,
        describe_pane = function(session) return { pid = session.pid, cwd = session.cwd, title = session.control_title } end,
        focus = function(id) return workspace:focus_pane(id) end,
        perform = function(action) return actions:perform_window_action(action) end,
        rename = function(id, title) workspace.panes[id].session.control_title = title end,
        program_status = function(id)
          local Status = require("kiwi.terminal.program_status")
          local status = Status.new()
          status:apply(assert(Status.parse("state=blocked:kind=question:app=agent:id=pane" .. id)))
          return status:list()
        end,
        undo_close = function() return closes:undo() end,
        pane_layout = function(action, cells)
          local direction = action:match("^resize%-pane%-(%a+)$")
          if direction and cells then return workspace:resize_active_split(direction, cells, 80, 24) end
          return require("kiwi.app.interaction_actions").workspace(action, workspace, 80, 24)
        end,
      },
    }
  end
  windows[1] = { id = 1, adapter = adapter(left) }
  windows[2] = { id = 2, adapter = adapter(right) }
  local control = Control.new({
    controllers = windows,
    controller = function(_, id) return windows[id] end,
    request_window = function(_, _, intent) Assert.equal(intent.initial_cwd, "/tmp"); return true, 3 end,
  })
  return control, left, right, original, other
end

return {
  control_undoes_the_most_recent_close = function()
    local control, left, _, original = setup()
    local function call(action, fields)
      fields.version, fields.action = 1, action
      return control:handle(fields)
    end
    local first = control:pane_id(original.session)
    local second = assert(call("split", { pane_id = first, direction = "right" })).pane_id
    local _, reason = call("undo-close", { window_id = 1 })
    Assert.equal(reason, "nothing-to-undo")
    -- Closing from the UI (a key or menu) keeps the pane.
    assert(call("focus", { pane_id = second }))
    local window = control.manager:controller(1)
    assert(window.adapter.control.perform("close-pane"))
    Assert.equal(left:pane_count(), 1)
    local restored = assert(call("undo-close", { window_id = 1 }))
    Assert.equal(restored.window_id, 1)
    Assert.equal(restored.pane_id, second)
    Assert.equal(left:pane_count(), 2)
    local bad
    bad, reason = call("undo-close", { window_id = 9 })
    Assert.equal(bad, nil)
    Assert.equal(reason, "unknown window")
    bad = call("undo-close", {})
    Assert.equal(bad, nil)
  end,

  control_zooms_focuses_and_resizes_panes_by_id = function()
    local control, left, _, original = setup()
    local function call(action, fields)
      fields.version, fields.action = 1, action
      return control:handle(fields)
    end
    local first = control:pane_id(original.session)
    local second = assert(call("split", { pane_id = first, direction = "right" })).pane_id
    local tab = left:active_tab()

    -- Directional focus reports where focus landed and whether it moved.
    local moved = assert(call("focus-direction", { pane_id = second, direction = "left" }))
    Assert.equal(moved.pane_id, first)
    Assert.equal(moved.moved, true)
    local stuck = assert(call("focus-direction", { pane_id = first, direction = "up" }))
    Assert.equal(stuck.pane_id, first)
    Assert.equal(stuck.moved, false)
    local bad, reason = call("focus-direction", { pane_id = first, direction = "sideways" })
    Assert.equal(bad, nil)
    assert(reason:find("direction"), reason)

    -- Swapping exchanges places, keeps focus on the pane and stops at edges.
    local swapped = assert(call("swap-pane", { pane_id = first, direction = "right" }))
    Assert.equal(swapped.pane_id, first)
    Assert.equal(swapped.swapped, true)
    Assert.equal(left:active_pane().session, original.session)
    Assert.equal(left:layout(80, 24)[2].pane_id, original.id)
    Assert.equal(assert(call("swap-pane", { pane_id = first, direction = "right" })).swapped, false)
    Assert.equal(assert(call("swap-pane", { pane_id = first, direction = "left" })).swapped, true)
    Assert.equal(left:layout(80, 24)[1].pane_id, original.id)
    Assert.equal(call("swap-pane", { pane_id = first, direction = "sideways" }), nil)

    -- Resizing moves the divider by whole cells and refuses a missing divider.
    local before = tab.root.ratio
    local resized = assert(call("resize-pane", { pane_id = first, direction = "right", cells = 8 }))
    Assert.equal(resized.resized, true)
    assert(tab.root.ratio > before, "divider did not move right")
    Assert.equal(assert(call("resize-pane", { pane_id = first, direction = "up" })).resized, false)
    bad = call("resize-pane", { pane_id = first, direction = "left", cells = 0 })
    Assert.equal(bad, nil)

    -- Zoom toggles, sets explicitly, and moves to another pane when asked.
    Assert.equal(assert(call("zoom-pane", { pane_id = first })).zoomed, true)
    Assert.equal(tab.zoomed, true)
    Assert.equal(assert(call("zoom-pane", { pane_id = first, zoomed = true })).zoomed, true)
    Assert.equal(assert(call("list", {})).windows[1].tabs[1].zoomed, true)
    Assert.equal(assert(call("resize-pane", { pane_id = first, direction = "right" })).resized, false)
    Assert.equal(assert(call("swap-pane", { pane_id = first, direction = "right" })).swapped, false)
    local other = assert(call("zoom-pane", { pane_id = second }))
    Assert.equal(other.zoomed, true)
    Assert.equal(control:pane_id(left:active_pane().session), second)
    Assert.equal(assert(call("zoom-pane", { pane_id = second, zoomed = false })).zoomed, false)
    Assert.equal(assert(call("list", {})).windows[1].tabs[1].zoomed, false)
  end,

  control_reads_program_status_records = function()
    local control, _, _, original = setup()
    local id = control:pane_id(original.session)
    local result = assert(control:handle({ version = 1, action = "program-status", pane_id = id }))
    Assert.equal(result.pane_id, id)
    Assert.equal(#result.records, 1)
    Assert.equal(result.records[1].state, "blocked")
    Assert.equal(result.records[1].kind, "question")
    Assert.equal(result.records[1].app, "agent")
    Assert.equal(result.records[1].id, "pane" .. original.id)
    Assert.equal(select(2, control:handle({ version = 1, action = "program-status", pane_id = 999 })), "unknown pane")
    -- Events carry the summary fields, with long messages cut to their limit.
    control:publish("program-status-changed", 1, original.session,
      { state = "blocked", kind = "question", pane_id = 99, message = ("m"):rep(3000) })
    local events = assert(control:events(0)).events
    Assert.equal(events[#events].pane_id, control:pane_id(original.session))
    Assert.equal(events[#events].kind, "program-status-changed")
    Assert.equal(#events[#events].message, 2048)
  end,

  control_stable_ids_follow_panes_between_windows = function()
    local control, left, right, original, other = setup()
    local id = control:pane_id(original.session)
    local function call(action, fields)
      fields = fields or {}
      fields.version, fields.action = 1, action
      return assert(control:handle(fields))
    end
    Assert.equal(call("new-tab", { window_id = 1 }).tab_id, 2)
    Assert.equal(call("focus", { pane_id = id }).pane_id, id)
    Assert.equal(left:active_tab().id, 1)
    Assert.equal(call("new-window", { cwd = "/tmp" }).window_id, 3)
    call("rename", { pane_id = id, title = "shell • working" })
    assert(left:detach_pane(original.id))
    local adopted = assert(right:split("vertical", original.session, { target_pane_id = other.id }))
    local listed = call("list")
    local panes = listed.windows[2].tabs[1].panes
    Assert.equal(panes[1].id, id)
    Assert.equal(panes[1].title, "shell • working")
    Assert.equal(panes[1].cwd, "/tmp")
    Assert.equal(panes[1].pid, 12)
    local created = call("split", { pane_id = id, direction = "down" })
    Assert.equal(right:active_tab().root.second.first.pane_id, adopted.id)
    Assert.equal(call("close", created).pane_id, created.pane_id)
  end,

  control_reports_bounded_events_and_lost_history = function()
    local control, _, _, original = setup()
    local id = control:pane_id(original.session)
    local initial = assert(control:events())
    Assert.equal(initial.cursor, 0)
    Assert.equal(Json.encode(initial.events), "[]")
    local capacity = Control.event_capacity
    for _ = 1, capacity + 3 do control:publish("command-finished", 2, original.session, 7) end
    control:publish("pane-closed", 2, original.session)
    local batch = assert(control:events(initial.cursor))
    Assert.equal(batch.cursor, capacity + 4)
    Assert.equal(batch.missed, 4)
    Assert.equal(#batch.events, capacity)
    Assert.equal(batch.events[1].sequence, 5)
    Assert.equal(batch.events[1].exit_status, 7)
    Assert.equal(batch.events[capacity].kind, "pane-closed")
    Assert.equal(batch.events[capacity].pane_id, id)
    Assert.equal(control:events(batch.cursor + 1), nil)
  end,

  control_observes_tab_lifecycles_at_workspace_boundaries = function()
    local control, left, _, original = setup()
    control:sync_workspace()
    local first = assert(control:events(0))
    Assert.equal(first.events[1].kind, "window-opened")
    Assert.equal(first.events[2].kind, "tab-opened")
    Assert.equal(first.events[2].pane_id, control:pane_id(original.session))
    Assert.equal(first.events[3].kind, "pane-opened")
    Assert.equal(first.events[3].pane_id, control:pane_id(original.session))
    Assert.equal(first.events[4].kind, "tab-activated")
    Assert.equal(first.events[5].kind, "pane-focused")

    local placeholder = assert(left:new_tab({}))
    assert(left:close_tab(placeholder.tab_id))
    control.workspace_dirty = true
    control:sync_workspace()
    Assert.equal(assert(control:events()).cursor, first.cursor)

    control.manager.controllers[1].adapter = nil
    control.workspace_dirty = true
    control:sync_workspace()
    local closed = assert(control:events(first.cursor))
    Assert.equal(#closed.events, 2)
    Assert.equal(closed.events[1].kind, "tab-closed")
    Assert.equal(closed.events[1].tab_id, original.tab_id)
    Assert.equal(closed.events[2].kind, "window-closed")
    Assert.equal(closed.events[2].window_id, 1)
  end,

  control_rejects_invalid_actions_and_preserves_json_array_shape = function()
    local control, _, _, original = setup()
    local id = control:pane_id(original.session)
    for _, request in ipairs({
      { version = 2, action = "list" },
      { version = 1, action = "rename", pane_id = id, title = "a\nb" },
      { version = 1, action = "split", pane_id = id, direction = "left" },
      { version = 1, action = "focus", pane_id = -1 },
      { version = 1, action = "events", after = "0" },
    }) do
      local result, reason = control:handle(request)
      Assert.equal(result, nil)
      Assert.truthy(reason)
    end
    Assert.equal(Json.encode(Json.decode('{"events":[],"n":9007199254740991}')), '{"events":[],"n":9007199254740991}')
    Assert.equal(Json.decode(Json.encode("\0\27")), "\0\27")
  end,

  control_list_preserves_ids_when_metadata_exceeds_reply_limit = function()
    local control, _, _, original = setup()
    original.session.cwd = "/" .. string.rep("x", 512)
    original.session.profile = { name = "build" }
    local id = control:pane_id(original.session)
    local reply
    control.transport = {
      maximum_reply = 256,
      drain = function(_, handler)
        reply = Json.decode(handler('{"version":1,"action":"list","window_id":1}'))
      end,
    }
    control:drain()
    Assert.equal(reply.result.metadata_omitted, true)
    Assert.equal(#reply.result.windows, 1)
    local pane = reply.result.windows[1].tabs[1].panes[1]
    Assert.equal(pane.id, id)
    Assert.equal(pane.cwd, nil)
    Assert.equal(pane.profile, "build")
  end,

  cocoa_control_reports_tab_group_selection_and_native_launch_ids = function()
    local control, _, _, original, other = setup()
    local left, right = unpack(control.manager.controllers)
    local selected = 1
    left.adapter.native_tab = function() return "group", 2, 2, selected == 1 end
    right.adapter.native_tab = function() return "group", 1, 2, selected == 2 end
    right.window = {}
    left.adapter.control.native_tab_request = true
    left.adapter.control.perform = function(action, intent)
      Assert.equal(action, "new-tab")
      Assert.equal(intent.cwd, "/tmp")
      return true, 3
    end
    left.adapter.control.move_native_tab = function(window, anchored, before)
      Assert.equal(window, right.window)
      Assert.equal(anchored, true)
      Assert.equal(before, true)
      return true
    end
    right.adapter.control.move_native_tab = function() error("wrong source tab") end

    local listed = control:list(1).windows[1]
    Assert.equal(listed.native_tab.group_window_id, 1)
    Assert.equal(listed.native_tab.group, nil)
    Assert.equal(listed.native_tab.index, 2)
    Assert.equal(listed.native_tab.selected, true)
    local opened = assert(control:handle({ version = 1, action = "new-tab", window_id = 1, cwd = "/tmp" }))
    Assert.equal(opened.window_id, 3)
    Assert.equal(opened.pane_id, nil)
    local moved = assert(control:handle({ version = 1, action = "move-tab", window_id = 1, tab_id = original.tab_id,
      target_window_id = 2, target_tab_id = other.tab_id, before = true }))
    Assert.equal(moved.window_id, 1)
    Assert.equal(moved.tab_id, original.tab_id)

    control:sync_workspace()
    local cursor = control:events().cursor
    selected = 2
    control.workspace_dirty = true
    control:sync_workspace()
    local batch = assert(control:events(cursor))
    Assert.equal(#batch.events, 1)
    Assert.equal(batch.events[1].kind, "tab-activated")
    Assert.equal(batch.events[1].window_id, 2)
  end,
}
