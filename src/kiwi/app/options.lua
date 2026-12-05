local Options = {}

Options.help = [=[Usage: kiwi [options] [-- command [args...]]
       kiwi ctl NAME ACTION [ARGUMENTS]

Control actions: list, new-window, new-tab, split, focus, rename, close, events, lua.

Kiwi is an experimental GPU-accelerated terminal for Linux and macOS.
Without a command, Kiwi starts your default shell.

  -h, --help                  Show this help without opening a window
  --version                   Show version and build information
  --config PATH               Read a configuration file
  --working-directory PATH    Start in an absolute directory
  --theme NAME                Select a built-in theme
  --theme-file PATH           Load a colour-only theme file
  --appearance MODE           system, dark, or light
  --font-family NAME          Select the primary font family
  --font-size SIZE            Set font size (integer, 1–256)
  --scrollback-limit ROWS     Set retained history size
  --scrollbar POLICY          always or never
  --shell-integration MODE    auto or none
  --session NAME              Attach to or create a persistent tmux session
  --list-sessions             List local Kiwi tmux sessions
  --workspace NAME            Save and restore a separate named workspace
  --workspace-file PATH       Open tabs from an explicit JSON template
  --control NAME              Enable a named local workspace control socket (Linux)
  --quick-terminal[=ACTION]   Toggle, show, hide or quit the Wayland quick terminal
  --quick-terminal-monitor NAME
                              Place the quick terminal on this Wayland output
  --table                     Send a TSV result from stdin to the current Kiwi pane
  --no-restore-layout         Start fresh without saving or restoring layout
  --no-extensions             Disable trusted local renderer extensions
  --record PATH               Record this terminal session for replay
  --replay PATH               Replay a recording without a window

Examples:
  kiwi --theme dracula --font-size 18
  kiwi --working-directory /path/to/project -- /bin/zsh -l

Configuration and shortcuts: docs/USER_GUIDE.md
]=]

local configuration_options = {
  ["--appearance"] = "appearance",
  ["--font-family"] = "font-family",
  ["--font-size"] = "font-size",
  ["--scrollback-limit"] = "scrollback-limit",
  ["--scrollbar"] = "scrollbar",
  ["--shell-integration"] = "shell-integration",
  ["--theme"] = "theme",
  ["--theme-file"] = "theme-file",
}

local function option_value(arguments, index, option)
  local value = arguments[index + 1]
  if type(value) ~= "string" or value == "" or value:find("\0", 1, true) then
    error(option .. " needs a non-empty NUL-free value")
  end
  for byte_index = 1, #value do
    local byte = value:byte(byte_index)
    if byte < 0x20 or byte == 0x7f then error(option .. " cannot contain control bytes") end
  end
  return value
end

local function validate_name(value, label)
  assert(#value <= 64 and value:match("^[A-Za-z0-9][A-Za-z0-9_-]*$"),
    label .. " needs a name of up to 64 ASCII letters, digits, underscores or hyphens, starting with a letter or digit")
end

function Options.parse(arguments, environment, release_mode)
  assert(type(arguments) == "table", "application arguments must be a table")
  environment = environment or os.getenv
  local options = {
    configuration_overrides = {},
    demo = environment("KIWI_DEMO") == "1",
    layout_persistence = environment("KIWI_LAYOUT_PERSISTENCE") ~= "0",
    layout_restore = environment("KIWI_LAYOUT_RESTORE") ~= "0",
    release_mode = release_mode == true,
  }
  local session_name
  local index = 1
  while index <= #arguments do
    local value = arguments[index]
    local configuration_key = configuration_options[value]
    if configuration_key ~= nil then
      options.configuration_overrides[#options.configuration_overrides + 1] = {
        key = configuration_key,
        value = option_value(arguments, index, value),
      }
      index = index + 1
    elseif value == "--demo" then
      options.demo = true
    elseif value == "--table" then
      options.command_table = true
    elseif value == "--version" then
      options.version = true
    elseif value == "--help" or value == "-h" then
      options.help = true
    elseif value == "--working-directory" then
      options.initial_cwd = option_value(arguments, index, value)
      assert(options.initial_cwd:sub(1, 1) == "/" and #options.initial_cwd <= 2048, "--working-directory needs an absolute path of at most 2048 bytes")
      index = index + 1
    elseif value == "--session" then
      assert(session_name == nil, "--session may be given once")
      session_name = option_value(arguments, index, value)
      validate_name(session_name, value)
      index = index + 1
    elseif value == "--list-sessions" then
      options.list_sessions = true
    elseif value == "--quick-terminal" or value:match("^%-%-quick%-terminal=") then
      assert(not options.quick_terminal_action, "--quick-terminal may be given once")
      local action = value:match("=(.*)$") or "toggle"
      assert(action == "toggle" or action == "show" or action == "hide" or action == "quit",
        "--quick-terminal expects toggle, show, hide or quit")
      options.quick_terminal_action = action
    elseif value == "--quick-terminal-monitor" then
      options.quick_terminal_monitor = option_value(arguments, index, value)
      assert(#options.quick_terminal_monitor <= 64 and options.quick_terminal_monitor:match("^[%w_.-]+$"),
        "--quick-terminal-monitor needs a Wayland output name")
      index = index + 1
    elseif value == "--control" then
      options.control_name = option_value(arguments, index, value)
      assert(#options.control_name <= 32, "--control names must be at most 32 bytes")
      validate_name(options.control_name, value)
      index = index + 1
    elseif value == "--workspace" then
      options.workspace_name = option_value(arguments, index, value)
      validate_name(options.workspace_name, value)
      index = index + 1
    elseif value == "--workspace-file" then
      options.workspace_file = option_value(arguments, index, value)
      index = index + 1
    elseif value == "--no-extensions" then
      options.no_extensions = true
    elseif value == "--workspace-smoke" then
      options.workspace_smoke = true
    elseif value == "--interaction-smoke" then
      options.interaction_smoke = true
    elseif value == "--menu-smoke" then
      options.menu_smoke = true
    elseif value == "--toolbar-smoke" then
      options.toolbar_smoke = true
    elseif value == "--cwd-smoke" then
      options.cwd_smoke = true
    elseif value == "--palette-smoke" then
      options.palette_smoke = true
    elseif value == "--automation-smoke" then
      options.automation_smoke = true
    elseif value == "--key-sequence-smoke" then
      options.key_sequence_smoke = true
    elseif value == "--multi-window-smoke" then
      options.multi_window_smoke = true
    elseif value == "--session-move-smoke" then
      options.session_move_smoke = true
    elseif value == "--no-restore-layout" then
      options.layout_persistence = false
      options.layout_restore = false
    elseif value == "--config" then
      options.config = option_value(arguments, index, value)
      index = index + 1
    elseif value == "--record" then
      options.record = option_value(arguments, index, value)
      index = index + 1
    elseif value == "--replay" then
      options.replay = option_value(arguments, index, value)
      index = index + 1
    elseif value == "--inspect" then
      options.inspect = {}
    elseif value:sub(1, 10) == "--inspect=" then
      local row, column = value:match("^%-%-inspect=(%d+),(%d+)$")
      if not row then error("--inspect expects zero-based ROW,COLUMN") end
      options.inspect = { row = tonumber(row), column = tonumber(column) }
    elseif value == "--" then
      options.command = {}
      for command_index = index + 1, #arguments do
        options.command[#options.command + 1] = arguments[command_index]
      end
      assert(#options.command > 0 and options.command[1] ~= "", "-- needs a command")
      for _, argument in ipairs(options.command) do
        assert(type(argument) == "string" and not argument:find("\0", 1, true), "command arguments must be NUL-free strings")
      end
      break
    else
      error("unknown option: " .. value .. "; use --help")
    end
    index = index + 1
  end
  if session_name then
    assert(not options.command and not options.replay and not options.demo, "--session cannot be combined with an explicit command, --replay or demo mode")
    options.command = { "/usr/bin/env", "-u", "TMUX", "tmux", "-L", "kiwi", "new-session", "-A", "-s", session_name }
    options.initial_session = true
  end
  assert(not options.command_table or not (options.command or options.replay or options.record or options.demo),
    "--table cannot be combined with a command, recording, replay or demo")
  local utility = options.command_table or options.list_sessions or options.replay or options.demo
  assert(not options.quick_terminal_monitor or options.quick_terminal_action, "--quick-terminal-monitor requires --quick-terminal")
  if options.quick_terminal_action then
    assert(not (utility or options.record or options.workspace_name or options.workspace_file),
      "--quick-terminal requires an interactive session without recording or workspace restore")
    options.layout_persistence, options.layout_restore = false, false
  end
  assert(not options.control_name or not (utility or options.record), "--control requires an interactive workspace without recording")
  assert(not options.list_sessions or not (options.command_table or options.command or options.replay or options.record or options.demo),
    "--list-sessions must be used as a standalone command")
  assert(not (options.workspace_name and options.workspace_file), "choose either --workspace or --workspace-file")
  if options.workspace_name or options.workspace_file then
    assert(not (utility or options.command or options.record or options.initial_cwd), "workspace options cannot be combined with another launch mode")
  end
  -- An explicit launch intent must never silently restore unrelated shells.
  if options.command or options.initial_cwd or options.workspace_file then
    options.layout_restore = false
    options.layout_persistence = false
  end
  if options.record or options.multi_window_smoke or options.session_move_smoke or options.interaction_smoke then
    options.layout_persistence = false
    options.layout_restore = false
  end
  if (options.workspace_smoke or options.menu_smoke or options.toolbar_smoke or options.cwd_smoke or options.palette_smoke or options.automation_smoke or options.key_sequence_smoke) and environment("KIWI_LAYOUT_PERSISTENCE") == nil then options.layout_persistence = false end
  if (options.workspace_smoke or options.menu_smoke or options.toolbar_smoke or options.cwd_smoke or options.palette_smoke or options.automation_smoke or options.key_sequence_smoke) and environment("KIWI_LAYOUT_RESTORE") == nil then options.layout_restore = false end
  return options
end

return Options
