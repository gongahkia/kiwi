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
if arg[1] == "sessions" then
  local ok, reason = pcall(function()
    require("kiwi.process.tmux_checkpoint").run(arg[2], arg[3], #arg == 4 and arg[4] or nil)
  end)
  if not ok then
    io.stderr:write("Kiwi sessions: ", tostring(reason):gsub("^.-:%d+: ", ""), "\n")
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
elseif options.report then
  local UsageReport = require("kiwi.diagnostics.usage_report")
  local path = UsageReport.path()
  io.stdout:write(UsageReport.format(UsageReport.load(path), path))
elseif options.command_table then
  require("kiwi.app.table_cli").run()
elseif options.list_sessions and options.session_backend == "zellij" then
  local sessions, reason = require("kiwi.process.zellij_sessions").discover()
  if not sessions then
    io.stderr:write("Kiwi: ", reason, "\n")
    os.exit(2)
  end
  for _, session in ipairs(sessions) do
    io.stdout:write(session.name, session.exited and "\tresurrectable\n" or "\trunning\n")
  end
elseif options.list_sessions then
  -- Same discovery as the picker: no server means no sessions, and an
  -- inherited $TMUX cannot point the listing at another server.
  local Tmux = require("kiwi.process.tmux_sessions")
  local output, status = require("kiwi.process.session_command").run(Tmux.list_command(), { LC_ALL = "C", TMUX = false })
  local sessions, reason
  if output then sessions, reason = Tmux.parse_list(output, status) else reason = status end
  if not sessions then
    io.stderr:write("Kiwi: ", reason, "\n")
    os.exit(2)
  end
  for _, session in ipairs(sessions) do io.stdout:write(session.name, "\n") end
elseif options.release_mode and options.demo then
  error("--demo is unavailable in release mode")
elseif options.replay then
  run_replay(options.replay)
elseif options.demo then
  require("kiwi.app.demo").run()
else
  if options.zellij_operation then
    local ok, reason = require("kiwi.process.zellij_sessions").check(options.zellij_name, options.zellij_operation)
    if not ok then
      io.stderr:write("Kiwi: ", reason, "\n")
      os.exit(2)
    end
  end
  options.lifecycle = lifecycle
  if os.getenv("KIWI_PERFORMANCE_TRACE") then
    options.performance_trace = require("kiwi.diagnostics.performance_trace").from_environment()
  end
  if os.getenv("KIWI_COMMAND_TOOLS_SMOKE") == "1" then
    options.command_tools_smoke = true
    options.layout_restore, options.layout_persistence = false, false
  end
  local HostController = require("kiwi.app.host_controller")
  local LayoutStore = require("kiwi.session.layout_store")
  local LiveWindowManager = require("kiwi.app.window_manager")
  local requested_host = os.getenv("KIWI_HOST") or "glfw"
  local Host
  if requested_host == "glfw" then
    Host = require("kiwi.app.glfw_host")
  elseif requested_host == "gtk" then
    Host = require("kiwi.app.gtk_host")
  else
    error("KIWI_HOST must be glfw or gtk")
  end
  if Host.presentation_backend == "gtk-gl" then
    if options.workspace_name or options.workspace_file then error("workspace launches require the WGPU presenter") end
    if options.profile_name then error("profile launches require the WGPU presenter") end
    if options.attach_session_name then error("--attach-session requires the WGPU presenter") end
    if options.control_name then error("--control requires the WGPU presenter") end
    -- The experimental GtkGLArea path is one terminal surface. It must not
    -- restore or overwrite the multi-pane WGPU workspace snapshot.
    options.layout_persistence = false
    options.layout_restore = false
  end
  if options.workspace_file then
    local tabs, reason = LayoutStore.load_template(options.workspace_file)
    if not tabs then io.stderr:write("Kiwi workspace: ", reason, "\n"); os.exit(2) end
    if tabs.version == 2 then
      local launch = tabs.launches[tabs.initial_pane]
      options.startup_template = tabs
      options.command, options.initial_cwd = launch.command, launch.directory
    else
      options.startup_tabs = tabs
      options.command, options.initial_cwd = tabs[1].command, tabs[1].directory
    end
  end
  local manager = LiveWindowManager.new(function(controller_options)
    return Host.run(controller_options, require("kiwi.app.window_title").fallback(require("ffi").os == "OSX" and "OSX" or nil, nil, nil), HostController.run)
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
  local UsageReport = require("kiwi.diagnostics.usage_report")
  UsageReport.from_environment(os.getenv)
  local ok, failure = xpcall(function() manager:run() end, debug.traceback)
  if transport then transport:close() end
  if options.performance_trace then
    local written, reason = options.performance_trace:save()
    if not written then io.stderr:write("Kiwi performance trace: ", reason, "\n") end
  end
  if not ok then UsageReport.record_crash(failure) end
  local saved, reason = UsageReport.finish({ version = Build.info().version })
  if saved == nil then io.stderr:write("Kiwi diagnostics: ", reason, "\n") end
  if not ok then error(failure, 0) end
  if manager.exit_status then os.exit(manager.exit_status) end
end
