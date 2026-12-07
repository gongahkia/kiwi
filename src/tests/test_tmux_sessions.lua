local Assert = require("tests.assert")
local Actions = require("kiwi.app.actions")
local Config = require("kiwi.config")
local Sessions = require("kiwi.process.tmux_sessions")
local Zellij = require("kiwi.process.zellij_sessions")
local Options = require("kiwi.app.options")

return {
  zellij_picker_distinguishes_running_and_saved_sessions = function()
    local sessions = Zellij.parse_list(table.concat({
      "zulu [Created 1h ago] ", "alpha [Created 2s ago] (EXITED - attach to resurrect)",
      "alpha [Created 2s ago] (EXITED - attach to resurrect)", "wrong [Created 5h ago] unknown status",
      "--help [Created 3s ago] ", "bad name [Created 8s ago] ",
    }, "\r\n"), { kind = "exit", code = 0 })
    Assert.equal(#sessions, 2)
    Assert.equal(sessions[1].name, "alpha")
    Assert.equal(sessions[1].exited, true)
    Assert.equal(sessions[2].exited, false)
    Assert.equal(Zellij.same_target(sessions[1], { name = "alpha", exited = false }), false)
    Assert.equal(table.concat(Zellij.attach_command(sessions[1]), " "),
      "/usr/bin/env -u ZELLIJ -u ZELLIJ_SESSION_NAME -u ZELLIJ_PANE_ID zellij attach alpha")
    local empty = Zellij.parse_list("No active zellij sessions found.\r\n", { kind = "exit", code = 1 })
    Assert.equal(#empty, 0)
  end,
  zellij_session_flags_require_opt_in_and_restore_without_force_run = function()
    local function parse(arguments) return Options.parse(arguments, function() return nil end) end
    local create = parse({ "--session", "test0", "--session-backend", "zellij" })
    Assert.equal(create.command[#create.command - 1], "--create")
    local restore = parse({ "--session-backend", "zellij", "--restore-session", "test0" })
    Assert.equal(restore.command[#restore.command - 1], "attach")
    Assert.equal(restore.layout_restore, false)
    Assert.equal(restore.zellij_operation, "--restore-session")
    Assert.equal(pcall(parse, { "--restore-session", "test0" }), false)
    Assert.equal(pcall(parse, { "--session-backend", "custom", "--list-sessions" }), false)
  end,
  tmux_picker_ignores_unframed_and_invalid_labels = function()
    local sessions = Sessions.parse_list(table.concat({
      "SSH banner", "kiwi-session|25|1700000000|$2|1|zeta", "kiwi-session|25|1700000000|$1|0|Alpha project",
      "kiwi-session|25|1700000000|$2|0|duplicate", "kiwi-session|25|1700000000|$3|0|bad\027",
      "kiwi-session|25|1700000000|$4|0|bad\255", "kiwi-session|25|1700000000|$5|0|" .. string.rep("a", 129),
      "kiwi-session|25|$6|missing server start time",
    }, "\r\n"), { kind = "exit", code = 0 })
    Assert.equal(#sessions, 2)
    Assert.equal(sessions[1].name, "Alpha project")
    Assert.equal(sessions[1].id, "1")
    Assert.equal(sessions[1].started, "1700000000")
    Assert.equal(sessions[2].name, "zeta")
    Assert.equal(sessions[2].attached, 1)
  end,
  tmux_picker_distinguishes_empty_and_unreachable_servers = function()
    local empty = Sessions.parse_list("error connecting to /tmp/tmux/kiwi (No such file or directory)",
      { kind = "exit", code = 1 })
    Assert.equal(#empty, 0)
    local sessions, reason = Sessions.parse_list("Connection refused", { kind = "exit", code = 255 }, "example")
    Assert.equal(sessions, nil)
    Assert.truthy(reason:find("SSH", 1, true))
  end,
  tmux_reconnect_uses_attach_only_and_local_server_identity = function()
    local target = { pid = "25", started = "1700000000", id = "1", name = "Alpha project" }
    Assert.equal(Sessions.same_target(target, { pid = "25", started = "1700000000", id = "1", name = "Renamed" }), true)
    Assert.equal(Sessions.same_target(target, { pid = "25", started = "1700000001", id = "1", name = target.name }), false)
    Assert.equal(Sessions.same_target(target, { pid = "25", started = "1700000000", id = "2", name = target.name }), false)
    local local_command = Sessions.attach_command(target)
    Assert.equal(local_command[10], "$1")
    Assert.equal(local_command[11], "#{&&:#{==:#{pid},25},#{==:#{start_time},1700000000}}")
    Assert.equal(local_command[12], "attach-session -t '$1'")
    local remote_command = Sessions.attach_command(target, "work", "/kiwi", true)
    Assert.equal(table.concat(remote_command, " "), "/kiwi/bin/kiwi-ssh --attach-existing 25:1700000000:1 -- work")
  end,
  session_picker_is_exposed_only_by_supported_palette_and_validates_ssh_hosts = function()
    local entries = Actions.palette_entries({}, nil, true)
    Assert.equal(entries[#entries].action, "reconnect-session")
    local common = Actions.palette_entries()
    Assert.equal(#entries, #common + 1)
    local conf = Config.parse("session-ssh-host = work\nsession-ssh-host = user@other.example")
    Assert.equal(conf.session_ssh_hosts[2], "user@other.example")
    for _, invalid in ipairs({ "-Proxy", "user host", "host;command", "dup\nsession-ssh-host = dup" }) do
      Assert.equal(pcall(Config.parse, "session-ssh-host = " .. invalid), false)
    end
  end,
}
