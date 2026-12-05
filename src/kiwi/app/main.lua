local lifecycle
if os.getenv("KIWI_LIFECYCLE_REPORT") == "1" then
  local clock = require("kiwi.bench.process_metrics").monotonic_seconds
  lifecycle = { clock = clock, started = clock(), stages = {}, order = {} }
  function lifecycle:mark(stage)
    if self.stages[stage] then return end
    self.stages[stage] = self.clock()
    self.order[#self.order + 1] = stage
  end
end
require("kiwi.runtime")
local Build = require("kiwi.build")
local Options = require("kiwi.app.options")
if arg[1] == "ctl" then
  local ok, reason = require("kiwi.app.control_cli").run(arg)
  if not ok then
    io.stderr:write("Kiwi control: ", tostring(reason), "\n")
    os.exit(2)
  end
  return
end
local function run_replay(path)
  local Replay = require("kiwi.terminal.replay")
  local Snapshot = require("kiwi.terminal.snapshot")
  local State = require("kiwi.terminal.state")
  local state = State.new(80, 24)
  local stats = Replay.apply_file(state, path)
  io.stdout:write(Snapshot.encode(state), "\n")
  io.stderr:write(string.format("Kiwi replay: bytes=%d actions=%d errors=%d\n", stats.bytes, stats.actions, stats.errors))
end

local parsed, options = pcall(Options.parse, arg, os.getenv, Build.info().release_mode)
if not parsed then
  io.stderr:write("Kiwi: ", tostring(options):gsub("^.-:%d+: ", ""), "\n")
  os.exit(2)
end
if options.help then
  io.stdout:write(Options.help)
elseif options.version then
  io.stdout:write(Build.format(Build.info()), "\n")
elseif options.command_table then
  require("kiwi.app.table_cli").run()
elseif options.list_sessions then
  local ffi = require("ffi")
  ffi.cdef[[int execvp(const char *file, const char *const argv[]);]]
  ffi.C.execvp("tmux", ffi.new("const char *[7]", { "tmux", "-L", "kiwi", "list-sessions", "-F", "#{session_name}" }))
  io.stderr:write("Kiwi could not launch tmux for session discovery\n")
  os.exit(127)
elseif options.release_mode and options.demo then
  error("--demo is unavailable in release mode")
elseif options.replay then
  run_replay(options.replay)
elseif options.demo then
  require("kiwi.app.demo").run()
else
  options.lifecycle = lifecycle
  if options.quick_terminal_action then
    local session, reason = require("kiwi.app.quick_terminal").open(options.quick_terminal_action,
      options.quick_terminal_monitor)
    if not session then io.stderr:write("Kiwi quick terminal: ", reason, "\n"); os.exit(2) end
    if session == true then return end
    options.quick_terminal = session
    options.maximum_windows = 1
  end
  if os.getenv("KIWI_COMMAND_TOOLS_SMOKE") == "1" then
    options.command_tools_smoke = true
    options.layout_restore, options.layout_persistence = false, false
  end
  local HostController = require("kiwi.app.host_controller")
  local LayoutStore = require("kiwi.session.layout_store")
  local LiveWindowManager = require("kiwi.app.window_manager")
  local requested_host = options.quick_terminal and "gtk" or os.getenv("KIWI_HOST") or "glfw"
  local Host
  if requested_host == "glfw" then
    Host = require("kiwi.app.glfw_host")
  elseif requested_host == "gtk" then
    Host = require("kiwi.app.gtk_host")
  else
    error("KIWI_HOST must be glfw or gtk")
  end
  if Host.presentation_backend == "gtk-gl" then
    if options.quick_terminal then error("--quick-terminal requires the WGPU presenter") end
    if options.workspace_name or options.workspace_file then error("workspace launches require the WGPU presenter") end
    if options.control_name then error("--control requires the WGPU presenter") end
    -- The experimental GtkGLArea path is one terminal surface. It must not
    -- restore or overwrite the multi-pane WGPU workspace snapshot.
    options.layout_persistence = false
    options.layout_restore = false
  end
  if options.workspace_file then
    local tabs, reason = LayoutStore.load_template(options.workspace_file)
    if not tabs then io.stderr:write("Kiwi workspace: ", reason, "\n"); os.exit(2) end
    options.startup_tabs = tabs
    options.command, options.initial_cwd = tabs[1].command, tabs[1].directory
  end
  local manager = LiveWindowManager.new(function(controller_options)
    return Host.run(controller_options, "Kiwi M2 terminal", HostController.run)
  end, options, {
    legacy_layout_path = not options.workspace_name and not os.getenv("KIWI_LAYOUT_PATH") and LayoutStore.legacy_path() or nil,
    layout_path = options.workspace_name and LayoutStore.named_path(options.workspace_name) or os.getenv("KIWI_LAYOUT_PATH") or LayoutStore.path(),
    layout_store = LayoutStore,
    window_api = Host.window_api,
  })
  local transport
  if options.control_name then
    local reason
    transport, reason = require("kiwi.platform.control_socket").listen(options.control_name)
    if not transport then io.stderr:write("Kiwi control: ", reason, "\n"); os.exit(2) end
    manager.control = require("kiwi.app.workspace_control").new(manager, transport)
  end
  if transport or options.quick_terminal then
    local ok, failure = xpcall(function() manager:run() end, debug.traceback)
    if transport then transport:close() end
    if options.quick_terminal then options.quick_terminal:close() end
    if not ok then error(failure, 0) end
  else
    manager:run()
  end
end
