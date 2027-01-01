local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Manager = require("kiwi.app.window_manager")
local Quick = require("kiwi.app.quick_terminal")
local Trace = require("kiwi.diagnostics.performance_trace")

-- A manager over a pretend clock, screen and windows. `plan` holds { time, function } pairs.
local function world(source, plan, options)
  options = options or {}
  local w = { now = 0, log = {}, turns = 0, key_status = 0, idle = 60, pressed = 0, windows = {}, saved = {} }
  local function note(text) w.log[#w.log + 1] = text end
  local function advance(timeout)
    w.turns = w.turns + 1
    assert(w.turns < 500, "the manager never slept")
    local next_event = plan[1]
    local at = math.min(w.now + timeout, next_event and next_event[1] or math.huge)
    assert(at < math.huge, "asleep with nothing left to happen")
    w.now = math.max(w.now, at)
    if next_event and next_event[1] <= w.now then table.remove(plan, 1); next_event[2](w) end
  end
  local api = {
    wait_events_for = advance, poll_events_for = function() end,
    hold = function(held) w.held = held end,
    quick_set_key = function(key) w.key = key and key.text; return w.key_status end,
    quick_take_press = function() local at = w.pressed; w.pressed = 0; return at end,
    quick_take_quit = function() local asked = w.quit_asked; w.quit_asked = nil; return asked end,
    quick_idle_seconds = function() return w.idle end,
    quick_screen = function() return { x = 0, y = 0, width = 1000, height = 800 } end,
    quick_seen_at = function() return w.seen or 0 end,
  }
  local function run_window(controller)
    local app, id = controller.application, controller.controller_id
    local window = { dirty = true, id = id, frame = controller.geometry, handle = {}, minimized = controller.quick_terminal, ordered_out = controller.quick_terminal }
    w.windows[#w.windows + 1] = window
    if controller.quick_terminal then w.quick, w.quick_starts = window, (w.quick_starts or 0) + 1 end
    function window:should_close() return self.closing end
    function window:request_close() self.closing = true end
    function window:quick_place(frame) self.frame = frame end
    function window.quick_allow_drawing() end
    function window:quick_state() return self.up == true, self.keyboard == true end
    function window:quick_show(edge) note("show"); self.up, self.keyboard, self.edge = true, true, edge end
    function window:quick_hide(_, _, restore) note(restore and "hide and give back" or "hide"); self.up, self.keyboard = false, false end
    app:configure_quick_terminal(Config.parse(source, "test"))
    assert(app:register_controller(id, {
      snapshot = function() return { geometry = { id = id }, workspace = { tabs = {} } } end,
      running_jobs = function() return w.jobs or 0 end,
      accept_transfer = not controller.quick_terminal and function() end or nil,
      configuration_error = function(reason) w.error = reason end,
      quick = controller.quick_terminal and { stale = function() return window.dirty end, refresh = function() window.dirty = true end } or nil,
    }))
    if w.shell_fails and controller.quick_terminal then window.closing = true end
    while not window.closing do
      if window.dirty and not window.minimized then
        window.dirty = false
        note((controller.quick_terminal and (window.up and "draw" or "draw hidden")) or "draw window")
        if controller.quick_terminal then app.quick:presented() end
      end
      app:await_events(window, math.huge)
    end
    app:unregister_controller(id)
    window.handle = nil
  end
  local manager = Manager.new(run_window, { performance_trace = options.trace and Trace.new(function() return w.now end, "test") or nil,
    layout_restore = false, command = options.command }, {
    clock = function() return w.now end, window_api = api, layout_path = "memory://layout",
    layout_store = { write = function(_, snapshot) w.saved[#w.saved + 1] = snapshot; return true end },
  })
  w.manager, w.api = manager, api
  manager:run()
  return w
end

local keyed = "quick-terminal-key = ctrl+grave"
local function press(w) w.pressed = w.now; w.log = {} end
local function quit(w) w.manager:quit() end
local function log(w) return table.concat(w.log, ", ") end

return {
  quick_terminal_frames_keep_to_their_edge_and_the_screen = function()
    local screen = { x = -1000, y = 40, width = 1000, height = 800 }
    local function frame(position, size)
      local f = Quick.frame(screen, position, Config.parse("quick-terminal-size = " .. size, "test").quick_terminal_size)
      return table.concat({ f.x, f.y, f.width, f.height }, " ")
    end
    Assert.equal(frame("top", "50%"), "-1000 440 1000 400")
    Assert.equal(frame("bottom", "300px"), "-1000 40 1000 300")
    Assert.equal(frame("left", "40%, 50%"), "-1000 240 400 400")
    Assert.equal(frame("right", "40%"), "-400 40 400 800")
    Assert.equal(frame("center", "50%"), "-750 240 500 400")
    Assert.equal(frame("top", "9000px"), "-1000 40 1000 800")
    Assert.equal(frame("top", "10%"), "-1000 720 1000 120")
  end,

  quick_terminal_settings_are_checked = function()
    local defaults = Config.parse("", "test")
    Assert.equal(defaults.quick_terminal_key, nil)
    Assert.equal(defaults.quick_terminal_position, "top")
    Assert.equal(defaults.quick_terminal_autohide, true)
    Assert.equal(defaults.quick_terminal_animation_duration, 0.2)
    Assert.equal(Config.parse(keyed, "test").quick_terminal_key.text, "ctrl+grave")
    Assert.equal(Config.parse("quick-terminal-key = f12", "test").quick_terminal_key.key, "f12")
    Assert.equal(Config.parse(keyed .. "\nquick-terminal-key = none", "test").quick_terminal_key, nil)
    local Actions = require("kiwi.app.actions")
    local glfw = { key_grave = 96, mod_shift = 1, mod_control = 2, mod_alt = 4, mod_super = 8 }
    local code, modifiers = Actions.chord_codes(Config.parse("quick-terminal-key = cmd+shift+grave", "test").quick_terminal_key, glfw)
    Assert.equal(code, 96); Assert.equal(modifiers, 9)
    for _, bad in ipairs({ "key = grave", "key = shift+a", "key = ctrl+nothing", "key = ctrl+a>b", "key = ctrl", "position = middle", "size = 5%", "size = 101%",
      "size = 50", "size = 50%,50%,50%", "size = 50p", "autohide = maybe", "animation-duration = -1", "animation-duration = 2", "animation-duration = nan" }) do
      Assert.truthy(not pcall(Config.parse, "quick-terminal-" .. bad, "test"))
    end
  end,

  quick_terminal_is_not_loaded_without_a_key_or_the_action = function()
    local w = world("", { { 100, quit } })
    Assert.equal(w.manager.quick, nil)
    Assert.equal(#w.windows, 1)
  end,

  quick_terminal_warms_up_after_launch_and_then_sleeps = function()
    local at_launch, turns
    local w = world(keyed, {
      { 0.5, function(w) at_launch = #w.windows end },
      { 5, function(w) turns = w.turns; w.quick.dirty = true end }, -- a program prints
      { 6, function(w) turns = w.turns - turns end },
      { 7, quit },
    })
    Assert.equal(at_launch, 1)
    Assert.equal(w.quick_starts, 1)
    Assert.equal(w.quick.frame.height, 400)
    Assert.equal(turns, 1) -- only the event itself woke it
    Assert.equal(log(w), "draw window, draw hidden") -- output while hidden is not drawn
    Assert.equal(w.key, nil)
  end,

  quick_terminal_does_not_warm_up_while_the_user_types = function()
    local early
    local w = world(keyed, {
      { 0.1, function(w) w.idle = 0 end },
      { 9, function(w) early = w.quick_starts end },
      { 12, quit },
    })
    Assert.equal(early, nil)
    Assert.equal(w.quick_starts, 1) -- but not for ever
  end,

  quick_terminal_key_shows_the_last_frame_then_draws_again = function()
    local shown, hidden
    local w = world(keyed, {
      { 10, press }, { 10.001, function(w) shown = log(w) end },
      { 11, press }, { 11.001, function(w) hidden = log(w) end },
      { 12, quit },
    }, { trace = true })
    Assert.equal(shown, "show, draw")
    Assert.equal(hidden, "hide and give back")
    Assert.equal(w.quick_starts, 1)
    local phases = {}
    for _, event in ipairs(w.manager.options.performance_trace:report().events) do phases[event.phase] = event end
    Assert.equal(phases["quick-terminal-show"].prewarmed, true)
    Assert.equal(phases["quick-terminal-show"].drawn, false)
    Assert.equal(phases["quick-terminal-show"].elapsed_ms, 0)
    Assert.truthy(phases["quick-terminal-frame"])
  end,

  quick_terminal_draws_before_showing_when_its_frame_is_out_of_date = function()
    local shown
    local logs = {}
    local plan = { { 9, function(w) w.quick.dirty = true end }, { 10, press }, { 10.001, function(w) shown = log(w) end } }
    for index = 1, 5 do -- never more than one hidden frame for each time it is hidden
      plan[#plan + 1] = { 10 + index, function(w) press(w) end }
      plan[#plan + 1] = { 10.5 + index, function(w) logs[#logs + 1] = log(w); w.quick.dirty = true end }
    end
    plan[#plan + 1] = { 30, quit }
    world(keyed, plan)
    Assert.equal(shown, "draw hidden, show, draw")
    Assert.equal(logs[1], "hide and give back"); Assert.equal(logs[2], "draw hidden, show, draw"); Assert.equal(logs[4], "draw hidden, show, draw")
  end,

  quick_terminal_hides_when_the_keyboard_goes_elsewhere = function()
    for _, case in ipairs({ { keyed, "hide" }, { keyed .. "\nquick-terminal-autohide = false", "" } }) do
      local after
      world(case[1], {
        { 10, press }, { 11, function(w) w.log = {}; w.quick.keyboard = false end },
        { 12, function(w) after = log(w) end }, { 13, quit },
      })
      Assert.equal(after, case[2])
    end
  end,

  quick_terminal_shell_exit_closes_it_and_a_fresh_one_waits = function()
    local shown
    local w = world(keyed, {
      { 10, press }, { 11, function(w) w.first = w.quick; w.quick:request_close() end },
      { 20, press }, { 20.1, function(w) shown = w.quick.up end }, { 21, quit },
    })
    Assert.equal(w.first.handle, nil)
    Assert.equal(w.quick_starts, 2)
    Assert.equal(shown, true)
  end,

  quick_terminal_pressed_before_it_is_warm_still_opens = function()
    local shown
    local w = world(keyed, { { 0.2, press }, { 0.3, function(w) shown = w.quick.up end }, { 5, quit } }, { trace = true })
    Assert.equal(shown, true)
    Assert.equal(w.quick_starts, 1)
    for _, event in ipairs(w.manager.options.performance_trace:report().events) do
      if event.phase == "quick-terminal-show" then Assert.equal(event.prewarmed, false) end
    end
  end,

  quick_terminal_gives_up_on_a_shell_that_ends_at_once = function()
    local w = world(keyed, { { 0.1, function(w) w.shell_fails = true end }, { 60, quit } })
    Assert.equal(w.quick_starts, Quick.maximum_failures)
  end,

  quick_terminal_key_keeps_kiwi_running_and_the_last_layout = function()
    local held
    local w = world(keyed, {
      { 10, function(w) w.windows[1]:request_close() end },
      { 12, function(w) held = w.held; press(w) end }, { 13, press }, { 14, quit },
    })
    Assert.equal(held, true)
    Assert.equal(w.held, false)
    Assert.equal(w.quick.handle, nil)
    for _, snapshot in ipairs(w.saved) do
      Assert.equal(#snapshot.windows, 1)
      Assert.equal(snapshot.windows[1].geometry.id, 1)
    end
  end,

  quick_terminal_does_not_keep_kiwi_from_quitting = function()
    local w = world(keyed, { { 10, function(w) w.quit_asked = true end } })
    Assert.equal(w.quick_starts, 1)
    Assert.equal(#w.saved[#w.saved].windows, 1)
  end,

  quick_terminal_opened_by_the_action_ends_with_the_last_window = function()
    local w = world("", {
      { 1, function(w) w.manager:toggle_quick_terminal() end },
      { 2, function(w) w.windows[1]:request_close() end }, -- still in use
      { 3, function(w) w.manager:toggle_quick_terminal() end },
    })
    Assert.equal(log(w), "draw window, draw hidden, show, draw, hide and give back")
  end,

  quick_terminal_opened_by_the_action_does_not_outlive_the_windows_while_hidden = function()
    local w = world("", {
      { 1, function(w) w.manager:toggle_quick_terminal() end },
      { 2, function(w) w.manager:toggle_quick_terminal() end },
      { 3, function(w) w.windows[1]:request_close() end },
    })
    Assert.equal(w.quick.handle, nil)
  end,

  quick_terminal_says_when_its_key_is_taken = function()
    local message = "quick-terminal-key ctrl+grave "
    for status, reason in pairs({ [1] = "is a macOS keyboard shortcut", [-9878] = "is already used by another app", [-50] = "could not be registered (error -50)" }) do
      local again
      local stderr = io.stderr
      io.stderr = { write = function() end }
      local ok, w = pcall(world, keyed, {
        { 1, function(w) again = select(2, w.manager:configure_quick_terminal(Config.parse(keyed, "test"))) end }, { 5, quit },
      }, nil)
      io.stderr = stderr
      Assert.truthy(ok, w)
      Assert.equal(again, nil) -- it was free
      local quick = Quick.new({ controllers = {} }, { quick_set_key = function() return status end }, function() return 0 end)
      quick.started = true
      local taken, why = quick:configure(Config.parse(keyed, "test"))
      Assert.equal(taken, nil)
      Assert.equal(why:sub(1, #message + #reason), message .. reason)
    end
  end,

  quick_terminal_key_is_left_alone_when_kiwi_runs_one_command = function()
    local w = world(keyed, { { 10, quit } }, { command = { "/bin/ls" } })
    Assert.equal(w.manager.quick, nil)
  end,

  quick_terminal_is_not_a_target_or_a_counted_window = function()
    local count, targets
    world(keyed, { { 10, function(w) count = w.manager:window_count(); targets = select(2, w.manager:session_targets(1)) end }, { 11, quit } })
    Assert.equal(count, 1)
    Assert.equal(targets, "no-other-window")
  end,
}
