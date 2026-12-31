local Assert = require("tests.assert")
local Options = require("kiwi.app.options")

return {
  explicit_launch_intent_cannot_restore_or_overwrite_saved_shells = function()
    local configured = function() return "1" end
    for _, arguments in ipairs({ { "--", "sh", "-c", "printf ok" }, { "--working-directory", "/tmp/work dir" } }) do
      local options = Options.parse(arguments, configured)
      Assert.equal(options.layout_restore, false)
      Assert.equal(options.layout_persistence, false)
    end
    local options = Options.parse({}, function() return nil end)
    Assert.equal(options.layout_restore, true)
    Assert.equal(options.layout_persistence, true)
  end,
  launch_options_validate_paths_and_preserve_command_arguments = function()
    for _, arguments in ipairs({ { "--" }, { "--", "" }, { "--", "sh\0bad" },
      { "--working-directory", "relative" }, { "--working-directory", "/bad\npath" },
      { "--working-directory", "/" .. string.rep("a", 2048) } }) do
      Assert.equal(pcall(Options.parse, arguments), false)
    end
    local options = Options.parse({ "--working-directory", "/tmp/work dir", "--", "sh", "-c", "printf 'a\nb'", "" })
    Assert.equal(options.initial_cwd, "/tmp/work dir")
    Assert.equal(options.command[3], "printf 'a\nb'")
    Assert.equal(options.command[4], "")
    Assert.equal(Options.parse({ "-h" }).help, true)
    Assert.equal(Options.parse({ "--help" }).help, true)
  end,
  persistent_session_uses_an_explicit_tmux_client_without_restoring_layout = function()
    local options = Options.parse({ "--session", "project-2_dev", "--working-directory", "/tmp/work dir" })
    Assert.equal(table.concat(options.command, " "), "/usr/bin/env -u TMUX tmux -L kiwi new-session -A -s project-2_dev")
    Assert.equal(options.initial_cwd, "/tmp/work dir")
    Assert.equal(options.layout_restore, false)
    Assert.equal(options.layout_persistence, false)
    for _, arguments in ipairs({
      { "--session" }, { "--session", "-bad" }, { "--session", "a.b" }, { "--session", "bad name" },
      { "--session", "a'" }, { "--session", string.rep("a", 65) }, { "--session", "one", "--session", "two" },
      { "--session", "one", "--replay", "log.jsonl" }, { "--session", "one", "--", "sh" },
    }) do
      Assert.equal(pcall(Options.parse, arguments), false)
    end
  end,
  attach_only_session_uses_an_exact_tmux_target_and_never_starts_the_server = function()
    local options = Options.parse({ "--attach-session", "project-2" })
    Assert.equal(table.concat(options.command, " "), "/usr/bin/env -u TMUX tmux -N -L kiwi attach-session -t =project-2")
    Assert.equal(options.attach_session_name, "project-2")
    Assert.equal(options.layout_persistence, false)
    Assert.equal(options.layout_restore, false)
    for _, arguments in ipairs({
      { "--attach-session", "-bad" }, { "--attach-session", "repo", "--session", "repo" },
      { "--attach-session", "repo", "--list-sessions" }, { "--attach-session", "repo", "--", "bash" },
    }) do
      Assert.equal(pcall(Options.parse, arguments), false)
    end
  end,
  profile_launch_disables_layout_restore_and_allows_a_directory_override = function()
    local options = Options.parse({ "--profile", "build", "--working-directory", "/tmp" })
    Assert.equal(options.profile_name, "build")
    Assert.equal(options.initial_cwd, "/tmp")
    Assert.equal(options.layout_restore, false)
    Assert.equal(options.layout_persistence, false)
    for _, arguments in ipairs({
      { "--profile", "../build" }, { "--profile", "build", "--profile", "other" },
      { "--profile", "build", "--session", "tmux" }, { "--profile", "build", "--", "bash" },
      { "--profile", "build", "--workspace-file", "/tmp/workspace.json" },
    }) do
      Assert.equal(pcall(Options.parse, arguments), false)
    end
  end,
  workspace_control_requires_an_explicit_valid_name = function()
    Assert.equal(Options.parse({}).control_name, nil)
    Assert.equal(Options.parse({ "--control", "dev_1" }).control_name, "dev_1")
    for _, args in ipairs({
      { "--control" }, { "--control", "../dev" }, { "--control", string.rep("a", 33) },
      { "--control", "dev", "--record", "local.jsonl" }, { "--control", "dev", "--table" },
    }) do
      Assert.equal(pcall(Options.parse, args), false)
    end
  end,
  quick_terminal_flags_point_to_the_configuration = function()
    for _, release in ipairs({ false, true }) do
      for _, flag in ipairs({ "--quick-terminal", "--quick-terminal=show", "--quick-terminal=hide",
        "--quick-terminal=toggle", "--quick-terminal=quit", "--quick-terminal-monitor", "--quick-terminal-monitor=HDMI-A-1" }) do
        local ok, reason = pcall(Options.parse, { flag }, nil, release)
        Assert.equal(ok, false)
        Assert.truthy(reason:find("the quick terminal has no command-line options; set quick-terminal-key in the configuration file", 1, true))
      end
    end
    local options = Options.parse({ "--", "program", "--quick-terminal" })
    Assert.equal(options.command[2], "--quick-terminal")
  end,
  application_options_map_only_the_documented_configuration_flags = function()
    local options = Options.parse({
      "--theme", "dracula",
      "--appearance", "dark",
      "--font-family", "Noto Sans Mono",
      "--font-size", "18",
      "--scrollback-limit", "4000",
      "--scrollbar", "never",
      "--shell-integration", "none",
      "--theme-file", "/trusted/theme.conf",
      "--", "/bin/sh", "-l",
    }, function() return nil end, false)
    Assert.equal(#options.configuration_overrides, 8)
    Assert.equal(options.configuration_overrides[1].key, "theme")
    Assert.equal(options.configuration_overrides[1].value, "dracula")
    Assert.equal(options.configuration_overrides[6].key, "scrollbar")
    Assert.equal(options.configuration_overrides[8].key, "theme-file")
    Assert.equal(options.command[1], "/bin/sh")
    Assert.equal(options.command[2], "-l")
  end,
  application_options_reject_missing_unknown_or_control_configuration_values = function()
    Assert.truthy(not pcall(Options.parse, { "--theme" }, function() return nil end, false))
    Assert.truthy(not pcall(Options.parse, { "--theme", "bad\nname" }, function() return nil end, false))
    Assert.truthy(not pcall(Options.parse, { "--unknown" }, function() return nil end, false))
  end,
  application_options_preserve_the_existing_smoke_layout_policy = function()
    local options = Options.parse({ "--toolbar-smoke", "--cwd-smoke", "--automation-smoke" }, function() return nil end, true)
    Assert.equal(options.toolbar_smoke, true)
    Assert.equal(options.cwd_smoke, true)
    Assert.equal(options.automation_smoke, true)
    Assert.equal(options.layout_persistence, false)
    Assert.equal(options.layout_restore, false)
    Assert.equal(options.release_mode, true)
  end,
}
