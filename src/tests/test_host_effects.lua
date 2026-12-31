local Assert = require("tests.assert")
local Effects = require("kiwi.app.host_effects")

local function configuration(notification, progress, command_finish, after)
  return {
    notify_on_command_finish = command_finish or "never",
    notify_on_command_finish_after = after == nil and 5 or after,
    notify_on_program_status = "never",
    osc9_notifications = notification or "off",
    osc9_progress = progress or "off",
  }
end

return {
  host_effects_default_deny_is_explicit_and_payload_free = function()
    local effects = Effects.new(configuration(), {}, {})
    local handled, status, first = effects:consume({ kind = "notification_requested", value = { body = "build complete" } })
    Assert.truthy(handled)
    Assert.equal(status, "disabled")
    Assert.truthy(first)
    local snapshot = effects:snapshot()
    Assert.equal(snapshot.diagnostics[1].kind, "notification")
    Assert.equal(snapshot.diagnostics[1].status, "disabled")
    Assert.equal(snapshot.diagnostics[1].body, nil)
  end,
  host_effects_submit_only_configured_valid_requests = function()
    local notifications = {}
    local progress = {}
    local host = {
      notify = function(window, title, body)
        notifications[#notifications + 1] = { body = body, title = title, window = window }
        return true
      end,
      set_progress = function(window, value, state)
        progress[#progress + 1] = { state = state, value = value, window = window }
        return true
      end,
    }
    local window = {}
    local effects = Effects.new(configuration("system", "system"), host, window)
    local handled, status = effects:consume({ kind = "notification_requested", value = { body = "build complete" } })
    Assert.truthy(handled)
    Assert.equal(status, "submitted")
    Assert.equal(notifications[1].title, "Kiwi terminal")
    Assert.equal(notifications[1].body, "build complete")
    Assert.equal(notifications[1].window, window)
    handled, status = effects:consume({ kind = "progress_changed", value = { progress = 73, state = 1 } })
    Assert.truthy(handled)
    Assert.equal(status, "submitted")
    Assert.equal(progress[1].value, 73)
    Assert.equal(progress[1].state, 1)
    Assert.equal(progress[1].window, window)
    handled, status = effects:consume({ kind = "progress_changed", value = { state = 3 } })
    Assert.truthy(handled)
    Assert.equal(status, "submitted")
    Assert.equal(progress[2].value, 73)
    Assert.equal(progress[2].state, 3)
  end,
  host_effects_retains_only_submitted_progress_for_omitted_updates = function()
    local submitted = {}
    local effects = Effects.new(configuration("system", "system"), {
      set_progress = function(_, value, state)
        submitted[#submitted + 1] = { value = value, state = state }
        return state ~= 1
      end,
    }, {})
    local handled, status = effects:consume({ kind = "progress_changed", value = { progress = 73, state = 1 } })
    Assert.truthy(handled)
    Assert.equal(status, "rejected")
    handled, status = effects:consume({ kind = "progress_changed", value = { state = 3 } })
    Assert.truthy(handled)
    Assert.equal(status, "submitted")
    Assert.equal(submitted[1].value, 73)
    Assert.equal(submitted[2].value, 0)
    Assert.equal(submitted[2].state, 3)
  end,
  host_effects_reject_invalid_or_unavailable_submission_without_repeating_reports = function()
    local effects = Effects.new(configuration("system", "system"), {}, {})
    local handled, status, first = effects:consume({ kind = "notification_requested", value = { body = "bad\nbody" } })
    Assert.truthy(handled)
    Assert.equal(status, "invalid")
    Assert.truthy(first)
    handled, status, first = effects:consume({ kind = "notification_requested", value = { body = "bad\nbody" } })
    Assert.truthy(handled)
    Assert.equal(status, "invalid")
    Assert.equal(first, false)
    handled, status = effects:consume({ kind = "progress_changed", value = { progress = 101, state = 1 } })
    Assert.truthy(handled)
    Assert.equal(status, "invalid")
    handled, status = effects:consume({ kind = "progress_changed", value = { state = 1 } })
    Assert.truthy(handled)
    Assert.equal(status, "invalid")
    handled, status = effects:consume({ kind = "progress_changed", value = { progress = 50, state = 1 } })
    Assert.truthy(handled)
    Assert.equal(status, "unavailable")
  end,
  host_effects_notifies_only_a_completed_slow_command_from_an_unfocused_source = function()
    local notifications = {}
    local effects = Effects.new(configuration("off", "off", "unfocused", 5), {
      notify = function(window, title, body)
        notifications[#notifications + 1] = { body = body, title = title, window = window }
        return true
      end,
    }, {})
    local first, second = {}, {}
    local handled, status = effects:consume({ kind = "shell_marker", value = { kind = "command_executed" } }, {
      focused = true,
      now = 10,
      source = first,
    })
    Assert.truthy(handled)
    Assert.equal(status, "tracked")
    handled, status = effects:consume({ kind = "shell_marker", value = { exit_status = 0, kind = "command_finished" } }, {
      focused = false,
      now = 15,
      source = first,
    })
    Assert.truthy(handled)
    Assert.equal(status, "submitted")
    Assert.equal(notifications[1].title, "Kiwi terminal")
    Assert.equal(notifications[1].body, "A terminal command finished.")
    handled, status = effects:consume({ kind = "shell_marker", value = { kind = "command_executed" } }, {
      focused = false,
      now = 20,
      source = second,
    })
    Assert.truthy(handled)
    Assert.equal(status, "tracked")
    handled, status = effects:consume({ kind = "shell_marker", value = { exit_status = 7, kind = "command_finished" } }, {
      focused = false,
      now = 24,
      source = second,
    })
    Assert.truthy(handled)
    Assert.equal(status, "below-threshold")
    Assert.equal(#notifications, 1)
  end,
  host_effects_suppresses_focused_or_untracked_command_completion_without_retaining_diagnostics = function()
    local effects = Effects.new(configuration("off", "off", "unfocused", 0), {
      notify = function() return true end,
    }, {})
    local source = {}
    local handled, status = effects:consume({ kind = "shell_marker", value = { kind = "command_executed" } }, {
      focused = true,
      now = 3,
      source = source,
    })
    Assert.truthy(handled)
    Assert.equal(status, "tracked")
    handled, status = effects:consume({ kind = "shell_marker", value = { kind = "command_finished" } }, {
      focused = true,
      now = 4,
      source = source,
    })
    Assert.truthy(handled)
    Assert.equal(status, "focused")
    handled, status = effects:consume({ kind = "shell_marker", value = { kind = "command_finished" } }, {
      focused = false,
      now = 5,
      source = source,
    })
    Assert.truthy(handled)
    Assert.equal(status, "untracked")
    Assert.equal(#effects:snapshot().diagnostics, 0)
  end,
  program_status_alerts_follow_their_policies = function()
    local notified, rung = {}, 0
    local host = { notify = function(_, title, body) notified[#notified + 1] = title .. "|" .. body; return true end,
      ring_bell = function(_, audible, seen) rung = rung + 1; Assert.truthy(audible and not seen) end }
    local function run(policy, sound, focused, news, now)
      local config = configuration()
      config.notify_on_program_status, config.program_status_sound = policy, sound
      local effects = Effects.new(config, host, {})
      return effects, select(2, effects:consume({ kind = "program_status_changed", value = {} }, { focused = focused, news = news, now = now or 1 }))
    end
    local news = { state = "blocked", kind = "permission", app = "agent", message = "Run make?" }
    Assert.equal(select(2, run("always", true, false, nil)), "quiet")
    Assert.equal(select(2, run("never", false, false, news)), "disabled")
    Assert.equal(select(2, run("unfocused", true, true, news)), "focused")
    Assert.equal(#notified + rung, 0)
    local effects, status = run("unfocused", true, false, news)
    Assert.equal(status, "submitted")
    Assert.equal(notified[1], "Kiwi terminal|agent needs your permission: Run make?")
    Assert.equal(rung, 1)
    effects:consume({ kind = "program_status_changed", value = {} }, { focused = false, news = news, now = 1.5 })
    Assert.equal(rung, 1) -- a burst sounds once
    Assert.equal(#notified, 2)
    host.notify = nil
    Assert.equal(select(2, run("always", false, true, news)), "unavailable")
  end,
}
