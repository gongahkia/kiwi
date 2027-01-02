-- Internal terminal/session/renderer controller shared by native hosts.
local Context = require("kiwi.gpu.context")
local AccessibilityProjection = require("kiwi.accessibility.projection")
local ProductActions = require("kiwi.app.actions")
local Interaction = require("kiwi.app.interaction_actions")
local bit = require("bit")
local Recovery = require("kiwi.gpu.recovery")
local FontSystem = require("kiwi.font.system")
local Clipboard = require("kiwi.input.clipboard")
local Composition = require("kiwi.input.composition")
local Config = require("kiwi.config")
local Hyperlink = require("kiwi.input.hyperlink")
local HyperlinkPointer = require("kiwi.input.hyperlink_pointer")
local Keyboard = require("kiwi.input.keyboard")
local Search = require("kiwi.input.search")
local Vi = require("kiwi.input.vi")
local ModalInput = require("kiwi.input.modal_input")
local Metrics = require("kiwi.diagnostics.metrics")
local Mouse = require("kiwi.input.mouse")
local SelectionPointer = require("kiwi.input.selection_pointer")
local PromptClick = require("kiwi.input.prompt_click")
local Pty = require("kiwi.process.pty")
local ShellIntegration = require("kiwi.process.shell_integration")
local Compositor = require("kiwi.renderer.compositor")
local Renderer = require("kiwi.renderer.renderer")
local Workspace = require("kiwi.session.workspace")
local FindBar = require("kiwi.app.find_bar")
local PaneLayout = require("kiwi.app.pane_layout")
local TextLab = require("kiwi.text.lab")
local Utf8 = require("kiwi.terminal.utf8")
local Terminal = require("kiwi.session.terminal")

local Controller = {}

local function number_from_env(name, fallback)
  local value = tonumber(os.getenv(name))
  return value and value >= 0 and value or fallback
end

local function dimensions(window, font, configuration)
  local width, height = window:drawable_size()
  if width <= 0 or height <= 0 then
    return nil
  end
  local aside = PaneLayout.sidebar(window, font.content_scale or 1)
  width = width - aside - PaneLayout.right_sidebar(window, font.content_scale or 1)
  local inset, inset_y = PaneLayout.inset(width, height, font, configuration.window_padding_x, configuration.window_padding_y)
  local gutter = PaneLayout.gutter(configuration, font.content_scale or 1,
    configuration.scrollbar == "always" and window:scrollers_stay_visible())
  return math.max(1, math.floor((width - inset - math.max(inset, gutter)) / font.cell_width)),
    math.max(1, math.floor((height - 2 * inset_y) / font.cell_height)), inset + aside, inset_y, gutter, aside
end

local function content_scale(window)
  local xscale, yscale = window:content_scale()
  return math.max(xscale, yscale)
end

local function codepoints_from_utf8(text)
  if type(text) ~= "string" then return nil end
  local codepoints = {}
  local invalid = false
  local decoder = Utf8.Decoder.new(function(codepoint, _, replaced)
    if replaced then invalid = true else codepoints[#codepoints + 1] = codepoint end
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  return invalid and nil or codepoints
end

local function new_font(window, configuration, pixels)
  local scale = content_scale(window)
  local font = FontSystem.new({
    pixel_height = pixels or math.max(1, math.floor(configuration.font_size * scale + 0.5)),
    font_path = configuration.font_path,
    primary_family = configuration.font_family,
    ligatures = configuration.ligatures,
    contextual_alternates = configuration.contextual_alternates,
    features = configuration.font_features,
    style_families = { [1] = configuration.font_family_bold, [16] = configuration.font_family_italic, [17] = configuration.font_family_bold_italic },
  })
  font.content_scale = scale
  return font
end

local function extension_modules()
  local configured = os.getenv("KIWI_RENDER_EXTENSIONS")
  if configured == nil or #configured == 0 then return {} end
  local modules = {}
  for module in configured:gmatch("[^,]+") do modules[#modules + 1] = module end
  return modules
end

local function extension_limit_from_env(name, minimum, maximum, integer)
  local value = os.getenv(name)
  if value == nil or #value == 0 then return nil end
  local number = tonumber(value)
  assert(number and number >= minimum and (not integer or number % 1 == 0) and (maximum == nil or number <= maximum), name .. " must be a " .. (integer and "integer" or "number") .. " between " .. minimum .. (maximum and " and " .. maximum or " and infinity"))
  return number
end

local function renderer_options(runtime_options, configuration, native_chrome)
  local release_mode = runtime_options.release_mode == true
  local options = {
    resize_headroom = true,
    pass_metrics_enabled = not release_mode and os.getenv("KIWI_PASS_METRICS") == "1",
    pass_budgets_enabled = not release_mode and os.getenv("KIWI_PASS_BUDGETS") == "1",
    inspector_enabled = not release_mode and os.getenv("KIWI_RENDER_INSPECTOR") == "1",
    inspector_selected_pass = not release_mode and os.getenv("KIWI_RENDER_INSPECTOR_PASS") or nil,
    background_opacity = configuration.solid and 1 or configuration.background_opacity,
    selection_color = configuration.selection_color,
    search_color = configuration.search_color,
    hyperlink_color = configuration.hyperlink_color,
    command_region_visual_enabled = configuration.command_regions,
    command_region_color = configuration.command_region_color,
    scrollbar_policy = native_chrome and "never" or configuration.scrollbar,
    hints_enabled = not native_chrome,
    text_backend = TextLab.requested_backend(),
    extensions_enabled = not runtime_options.no_extensions,
    extensions = {},
  }
  if not runtime_options.no_extensions then
    options.extensions = extension_modules()
    options.extension_pass_limit = extension_limit_from_env("KIWI_EXTENSION_MAX_PASSES", 1, nil, true)
    options.extension_animation_hz = extension_limit_from_env("KIWI_EXTENSION_MAX_ANIMATION_HZ", 1 / 60, 60, false)
  end
  if release_mode or os.getenv("KIWI_DEVELOPMENT") ~= "1" then return options end
  local path = os.getenv("KIWI_DEV_SHADER_PATH")
  assert(type(path) == "string" and #path > 0, "KIWI_DEVELOPMENT=1 needs KIWI_DEV_SHADER_PATH")
  options.development_mode = true
  options.development_shader_path = path
  return options
end

local function report_shader_reload(reloaded, message)
  if reloaded == true then
    io.stdout:write("Kiwi shader reload: ", message, "\n")
  elseif reloaded == false then
    io.stderr:write("Kiwi shader reload: ", message, "\n")
  end
end

local function report_gpu_timing(renderer)
  local timing = renderer.diagnostics.gpu_timing or { enabled = false, status = "unavailable", samples = {} }
  io.stdout:write(string.format("Kiwi GPU timing: enabled=%s status=%s pending=%d dropped=%d samples=%d\n", tostring(timing.enabled), timing.status, timing.pending or 0, timing.dropped or 0, #timing.samples))
  for _, sample in ipairs(timing.samples) do
    io.stdout:write(string.format("Kiwi GPU timing sample: frame=%d pass=%s ticks=%d map-latency=%.3fms\n", sample.frame, sample.name, sample.gpu_ticks, sample.map_latency_ms))
  end
end

local function report_pass_budgets(renderer)
  local budgets = renderer.diagnostics.pass_budgets or { enabled = false, warnings = {}, passes = {} }
  io.stdout:write(string.format("Kiwi pass budgets: enabled=%s warnings=%d passes=%d\n", tostring(budgets.enabled), #budgets.warnings, #budgets.passes))
  for _, warning in ipairs(budgets.warnings) do
    io.stdout:write(string.format("Kiwi pass budget warning: pass=%s dimension=%s frame=%d average=%.6f limit=%.6f window=%d\n", warning.pass, warning.dimension, warning.frame, warning.average, warning.limit, warning.window))
  end
end

local function report_framebuffer_capture(context)
  local capture = context:framebuffer_capture_snapshot()
  -- The last drawable can finish after the child exits. Poll the outstanding
  -- captures without rendering an extra frame or changing application timing
  -- when the diagnostic report is disabled.
  local deadline = capture.pending > 0 and context.window:time() + 0.25
  while capture.pending > 0 and context.window:time() < deadline do
    context.native.lib.wgpuInstanceProcessEvents(context.instance)
    context:poll_framebuffer_capture()
    capture = context:framebuffer_capture_snapshot()
    if capture.pending > 0 then context.window:wait_events(0.005) end
  end
  io.stdout:write(string.format("Kiwi framebuffer capture: samples=%d pending=%d dropped=%d\n", #capture.samples, capture.pending, capture.dropped))
  for _, sample in ipairs(capture.samples) do
    io.stdout:write(string.format(
      "Kiwi framebuffer sample: frame=%d checksum=%s opaque=%d red=%d blue=%d\n",
      sample.frame,
      sample.checksum,
      sample.opaque_pixels,
      sample.red_dominant_pixels,
      sample.blue_dominant_pixels
    ))
    if capture.expected_rgb then
      io.stdout:write(string.format(
        "Kiwi framebuffer expected RGB: frame=%d rgb=%d,%d,%d tolerance=%d pixels=%d\n",
        sample.frame,
        capture.expected_rgb.red,
        capture.expected_rgb.green,
        capture.expected_rgb.blue,
        capture.expected_rgb.tolerance,
        sample.expected_rgb_pixels
      ))
    end
    io.stdout:write(string.format(
      "Kiwi framebuffer modal RGB: frame=%d rgb=%d,%d,%d pixels=%d\n",
      sample.frame,
      math.floor(sample.modal_rgb / 65536) % 256,
      math.floor(sample.modal_rgb / 256) % 256,
      sample.modal_rgb % 256,
      sample.modal_rgb_pixels
    ))
  end
end

function Controller.run(window, host, options)
  if options.lifecycle then options.lifecycle:mark("native-window-created") end
  local default_title = require("kiwi.app.window_title").fallback(nil, nil)
  local glfw = host.keymap
  local system_appearance = host.system_appearance and host.system_appearance(window) or nil
  local configuration_source = { dependencies = {} }
  function configuration_source.load()
    configuration_source.dependencies = {}
    local candidate, path = Config.load(options.config, nil, {
      appearance = system_appearance,
      command_line_overrides = options.configuration_overrides,
      on_dependency = function(path) configuration_source.dependencies[#configuration_source.dependencies + 1] = path end,
    })
    options.application.good_settings = { configuration = Config.parse("", "last settings", candidate), path = path }
    if candidate.ambient_mode then require("kiwi.app.ambient").apply(candidate, os.time(), system_appearance) end
    candidate.solid = window.reduce_transparency ~= nil and window.reduce_transparency() -- Reduce Transparency
    return candidate, path
  end
  -- For a window opened while the file has a mistake: the last settings that worked, or else the defaults.
  function configuration_source.fallback()
    local good = options.application.good_settings
    local candidate = good and Config.parse("", "last settings", good.configuration)
      or Config.load("/dev/null", nil, { appearance = system_appearance, command_line_overrides = options.configuration_overrides })
    if candidate.ambient_mode then require("kiwi.app.ambient").apply(candidate, os.time(), system_appearance) end
    return candidate, good and good.path or configuration_source.dependencies[#configuration_source.dependencies], ProductActions.new(candidate.keybindings, glfw, host.platform)
  end
  if window.display_watch then window.display_watch() end
  local loaded, configuration, configuration_path, product_actions = pcall(function()
    local candidate, path = configuration_source.load()
    return candidate, path, ProductActions.new(candidate.keybindings, glfw, host.platform)
  end)
  if not loaded and (options.application.good_settings or not options.config) then -- a file named on the command line has to be right
    configuration_source.problem = configuration
    io.stderr:write("Kiwi configuration skipped: ", tostring(configuration), "\n")
    loaded, configuration, configuration_path, product_actions = pcall(configuration_source.fallback)
  end
  if not loaded then
    window:destroy()
    error(configuration, 0)
  end
  require("kiwi.tuning").apply(configuration)
  if options.lifecycle then options.lifecycle:mark("configuration-loaded") end
  if host.set_appearance then host.set_appearance(window, Config.window_appearance(configuration)) end
  if configuration.diagnostics_report then require("kiwi.diagnostics.usage_report").enable() end
  if options.application.configure_apple_script then options.application:configure_apple_script(configuration) end
  if options.application.configure_script then
    options.application:configure_script(configuration.script, configuration.script_source)
  end
  if options.application.configure_quick_terminal then options.application:configure_quick_terminal(configuration) end
  if options.application.configure_overview then options.application:configure_overview(configuration) end
  if options.application.configure_menu_bar then options.application:configure_menu_bar(configuration); options.application:configure_notch(configuration); if window.mascot_place then window.mascot_notch(configuration.mascot and configuration.mascot_place == "notch" and require("kiwi.app.mascot").levels[configuration.mascot_liveliness] or nil) end; options.application:configure_settings(configuration, configuration_path); options.application:configure_command_log(configuration) end
  if options.application.configure_agents then options.application:configure_agents(configuration) end
  if options.application.inbox and not options.quick_terminal then
    PaneLayout.sidebars[window] = function(shown, scale) return options.application.inbox:place(options.controller_id, shown, scale) end
  end
  if options.application.configure_text then options.application:configure_text(configuration) end
  if options.application.configure_events then options.application:configure_events(configuration) end
  if options.application.notes then
    options.application.notes:register(options.controller_id, window)
    if not options.quick_terminal then
      PaneLayout.right_sidebars[window] = function(shown, scale)
        local notes, browser = options.application.notes:place(options.controller_id, shown, scale), options.application.browser
        return notes + (browser and browser:place(options.controller_id, shown, scale) or 0)
      end
    end
  end
  local started_at = window:time()
  if options.geometry and options.geometry.x and window.restore_position and not options.quick_terminal and not options.host_tab then
    window:set_size(options.geometry.width, options.geometry.height) -- styling the window added its title bar to the height
    window:restore_position(options.geometry.x, options.geometry.y)
  end
  local context
  local compositor
  local renderer
  local font
  local pty
  local recorder
  local terminal
  local accessibility
  local workspace
  local panel = {}
  local find = {}
  local destroy_session
  local ok, result = xpcall(function()
    local function launch_profile(name)
      if not name then return end
      local profile, reason = Config.find_profile(configuration, name)
      if not profile and not options.project then error(reason) end -- a project outlives its profiles
      return profile
    end
    local lifecycle = options.lifecycle
    local trace, trace_window = options.performance_trace, options.controller_id
    local PollSchedule = require("kiwi.app.poll_schedule")
    local OutputService = require("kiwi.process.output_service")
    local context_options = {
      background_opacity = configuration.background_opacity, solid = configuration.solid,
      custom_shaders = configuration.custom_shaders,
      custom_shader_animation = configuration.custom_shader_animation,
      framebuffer_capture = os.getenv("KIWI_FRAMEBUFFER_CAPTURE") == "1",
      framebuffer_expected_rgb = os.getenv("KIWI_FRAMEBUFFER_EXPECT_RGB"),
      gpu_timestamps = not options.release_mode and os.getenv("KIWI_GPU_TIMESTAMPS") == "1",
      performance_trace = trace,
      trace_window = trace_window,
    }
    local function prepare_context()
      context = Context.new(host, window, context_options)
      if lifecycle then lifecycle:mark("gpu-context-ready") end
      compositor = Compositor.new(context)
      if os.getenv("KIWI_TIMESTAMP_PROBE") == "1" then
        local probe_ok, probe_message = context:probe_timestamp_queries()
        io.stderr:write("Kiwi timestamp probe: ", probe_ok and "supported: " or "unavailable: ", probe_message, "\n")
      end
    end
    local native_tabs = host.native_tabs and not options.quick_terminal and not options.startup_tabs and (options.project or not options.startup_template)
      and (not options.restored_workspace or #options.restored_workspace.tabs == 1)
    local pane_entries, pane_layouts, dividers = {}, {}, {}
    local pane_gesture, hover_divider, consume_pane_release
    font = new_font(window, configuration)
    if lifecycle then lifecycle:mark("font-ready") end
    local columns, rows, inset, inset_y, gutter = dimensions(window, font, configuration)
    assert(columns ~= nil, "window has no drawable size")
    if options.startup_template then
      workspace = Workspace.restore(options.startup_template.workspace, function() return {} end)
      assert(workspace:fits(columns, rows), "workspace template does not fit this window's terminal grid")
    end
    local workspace_columns, workspace_rows = columns, rows
    local function new_terminal(child_columns, child_rows, profile)
      return Terminal.new({
        columns = child_columns,
        rows = child_rows,
        rewind_memory = configuration.rewind_memory,
        clipboard_mime_supported = window.clipboard_mime_read ~= nil,
        clipboard_paste_supported = window.clipboard_mime_revision ~= nil,
        drag_drop_supported = window.enable_drop_events ~= nil and not recorder,
        state_options = {
          terminal_version = require("kiwi.build").info().version,
          scrollback_limit = configuration.scrollback_limit,
          scrollback_memory = configuration.scrollback_memory,
          ambiguous_width = configuration.ambiguous_width,
          osc52_read = configuration.osc52_read == "allow",
          osc52_write = configuration.osc52_write,
          widgets = configuration.widgets,
          visibility_reporting = true,
          keyboard_supported_flags = host.keyboard_supported_flags_for and
            host.keyboard_supported_flags_for(window) or host.keyboard_supported_flags,
          cell_width = font.cell_width,
          cell_height = font.cell_height,
          colors = Config.profile_colors(configuration, profile),
          cursor_style = Config.cursor_style(configuration),
          minimum_contrast = configuration.minimum_contrast,
          fold_long_output = configuration.fold_long_output,
          command_regions = { clock = window.clock },
        },
      })
    end
    local root = os.getenv("KIWI_ROOT") or "."
    local terminfo_directory = os.getenv("KIWI_TERMINFO") or root .. "/.build/terminfo"
    local integration_directory = os.getenv("KIWI_INTEGRATION_DIR") or root .. "/integrations/v1"
    local function spawn_child(command, child_columns, child_rows, cwd)
      local startup_command, integrated = command, false
      local environment = require("kiwi.process.environment").terminal(terminfo_directory)
      environment.KIWI_WIDGETS = configuration.widgets and "1" or "0"
      if command == nil and configuration.shell_integration == "auto" then
        local integration_environment
        command, integration_environment = ShellIntegration.prepare(Pty.default_command(), integration_directory)
        for name, value in pairs(integration_environment) do environment[name], integrated = value, true end
      else
        command = command or Pty.default_command()
        if configuration.shell_integration == "none" then environment.KIWI_SHELL_INTEGRATION = false end
      end
      local child = Pty.spawn(require("kiwi.app.pin").with_settings(command, configuration), child_columns, child_rows, environment,
        { cwd = cwd, cell_width = font.cell_width, cell_height = font.cell_height })
      child.startup_command, child.startup_directory, child.integrated = startup_command, cwd, integrated
      require("kiwi.diagnostics.log").event("pane", "spawned", { window = options.controller_id, pid = child.pid, columns = child_columns, rows = child_rows, integrated = integrated })
      return child
    end
    local native_chrome = window.sync_workspace_chrome and require("kiwi.app.workspace_chrome").new(window)
    local render_options = renderer_options(options, configuration, native_chrome)
    local clipboard = Clipboard.new(window, { on_success = window.clipboard_toast and function(kind)
      if configuration.clipboard_toast then window:clipboard_toast(kind) end
    end, on_failure = window.clipboard_toast and function(kind, status) -- shown even with confirmations off
      local name = kind .. "_" .. status
      window:clipboard_toast((status == "over_limit" or name == "paste_unavailable") and name or kind .. "_failed")
    end, trim = function() return configuration.clipboard_trim_trailing_spaces end,
    rich = function() return configuration.copy_format == "rich" end })
    local modal_input = ModalInput.new()
    if host.configure_host_effects then host.configure_host_effects(window, configuration) end
    configuration.host_effects = require("kiwi.app.host_effects").new(configuration, host, window)
    local hyperlink = Hyperlink.new({ open_text_file = window.open_text_file and function(_, path) return window:open_text_file(path) end,
      open_uri = function(_, uri)
        if configuration.browser_links ~= "never" and not options.quick_terminal and options.application.preview and options.application:preview():takes(uri) then
          return options.application:preview():open_text(options.controller_id, uri)
        end
        return window:open_uri(uri)
      end })
    local active_session
    local state
    local parser
    local recovery
    local metrics
    local mouse
    local mouse_generation
    local scrollback_wheel
    local selection_pointer
    local composition
    local function rebind_session_to_this_window(session)
      if session.renderer then
        session.renderer:destroy()
        session.renderer = nil
      end
      local session_state = Terminal.state(session.terminal)
      session.metrics.context = context
      session.metrics.font = font
      session.metrics.model = session_state
      session.metrics:set_runtime({ clipboard = clipboard, pty = session.pty, parser = Terminal.parser(session.terminal), recovery = session.recovery })
      session.mouse_generation = session_state.modes.mouse_generation
      session_state:mark_all_dirty()
    end
    if options.moved_session or options.reopened_tab then
      prepare_context()
      active_session = options.moved_session
      if options.reopened_tab then
        workspace = Workspace.new()
        for _, live in ipairs(options.reopened_tab.tabs) do assert(workspace:adopt_live_tab(live, nil, nil, columns, rows)) end
        assert(workspace:focus_tab(workspace.tabs[options.reopened_tab.active].id))
        for _, session in ipairs(options.reopened_tab.sessions) do
          session.adopted, session.close_published = true, nil
          rebind_session_to_this_window(session)
        end
        active_session = workspace:active_pane().session
      end
      terminal = active_session.terminal
      state = Terminal.state(terminal)
      pty = active_session.pty
      parser = Terminal.parser(terminal)
      recovery = active_session.recovery
      if active_session.renderer then
        active_session.renderer:destroy()
        active_session.renderer = nil
      end
      renderer = nil
      metrics = active_session.metrics
      metrics.context = context
      metrics.font = font
      metrics.model = state
      metrics:set_runtime({ clipboard = clipboard, pty = pty, parser = parser, recovery = recovery })
      mouse = active_session.mouse
      mouse_generation = state.modes.mouse_generation
      active_session.mouse_generation = mouse_generation
      scrollback_wheel = active_session.scrollback_wheel or require("kiwi.input.scrollback_wheel").new()
      active_session.scrollback_wheel = scrollback_wheel
      scrollback_wheel.scrollbar_pointer = scrollback_wheel.scrollbar_pointer or require("kiwi.input.scrollbar_pointer").new()
      selection_pointer = active_session.selection_pointer
    else
      local initial_launch
      if options.startup_template then
        for _, launch in pairs(options.startup_template.launches) do launch_profile(launch.profile) end
        initial_launch = options.startup_template.launches[options.startup_template.initial_pane]
      elseif options.startup_tabs then
        for _, launch in ipairs(options.startup_tabs) do launch_profile(launch.profile) end
        initial_launch = options.startup_tabs[1]
      end
      local initial_profile = options.initial_profile or launch_profile(options.profile_name or (initial_launch and initial_launch.profile))
      local command, cwd = options.command, options.initial_cwd
      if initial_profile and not (initial_launch and initial_launch.pin) then
        command = initial_profile.command
        cwd = cwd or initial_profile.directory
      end
      local first_columns, first_rows = columns, rows
      if workspace then
        for _, grid in ipairs(workspace:layout(columns, rows)) do
          if grid.active then
            local pane = PaneLayout.project(grid, font, columns, rows, inset, inset_y, gutter)
            first_columns, first_rows = pane.columns, pane.rows
            break
          end
        end
      end
      terminal = new_terminal(first_columns, first_rows, initial_profile)
      state = Terminal.state(terminal)
      pty = spawn_child(command, first_columns, first_rows, cwd)
      if lifecycle then lifecycle:mark("pty-spawned") end
      -- The child can initialize its shell while the application brings up
      -- the graphics context. PTY output is still parsed after layout settles.
      prepare_context()
      parser = Terminal.parser(terminal)
      recovery = Recovery.new()
      renderer = Renderer.new(context, font, state, render_options)
      if lifecycle then lifecycle:mark("renderer-ready") end
      metrics = Metrics.new(context, font, state, { clipboard = clipboard, pty = pty, parser = parser, recovery = recovery })
      mouse = Mouse.new()
      mouse_generation = state.modes.mouse_generation
      scrollback_wheel = require("kiwi.input.scrollback_wheel").new()
      scrollback_wheel.scrollbar_pointer = require("kiwi.input.scrollbar_pointer").new()
      selection_pointer = SelectionPointer.new()
      active_session = {
        attach_session_name = options.attach_session_name,
        profile = initial_profile,
        metrics = metrics,
        mouse = mouse,
        mouse_generation = mouse_generation,
        pty = pty,
        recovery = recovery,
        renderer = renderer,
        scrollback_wheel = scrollback_wheel,
        selection_pointer = selection_pointer,
        terminal = terminal,
      }
    end
    if options.record then
      recorder = require("kiwi.terminal.replay").Recorder.new(options.record)
      recorder:resize(columns, rows, font.cell_width, font.cell_height)
    end
    local last_title
    local max_frames = number_from_env("KIWI_MAX_FRAMES", 0)
    local max_seconds = number_from_env("KIWI_MAX_SECONDS", 0)
    local simulated_device_loss_frame = number_from_env("KIWI_SIMULATE_DEVICE_LOSS_FRAME", 0)
    local simulated_device_loss = false
    local soak_seconds = number_from_env("KIWI_DEVICE_SOAK_SECONDS", 0)
    local soak = soak_seconds > 0 and require("kiwi.bench.device_soak").Lifecycle.new(window, { seconds = soak_seconds }) or nil
    local pty_read_budget = number_from_env("KIWI_PTY_READ_BUDGET", OutputService.default_max_bytes)
    local output_service = OutputService.new({ max_bytes = pty_read_budget,
      transfer_bytes = number_from_env("KIWI_KITTY_TRANSFER_READ_BUDGET", 256 * 1024),
      transfer_active = function(session) return Terminal.state(session.terminal).kitty_graphics.transfer ~= nil end,
      clock = function() return window:time() end })
    local kitty_graphics_report = os.getenv("KIWI_KITTY_GRAPHICS_REPORT") == "1"
    local kitty_transfer_started_at
    local kitty_first_visible_at
    local kitty_first_visible_frame
    local pacing_report = os.getenv("KIWI_PACING_REPORT")
    local pacing = pacing_report and require("kiwi.bench.pacing").new({
      sample_limit = number_from_env("KIWI_PACING_SAMPLES", 240),
      warmup_frames = number_from_env("KIWI_PACING_WARMUP_FRAMES", 30),
      pty_read_budget = pty_read_budget,
    }) or nil
    local power_report = os.getenv("KIWI_POWER_REPORT")
    local power = power_report and require("kiwi.bench.power").new({ event_driven = true, active_poll_seconds = 0.050, minimized_poll_seconds = 0.250 }) or nil
    local power_synthetic_input = power and os.getenv("KIWI_POWER_SYNTHETIC_INPUT") == "1"
    local synthetic_input_sent = false
    local hyperlink_pointer = HyperlinkPointer.new(hyperlink, glfw, host.platform, function(shown, row, column)
      local uri = require("kiwi.app.browser").at(shown, row, column)
      return uri and { uri = uri:find("^https?://") and uri or "http://" .. uri } or nil -- a server on this Mac can leave http:// out
    end)
    local configuration_reload_requested = false
    local configuration_status = require("kiwi.app.configuration_watch").new()
    configuration_status:set_error(configuration_source.problem)
    local configuration_watch
    local function sync_configuration_watch()
      if not window.watch_files or #configuration_source.dependencies == 0 then return end
      local paths, known = {}, {}
      for _, path in ipairs(configuration_source.dependencies) do
        if not known[path] then paths[#paths + 1] = path; known[path] = true end
      end
      local watched, result = pcall(window.watch_files, window, paths)
      if watched then configuration_watch = result
      else
        configuration_watch = nil
        configuration_status:set_error(result)
        io.stderr:write("Kiwi automatic configuration reload unavailable: ", tostring(result), "\n")
      end
    end
    sync_configuration_watch()
    if workspace then
      workspace:active_pane().session = active_session
    else
      workspace = Workspace.new()
      assert(workspace:new_tab(active_session))
    end

    destroy_session = function(session)
      if session.closed then return end
      session.closed, session.adopted = true, nil
      require("kiwi.diagnostics.log").event("pane", "closed", { window = options.controller_id, pid = session.pty.pid, bytes_read = session.pty.bytes_read })
      if options.application.control and not session.close_published then
        options.application.control:publish("pane-closed", options.controller_id, session)
      end
      options.application:stop_child(session.pty)
      if session.renderer then
        session.renderer:destroy()
        session.renderer = nil
      end
      session.terminal:close()
    end

    local function active_working_directory()
      return Pty.local_working_directory(state and state.shell.current_directory or nil)
    end

    local last_represented_directory_uri = false
    local last_pointer_shape = false
    local function sync_represented_directory()
      if host.set_represented_directory == nil then return end
      local directory = state and state.shell.current_directory or nil
      local uri = directory and directory.uri or nil
      if uri == last_represented_directory_uri then return end
      local applied, message = host.set_represented_directory(window, uri)
      if applied then
        last_represented_directory_uri = uri
      else
        io.stderr:write("Kiwi Cocoa proxy URL update rejected: ", tostring(message), "\n")
      end
    end

    panel.commands = require("kiwi.app.command_actions").new({
      state = function() return state end,
      changed = function() renderer:invalidate("terminal") end,
      say = function(kind) if window.clipboard_toast then window:clipboard_toast(kind) end end,
      clock = window.clock,
      open_pin = function(...) return panel.open_pin(...) end,
      interval = function() return configuration.watch_interval end,
      choose_file = function(directory) return window:choose_file("Follow", "Which file should this pane follow?", directory) end,
    })
    local function sync_pointer_shape()
      if type(host.set_pointer_shape) ~= "function" then return end
      local shape = hover_divider and (hover_divider.vertical and "col-resize" or "row-resize")
        or state and state.pointer_shape or "default"
      -- Mac terminals show the I-beam over text unless an application has taken the mouse.
      if shape == "default" and state and state.modes.mouse_tracking == "none" then
        shape = panel.commands.over_fold and "pointer" or "text"
      end
      if panel.widgets.pane then shape = "pointer" end
      if shape == last_pointer_shape then return end
      local applied, reason = host.set_pointer_shape(window, shape)
      if applied then
        last_pointer_shape = shape
      else
        io.stderr:write("Kiwi pointer shape unavailable: ", tostring(reason), "\n")
      end
    end
    panel.widgets = require("kiwi.app.widget_pointer").new(sync_pointer_shape)

    local function bind_active_session(session)
      if active_session ~= session then
        active_session.terminal:cancel_paste_event()
      end
      if composition ~= nil and state ~= nil and state ~= Terminal.state(session.terminal) then
        state.ime_preedit = nil
        composition:leave()
        composition:enter()
      end
      active_session = session
      terminal = session.terminal
      state = Terminal.state(terminal)
      pty = session.pty
      renderer = session.renderer
      metrics = session.metrics
      mouse = session.mouse
      mouse_generation = session.mouse_generation
      recovery = session.recovery
      scrollback_wheel = session.scrollback_wheel
      selection_pointer = session.selection_pointer
      if panel.rewound then panel.show_rewound() end
      sync_pointer_shape()
      sync_represented_directory()
    end

    local function rebuild_session_renderer(session)
      if session.renderer then session.renderer:destroy() end
      session.renderer = Renderer.new(context, font, Terminal.state(session.terminal), render_options)
      session.renderer:invalidate("configuration")
      if session == active_session then renderer = session.renderer end
    end

    local function refresh_workspace_layout(allow_previous_geometry)
      local columns, rows, padding, padding_y, reserved = dimensions(window, font, configuration)
      if columns == nil then
        if not allow_previous_geometry then return nil, "zero-sized drawable" end
        columns, rows, padding, padding_y, reserved = workspace_columns, workspace_rows, inset, inset_y, gutter
      end
      workspace_columns = columns
      workspace_rows = rows
      if options.application.control then
        for _, pane in pairs(workspace.panes) do options.application.control:pane_id(pane.session) end
      end
      local layout, reason, splits = workspace:layout(columns, rows)
      if layout == nil then return nil, reason end
      if pane_gesture then pane_gesture, consume_pane_release = nil, true end
      inset, inset_y, gutter, dividers = padding, padding_y, reserved, splits or {}
      pane_entries = {}
      pane_layouts = {}
      for _, placement in ipairs(layout) do
        local pane = assert(workspace.panes[placement.pane_id], "workspace layout references an unknown pane")
        local session = pane.session
        local session_state = Terminal.state(session.terminal)
        local projected = PaneLayout.project(placement, font, columns, rows, inset, inset_y, gutter)
        local metrics_changed = session_state.cell_width ~= font.cell_width or session_state.cell_height ~= font.cell_height
        local grid_changed = session_state.columns ~= projected.columns or session_state.rows ~= projected.rows
        session.terminal:set_cell_metrics(font.cell_width, font.cell_height)
        if grid_changed then
          session.terminal:resize(projected.columns, projected.rows)
          if session.renderer and not session.renderer:resize_grid(session_state) then
            session.renderer:destroy()
            session.renderer = nil
          end
        end
        if grid_changed or metrics_changed then
          session.pty:resize(projected.columns, projected.rows, font.cell_width, font.cell_height)
          if session == active_session and recorder then recorder:resize(projected.columns, projected.rows, font.cell_width, font.cell_height) end
        end
        if session.renderer == nil then rebuild_session_renderer(session) end
        pane_layouts[pane.id] = projected
        pane_entries[#pane_entries + 1] = { model = Terminal.state(session.terminal), renderer = session.renderer, viewport = projected.viewport }
      end
      local active_pane = assert(workspace:active_pane(), "workspace has no active pane")
      bind_active_session(active_pane.session)
      return columns, rows
    end

    local function activate_pane(id)
      local pane = id and workspace.panes[id] or workspace:active_pane()
      if pane == nil then return nil, "unknown-pane" end
      assert(workspace:focus_pane(pane.id))
      bind_active_session(pane.session)
      renderer:invalidate("terminal")
      options.application:mark_layout_dirty()
      return true
    end

    local function new_session(columns, rows, command, cwd, profile)
      local session_terminal = new_terminal(columns, rows, profile)
      local new_state = Terminal.state(session_terminal)
      local initial_command = not options.initial_session and not options.startup_tabs and not options.startup_template and options.command or nil
      local selected_command = command
      if command == false then selected_command = nil
      elseif command == nil then selected_command = initial_command end
      if profile then
        selected_command = profile.command
        cwd = cwd or profile.directory
      end
      if cwd == nil and command ~= false then cwd = active_working_directory() end
      local new_pty = spawn_child(selected_command, columns, rows, cwd or nil)
      local new_recovery = Recovery.new()
      return {
        profile = profile,
        metrics = Metrics.new(context, font, new_state, { clipboard = clipboard, pty = new_pty, parser = Terminal.parser(session_terminal), recovery = new_recovery }),
        mouse = Mouse.new(),
        mouse_generation = new_state.modes.mouse_generation,
        pty = new_pty,
        recovery = new_recovery,
        renderer = nil,
        scrollback_wheel = (function()
          local wheel = require("kiwi.input.scrollback_wheel").new()
          wheel.scrollbar_pointer = require("kiwi.input.scrollbar_pointer").new()
          return wheel
        end)(),
        selection_pointer = SelectionPointer.new(),
        terminal = session_terminal,
      }
    end

    if options.restored_workspace then
      destroy_session(active_session)
      local history = {}
      for _, entry in ipairs(options.restored_history or {}) do history[entry.pane_id] = entry end
      workspace = Workspace.restore(options.restored_workspace, function(id)
        local session = new_session(columns, rows, false)
        if history[id] then require("kiwi.session.workspace_history").restore(Terminal.state(session.terminal), history[id], configuration) end
        return session
      end)
    end
    if options.startup_template then
      local first_id = workspace.active_tab_id
      for _, tab in ipairs(workspace.tabs) do
        assert(workspace:focus_tab(tab.id))
        for _, grid in ipairs(workspace:layout(columns, rows)) do
          local pane = workspace.panes[grid.pane_id]
          if pane.session ~= active_session then
            local launch = options.startup_template.launches[pane.id]
            local projected = PaneLayout.project(grid, font, columns, rows, inset, inset_y, gutter)
            pane.session = new_session(projected.columns, projected.rows, launch.command or false, launch.directory,
              launch_profile(launch.profile))
          end
        end
      end
      assert(workspace:focus_tab(first_id))
      if options.project then
        for id, launch in pairs(options.startup_template.launches) do require("kiwi.app.projects").adopt(workspace.panes[id].session, launch) end
      end
    elseif options.startup_tabs then
      local first_id = workspace.active_tab_id
      for index = 2, #options.startup_tabs do
        local tab = options.startup_tabs[index]
        local session = new_session(columns, rows, tab.command or false, tab.directory, launch_profile(tab.profile))
        local pane, reason = workspace:new_tab(session)
        if not pane then destroy_session(session); error(reason) end
      end
      workspace:focus_tab(first_id)
    end

    local function focus_next_tab()
      if native_tabs then
        if type(host.select_next_window_tab) ~= "function" then return false end
        return host.select_next_window_tab(window) == true
      end
      local current = workspace:active_tab()
      if current == nil or workspace:tab_count() < 2 then return false end
      for index, tab in ipairs(workspace.tabs) do
        if tab.id == current.id then
          local next_tab = workspace.tabs[index % #workspace.tabs + 1]
          assert(workspace:focus_tab(next_tab.id))
          assert(refresh_workspace_layout())
          return activate_pane(next_tab.active_pane_id)
        end
      end
      return false
    end

    local function create_tab(command, profile, cwd)
      if recorder then return nil, "tabs are unavailable while --record is active" end
      if options.quick_terminal then
        if host.ring_bell then host.ring_bell(window, true, true) end
        return nil, "the quick terminal has no tabs; split it instead"
      end
      if native_tabs then
        return options.application:request_window(configuration_path, {
          initial_cwd = cwd or profile and profile.directory or active_working_directory(),
          profile = profile,
          command = command,
          kind = "host-tab",
          source_controller_id = options.controller_id,
        })
      end
      local session = new_session(state.columns, state.rows, command, cwd or command and false, profile)
      local pane, reason = workspace:new_tab(session)
      if pane == nil then
        destroy_session(session)
        return nil, reason
      end
      assert(refresh_workspace_layout())
      return activate_pane(pane.id)
    end

    if host.show_command_palette and not recorder then
      panel.session_picker = require("kiwi.app.session_picker").new({
        hosts = function() return configuration.session_ssh_hosts end,
        show = function(entries, selected, heading) return host.show_command_palette(window, entries, selected, heading) end,
        attach = create_tab,
        stop_child = function(child) options.application:stop_child(child) end,
        root = root,
        release = options.release_mode,
        report = function(message) io.stderr:write(message, "\n") end,
      })
    end

    local function open_profile()
      if #configuration.profiles == 0 then return nil, "configure a profile first" end
      local entries = {}
      for _, profile in ipairs(configuration.profiles) do
        entries[#entries + 1] = { action = profile.name, title = profile.label, description = "Profile " .. profile.name }
      end
      return host.show_command_palette(window, entries, function(name)
        local profile, reason = Config.find_profile(configuration, name)
        local opened
        if profile then opened, reason = create_tab(nil, profile) end
        if not opened then io.stderr:write("Kiwi profile launch rejected: ", tostring(reason), "\n") end
      end, "New Tab from Profile")
    end

    local function create_split(direction, profile, cwd, command, ratio)
      if recorder then return nil, "splits are unavailable while --record is active" end
      local fits, fit_reason, grid = workspace:can_split(direction, workspace_columns, workspace_rows)
      if not fits then return nil, fit_reason end
      local child = PaneLayout.project(grid, font, workspace_columns, workspace_rows, inset, inset_y, gutter)
      local session = new_session(child.columns, child.rows, command, cwd, profile)
      local pane, reason = workspace:split(direction, session, { ratio = ratio })
      if pane == nil then
        destroy_session(session)
        return nil, reason
      end
      assert(refresh_workspace_layout())
      return activate_pane(pane.id)
    end

    -- A pin's pane runs a small program from Kiwi's own folder, beside the pane it came from, which keeps the focus.
    function panel.open_pin(definition, last, bytes)
      local origin, wide = workspace:active_pane(), state.columns >= 100
      local command = require("kiwi.app.pin").command(definition, last, arg[-1] or "luajit", assert(package.searchpath("kiwi.app.main", package.path)))
      local opened, reason = create_split(wide and "vertical" or "horizontal", nil, false, command, wide and 0.62 or 0.6)
      if not opened then return nil, reason end
      local session = workspace:active_pane().session
      session.pin = definition
      session.pty.startup_command, session.pty.startup_directory = nil, definition.directory -- a saved template opens a shell here
      if bytes then session.terminal:write(bytes) end
      return activate_pane(origin.id)
    end

    local function remove_pane(pane)
      local closed, reason = workspace:close_pane(pane.id)
      if not closed and reason == "last-pane" and workspace:tab_count() > 1 then
        closed, reason = workspace:close_tab(pane.tab_id)
      end
      if closed then destroy_session(pane.session) end
      return closed, reason
    end

    -- A pane has a job when something other than its shell owns the terminal foreground.
    local function running_jobs(only_pane)
      local count = 0
      for _, pane in pairs(only_pane and { only_pane } or workspace.panes) do
        local pty = pane.session and pane.session.pty
        if pty and type(pty.is_foreground) == "function" and pty.fd ~= nil and not pty.eof and not pty.exited
          and not pty:is_foreground() then count = count + 1 end
      end
      return count
    end
    local close_confirmed = false
    local bell_rung_at = -math.huge
    local notified_pane_id

    -- Ask, as Terminal does, before closing terminates a running job.
    local function confirm_terminate(scope, jobs)
      if jobs == 0 or not configuration.confirm_close or not window.confirm_close then return true end
      local answer = window:confirm_close("Do you want to terminate running processes in this " .. scope .. "?",
        "Closing this " .. scope .. " will terminate the running " .. (jobs == 1 and "process" or "processes") .. " in it.",
        "Terminate")
      return answer ~= false
    end

    local function close_requested()
      if not window:should_close() then return false end
      if close_confirmed or (options.application and options.application.quit_layout) then return true end
      if confirm_terminate("window", running_jobs()) then
        close_confirmed = true
        return true
      end
      window:cancel_close()
      return false
    end

    local function close_active_pane(final)
      local active = assert(workspace:active_pane())
      local last = workspace:pane_count() == 1
      if not confirm_terminate(last and "window" or "pane", running_jobs(active)) then return nil, "close-cancelled" end
      local closed, reason
      if not last and not final and panel.closed_panes:close_pane(active) then closed = true
      else closed, reason = remove_pane(active) end
      if closed == nil and reason == "last-pane" then
        close_confirmed, panel.close_final = true, final
        window:request_close()
        return true
      end
      if closed == nil then return nil, reason end
      assert(refresh_workspace_layout())
      return activate_pane(assert(workspace:active_pane()).id)
    end

    function panel.select_tab(id)
      if window:should_close() then return nil, "window-closing" end
      local tab = workspace:tab(id)
      if not tab then return nil, "unknown-tab" end
      if workspace.active_tab_id == id then return true end
      assert(workspace:focus_tab(id))
      assert(refresh_workspace_layout())
      return activate_pane(tab.active_pane_id)
    end

    -- `final` closes without keeping the tab for undo-close, as the control
    -- API does.
    function panel.close_tab(id, final)
      if window:should_close() then return nil, "window-closing" end
      if not workspace:tab(id) then return nil, "unknown-tab" end
      if workspace:tab_count() == 1 then
        panel.close_final = final
        window:request_close()
        return true
      end
      if not final and panel.closed_panes:close_tab(id) then
        assert(refresh_workspace_layout(true))
        options.application:mark_layout_dirty()
        return true
      end
      local sessions = {}
      for _, pane in pairs(workspace.panes) do
        if pane.tab_id == id then
          sessions[#sessions + 1] = pane.session
        end
      end
      assert(workspace:close_tab(id))
      for _, session in ipairs(sessions) do destroy_session(session) end
      assert(refresh_workspace_layout(true))
      options.application:mark_layout_dirty()
      return true
    end

    assert(refresh_workspace_layout())
    if options.workspace_smoke then assert(create_split("vertical")) end
    if options.layout_restored then
      require("kiwi.diagnostics.log").event("layout", "restored", { window = options.controller_id, tabs = workspace:tab_count() })
      io.stdout:write(string.format("Kiwi layout restored: tabs=%d panes=%d; each pane received a fresh shell session.\n", workspace:tab_count(), workspace:pane_count()))
    end

    local pending_transfer, undo_transfer
    local transferred_away
    options.application.command_history = options.application.command_history or require("kiwi.terminal.command_status").new_history()
    panel.command_timer = require("kiwi.app.command_timer").new(window, options.application.command_history, function(region, source)
      if options.application.command_log then options.application.command_log:observe(region, source) end
    end)
    panel.peek = require("kiwi.app.peek").new(window)
    -- Closed panes and tabs kept for undo-close.
    panel.closed_panes = require("kiwi.app.closed_panes").new({
      workspace = function() return workspace end,
      seconds = function() return configuration.undo_close_seconds end,
      now = function() return window:time() end,
      size = function() return workspace_columns, workspace_rows end,
      busy = function(pane)
        local session = pane.session
        local pty = session.pty
        return session.pin or not pty or pty.eof or pty.exited or session.child_status ~= nil or session.closed or running_jobs(pane) > 0
      end,
      park = function(session)
        if options.application.control then
          options.application.control:publish("pane-closed", options.controller_id, session)
          session.close_published = true
        end
        if session.renderer then
          session.renderer:destroy()
          session.renderer = nil
        end
      end,
      destroy = function(session) destroy_session(session) end,
      restore = function(session)
        session.close_published = nil
        rebind_session_to_this_window(session)
      end,
      restored = function(pane_id)
        assert(refresh_workspace_layout(true))
        options.application:mark_layout_dirty()
        assert(activate_pane(pane_id))
      end,
    })
    local function undo_close()
      if window:should_close() or pending_transfer then return nil, "window-busy" end
      local own, tab = panel.closed_panes:newest(), options.application.closed_tabs:newest(options.controller_id)
      if tab and (not own or tab.closed_at > own.closed_at) then
        return options.application:reopen_tab(options.controller_id, configuration_path)
      end
      return panel.closed_panes:undo()
    end

    local function begin_transfer(pane_id)
      if pending_transfer then return nil, "transfer-pending" end
      if pane_id and window:should_close() then return nil, "window-closing" end
      local pane = pane_id and workspace.panes[pane_id] or (not pane_id and workspace:active_pane())
      if pane == nil then return nil, "no-active-pane" end
      local detached, info = workspace:detach_pane(pane.id, pane_id ~= nil)
      if detached == nil then return nil, info end
      pending_transfer = detached.session
      undo_transfer = info.restore
      if workspace:tab_count() > 0 then
        assert(refresh_workspace_layout())
        assert(activate_pane(assert(workspace:active_pane()).id))
      else
        pane_entries = {}
        pane_layouts = {}
      end
      return pending_transfer
    end

    local function restore_transfer(session)
      if pending_transfer ~= session then return nil, "unknown-transfer" end
      local pane, reason
      if undo_transfer then
        undo_transfer()
        pane = workspace:active_pane()
      else
        pane, reason = workspace:adopt_tab(session)
        if pane == nil then return nil, reason end
      end
      pending_transfer, undo_transfer = nil, nil
      rebind_session_to_this_window(session)
      assert(refresh_workspace_layout())
      return activate_pane(pane.id)
    end

    local function complete_transfer(session)
      if pending_transfer ~= session then return nil, "unknown-transfer" end
      pending_transfer, undo_transfer = nil, nil
      if workspace:tab_count() == 0 then
        transferred_away = session
        assert(options.application:unregister_controller(options.controller_id))
        window:request_close()
        return true
      end
      assert(refresh_workspace_layout())
      return activate_pane(assert(workspace:active_pane()).id)
    end

    local function can_accept_split(placement)
      if window:should_close() then return nil, "window-closing" end
      local columns, rows = dimensions(window, font, configuration)
      if not columns then return nil, "zero-sized drawable" end
      return workspace:can_split(placement.direction, columns, rows, placement.target_pane_id)
    end

    local function accept_transfer(session, placement)
      local pane, reason
      if placement then
        local fits
        fits, reason = can_accept_split(placement)
        if not fits then return nil, reason end
        pane, reason = workspace:split(placement.direction, session, {
          target_pane_id = placement.target_pane_id, before = placement.before,
        })
      else
        pane, reason = workspace:adopt_tab(session)
      end
      if pane == nil then return nil, reason end
      rebind_session_to_this_window(session)
      assert(refresh_workspace_layout())
      assert(activate_pane(pane.id))
      return true
    end

    local action_dispatcher
    if options.application and options.application.confirm_quit == nil and window.confirm_application_close then
      options.application.confirm_quit = function(jobs)
        if not configuration.confirm_close then return true end
        return window.confirm_application_close("Do you want to quit Kiwi?",
          "Quitting will terminate " .. (jobs == 1 and "a running process" or jobs .. " running processes") .. ".", "Quit") ~= false
      end
    end
    function panel.focus_pane(id)
      if window:should_close() then return nil, "window-closing" end
      local pane = workspace.panes[id]
      if not pane then return nil, "unknown-pane" end
      local tab = workspace:tab(pane.tab_id)
      if tab.zoomed and tab.active_pane_id ~= id then tab.zoomed = false end
      assert(workspace:focus_pane(id))
      assert(refresh_workspace_layout())
      return activate_pane(id)
    end
    panel.bring_forward = options.quick_terminal and function() options.application:toggle_quick_terminal("show") end
      or window.request_focus and function() window:request_focus() end or nil
    assert(options.application:register_controller(options.controller_id, {
      overview = panel.bring_forward and { focus = panel.focus_pane, raise = panel.bring_forward,
        view = function() return { workspace = workspace, layouts = pane_layouts, font = font } end } or nil,
      workspace = function() return workspace end,
      focus_pane = panel.focus_pane,
      bring_forward = panel.bring_forward,
      type_command = function(text) return panel.type_command(text) end,
      looked_at = function() return panel.looked_at end,
      reload_configuration = function() configuration_reload_requested = true end,
      directory = function() return require("kiwi.app.workspace_template").directory(active_session) end,
      running_jobs = function() return running_jobs() end,
      insert_text = function(text) return panel.insert_text(text) end,
      insert_page_words = function(text, quoted) return panel.insert_page_words(text, quoted) end,
      accept_transfer = not options.quick_terminal and accept_transfer or nil,
      configuration_error = function(reason) configuration_status:set_error(reason) end,
      quick = options.quick_terminal and {
        -- Not the cursor's next blink, which leaves the frame correct.
        stale = function()
          if window.resized then return true end
          for _, entry in ipairs(panel.entries()) do
            if next(entry.renderer:invalidation_snapshot().reasons) then return true end
          end
          return false
        end,
        refresh = function() renderer:invalidate("terminal") end,
      } or nil,
      can_accept_split = can_accept_split,
      begin_transfer = begin_transfer,
      complete_transfer = complete_transfer,
      destroy_session = destroy_session,
      new_session = function() return new_session(1, 1, false, active_working_directory()) end,
      restore_transfer = restore_transfer,
      snapshot = function()
        return { geometry = window:geometry(), workspace = workspace:snapshot() }
      end,
      capture_history = function(budget)
        if not configuration.restore_scrollback and not configuration.restore_command_blocks then return nil end
        local History = require("kiwi.session.workspace_history")
        local entries, ids, total = {}, {}, 0
        for id in pairs(workspace.panes) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
          local model = Terminal.state(workspace.panes[id].session.terminal)
          local entry, used = History.capture(model, configuration, budget - total)
          if entry then
            entry.pane_id = id
            entries[#entries + 1], total = entry, total + used
          end
        end
        if #entries > 0 then return entries, total end
      end,
      control = options.application.control and {
        workspace = function() return workspace end,
        profiles = function() return configuration.profiles end,
        native_tab_request = native_tabs or nil,
        move_native_tab = native_tabs and window.move_cocoa_tab and function(target, anchored, before)
          if window:should_close() or target:should_close() then return nil, "window-closing" end
          if not window:move_cocoa_tab(target, anchored, before) then return nil, "could not move the AppKit tab" end
          options.application:mark_layout_dirty()
          return true
        end or nil,
        focus_tab = panel.select_tab,
        close_tab = function(id) return panel.close_tab(id, true) end,
        close_window = function()
          if window:should_close() then return nil, "window-closing" end
          panel.close_final = true
          window:request_close()
          return true
        end,
        describe_pane = function(session)
          local model = Terminal.state(session.terminal)
          return {
            pid = tonumber(session.pty.pid),
            title = session.control_title or (session.profile and session.profile.label) or model.title,
            cwd = Pty.local_working_directory(model.shell.current_directory),
            progress = require("kiwi.app.activity").progress(model),
            status = require("kiwi.app.activity").status(model),
          }
        end,
        focus = panel.focus_pane,
        perform = function(action, request)
          if window:should_close() then return nil, "window-closing" end
          return action_dispatcher:perform_window_action(action, request)
        end,
        -- Zoom, directional focus, swaps and divider moves on the active pane.
        pane_layout = function(action, cells)
          if window:should_close() then return nil, "window-closing" end
          local changed, reason
          local direction = action:match("^resize%-pane%-(%a+)$")
          if direction and cells then
            changed, reason = workspace:resize_active_split(direction, cells, workspace_columns, workspace_rows)
          else
            changed, reason = Interaction.workspace(action, workspace, workspace_columns, workspace_rows)
          end
          if changed then
            assert(refresh_workspace_layout())
            activate_pane(workspace:active_pane().id)
            if action ~= "toggle-pane-zoom" then options.application:mark_layout_dirty() end
          end
          return changed, reason
        end,
        rename = function(id, title)
          workspace.panes[id].session.control_title = title
        end,
        send_text = function(id, text, paste)
          local session = workspace.panes[id].session
          if not session.pty then return nil, "pane has no running process" end
          local bytes = require("kiwi.app.pane_text").input(Terminal.state(session.terminal), text, paste)
          if not session.pty:enqueue(bytes) then return nil, "the program is not reading input" end
          return #bytes
        end,
        user_vars = function(id)
          return Terminal.state(workspace.panes[id].session.terminal).user_vars
        end,
        undo_close = function() return undo_close() end,
        program_status = function(id)
          return Terminal.state(workspace.panes[id].session.terminal).program_status:list()
        end,
        get_text = function(id, start_line, end_line, maximum_bytes)
          return require("kiwi.app.pane_text").read(Terminal.state(workspace.panes[id].session.terminal), start_line, end_line, maximum_bytes)
        end,
        request_focus = panel.bring_forward,
        open_pin = panel.open_pin,
        notify = host.notify and function(id, title, body) return host.notify(window, title, body) end or nil,
        run_action = function(action)
          if window:should_close() then return nil, "window-closing" end
          action_dispatcher.rejection = nil
          local handled, layout_changed = action_dispatcher:handle(action)
          if handled and layout_changed then options.application:mark_layout_dirty() end
          if options.application.control then options.application.control.workspace_dirty = true end
          if action_dispatcher.rejection then return nil, action_dispatcher.rejection end
          return handled or nil, "this window cannot do that"
        end,
      } or nil,
      native_tab = native_tabs and window.cocoa_tab_membership and function() return window:cocoa_tab_membership() end or nil,
    }))
    local transfer_confirmation_pending = options.transfer_source_id ~= nil
    local last_geometry = window:geometry()
    local last_tab, last_tab_index, last_tab_count, last_tab_selected

    local function capture_geometry_change()
      local current = window:geometry()
      if current.x ~= last_geometry.x or current.y ~= last_geometry.y or current.width ~= last_geometry.width or current.height ~= last_geometry.height then
        last_geometry = current
        options.application:mark_layout_dirty()
      end
      if native_tabs and window.cocoa_tab_membership then
        local group, index, count, selected = window:cocoa_tab_membership()
        if group ~= last_tab or index ~= last_tab_index or count ~= last_tab_count or selected ~= last_tab_selected then
          last_tab, last_tab_index, last_tab_count, last_tab_selected = group, index, count, selected
          options.application:mark_layout_dirty()
        end
      end
    end

    local accessibility_projection = AccessibilityProjection.new()
    local window_focused = not options.quick_terminal
    -- What the control socket last reported: unknown at first, so a window
    -- that opens focused still announces it.
    local reported_focus
    local mode_focus
    local function report_window_focus(focused)
      -- A key mode ends when the window loses focus.
      if focused ~= mode_focus then
        if not focused then product_actions:exit_mode() end
        mode_focus = focused
      end
      if focused ~= reported_focus and options.application.control then
        options.application.control:publish_window(focused and "window-focused" or "window-blurred", options.controller_id)
        reported_focus = focused
      end
    end
    local accessibility_reason
    accessibility, accessibility_reason = host.accessibility_new and host.accessibility_new(window) or nil, "unavailable for this host"
    if accessibility == nil and os.getenv("KIWI_ACCESSIBILITY_DIAGNOSTICS") == "1" then
      io.stderr:write("Kiwi accessibility: unavailable: ", accessibility_reason, "\n")
    end

    local function sync_accessibility()
      if accessibility == nil then return end
      local editing_find = not panel.view and find.viewport and state.search.editing
      local visible = panel.view and panel.view.model or editing_find and find.model or panel.rewound and state or Terminal.state(active_session.terminal)
      local projection = accessibility_projection:project(visible)
      local title = last_title or default_title
      if editing_find then title = "Find · " .. title end
      local terminal_focused = window_focused and not (window.output_bar_has_focus and window:output_bar_has_focus())
      local updated, reason = accessibility:update(projection, title, terminal_focused)
      if updated then
        accessibility:poll()
        return
      end
      accessibility:destroy()
      accessibility = nil
      if os.getenv("KIWI_ACCESSIBILITY_DIAGNOSTICS") == "1" then
        io.stderr:write("Kiwi accessibility: disabled after provider failure: ", reason, "\n")
      end
    end

    function find.hide_native()
      if find.native then window:hide_output_bar() end
      find.native, find.native_geometry, find.native_session = nil, nil, nil
      find.native_editing, find.native_signature = nil, nil
    end

    function find.action(action, query)
      local search = state:search_view(true)
      if not search.visible then return end
      if action == "close" or action == "escape" then
        state:clear_search()
        find.hide_native()
      elseif action == "filter" then
        state:search_toggle_mode()
        if find.native then window:focus_output_bar(true) end
      elseif action == "edit" then
        state.search.editing = true
      elseif action == "query" then
        state.search.editing = true
        if not state.search:replace_query(query) then find.native_signature = nil end
      elseif action == "next" or action == "previous" then
        local direction = action == "next" and "forward" or "backward"
        if search.editing then
          state:search_submit(direction)
          if find.native and not state.search.editing then window:focus_output_bar(false) end
        else
          state:search_navigate(direction)
        end
      end
      renderer:invalidate("search")
    end

    function find.sync_native(search, viewport)
      if not window.place_output_bar then return false end
      if find.native_session ~= active_session then find.hide_native() end
      local scale = font.content_scale or 1
      local width = math.min(580, math.floor(viewport.width / scale))
      local x = math.floor((viewport.x + viewport.width) / scale) - width
      local y = math.floor(viewport.y / scale)
      local height = math.floor(viewport.height / scale)
      local geometry = table.concat({ x, y, width, height, scale }, ":")
      if geometry ~= find.native_geometry then
        local placed = window:place_output_bar(x, y, width, height, find.action, true)
        if placed <= 0 then
          find.hide_native()
          if placed == 0 then find.native_geometry, find.native_session = geometry, active_session end
          return false
        end
        find.native, find.native_geometry, find.native_session = true, geometry, active_session
      end
      if not find.native then return false end
      local status = search.match_count > 0 and not search.editing and
        string.format("Match %d of %d%s", search.current_index, search.match_count, search.truncated and "+" or "")
        or FindBar.status(search)
      local mode = search.mode == "regex"
      local signature = table.concat({ search.query, status, search.mode }, "\0")
      if signature ~= find.native_signature then
        window:update_output_bar("", search.query, status, mode)
        find.native_signature = signature
      end
      if search.editing and not find.native_editing then
        find.native_editing = true
        window:focus_output_bar(true)
      end
      find.native_editing = search.editing
      return true
    end

    function panel.release()
      if panel.rewound then panel.leave_rewind(false) end
      if panel.renderer then panel.renderer:destroy(); panel.renderer = nil end
      if panel.view then panel.view.model = nil end
      if find.renderer then find.renderer:destroy(); find.renderer = nil end
      find.model, find.viewport, find.signature = nil, nil, nil
    end

    function panel.close()
      if panel.view and panel.view.native then window:close_command_tools() end
      if panel.view and panel.view.native_rows then window:hide_output_bar() end
      panel.release()
      panel.view, panel.owner, panel.prompt = nil, nil, nil
      if renderer then renderer:invalidate("terminal") end
    end

    function panel.output_action(action, query)
      local view = panel.view
      if not view or not view.native_rows then return end
      if action == "query" then
        view:set_output_query(query)
      elseif action == "close" then
        panel.dismiss()
      elseif action == "escape" then
        view:begin_output_search()
        view:key(glfw.key_escape, 0, glfw, clipboard)
        window:focus_output_bar(false)
      elseif action == "previous" or action == "next" then
        view:begin_output_search()
        view:key(glfw.key_enter, action == "previous" and glfw.mod_shift or 0, glfw, clipboard)
      elseif action == "filter" then
        view:begin_output_search()
        view:key(string.byte("L"), glfw.mod_control, glfw, clipboard)
      elseif action == "copy" then
        view:key(string.byte("C"), glfw.mod_control, glfw, clipboard)
      elseif action == "page-up" or action == "page-down" then
        view:key(action == "page-up" and glfw.key_page_up or glfw.key_page_down, 0, glfw, clipboard)
      end
    end

    function panel.place_output_bar(view)
      if view.kind ~= "output" or not window.place_output_bar then return end
      local pane = workspace:active_pane()
      local placement = pane and pane_layouts[pane.id]
      if not placement then return end
      local scale = font.content_scale or 1
      local rect = placement.viewport
      local x, y = math.floor(rect.x / scale), math.floor(rect.y / scale)
      local width, height = math.floor(rect.width / scale), math.floor(rect.height / scale)
      local geometry = table.concat({ x, y, width, height, scale, font.cell_height }, ":")
      local placed = view.native_geometry == geometry and window:output_bar_height()
        or window:place_output_bar(x, y, width, height, panel.output_action)
      local rows = placed > 0 and math.ceil(placed * scale / font.cell_height) or nil
      if rows and rows >= placement.rows then
        window:hide_output_bar()
        rows = nil
      end
      if rows ~= view.native_rows then
        if not rows then window:hide_output_bar() end
        view.native_rows, view.dirty = rows, true
      end
      view.native_geometry = placed >= 0 and geometry or nil
    end

    function panel.entries()
      if not panel.view then
        local pane_entries = panel.rewound and panel.rewound_entries() or pane_entries
        local search = state:search_view(true)
        local active = workspace:active_pane()
        local placement = active and pane_layouts[active.id]
        if not placement or not FindBar.visible(search, state.columns, state.rows) then
          find.hide_native()
          if find.viewport and renderer then renderer:invalidate("search") end
          find.viewport = nil
          return pane_entries
        end
        if find.sync_native(search, placement.viewport) then
          if find.viewport then renderer:invalidate("search") end
          find.viewport = nil
          return pane_entries
        end
        local columns = math.min(68, state.columns)
        local signature = table.concat({ search.query, search.mode, FindBar.status(search), tostring(search.editing) }, "\0")
        if not find.model or find.model.columns ~= columns or find.font ~= font then
          if find.renderer then find.renderer:destroy() end
          find.model = FindBar.model(columns, configuration)
          find.renderer = Renderer.new(context, font, find.model, { extensions_enabled = false, scrollbar_policy = "never" })
          find.font, find.signature = font, nil
        end
        local pane = placement.viewport
        local width = columns * font.cell_width
        local x = pane.x + pane.width - width
        if find.signature ~= signature or not find.viewport or x ~= find.viewport.x or pane.y ~= find.viewport.y then
          FindBar.draw(find.model, search)
          find.renderer:invalidate("search")
          find.signature = signature
        end
        find.viewport = { x = x, y = pane.y, width = width, height = 2 * font.cell_height }
        local entries = { unpack(pane_entries) }
        entries[#entries + 1] = { model = find.model, renderer = find.renderer, viewport = find.viewport }
        return entries
      end
      if panel.owner ~= active_session then panel.close(); return pane_entries end
      local view = panel.view
      if view.native then
        if view.result and view.dirty then
          window:update_command_tools(view.result, view.native_count)
          view.native_count = #view.result.rows
          view.dirty = false
        end
        return pane_entries
      end
      panel.place_output_bar(view)
      if panel.renderer and (panel.columns ~= state.columns or panel.rows ~= state.rows) then panel.release() end
      if view.model and (view.model.columns ~= state.columns or view.model.rows ~= state.rows) then panel.release() end
      if not view.model or view.dirty then
        view:draw(state, configuration, host.platform)
        if view.native_rows then
          window:update_output_bar(view:output_heading(), view.text, view:output_search_status(), view.filter_output)
        end
      end
      if not panel.renderer then
        local panel_options = { extensions_enabled = false, scrollbar_policy = "never" }
        panel.renderer = Renderer.new(context, font, view.model, panel_options)
        panel.columns, panel.rows = state.columns, state.rows
      end
      if view.model.damage.dirty_count > 0 then panel.renderer:invalidate("terminal") end
      local entries = {}
      for index, entry in ipairs(pane_entries) do
        entries[index] = entry.renderer == renderer and { model = view.model, renderer = panel.renderer, viewport = entry.viewport } or entry
      end
      return entries
    end

    -- Rewind: while a pane shows its past, `state` and `renderer` are the past's, so selecting,
    -- copying and finding work on it. The live ones go on underneath and come back on leaving.
    function panel.toggle_rewind()
      if panel.rewound then panel.leave_rewind(true); return true end
      if not window.place_rewind then return nil, "rewind needs the macOS timeline" end
      if panel.view then panel.close() end
      find.hide_native()
      local view, reason = require("kiwi.app.rewind").open({ window = window, recording = terminal.rewind, state = state, parser = Terminal.parser(terminal),
        new_font = function(pixels) return new_font(window, configuration, pixels) end,
        new_renderer = function(view_font, model)
          local view_options = {}
          for name, value in pairs(render_options) do view_options[name] = value end
          view_options.scrollbar_policy, view_options.command_region_visual_enabled = "never", false
          return Renderer.new(context, view_font, model, view_options)
        end })
      if not view then return nil, reason end
      state.ime_preedit = nil
      view.session, panel.rewound, panel.follow = active_session, view, nil
      local placed, why = panel.place_rewound()
      if not placed then panel.leave_rewind(false); return nil, why end
      selection_pointer:reset()
      panel.show_rewound()
      return true
    end

    function panel.place_rewound()
      local pane = workspace:active_pane()
      local placement = pane and pane_layouts[pane.id]
      if not placement then return nil, "this pane is hidden" end
      local rect, scale = placement.bounds, font.content_scale or 1
      -- At the window's edges the timeline covers the padding too.
      local aside = PaneLayout.sidebar(window, scale)
      local left = rect.x <= inset and aside or rect.x
      local edge = context.width - PaneLayout.right_sidebar(window, scale)
      local right = rect.x + rect.width + inset - aside + gutter + font.cell_width > edge and edge or rect.x + rect.width
      local bottom = rect.y + rect.height + inset_y + font.cell_height > context.height and context.height or rect.y + rect.height
      return panel.rewound:place({ x = left, y = rect.y, width = right - left, height = bottom - rect.y }, placement.viewport, scale,
        math.max(1, math.floor(configuration.font_size * scale + 0.5)), function(action, value)
          if panel.rewound and panel.rewound:act(action, value) == "close" then panel.leave_rewind(true) end
        end)
    end

    function panel.show_rewound()
      local view = panel.rewound
      if view.session ~= active_session or view.recording ~= terminal.rewind then return panel.leave_rewind(false) end
      local entry = view:entry()
      if not entry then return panel.leave_rewind(false) end
      state, renderer = entry.model, entry.renderer
    end

    function panel.leave_rewind(animated)
      local view = panel.rewound
      if not view then return end
      panel.rewound, panel.rewound_layouts = nil, nil
      find.hide_native()
      view:close(animated)
      selection_pointer:reset()
      if terminal and active_session.renderer then
        state, renderer = Terminal.state(terminal), active_session.renderer
        renderer:invalidate("terminal")
      end
    end

    -- Once a turn, before drawing.
    function panel.step_rewound()
      if not panel.rewound then return end
      if not panel.place_rewound() then return panel.leave_rewind(false) end
      panel.rewound:update()
      panel.show_rewound()
    end

    function panel.rewound_entries()
      local entries, live = {}, active_session.renderer
      for _, entry in ipairs(pane_entries) do
        if entry.renderer ~= live then entries[#entries + 1] = entry end
      end
      entries[#entries + 1] = panel.rewound:entry() -- last: the first one clears the window to its background
      return entries
    end

    -- The past has no scroll bar or command map of its own.
    function panel.chrome_layouts()
      if panel.rewound_from ~= pane_layouts or not panel.rewound_layouts then
        panel.rewound_from, panel.rewound_layouts = pane_layouts, {}
        for id, layout in pairs(pane_layouts) do
          if id ~= workspace:active_pane().id then panel.rewound_layouts[id] = layout end
        end
      end
      return panel.rewound_layouts
    end

    function panel.rewound_key(key, action, modifiers)
      local search = state:search_view(true)
      if not (search.visible and (search.editing or key == glfw.key_escape)) then
        if panel.rewound:key(key, action, modifiers, glfw) == "close" then
          modal_input:claim(key) -- its release is not for the program either
          panel.leave_rewind(true)
        end
        return { handled = true, suppress_text = key ~= 32 and (key < 32 or key >= 256 or bit.band(modifiers, bit.bor(glfw.mod_control, glfw.mod_super)) ~= 0) }
      end
    end

    function panel.open(action, region_id, command)
      if action == "rewind" then return panel.toggle_rewind() end
      panel.leave_rewind(false)
      local Panel = require("kiwi.app.command_panel")
      local kind, value, reason, details
      if action == "compose-command" then
        kind = "edit"
        if not Panel.prompt(state, pty:is_foreground()) then return nil, "an interactive shell prompt is required" end
      elseif action == "open-result-table" then
        kind, value = "table", state.command_table
        if not value then return nil, "no result table in this pane" end
      elseif action == "view-command-output" then
        kind = "view"
        value = require("kiwi.app.command_view").open(state, region_id, { scripting = options.application.scripting, command = command,
          exists = require("kiwi.platform.filesystem").kind, hostname = require("kiwi.process.local_directory").hostname() })
      elseif action == "page-command-output" then
        kind = "output"
        value, reason, details = state:command_output(Panel.output_limit, region_id, true)
        if value == nil then return nil, reason end
      elseif action == "compare-command-output" then
        kind = "output"
        value, reason, details = require("kiwi.app.command_compare").build(state, region_id, Panel.output_limit)
        if value == nil then return nil, reason end
      elseif action == "browse-command-blocks" then
        kind = "table"
        value, reason = state:command_blocks()
        if value == nil then return nil, reason end
      else return nil, "unknown panel action" end
      panel.show(kind, value, details)
      return true
    end

    function panel.show(kind, value, details)
      local Panel = require("kiwi.app.command_panel")
      if panel.view and (panel.view.native_rows or panel.view.native) then panel.close() end
      find.hide_native()
      panel.view, panel.owner, panel.prompt = Panel.new(kind, value, details), active_session, state.command_regions.open
      panel.follow = nil
      -- The framebuffer smoke exercises the inline panels shared with GLFW.
      if kind ~= "output" and kind ~= "view" and window.show_command_tools and not options.command_tools_smoke then
        panel.view.native = window:show_command_tools(panel.view, panel.native_action)
        panel.view.native_count = 0
      end
      state.ime_preedit = nil
    end

    -- Closes what the user has finished reading, back to the list it came from if any.
    function panel.dismiss()
      local back, owner = panel.view.back, panel.owner
      panel.close()
      if back and owner == active_session then
        panel.show(back.kind, back.view_model)
        panel.view.index, panel.view.offset = back.index, back.offset
      end
    end

    function panel.show_changes()
      local agents, session = options.application.agents, active_session
      if not agents then return nil, "agents are not tracked" end
      agents:update()
      options.application.changes:list(agents.by_session[session], agents.tracks, function(model, reason)
        if session ~= active_session or window:should_close() then return end -- the user went on
        panel.leave_rewind(false)
        panel.show("view", model or require("kiwi.app.command_view").list({ name = "agent-changes", title = "Changed Files", keys = {} }, {}, reason .. "."))
        renderer:invalidate("terminal")
      end)
      return true
    end

    -- What a notification about new program status needs to take an answer.
    function panel.question(effect, session)
      if effect.kind ~= "program_status_changed" or configuration.notify_on_program_status == "never" or not options.application.agents then return nil end
      local token, kind = options.application.agents:question(session)
      return token and { token = token, kind = kind } or nil
    end

    local update_automation_action_handler
    local configured_font_size = configuration.font_size

    local function apply_configuration(reloaded, path, force_font)
      if not force_font and Config.equivalent(configuration, reloaded) then
        configuration_path, configuration.path = path, path
        return true
      end
      local candidate_actions = ProductActions.new(reloaded.keybindings, glfw, host.platform)
      local candidate_options = renderer_options(options, reloaded, native_chrome)
      local candidate_effects = require("kiwi.app.host_effects").new(reloaded, host, window)
      local plan, reason = require("kiwi.app.configuration_reload").prepare({
        current = configuration, candidate = reloaded, font = font, workspace = workspace,
        force_font = force_font, renderer_options = candidate_options,
        dimensions = function(candidate_font) return dimensions(window, candidate_font, reloaded) end,
        pane_dimensions = function(placement, candidate_font, columns, rows)
          local _, _, padding, padding_y, reserved = dimensions(window, candidate_font, reloaded)
          local projected = PaneLayout.project(placement, candidate_font, columns, rows, padding, padding_y, reserved)
          return projected.columns, projected.rows
        end,
        new_font = function(candidate) return new_font(window, candidate) end,
        new_renderer = function(candidate_font, candidate_state, candidate_render_options)
          return Renderer.new(context, candidate_font, candidate_state, candidate_render_options)
        end,
      })
      if not plan then return nil, reason end
      if host.configure_host_effects then
        local ready, message = pcall(host.configure_host_effects, window, reloaded)
        if not ready then plan:abort(); return nil, tostring(message) end
      end
      local effect_ok, effect = pcall(context.prepare_effects, context, reloaded)
      if not effect_ok then plan:abort(); return nil, tostring(effect) end
      panel.release()
      plan:activate()
      context:set_effects(effect)
      context_options.background_opacity, context_options.solid = reloaded.background_opacity, reloaded.solid
      context_options.custom_shaders = reloaded.custom_shaders
      context_options.custom_shader_animation = reloaded.custom_shader_animation
      font = plan.font
      local previous_effects = configuration.host_effects
      configuration, configuration_path = reloaded, path
      require("kiwi.tuning").apply(configuration)
      if window.clipboard_toast and not reloaded.clipboard_toast then window:clipboard_toast() end
      if host.set_option_as_alt then host.set_option_as_alt(window, reloaded.macos_option_as_alt) end
      if host.set_appearance then host.set_appearance(window, Config.window_appearance(reloaded)) end
      if previous_effects then candidate_effects.command_starts = previous_effects.command_starts end -- what runs now still gets its notification
      configuration.host_effects = candidate_effects
      require("kiwi.diagnostics.usage_report").configure(configuration.diagnostics_report)
      product_actions, render_options = candidate_actions, candidate_options
      panel.script_generation = nil
      if host.set_menu_shortcuts then host.set_menu_shortcuts(window, product_actions) end
      workspace_columns, workspace_rows = plan.columns, plan.rows
      local _, _, padding, padding_y, reserved = dimensions(window, font, configuration)
      local _, _, splits = workspace:layout(workspace_columns, workspace_rows)
      inset, inset_y, gutter, dividers = padding, padding_y, reserved, splits or {}
      pane_entries, pane_layouts = {}, {}
      for _, placement in ipairs(plan.layout) do
        local pane = workspace.panes[placement.pane_id]
        local projected = PaneLayout.project(placement, font, workspace_columns, workspace_rows, inset, inset_y, gutter)
        pane_layouts[pane.id] = projected
        pane_entries[#pane_entries + 1] = {
          model = Terminal.state(pane.session.terminal), renderer = pane.session.renderer, viewport = projected.viewport,
        }
      end
      bind_active_session(assert(workspace:active_pane()).session)
      for _, pane in pairs(workspace.panes) do pane.session.terminal:set_rewind(configuration.rewind_memory) end
      for _, message in ipairs(plan:finish()) do
        io.stderr:write("Kiwi configuration applied with cleanup/resize error: ", message, "\n")
      end
      for _, entry in ipairs(plan.entries) do
        if entry.session == active_session and recorder and (entry.resized or entry.metrics_changed) then
          recorder:resize(entry.columns, entry.rows, font.cell_width, font.cell_height)
        end
      end
      if update_automation_action_handler then update_automation_action_handler() end
      return true
    end

    -- Ambient mode: take the next small step of the colors, straight into the panes, when it is due.
    function panel.step_ambient(appearance)
      if not configuration.ambient_mode then panel.ambient_due = nil; return end
      local today = os.time() -- not the monotonic clock, which stands still while the Mac sleeps
      if configuration == panel.ambient_configuration and today < panel.ambient_due and today > panel.ambient_due - 600 and appearance == panel.ambient_appearance then return end
      local changed, wait = require("kiwi.app.ambient").apply(configuration, today, appearance)
      panel.ambient_due, panel.ambient_appearance = today + math.ceil(wait), appearance
      if configuration ~= panel.ambient_configuration then panel.ambient_configuration, panel.ambient_dark = configuration, nil
      elseif not changed then return end
      for _, pane in pairs(workspace.panes) do
        if not (pane.session.profile and pane.session.profile.theme) then Terminal.state(pane.session.terminal):drift_palette(configuration) end
      end
      local dark = Config.window_appearance(configuration)
      if host.set_appearance and dark ~= panel.ambient_dark then host.set_appearance(window, dark); panel.ambient_dark = dark end
      for _, entry in ipairs(panel.entries()) do entry.renderer:invalidate("terminal") end -- nothing else draws at rest
    end

    local function recreate_gpu()
      panel.release()
      for _, pane in pairs(workspace.panes) do
        local session = pane.session
        if session.renderer then
          session.renderer:destroy()
          session.renderer = nil
        end
      end
      if context then
        compositor:destroy()
        context:retire_shared_device()
        context:destroy()
        context = nil
      end
      context = Context.new(host, window, context_options)
      compositor = Compositor.new(context)
      for _, pane in pairs(workspace.panes) do pane.session.metrics.context = context end
      assert(refresh_workspace_layout())
    end

    local function handle_render_failure(reason)
      local activity = renderer and renderer.pass_registry and renderer.pass_registry:activity_snapshot() or nil
      local diagnostic = recovery:decide(reason, context, activity)
      if diagnostic.action == "wait" then return end
      require("kiwi.diagnostics.log").event("gpu", "recovery", { window = options.controller_id })
      io.stderr:write("Kiwi GPU recovery: ", Recovery.format(diagnostic, recovery.max_device_retries), "\n")
      if diagnostic.action == "retry-device" then
        recreate_gpu()
      elseif diagnostic.action == "retry-surface" then
        context.window.resized = true
      elseif diagnostic.action == "exit" then
        error("Kiwi GPU failure: " .. Recovery.format(diagnostic, recovery.max_device_retries))
      end
    end

    local function enqueue_input(bytes, synthetic)
      if panel.rewound then return false end -- nothing reaches the program from the past
      if pacing then pacing:input(window:time()) end
      if power then power:input(synthetic) end
      PromptClick.note_input(state)
      if recorder then recorder:input(bytes) end
      if not pty:enqueue(bytes) then
        if window.clipboard_toast then window:clipboard_toast("input_dropped") end
        return false
      end
      if trace then trace:record("input-queued", trace_window, trace.clock(), #bytes) end
      return true
    end

    function clipboard.on_selection_copied()
      if configuration.copy_animation and not (window.reduce_motion and window:reduce_motion()) then renderer:shine_selection() end
    end

    -- Typing shows the prompt again. A key's release and a modifier alone are not typing.
    function panel.type_input(bytes, key, action)
      enqueue_input(bytes)
      if active_session.paste_steps then require("kiwi.app.paste_steps").typed(active_session, bytes) end
      if action == glfw.release or key and key >= 340 and key <= 347 then return end
      if configuration.mouse_hide_while_typing and window.hide_pointer then window:hide_pointer() end
      if state:scroll_history(-state.scrollback:size()) then renderer:invalidate("terminal") end
    end

    -- The sheet runs AppKit's event loop, so the pane can close or lose focus while it is up.
    local function confirm_paste(text)
      local session = active_session
      local answer, steps = require("kiwi.app.paste_steps").confirm(text, configuration, state, pty, window)
      if answer == nil then io.stderr:write("Kiwi clipboard paste rejected: could not ask about risky text\n") end
      if not answer or session ~= active_session or session.pty.exited then return false end
      session.paste_steps = steps
      return answer
    end

    function panel.directory() return require("kiwi.app.workspace_template").directory(active_session) end
    -- The address or page under a cell, for the preview.
    function panel.link_at(row, column)
      if not configuration.browser or options.quick_terminal or not options.application.preview then return nil end
      local directory = panel.directory()
      return require("kiwi.app.browser").at(state, row, column, function(name)
        return require("kiwi.platform.filesystem").kind(name:sub(1, 1) == "/" and name or (directory or "/dev/null") .. "/" .. name) == "file"
      end)
    end

    -- From the notes: at the prompt, but never run.
    function panel.insert_text(text)
      if panel.rewound then return nil, "Close Rewind first." end
      if panel.view then panel.close() end
      local bytes, reason = require("kiwi.app.notes").typed(text, state.modes)
      if not bytes then return nil, reason end
      if not enqueue_input(bytes) then return nil, "The program is not reading input." end
      if state:scroll_history(-state.scrollback:size()) then renderer:invalidate("terminal") end
      return true
    end

    -- Words that a web page wrote, which the user chose to put here. `text` is for a program that is running, and nil
    -- when there need not be one; a shell gets them `quoted`.
    function panel.insert_page_words(text, quoted)
      if not state.modes.bracketed_paste then return nil, "The program here would take the words as keys. Copy them or add them to the notes." end
      return panel.insert_text(text and require("kiwi.terminal.command_status").running(state.command_regions) and text or quoted)
    end

    function panel.paste_event()
      local sent, status = terminal:paste_event(window, pty, window:time(), false)
      if sent then
        if pacing then pacing:input(window:time()) end
        if power then power:input(false) end
      end
      return sent, status
    end

    function panel.act(key)
      local view = panel.view
      local part = view.view_model:data(view.index)
      if key == "enter" and part and part.patch then
        panel.show("output", require("kiwi.app.agent_changes").patch(part))
        panel.view.back = view
        return
      end
      local bytes, reason, follow, pin = require("kiwi.app.command_view").perform(view.view_model, key, view.index, { state = state, prompt = panel.prompt,
        foreground = pty:is_foreground(), clipboard = clipboard, hyperlink = hyperlink, scripting = options.application.scripting })
      if pin then panel.close(); panel.commands:pin(state.command_regions.by_id[pin]); return end
      if not bytes then view.status, view.dirty = reason, true; return end
      panel.close()
      enqueue_input(bytes)
      if follow then follow.session = active_session end
      panel.follow = follow
    end

    -- The prompt after a command a view ran: show the result, with the same item selected.
    function panel.follow_prompt(session)
      local follow, CommandView = panel.follow, require("kiwi.app.command_view")
      if not follow or follow.session ~= session then return end
      local region = CommandView.newest(state)
      if session ~= active_session or panel.view then panel.follow = nil; return end
      if region == follow.region_id then return end
      if panel.open("view-command-output", region, follow.command) then
        panel.view.index = follow.item and panel.view.view_model:find(follow.item) or 1
      end
    end

    function panel.native_action(action, row, column, draft)
      local view = panel.view
      if not view or not view.native then return end
      if action == "close" or panel.owner ~= active_session then
        panel.close()
        return
      end
      if action == "save-template" and view.template then
        local written, reason = require("kiwi.platform.filesystem").write_new_file(draft, view.template.contents)
        if written then panel.close()
        else window:command_tools_status(reason) end
        return
      end
      if action == "insert" or action == "run" then
        local bytes, reason = view:submission(state, panel.prompt, pty:is_foreground(), action == "run", draft)
        if bytes then panel.close(); enqueue_input(bytes)
        else window:command_tools_status(reason) end
        return
      end
      local fields = view.result and view.result.rows[row]
      if not fields then return end
      if action == "open-block" then
        local region = view.result.region_ids and view.result.region_ids[fields]
        if region then
          local opened, reason = panel.open("page-command-output", region)
          if not opened then window:command_tools_status(reason:gsub("-", " ")) end
        end
      elseif action == "copy-field" or action == "copy-row" then
        local value = action == "copy-row" and table.concat(fields, "\t") or fields[column]
        local copied = value and clipboard:copy_text(value)
        window:command_tools_status(copied and "Copied" or "Nothing copied")
      end
    end

    -- Whether text can be put at the shell's prompt, and doing so: never runs it, and the view goes back to the prompt.
    function panel.can_type()
      return not panel.view and not panel.rewound and state.modes.bracketed_paste and require("kiwi.app.command_panel").prompt(state, pty:is_foreground(), true) or nil
    end
    function panel.type_command(text)
      if not panel.can_type() then return nil, "the shell is not at its prompt" end
      state:scroll_history(-math.huge)
      local Panel = require("kiwi.app.command_panel")
      local bytes, reason = Panel.submission({ kind = "edit" }, state, Panel.prompt(state, true), true, false, text)
      if not bytes then return nil, reason end
      return enqueue_input(bytes) or nil, "the input was dropped"
    end

    function panel.save_workspace_template()
      local template, reason = require("kiwi.app.workspace_template").capture(workspace)
      if not template then return nil, reason end
      panel.close()
      local view = { template = template, native = true }
      if not window:show_command_tools(view, panel.native_action) then return nil, "could not open the template review" end
      panel.view, panel.owner = view, active_session
      return true
    end

    local function report_clipboard_failure(operation, status)
      io.stderr:write("Kiwi clipboard ", operation, " rejected: ", status:gsub("_", " "), "\n")
    end

    local function report_search_status(status)
      if status ~= "matches" and status ~= "query" and status ~= "inactive" and status ~= "searching" then
        io.stderr:write("Kiwi search: ", status:gsub("-", " "), "\n")
      end
    end

    local function report_hyperlink_failure(status)
      if status ~= "no-link" then io.stderr:write("Kiwi hyperlink activation rejected: ", (status or "unavailable"):gsub("-", " "), "\n") end
    end

    local function report_region_status(status)
      if status ~= "navigated" then io.stderr:write("Kiwi regions: ", status:gsub("-", " "), "\n") end
    end

    composition = Composition.new()
    composition:enter()

    local function update_preedit_overlay(update)
      local preedit = update.preedit
      local find_editing = not panel.view and find.viewport and state.search.editing
      local target = panel.view and panel.view.model or find_editing and find.model or state
      if preedit.text == "" then
        target.ime_preedit = nil
      else
        target.ime_preedit = {
          column = target.cursor.column,
          cursor_begin = preedit.cursor_begin,
          cursor_end = preedit.cursor_end,
          row = target.cursor.row,
          text = preedit.text,
        }
      end
      (panel.renderer or find_editing and find.renderer or renderer):invalidate("terminal")
    end

    local function apply_preedit(text, selection_start, selection_end)
      if panel.rewound and not state.search.editing then return end
      if not composition.focused then composition:enter() end
      local accepted, status = composition:offer_preedit(text, selection_start, selection_end)
      if not accepted then
        io.stderr:write("Kiwi IME preedit rejected: ", status, "\n")
        return
      end
      local update = assert(composition:done())
      update_preedit_overlay(update)
    end

    local function apply_commit(text)
      if not composition.focused then composition:enter() end
      local accepted, status = composition:offer_preedit("", 0, 0)
      if accepted then update_preedit_overlay(assert(composition:done())) end
      accepted, status = composition:offer_commit(text)
      if not accepted then
        io.stderr:write("Kiwi IME commit rejected: ", status, "\n")
        return
      end
      local update = assert(composition:done())
      update_preedit_overlay(update)
      return update.commit
    end

    -- Marks the tab, and says whether the mark can be seen.
    function panel.mark_tab(states)
      if not window.set_tab_status then return false end
      local Activity = require("kiwi.app.activity")
      local kind, progress, record = Activity.mark(states)
      if kind ~= panel.tab_kind then panel.tab_since = kind and os.date("%H:%M") end
      local text = kind and Activity.mark_text(kind, progress, record, (kind == "working" or kind == "blocked") and panel.tab_since) or ""
      if kind or panel.tab_kind then panel.tab_marked = window:set_tab_status(kind, progress, text) end
      panel.tab_kind = kind
      return kind ~= nil and panel.tab_marked
    end

    -- What the pane runs, or its folder at the prompt, for shells that set no title.
    function panel.own_title()
      local WindowTitle = require("kiwi.app.window_title")
      local Status = require("kiwi.terminal.command_status")
      panel.command_timer:observe(state)
      local running = Status.running(state.command_regions)
      return running and WindowTitle.command(running.title) or WindowTitle.shown(active_working_directory(), os.getenv("HOME"))
    end

    -- What the Lua script adds: its keys when it was (re)loaded, and its pieces of the title.
    function panel.script_title(title)
      local scripting = options.application.scripting
      if not scripting then return title end
      if panel.script_generation ~= scripting.generation then
        panel.script_generation = scripting.generation
        local built, actions = pcall(ProductActions.new, scripting:keys(configuration.keybindings), glfw, host.platform)
        if built then
          product_actions = actions
          if host.set_menu_shortcuts then host.set_menu_shortcuts(window, product_actions) end
        else scripting.report("keys of the script are not used: " .. tostring(actions):gsub("^.*configuration line %S+ ", "")) end
      end
      local control, pane = options.application.control, workspace:active_pane()
      return scripting:title(title, control and pane and control:pane_id(pane.session))
    end

    local function update_search_title()
      local fallback = panel.session_picker and panel.session_picker.status or active_session.control_title
        or (active_session.profile and active_session.profile.label) or state.title
        or panel.own_title()
      local uses_bar = not state.hints.active and FindBar.visible(state:search_view(true), state.columns, state.rows)
      local title = uses_bar and Vi.title(state:vi_view(), fallback) or ModalInput.title(state, fallback)
      title = configuration_status:title(panel.script_title(title))
      if product_actions.mode then title = "[" .. product_actions.mode .. "] " .. title end
      local states = {}
      for _, pane in pairs(workspace.panes) do states[#states + 1] = Terminal.state(pane.session.terminal) end
      if host.set_attention then
        host.set_attention(window, configuration.dock_badge and require("kiwi.app.activity").attention(states) or 0)
      end
      if configuration.activity_indicators then
        -- Each AppKit tab is a window. Its tab carries what this window's panes
        -- report; without a tab bar the title does.
        title = require("kiwi.app.activity").badge(states, panel.mark_tab(states),
          configuration.progress_bar and window.sync_workspace_chrome ~= nil) .. title
      elseif panel.tab_kind then
        panel.mark_tab({})
      end
      if host.set_secure_input then
        panel.reading_secret = configuration.macos_auto_secure_input and window_focused
          and pty.is_reading_secret ~= nil and pty:is_reading_secret()
        if host.set_secure_input(window, panel.reading_secret) and window_focused then title = "🔒 " .. title end
      end
      if title ~= last_title then
        window:set_title(title)
        if window.set_tab_folder then
          window:set_tab_folder(require("kiwi.app.window_title").split(title, active_working_directory(), os.getenv("HOME")))
        end
        last_title = title
      end
    end

    local function handle_committed_text(text)
      -- AppKit sends plain letters as text, without a key event.
      if text and panel.view and panel.view.kind == "view" then
        if text == " " then return panel.peek:row(panel.view, pane_layouts[workspace:active_pane().id].viewport, font) end
        local result, key = panel.view:view_text(text)
        if result == "act" then panel.act(key) end
        return
      end
      if text == nil or #text == 0 then return end
      if panel.rewound and not state.search.editing then panel.rewound:text(text); return end
      if panel.view then
        if not panel.view.native_rows and not panel.view.native then panel.view:insert(text) end
        return
      end
      local captured, status = ModalInput.commit(state, text, clipboard, hyperlink)
      if captured then
        if status and status ~= "query" then report_search_status(status) end
        renderer:invalidate("search")
      else
        panel.type_input(text)
      end
    end

    local function handle_search_key(key, action, modifiers)
      local input, status = modal_input:key(state, key, action, modifiers, glfw, clipboard, hyperlink)
      if status and status ~= "matches" and status ~= "query" and status ~= "searching" then
        io.stderr:write("Kiwi search: ", status:gsub("-", " "), "\n")
      end
      return input
    end

    local function perform_workspace_action(action)
      local tab_index = Interaction.tab_index(action)
      if tab_index and native_tabs then
        if host.select_window_tab then return host.select_window_tab(window, tab_index) end
        return nil, "native tab selection is unavailable"
      end
      if action == "previous-tab" and native_tabs then
        if host.select_previous_window_tab then return host.select_previous_window_tab(window) end
        return nil, "previous native tab is unavailable"
      end
      local changed, reason = Interaction.workspace(action, workspace, workspace_columns, workspace_rows)
      if changed then
        assert(refresh_workspace_layout())
        activate_pane(workspace:active_pane().id)
      end
      return changed, reason
    end

    local function perform_font_action(action, steps)
      local size = Interaction.font_target(action, configuration.font_size, configured_font_size, steps)
      if size == configuration.font_size then return false end
      local candidate = {}
      for key, value in pairs(configuration) do candidate[key] = value end
      candidate.font_size = size
      local ok, applied, reason = pcall(apply_configuration, candidate, configuration_path)
      if not ok then return nil, tostring(applied) end
      return applied, reason
    end

    local zoom_wheel = require("kiwi.input.scrollback_wheel").new()
    local zoom_modes = { mouse_tracking = "none" }
    local zoom_modifier = glfw.mod_super
    local function zoom_from_wheel(event)
      local modifiers = bit.band(event.modifiers or 0, glfw.mod_shift + glfw.mod_control + glfw.mod_super + glfw.mod_alt)
      if modifiers ~= zoom_modifier or math.abs(event.horizontal_delta or 0) > math.abs(event.delta or 0) then
        zoom_wheel:reset()
        return false
      end
      local steps = zoom_wheel:consume(event, zoom_modes, font.cell_height / (font.content_scale or 1))
      if steps then
        local _, reason = perform_font_action(steps > 0 and "increase-font-size" or "decrease-font-size", math.abs(steps))
        if reason then io.stderr:write("Kiwi font zoom: ", tostring(reason), "\n") end
      end
      return true
    end

    action_dispatcher = require("kiwi.app.product_action_dispatcher").new({
      active_session = function() return active_session end,
      application = options.application,
      undo_close = undo_close,
      set_key_mode = function(name)
        if name then product_actions:enter_mode(name) else product_actions:exit_mode() end
      end,
      run_script_action = options.application.run_script_action and function(name)
        local control = options.application.control
        local pane = workspace:active_pane()
        return options.application:run_script_action(name, {
          window_id = options.controller_id,
          tab_id = pane and pane.tab_id,
          pane_id = control and pane and control:pane_id(pane.session) or nil,
        })
      end or nil,
      close_active_pane = close_active_pane,
      configuration = function() return configuration end,
      configuration_path = function() return configuration_path end,
      controller_id = options.controller_id,
      create_split = create_split,
      shortcut_labels = function() return product_actions:shortcut_labels() end,
      script_entries = function(entries, shortcuts) return options.application.scripting and options.application.scripting:palette(entries, shortcuts) or entries end,
      palette = function(entries)
        local Palette = require("kiwi.app.palette")
        return Palette.items(entries, { manager = options.application, id = options.controller_id, configuration = configuration, record = recorder ~= nil,
          directory = Palette.directory(state, require("kiwi.process.local_directory").hostname()), type = panel.can_type() and panel.type_command })
      end,
      create_tab = create_tab,
      open_profile = host.show_command_palette and not recorder and open_profile or nil,
      explicit_configuration_path = options.config,
      focus_next_tab = focus_next_tab,
      perform_workspace_action = perform_workspace_action,
      perform_font_action = perform_font_action,
      perform_application_action = function(action)
        if action == "toggle-quick-terminal" then return options.application:toggle_quick_terminal() end
        if action == "show-overview" then return options.application:pane_overview():toggle(options.controller_id) end
        if action == "show-waiting-pane" and options.application.agents then return options.application.agents:show_waiting() end
        local inbox = not options.quick_terminal and options.application.inbox
        if inbox and action == "show-inbox" then return inbox:toggle(options.controller_id, window) end
        if inbox and action == "search-all-tabs" then return inbox:open_search(options.controller_id) end
        if action == "show-agent-changes" then return panel.show_changes() end
        if action == "show-agent-timeline" and options.application.timeline then return options.application.timeline:toggle() end
        if options.application.notes and require("kiwi.app.notes").actions[action] then
          return options.application.notes:perform(action, options.controller_id, state, panel.commands.target)
        end
        if options.application.preview and require("kiwi.app.browser").actions[action] then
          return options.application:preview():perform(action, options.controller_id, { state = state, directory = panel.directory(), target = panel.link_target })
        end
        if action == "toggle-menu-bar-item" then return options.application:toggle_menu_bar() end
        if action == "toggle-notch-panel" then return options.application:toggle_notch() end
        if action == "focus-notch-panel" then return options.application:focus_notch() end
        if action == "show-command-stats" then return options.application:show_command_stats(options.controller_id) end
        if action == "show-settings" then return options.application:show_settings() end
        if action == "open-project" then return options.application:projects():choose(options.controller_id) end
        if action == "save-project" then return options.application:projects():request("save", options.controller_id) end
        if not host.toggle_secure_input then return nil, "secure input is unavailable" end
        host.toggle_secure_input(window)
        return true
      end,
      perform_terminal_action = function(action)
        if panel.view and panel.view.native_rows then
          if action == "search" then
            panel.view:begin_output_search()
            window:focus_output_bar(true)
            return true
          elseif action == "search-next" or action == "search-previous" then
            panel.output_action(action == "search-next" and "next" or "previous")
            return true
          end
        end
        if panel.rewound and action ~= "copy" and action ~= "select-all" and not action:match("^search") then
          panel.rewound:hint()
          return true
        end
        if panel.view and (action == "copy" or action == "paste") then
          panel.view:key(string.byte(action == "copy" and "C" or "V"), glfw.mod_control, glfw, clipboard)
          return true
        end
        local changed, reason = Interaction.terminal(action, state, clipboard, enqueue_input, configuration.hint_regexes, panel.paste_event, confirm_paste)
        if changed then renderer:invalidate("terminal") end
        return changed, reason
      end,
      perform_panel_action = panel.open,
      perform_command_action = function(action) return panel.commands:perform(action) end,
      host = host,
      initial_working_directory = active_working_directory,
      report = function(message) action_dispatcher.rejection = message; io.stderr:write(message, "\n") end,
      request_configuration_reload = function() configuration_reload_requested = true end,
      session_move_smoke_requester = options.session_move_smoke_requester,
      session_picker = panel.session_picker,
      save_workspace_template = window.show_command_tools and panel.save_workspace_template or nil,
      set_configuration_path = function(path)
        configuration_path = path
        configuration.path = path
      end,
      window = window,
    })

    local function handle_product_action(product_action)
      return action_dispatcher:handle(product_action)
    end

    local function handle_workspace_key(key, action, modifiers)
      if product_actions.mode then
        -- A key mode the user entered owns every key until it is left.
        if action == glfw.release then return true end
        local product_action = product_actions:lookup(key, modifiers, window:time())
        if product_action then handle_product_action(product_action) end
        return true
      end
      if bit.band(state.modes.keyboard_flags, 8) ~= 0 and not state.vi.active and not state.hints.active then
        product_actions:reset_sequence()
        if action == glfw.press and state.modes.clipboard_paste_events then
          local paste = product_actions:lookup(key, modifiers, window:time())
          product_actions:reset_sequence()
          if paste == "paste" then return handle_product_action(paste) end
        end
        return false
      end
      if action ~= glfw.press then return false end
      local product_action, sequence_status = product_actions:lookup(key, modifiers, window:time())
      local handled = product_action ~= nil and handle_product_action(product_action)
      return handled or sequence_status == "pending"
    end

    local function handle_native_product_action(product_action)
      local handled, layout_changed = handle_product_action(product_action)
      if handled and layout_changed then options.application:mark_layout_dirty() end
      return handled
    end

    local product_action_handler_enabled = false
    if host.set_product_action_handler then
      local menu_enabled, menu_reason = host.set_product_action_handler(window, handle_native_product_action)
      product_action_handler_enabled = menu_enabled == true
      if menu_enabled and host.set_menu_shortcuts then host.set_menu_shortcuts(window, product_actions) end
      if not menu_enabled then io.stderr:write("Kiwi native menu unavailable: ", menu_reason or "unknown error", "\n") end
    end

    local automation_action_handler_enabled = false
    update_automation_action_handler = function()
      if not host.set_automation_action_handler then return false end
      if configuration.macos_applescript and not automation_action_handler_enabled then
        local enabled, reason = host.set_automation_action_handler(window, handle_native_product_action)
        automation_action_handler_enabled = enabled == true
        if not enabled then io.stderr:write("Kiwi native automation unavailable: ", reason or "unknown error", "\n") end
      elseif not configuration.macos_applescript and automation_action_handler_enabled then
        host.remove_automation_action_handler(window)
        automation_action_handler_enabled = false
      end
      return automation_action_handler_enabled
    end
    update_automation_action_handler()
    if host.present_window then assert(host.present_window(window, options, native_tabs)) end
    if options.reopened_tab then
      local beside, before = options.application.closed_tabs:anchor(options.reopened_tab)
      if beside and window.move_cocoa_tab then window:move_cocoa_tab(beside.window, true, before) end
      options.reopened_tab = nil
    end
    if lifecycle then lifecycle:mark("window-show-requested") end

    if options.interaction_smoke then
      local function invoke(action)
        if host.invoke_product_action_smoke then
          assert(host.invoke_product_action_smoke(window, action))
        else
          assert(handle_native_product_action(action))
        end
      end
      local original_font_size = configuration.font_size
      local first = workspace:active_pane().id
      invoke("split-right")
      local second = workspace:active_pane().id
      assert(first ~= second and workspace:pane_count() == 2)
      invoke("split-down")
      assert(workspace:pane_count() == 3)
      invoke("focus-pane-up")
      assert(workspace:active_pane().id == second)
      invoke("focus-pane-left")
      assert(workspace:active_pane().id == first)
      invoke("resize-pane-right")
      assert(workspace:active_tab().root.ratio > 0.5)
      invoke("toggle-pane-zoom")
      assert(#pane_entries == 1 and state.columns == workspace_columns)
      invoke("toggle-pane-zoom")
      assert(#pane_entries == 3)
      invoke("equalize-splits")
      assert(workspace:active_tab().root.ratio == 0.5)
      -- Exercise cleanup after one real GPU renderer has been allocated, while
      -- every original pane and its font must remain available for presentation.
      local original_new, original_font, original_configuration = Renderer.new, font, configuration
      local before, snapshots = {}, {}
      local Snapshot = require("kiwi.terminal.snapshot")
      for id, pane in pairs(workspace.panes) do
        before[id] = pane.session.renderer
        snapshots[id] = Snapshot.encode(Terminal.state(pane.session.terminal))
      end
      local attempts = 0
      Renderer.new = function(...)
        attempts = attempts + 1
        if attempts == 2 then error("injected second-pane renderer allocation failure") end
        return original_new(...)
      end
      local failed_candidate = {}
      for key, value in pairs(configuration) do failed_candidate[key] = value end
      failed_candidate.font_size = original_font_size + 1
      local invoked, applied = pcall(apply_configuration, failed_candidate, configuration_path)
      Renderer.new = original_new
      assert(invoked and not applied and attempts == 2, "reload failure was not contained")
      assert(font == original_font and configuration == original_configuration)
      for id, pane in pairs(workspace.panes) do
        assert(pane.session.renderer == before[id], "rejected reload replaced a live renderer")
        assert(Snapshot.encode(Terminal.state(pane.session.terminal)) == snapshots[id], "rejected reload changed terminal state")
      end
      io.stdout:write("Kiwi configuration rollback smoke passed: second-pane GPU failure retained all live sessions.\n")
      invoke("increase-font-size")
      assert(configuration.font_size == original_font_size + 1)
      invoke("reset-font-size")
      assert(configuration.font_size == original_font_size)
      invoke("search")
      assert(state:search_view().editing)
      state:clear_search()
      invoke("close-pane")
      assert(workspace:pane_count() == 2)
      io.stdout:write("Kiwi interaction smoke passed: native actions changed live pane geometry, focus, font size, and search.\n")
    end
    if options.menu_smoke then
      assert(product_action_handler_enabled and host.invoke_product_action_smoke, "--menu-smoke needs the native product-action bridge")
      local tabs_before = native_tabs and options.application:window_count() or workspace:tab_count()
      local invoked, reason = host.invoke_product_action_smoke(window, "new-tab")
      assert(invoked, "native product-menu smoke could not invoke New Tab: " .. tostring(reason))
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before + 1, "native product-menu smoke did not create a tab through the host controller")
      options.application.menu_smoke_reported = true
    end
    if options.toolbar_smoke then
      assert(product_action_handler_enabled and host.invoke_toolbar_action_smoke, "--toolbar-smoke needs the native titlebar toolbar bridge")
      local tabs_before = native_tabs and options.application:window_count() or workspace:tab_count()
      local invoked, reason = host.invoke_toolbar_action_smoke(window, "new-tab")
      assert(invoked, "native toolbar smoke could not invoke New Tab: " .. tostring(reason))
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before + 1, "native toolbar smoke did not create a tab through the live workspace controller")
      options.application.toolbar_smoke_reported = true
    end
    if options.automation_smoke then
      assert(automation_action_handler_enabled and host.invoke_automation_action_smoke, "--automation-smoke needs the native Apple-event action bridge")
      local tabs_before = native_tabs and options.application:window_count() or workspace:tab_count()
      local invoked, reason = host.invoke_automation_action_smoke(window, "new-tab")
      assert(invoked, "native Apple-event smoke could not invoke New Tab: " .. tostring(reason))
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before + 1, "native Apple-event smoke did not create a tab through the live controller")
      options.application.automation_smoke_reported = true
    end
    if options.palette_smoke then
      assert(host.show_command_palette and host.invoke_command_palette_smoke, "--palette-smoke needs the native command-palette bridge")
      local tabs_before = native_tabs and options.application:window_count() or workspace:tab_count()
      local palette_modifiers = glfw.mod_super + glfw.mod_shift
      local palette_action = product_actions:lookup(string.byte("P"), palette_modifiers)
      assert(palette_action == "command-palette", "default palette shortcut is unavailable")
      local palette_handled = handle_product_action(palette_action)
      assert(palette_handled)
      local invoked, reason = host.invoke_command_palette_smoke(window)
      assert(invoked, "native command-palette smoke could not select its first action: " .. tostring(reason))
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before + 1, "native command-palette smoke did not create a tab through the live controller")
      options.application.palette_smoke_reported = true
    end

    local cwd_smoke_stage
    if options.cwd_smoke then
      assert(host.represented_directory_matches, "--cwd-smoke needs the native Cocoa proxy URL bridge")
      terminal:write("\27]7;file://localhost/private/tmp/kiwi-controller-smoke\7")
      cwd_smoke_stage = "local"
    end

    local pointer_pane_id, find_pointer
    local function pane_at_pixels(x, y)
      return workspace:pane_at(workspace_columns, workspace_rows,
        math.floor((x - inset) / font.cell_width), math.floor((y - inset_y) / font.cell_height))
    end

    local drop_preview
    if window.enable_pane_drag and not recorder then
      window:enable_pane_drag(options.controller_id, function(phase, source, pane_id, x, y)
        local scale = font.content_scale or 1
        x, y = x * scale, y * scale
        local pane = phase ~= "leave" and pane_at_pixels(x, y)
        if phase == "prepare" then
          if pane and not panel.view and not state.search.editing and not PaneLayout.divider_at(dividers, x, y, font, inset, inset_y) then
            return pane.id
          end
          return
        end
        local target
        if pane and not panel.view and not window:should_close() then
          local rect = pane_layouts[pane.id] and pane_layouts[pane.id].bounds
          if rect and source == options.controller_id then
            local origin = workspace.panes[pane_id]
            if origin and origin.tab_id == pane.tab_id and pane_id ~= pane.id then
              target = { rect = rect, swap = pane.id }
            end
          elseif rect and options.application:controller(source) then
            local horizontal = (x - rect.x) / rect.width - 0.5
            local vertical = (y - rect.y) / rect.height - 0.5
            local side = math.abs(horizontal) >= math.abs(vertical)
            local direction = side and "vertical" or "horizontal"
            local before = side and horizontal < 0 or not side and vertical < 0
            local placement = { source_pane_id = pane_id, target_pane_id = pane.id,
              direction = direction, before = before }
            if can_accept_split(placement) then
              local width = side and math.floor(rect.width / 2) or rect.width
              local height = side and rect.height or math.floor(rect.height / 2)
              target = { placement = placement, rect = {
                x = side and not before and rect.x + width or rect.x,
                y = not side and not before and rect.y + height or rect.y,
                width = width, height = height,
              } }
            end
          end
        end
        local previous = drop_preview and drop_preview.rect
        drop_preview = phase == "motion" and target or nil
        local current = drop_preview and drop_preview.rect
        if previous ~= current and (not previous or not current or previous.x ~= current.x
          or previous.y ~= current.y or previous.width ~= current.width or previous.height ~= current.height) then
          renderer:invalidate("terminal")
        end
        if not target then return end
        if phase == "drop" then
          if target.swap then
            if not workspace:swap_panes(pane_id, target.swap) then return end
            assert(refresh_workspace_layout())
            options.application:mark_layout_dirty()
          elseif not options.application:move_active_to_window(source, options.controller_id, target.placement) then
            return
          end
        end
        return 1
      end)
    end

    -- kitty drag-and-drop (OSC 72): a program that asked for drops gets drags
    -- over its pane; any other drop keeps the file-path paste below.
    if window.enable_drop_events and not recorder then
      local drag_pane_id
      local function send(pane, bytes)
        if bytes and pane.session.pty then pane.session.pty:enqueue(bytes) end
      end
      local function leave_drag()
        local previous = drag_pane_id and workspace.panes[drag_pane_id]
        drag_pane_id = nil
        if previous and previous.session.terminal then send(previous, previous.session.terminal:drag_drop():leave()) end
      end
      window:enable_drop_events(function(kind, x, y, operations, mimes)
        if kind == "leave" then leave_drag(); return 0 end
        local scale = font.content_scale or 1
        local pixel_x, pixel_y = x * scale, y * scale
        local pane = not panel.view and not panel.rewound and pane_at_pixels(pixel_x, pixel_y) or nil
        local placement = pane and pane_layouts[pane.id] and pane_layouts[pane.id].viewport
        local session_terminal = pane and pane.session.terminal
        if drag_pane_id and (pane == nil or pane.id ~= drag_pane_id) then leave_drag() end
        if not placement or not session_terminal or not session_terminal:accepts_drops() then return nil end
        local local_x = math.max(0, math.floor(pixel_x - placement.x))
        local local_y = math.max(0, math.floor(pixel_y - placement.y))
        local cell_x, cell_y = math.floor(local_x / font.cell_width), math.floor(local_y / font.cell_height)
        local dnd = session_terminal:drag_drop()
        if kind == "move" then
          local bytes, operation = dnd:move(cell_x, cell_y, local_x, local_y, operations, mimes)
          drag_pane_id = pane.id
          send(pane, bytes)
          return operation or 0
        end
        drag_pane_id = nil
        local bytes, operation = dnd:drop_at(cell_x, cell_y, local_x, local_y, operations, mimes,
          function(mime, maximum) return window:drop_read(mime, maximum) end)
        send(pane, bytes)
        if workspace:active_pane().id ~= pane.id then activate_pane(pane.id) end
        return operation or 0
      end)
    end

    local function pointer_pane(event)
      local pane
      local scale = font.content_scale or 1
      if (event.kind == "button" and event.action == "press") or event.kind == "wheel" then
        pane = pane_at_pixels(event.x * scale, event.y * scale)
        if pane then
          if event.kind == "button" then pointer_pane_id = pane.id end
          if workspace:active_pane().id ~= pane.id then activate_pane(pane.id) end
        end
      elseif pointer_pane_id then
        pane = workspace.panes[pointer_pane_id]
      else
        pane = pane_at_pixels(event.x * scale, event.y * scale)
      end
      local placement = pane and pane_layouts[pane.id] and pane_layouts[pane.id].viewport
      if pane == nil or placement == nil then return nil end
      event.x = event.x - placement.x / scale
      event.y = event.y - placement.y / scale
      local pixel_width, pixel_height = placement.width, placement.height
      event.pixel_x = math.max(1, math.min(pixel_width, math.floor(event.x * scale) + 1))
      event.pixel_y = math.max(1, math.min(pixel_height, math.floor(event.y * scale) + 1))
      event.pixel_width = pixel_width
      event.pixel_height = pixel_height
      return pane
    end

    local function pane_rectangles()
      local rectangles, color = {}, configuration.foreground
      local stroke = math.max(1, math.floor((font.content_scale or 1) + 0.5))
      local function add(x, y, width, height, opacity)
        rectangles[#rectangles + 1] = { x = x, y = y, width = width, height = height, color = color, opacity = opacity }
      end
      if #dividers > 0 then
        local active = workspace:active_pane()
        local bounds = active and pane_layouts[active.id] and pane_layouts[active.id].bounds
        if bounds then add(bounds.x, bounds.y - stroke, bounds.width, stroke, 0.38) end
      end
      if not native_chrome then
        for _, split in ipairs(dividers) do
          local cell = split.vertical and font.cell_width or font.cell_height
          local cross_cell = split.vertical and font.cell_height or font.cell_width
          local at = (split.vertical and inset or inset_y) + split.at * cell
          local from = (split.vertical and inset_y or inset) + split.from * cross_cell
          local extent = (split.to - split.from) * cross_cell
          local opacity = hover_divider and hover_divider.node == split.node and 0.45 or 0.20
          if split.vertical then add(at, from, stroke, extent, opacity)
          else add(from, at, extent, stroke, opacity) end
        end
      end
      local target = pane_gesture and pane_gesture.target and pane_layouts[pane_gesture.target]
      if target then
        local r = target.bounds
        add(r.x, r.y, r.width, stroke, 0.75)
        add(r.x, r.y + r.height - stroke, r.width, stroke, 0.75)
        add(r.x, r.y, stroke, r.height, 0.75)
        add(r.x + r.width - stroke, r.y, stroke, r.height, 0.75)
      end
      if drop_preview then
        local r = drop_preview.rect
        add(r.x, r.y, r.width, r.height, 0.22)
      end
      local divider = pane_gesture and pane_gesture.divider
      if divider then
        local cell = divider.vertical and font.cell_width or font.cell_height
        local cross_cell = divider.vertical and font.cell_height or font.cell_width
        local at = (divider.vertical and inset or inset_y) + math.floor((divider.origin + divider.size * pane_gesture.ratio) * cell)
        local from = (divider.vertical and inset_y or inset) + divider.from * cross_cell
        local extent = (divider.to - divider.from) * cross_cell
        if divider.vertical then add(at, from, stroke, extent, 0.75)
        else add(from, at, extent, stroke, 0.75) end
      end
      return rectangles
    end

    local function route_pane_gesture(event)
      local scale = font.content_scale or 1
      local x, y = event.x * scale, event.y * scale
      local left = event.kind == "button" and event.button == 0
      if left and event.action == "press" then consume_pane_release = false end
      if left and event.action == "release" and consume_pane_release then
        consume_pane_release = false
        return true
      end
      if left and event.action == "press" then consume_pane_release = false end
      if pane_gesture then
        if event.kind ~= "motion" and not (left and event.action == "release") then return true end
        local divider = pane_gesture.divider
        if divider and (pane_gesture.moved or math.abs((divider.vertical and x or y) - pane_gesture.origin) >= 2 * scale) then
          local axis, cell = divider.vertical and x or y, divider.vertical and font.cell_width or font.cell_height
          local padding = divider.vertical and inset or inset_y
          pane_gesture.ratio = math.max(0.1, math.min(0.9, ((axis - padding) / cell - divider.origin) / divider.size))
          pane_gesture.moved = true
        elseif not divider then
          local target = pane_at_pixels(x, y)
          pane_gesture.target = target and target.id ~= pane_gesture.source and target.id or nil
        end
        if left then
          local gesture = pane_gesture
          pane_gesture = nil
          if divider then divider.node.ratio = gesture.ratio
          elseif gesture.target then workspace:swap_panes(gesture.source, gesture.target) end
          assert(refresh_workspace_layout())
          options.application:mark_layout_dirty()
        end
        renderer:invalidate("terminal")
        return true
      end
      local divider = not pointer_pane_id and PaneLayout.divider_at(dividers, x, y, font, inset, inset_y)
      if event.kind == "motion" and ((hover_divider and hover_divider.node) ~= (divider and divider.node)) then
        hover_divider = divider
        sync_pointer_shape()
        renderer:invalidate("terminal")
      end
      if left and event.action == "press" and divider then
        pane_gesture = { divider = divider, ratio = divider.node.ratio, origin = divider.vertical and x or y }
        return true
      end
      local modifier = bit.bor(glfw.mod_alt, glfw.mod_super)
      if left and event.action == "press" and bit.band(event.modifiers or 0, modifier) == modifier then
        local pane = pane_at_pixels(x, y)
        if pane and window.enable_pane_drag and not recorder then consume_pane_release = true; return true end
        if pane and #dividers > 0 then pane_gesture = { source = pane.id }; return true end
      end
      return false
    end

    local function workspace_chrome_action(kind, id, action, x, y)
      if action == 5 then
        return zoom_from_wheel({ delta = x, precise_points = y ~= 0 and x or nil, modifiers = zoom_modifier })
      end
      if kind == native_chrome.scrollbar then
        if not pane_layouts[id] then return false end
        if workspace:active_pane().id ~= id then activate_pane(id) end
        scrollback_wheel:reset()
        local offset = state:view_history_size() - math.floor(x + 0.5)
        if state:scroll_history(offset - state:view_offset()) then renderer:invalidate("terminal") end
      elseif kind == native_chrome.map then
        if not pane_layouts[id] then return false end
        if workspace:active_pane().id ~= id then activate_pane(id) end
        scrollback_wheel:reset()
        if state:reveal_command(x) then renderer:invalidate("terminal") end
      elseif kind == native_chrome.hint then
        for _, label in ipairs(state.hints:labels(state)) do
          if label.index == id then
            state.hints.prefix, state.hints.selected = label.code, id
            state.hints:changed()
            renderer:invalidate("terminal")
            break
          end
        end
      elseif action == 4 then
        if pane_gesture and pane_gesture.divider then
          pane_gesture = nil
          renderer:invalidate("terminal")
        end
      else
        local event = { x = x, y = y, modifiers = 0 }
        if action == 2 then event.kind = "motion"
        else event.kind, event.button, event.action = "button", 0, action == 1 and "press" or "release" end
        return route_pane_gesture(event)
      end
      return true
    end

    local function claim_workspace_key(key, action, modifiers)
      if not handle_workspace_key(key, action, modifiers) then return nil end
      modal_input:claim(key)
      options.application:mark_layout_dirty()
      return { handled = true, suppress_text = true }
    end

    if window.set_drop_handler then
      -- Dropped files become escaped paths in the active pane, pasted like any other text.
      window:set_drop_handler(function(paths)
        if panel.view or panel.rewound or state.vi.active or state.hints.active then return end
        local text = require("kiwi.input.dropped_paths").text(paths)
        if text == nil then return end
        if state.modes.bracketed_paste then text = "\27[200~" .. text .. "\27[201~" end
        panel.type_input(text)
      end)
    end
    window:set_input_handlers(function(codepoints, key_event)
      if panel.view or panel.rewound and not state.search.editing then
        handle_committed_text(Keyboard.text_sequence(codepoints, {}))
        return
      end
      local captured, status = ModalInput.text(state, codepoints, clipboard, hyperlink)
      if captured then
        apply_commit("")
        if status and status ~= "query" then io.stderr:write("Kiwi search: ", status, "\n") end
        renderer:invalidate("search")
        return
      end
      if key_event then
        apply_commit("")
        local encoded = Keyboard.key(key_event.key, key_event.action, key_event.modifiers, state.modes, glfw, {
          associated_text = codepoints,
          unicode_key = key_event.variants and key_event.variants.unicode_key,
          layout_key = key_event.variants and key_event.variants.layout_key,
          shifted_key = key_event.variants and key_event.variants.shifted_key,
          base_key = key_event.variants and key_event.variants.base_key,
        })
        if encoded and encoded.bytes then panel.type_input(encoded.bytes, key_event.key, key_event.action) end
        return
      end
      local text = Keyboard.text_sequence(codepoints, ModalInput.encoding_modes(state))
      handle_committed_text(text)
    end, function(key, action, modifiers, variants)
      panel.peek_key(key, action)
      if pane_gesture and key == glfw.key_escape then
        if action == glfw.press then pane_gesture, consume_pane_release = nil, true; renderer:invalidate("terminal") end
        return { handled = true, suppress_text = true }
      end
      if panel.view then
        if panel.view.native then return { handled = true, suppress_text = true } end
        if action == glfw.press or action == glfw.repeat_action then
          if panel.view.native_rows and key == string.byte("F")
            and bit.band(modifiers, bit.bor(glfw.mod_control, glfw.mod_super)) ~= 0 then
            panel.view:begin_output_search()
            window:focus_output_bar(true)
            return { handled = true, suppress_text = true }
          end
          local result, region_id = panel.view:key(key, modifiers, glfw, clipboard)
          if result == "close" then panel.dismiss()
          elseif result == "open-block" and action == glfw.press then
            local opened, reason = panel.open("page-command-output", region_id)
            if not opened then panel.view.status, panel.view.dirty = reason, true end
          elseif (result == "insert" or result == "run") and action == glfw.press then
            local bytes, reason = panel.view:submission(state, panel.prompt, pty:is_foreground(), result == "run")
            if bytes then panel.close(); enqueue_input(bytes)
            else panel.view.status, panel.view.dirty = reason, true end
          elseif result == "act" then
            if action == glfw.press then panel.act(region_id) end
            return { handled = true, suppress_text = true } -- the letter must not follow the command into the shell
          end
        end
        local suppress_text = key < 32 or key >= 256 or bit.band(modifiers, bit.bor(glfw.mod_control, glfw.mod_super)) ~= 0
        return { handled = true, suppress_text = suppress_text }
      end
      local workspace_key = claim_workspace_key(key, action, modifiers)
      if workspace_key then return workspace_key end
      local rewound_key = panel.rewound and panel.rewound_key(key, action, modifiers)
      if rewound_key then return rewound_key end
      local search_key = handle_search_key(key, action, modifiers)
      if search_key then renderer:invalidate("search"); return search_key end
      if Keyboard.should_defer_text(key, action, modifiers, state.modes, glfw, variants) then
        return { handled = true, defer_text = true }
      end
      local encoded = Keyboard.key(key, action, modifiers, state.modes, glfw, variants)
      if not encoded then
        return nil
      end
      if encoded.local_action == "scroll_up" then
        if state:scroll_history(math.max(1, state.rows - 1)) then renderer:invalidate("terminal") end
      elseif encoded.local_action == "scroll_down" then
        if state:scroll_history(-math.max(1, state.rows - 1)) then renderer:invalidate("terminal") end
      elseif encoded.local_action and encoded.local_action:match("^region_") then
        local direction, role = encoded.local_action:match("^region_([^_]+)_([^_]+)$")
        local _, status = state:navigate_command_region(role, direction == "next" and "forward" or "backward")
        report_region_status(status)
        renderer:invalidate("terminal")
      elseif encoded.local_action == "copy" then
        local copied, status = clipboard:copy(state)
        if not copied then report_clipboard_failure("copy", status) end
      elseif encoded.local_action == "paste" then
        if state.modes.clipboard_paste_events then modal_input:claim(key) end
        local pasted, status = Interaction.terminal("paste", state, clipboard, enqueue_input, nil, panel.paste_event, confirm_paste)
        if not pasted and status ~= "empty" and status ~= "cancelled" then report_clipboard_failure("paste", status) end
      elseif encoded.local_action == "search_begin" then
        state:search_begin("forward")
        renderer:invalidate("search")
      elseif encoded.local_action == "search_next" or encoded.local_action == "search_previous" then
        local direction = encoded.local_action == "search_next" and "forward" or "backward"
        local _, status
        local search = state:search_view()
        if search.editing and search.visible then
          _, status = state:search_submit(direction)
        else
          _, status = state:search_navigate(direction)
        end
        report_search_status(status)
        renderer:invalidate("search")
      elseif encoded.local_action == "open_hyperlink" then
        local opened, status = hyperlink:activate(state:hyperlink_at_cursor())
        if not opened then report_hyperlink_failure(status) end
      elseif encoded.bytes then
        panel.type_input(encoded.bytes, key, action)
      end
      return { handled = true, suppress_text = encoded.suppress_text }
    end, function(event)
      if event.kind ~= "motion" or panel.view then panel.peek:cancel() end
      if event.kind == "wheel" and zoom_from_wheel(event) then return end
      scrollback_wheel.scale(event)
      if panel.view then
        if panel.view.native then return end
        local active = workspace:active_pane()
        local placement = active and pane_layouts[active.id]
        if not placement then return end
        local viewport = placement.viewport
        local scale = font.content_scale or 1
        local column = math.floor((event.x * scale - viewport.x) / font.cell_width)
        local row = math.floor((event.y * scale - viewport.y) / font.cell_height)
        if event.kind == "button" and event.button == 0 and event.action == "press" then
          if row >= 0 and row < placement.rows and column >= 0 and column < placement.columns then
            if panel.view.native_rows then window:focus_output_bar(false)
            elseif panel.view:pointer(row, column, event) == "enter" then panel.act("enter") end
          else panel.close() end
        elseif event.kind == "wheel" then
          panel.view:scroll_wheel(event)
        end
        return
      end
      if find_pointer and event.kind == "button" and event.button == 0 and event.action == "release" then
        find_pointer = nil
        return
      end
      if find.viewport and event.kind == "button" and event.button == 0 and event.action == "press" then
        local scale = font.content_scale or 1
        local x, y = event.x * scale, event.y * scale
        if PaneLayout.contains(find.viewport, x, y) then
          x, y = x - find.viewport.x, y - find.viewport.y
          local action = FindBar.action(find.model.columns, math.floor(y / font.cell_height), math.floor(x / font.cell_width))
          find.action(action == "mode" and "filter" or action)
          find_pointer = true
          return
        end
      end
      if route_pane_gesture(event) then return end
      local pane = pointer_pane(event)
      if pane == nil or pointer_pane_id or panel.rewound then panel.peek:cancel()
      else panel.peek:pointer(event, pane.session, pane_layouts[pane.id].viewport, font, window:time(), glfw.mod_super) end
      if pane == nil then return end
      if panel.rewound then
        if event.kind == "wheel" then return panel.rewound:scroll(event.precise_points or (event.delta or 0) * 20) end
        panel.rewound:map_pointer(event, pane_layouts[pane.id].viewport, font)
      end
      if host.show_context_menu and require("kiwi.app.context_menu").requested(event, state.modes.mouse_tracking, glfw) then
        pointer_pane_id = nil
        local selection = state:selection_view()
        local column, row = SelectionPointer.cell_position(event.x, event.y, font.content_scale or 1, font.cell_width, font.cell_height, state.columns, state.rows)
        local command, link = panel.commands:at(row), panel.link_at(row, column)
        local items = require("kiwi.app.context_menu").items(selection.active and selection.visible and not selection.empty, command, link)
        if options.application.scripting then options.application.scripting:menu(items) end
        local chosen = host.show_context_menu(window, items)
        panel.commands.target, panel.link_target = command, link
        if chosen then handle_native_product_action(chosen) end
        panel.commands.target, panel.link_target = nil, nil
        return
      end
      event.selection_column, event.selection_row = SelectionPointer.cell_position(event.x, event.y, font.content_scale or 1, font.cell_width, font.cell_height, state.columns, state.rows)
      event.column = event.selection_column + 1
      event.row = event.selection_row + 1
      if ModalInput.pointer(state, event) then
        renderer:invalidate("selection")
        if event.kind == "button" and event.action == "release" then pointer_pane_id = nil end
        return
      end
      if not panel.rewound and panel.widgets:handle(pane, event) then
        if event.kind == "button" and event.action == "release" then pointer_pane_id = nil end
        return
      end
      if event.kind == "button" and event.button == 0 and event.action == "press" and state.modes.mouse_tracking == "none"
        and bit.band(event.modifiers or 0, glfw.mod_super + glfw.mod_shift) == glfw.mod_super + glfw.mod_shift then
        local link = panel.link_at(event.selection_row, event.selection_column)
        if link then
          local opened, reason = options.application:preview():open_text(options.controller_id, link, panel.directory())
          if not opened and window.notice then window:notice(reason) end
          pointer_pane_id = nil
          return
        end
      end
      local scrollbar_handled, scrollbar_changed = scrollback_wheel.scrollbar_pointer:handle(event, state, renderer:scrollbar_descriptor(state))
      if scrollbar_changed then renderer:invalidate("scrollbar") end
      if not scrollbar_handled and (event.kind == "button" or event.kind == "motion") and state.history_fraction then
        local view = renderer.scroll_view
        local scale = font.content_scale or 1
        local shift = view and (1 - view.scroll_row_shift) * font.cell_height or 0
        local adjusted_y = event.y - shift / scale
        if adjusted_y < 0 and (event.kind == "button" or selection_pointer.drag ~= nil) then
          -- The clipped upper row is outside the integer selection viewport.
          -- Bring it into the grid before handing off the selection gesture.
          if state:scroll_history(1) then renderer:invalidate("terminal") end
          adjusted_y = adjusted_y + font.cell_height / scale
        end
        event.selection_column, event.selection_row = SelectionPointer.cell_position(event.x, adjusted_y,
          scale, font.cell_width, font.cell_height, state.columns, state.rows)
        event.column, event.row = event.selection_column + 1, event.selection_row + 1
      end
      if panel.commands:hover(event.selection_row, event.selection_column) then sync_pointer_shape() end
      local row_points = font.cell_height / (font.content_scale or 1)
      event.overshoot = event.y < 0 and math.floor(event.y / row_points)
        or event.y >= state.rows * row_points and math.floor(event.y / row_points) - state.rows + 1 or 0
      local hyperlink_handled, hyperlink_opened, hyperlink_status = false, false, nil
      if not scrollbar_handled then hyperlink_handled, hyperlink_opened, hyperlink_status = hyperlink_pointer:handle(event, state, state.modes) end
      if hyperlink_handled and not hyperlink_opened then report_hyperlink_failure(hyperlink_status) end
      local selection_handled, selection_changed = false, false
      if not scrollbar_handled and not hyperlink_handled then selection_handled, selection_changed = selection_pointer:handle(event, state, state.modes, configuration.mouse_shift_capture) end
      if selection_changed then renderer:invalidate("selection") end
      if selection_pointer.clicked then
        selection_pointer.clicked = nil
        if bit.band(event.modifiers or 0, 0x000f) == 0 and panel.commands:click(event.selection_row, event.selection_column) then
          renderer:invalidate("terminal")
        elseif configuration.cursor_click_to_move and bit.band(event.modifiers or 0, 0x000f) == 0 and pty:is_foreground() then
          local bytes, times = PromptClick.bytes(state, event.selection_row, event.selection_column)
          if bytes then enqueue_input(bytes:rep(times or 1)) end
        end
      end
      if selection_handled and configuration.copy_on_select and event.kind == "button" and event.action == "release" then
        local shown = state:selection_view()
        if shown.active and not shown.empty then
          local copied, status = clipboard:copy(state)
          if not copied then report_clipboard_failure("copy", status) end
        end
      end
      local encoded
      if not scrollbar_handled and not hyperlink_handled and not selection_handled and event.kind == "button" then
        encoded = mouse:button(event, state:input_modes())
      elseif not scrollbar_handled and not hyperlink_handled and not selection_handled and event.kind == "motion" then
        encoded = mouse:motion(event, state:input_modes())
      elseif not scrollbar_handled and not hyperlink_handled and not selection_handled and event.kind == "wheel" then
        local modes = state:input_modes()
        local cell_points = font.cell_height / (font.content_scale or 1)
        local precise = scrollback_wheel.precise_delta(event, modes, cell_points)
        if precise ~= nil and state.columns * (state.rows + 1) <= renderer.capacity then
          scrollback_wheel:reset()
          if state:scroll_history_precisely(precise) then renderer:invalidate("terminal") end
        else
          local history_lines = scrollback_wheel:consume(event, modes, cell_points, state:view_offset(), state:view_history_size())
          if history_lines ~= nil then
            if state:scroll_history(history_lines) then renderer:invalidate("terminal") end
            if state.history_offset == 0 or state:view_offset() == state:view_history_size() then scrollback_wheel:reset() end
          else
            encoded = mouse:wheel(event, modes)
          end
        end
      end
      if encoded then enqueue_input(encoded) end
      if event.kind == "button" and event.action == "release" then pointer_pane_id = nil end
    end, function(focused)
      -- Hosts that can say whether the window is active report window focus
      -- from that in the loop; terminal focus can lag it for a new window.
      if not window.is_active then report_window_focus(focused) end
      window_focused = focused
      if not focused then
        panel.peek:cancel()
        terminal:cancel_paste_event()
        if pane_gesture then consume_pane_release = true end
        pane_gesture, hover_divider, pointer_pane_id, find_pointer = nil, nil, nil, nil
        panel.widgets:leave()
        last_pointer_shape = false
        sync_pointer_shape()
        if window.is_active then product_actions:reset_sequence() else product_actions:exit_mode() end
        selection_pointer:reset()
        scrollback_wheel:reset()
        zoom_wheel:reset()
        scrollback_wheel.scrollbar_pointer:reset()
        local composing = state.ime_preedit ~= nil
        state.ime_preedit = nil
        if panel.view and panel.view.model then panel.view.model.ime_preedit = nil end
        if find.model then find.model.ime_preedit = nil; find.renderer:invalidate("terminal") end
        composition:leave()
        -- Hidden, the quick terminal keeps this frame for its next showing.
        if renderer and (composing or not options.quick_terminal) then renderer:invalidate("terminal") end
      else
        composition:enter()
      end
      local encoded = mouse:focus(focused, Terminal.state(terminal):input_modes())
      if encoded and panel.rewound then pty:enqueue(encoded) elseif encoded then enqueue_input(encoded) end
    end)
    -- Command alone looks at what the pointer already rests on; any other key puts the peek away.
    function panel.peek_key(key, action)
      panel.peek:cancel()
      if panel.view or action ~= glfw.press or key ~= glfw.key_left_super and key ~= glfw.key_right_super then return end
      local x, y = window:cursor_position()
      local scale = font.content_scale or 1
      local pane = pane_at_pixels(x * scale, y * scale)
      local viewport = pane and pane_layouts[pane.id] and pane_layouts[pane.id].viewport
      if not viewport then return end
      panel.peek:pointer({ kind = "motion", x = x - viewport.x / scale, y = y - viewport.y / scale, modifiers = glfw.mod_super, still = true },
        pane.session, viewport, font, window:time(), glfw.mod_super)
    end
    window.on_pre_key = function(key, modifiers, action)
      panel.peek_key(key, action or glfw.press)
      if not panel.view then return claim_workspace_key(key, action or glfw.press, modifiers) end
    end
    if host.enable_text_input then
      local enabled, reason = host.enable_text_input(window, apply_preedit, function(text)
        local committed = apply_commit(text)
        local codepoints = codepoints_from_utf8(committed)
        handle_committed_text(codepoints and Keyboard.text_sequence(codepoints, panel.view and {} or ModalInput.encoding_modes(state)) or nil)
      end)
      if not enabled then io.stderr:write("Kiwi IME: unavailable: ", reason, "\n") end
      if host.set_option_as_alt then host.set_option_as_alt(window, configuration.macos_option_as_alt) end
    end
    local function sync_text_input_caret()
      local pane = workspace:active_pane()
      local layout = pane and pane_layouts[pane.id]
      if layout == nil or panel.rewound and not state.search.editing then return end
      local scale = font.content_scale or 1
      if find.viewport and not panel.view and state.search.editing and host.set_text_input_caret then
        local caret = find.model.cursor
        host.set_text_input_caret(window, (find.viewport.x + caret.column * font.cell_width) / scale,
          (find.viewport.y + caret.row * font.cell_height) / scale,
          math.max(1, font.cell_width / scale), math.max(1, font.cell_height / scale))
        return
      end
      local cursor = panel.view and panel.view.model and panel.view.model.cursor or state.cursor
      if not host.set_text_input_caret then return end
      host.set_text_input_caret(window,
        (layout.viewport.x + cursor.column * font.cell_width) / scale,
        (layout.viewport.y + cursor.row * font.cell_height) / scale,
        math.max(1, font.cell_width / scale),
        math.max(1, font.cell_height / scale)
      )
    end
    if transfer_confirmation_pending then
      if options.session_move_smoke then
        assert(options.moved_session.session_move_smoke_source_id == options.transfer_source_id, "session-move smoke lost the transferred session identity")
        assert(options.moved_session.pty == pty, "session-move smoke replaced the transferred PTY")
        assert(host.live_count() == 2, "session-move smoke did not retain both native windows during handoff")
        options.application.session_move_smoke_reported = true
      end
      assert(options.application:confirm_transfer(options.controller_id))
    end
    if options.multi_window_smoke_requester then
      assert(handle_workspace_key(string.byte("N"), glfw.press, glfw.mod_control + glfw.mod_shift))
    end
    if options.session_move_smoke_requester then
      assert(handle_workspace_key(string.byte("M"), glfw.press, glfw.mod_control + glfw.mod_shift))
    end
    if options.key_sequence_smoke then
      local tabs_before = native_tabs and options.application:window_count() or workspace:tab_count()
      assert(handle_workspace_key(string.byte("A"), glfw.press, glfw.mod_control), "key-sequence smoke did not consume the configured prefix")
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before, "key-sequence smoke ran an action before the sequence completed")
      assert(not handle_workspace_key(string.byte("A"), glfw.release, glfw.mod_control), "key-sequence smoke treated a key release as a workspace action")
      assert(handle_workspace_key(string.byte("N"), glfw.press, 0), "key-sequence smoke did not complete the configured sequence")
      assert((native_tabs and options.application:window_count() or workspace:tab_count()) == tabs_before + 1, "key-sequence smoke did not create a tab through the live controller")
      options.application.key_sequence_smoke_reported = true
    end

    local child_label = options.moved_session and "moved-session" or options.command and options.command[1] or Pty.default_command()[1]
    io.stdout:write(string.format("Kiwi M2: Unicode=17.0 TERM=xterm-kiwi child=%s grid=%dx%d primary=%s\n", child_label, columns, rows, font.font_path))
    if options.session_move_smoke and options.application.session_move_smoke_reported then
      io.stdout:write("Kiwi session-move smoke passed: one live PTY moved between native windows in this application process.\n")
    end
    if options.menu_smoke and options.application.menu_smoke_reported then
      io.stdout:write("Kiwi native product-menu smoke passed: New Tab reached the host tab controller through the native menu bridge.\n")
    end
    if options.toolbar_smoke and options.application.toolbar_smoke_reported then
      io.stdout:write("Kiwi native titlebar-toolbar smoke passed: New Tab reached the host tab controller through an AppKit toolbar item.\n")
    end
    if options.palette_smoke and options.application.palette_smoke_reported then
      io.stdout:write("Kiwi native command-palette smoke passed: a searchable palette selected New Tab through the host tab controller.\n")
    end
    if options.automation_smoke and options.application.automation_smoke_reported then
      io.stdout:write("Kiwi native Apple-event smoke passed: a bounded New Tab command reached the host tab controller.\n")
    end
    if options.key_sequence_smoke and options.application.key_sequence_smoke_reported then
      io.stdout:write("Kiwi key-sequence smoke passed: a press/release prefix created a tab through the host tab controller.\n")
    end
    if options.command_tools_smoke then
      terminal:write("\27]133;A\7\27]133;B\7\27]133;C\7PAGER-READY\r\nINFO\r\nPAGER-READY AGAIN\27]133;D;0\7")
      assert(handle_product_action("browse-command-blocks"))
      assert(panel.view and panel.view.result.rows[1][3]:find("PAGER-READY", 1, true))
      panel.smoke = "blocks"
    end
    local display_timing = window.cocoa_display_timing and window:cocoa_display_timing() or nil
    local frame_pacer = require("kiwi.app.frame_pacer").from_refresh(display_timing
      and (display_timing.maximum_hz > 0 and display_timing.maximum_hz or display_timing.mode_hz) or nil)
    while not close_requested() do
      if window.is_active then report_window_focus(window:is_active()) end
      if panel.closed_panes and panel.closed_panes:count() > 0 then panel.closed_panes:expire() end
      local now = window:time()
      if max_seconds > 0 and now - started_at >= max_seconds then break end
      local shown = panel.entries()
      local deadline = compositor:next_render_deadline(shown)
      if compositor:can_present(shown) and compositor:needs_render(shown, now) then
        deadline = window.resized and now or frame_pacer:earliest(now)
      end
      local budget_exhausted = output_service.pending
      local watched_ptys, pending_navigation = {}, {}
      local clipboard_wait = math.huge
      for _, pane in pairs(workspace.panes) do
        watched_ptys[#watched_ptys + 1] = pane.session.pty
        clipboard_wait = math.min(clipboard_wait, pane.session.terminal:clipboard_wait(now))
        if Terminal.state(pane.session.terminal):navigation_pending() then pending_navigation[#pending_navigation + 1] = pane.session end
        if pane.session.pty.read_budget_exhausted then budget_exhausted = true end
      end
      if configuration.live_config_reload and configuration_watch then
        watched_ptys[#watched_ptys + 1] = configuration_watch
      end
      local picker_wait = panel.session_picker and panel.session_picker:watch(watched_ptys, now) or math.huge
      if window.watch_ptys then window:watch_ptys(watched_ptys) end
      if selection_pointer:scroll(state, now) then renderer:invalidate("terminal") end
      local requested_wait = PollSchedule.timeout(now, deadline, budget_exhausted, window.minimized)
      requested_wait = math.min(requested_wait, selection_pointer:scroll_wait(now))
      requested_wait = math.min(requested_wait, PollSchedule.child_timeout(watched_ptys, window.minimized))
      requested_wait = math.min(requested_wait, clipboard_wait, panel.rewound and panel.rewound:wait() or math.huge)
      requested_wait = math.min(requested_wait, picker_wait, options.application.closed_tabs:expire(now))
      requested_wait = math.min(requested_wait, math.max(0, (panel.command_timer.due or math.huge) - now), math.max(0, (panel.peek.due or math.huge) - now), math.max(0, (panel.mascot and panel.mascot.due or math.huge) - now),
        native_chrome and math.max(0, (native_chrome.map_due or math.huge) - now) or math.huge)
      if panel.ambient_due then requested_wait = math.min(requested_wait, math.max(0.05, panel.ambient_due - os.time())) end
      -- A program can start or stop hiding input just after its output, and nothing reports it.
      if panel.reading_secret then requested_wait = math.min(requested_wait, 0.25)
      elseif panel.secret_check_at then requested_wait = math.min(requested_wait, math.max(0, panel.secret_check_at - now)) end
      if max_seconds > 0 then requested_wait = math.min(requested_wait, math.max(0, started_at + max_seconds - now)) end
      if soak then requested_wait = math.min(requested_wait, math.max(0, soak:next_deadline(now) - now)) end
      if not window.minimized then
        for _, entry in ipairs(pane_entries) do
          local shader_deadline = entry.renderer:next_shader_reload_deadline()
          if shader_deadline then requested_wait = math.min(requested_wait, math.max(0, shader_deadline - now)) end
        end
      end
      if configuration.live_config_reload and configuration_status.deadline then
        requested_wait = math.min(requested_wait, math.max(0, configuration_status.deadline - now))
      end
      if #pending_navigation > 0 and not window.minimized then requested_wait = math.min(requested_wait, 0.001) end
      local power_wait_started = power and window:time() or nil
      local power_wait_state = power and (window.minimized and "minimized" or compositor:needs_render(pane_entries, now) and "active" or "idle") or nil
      host.await_events(options.application, window, requested_wait)
      while pending_transfer and not window:should_close() do
        host.await_events(options.application, window, 0)
      end
      if close_requested() then break end
      if host.take_notification_click and host.take_notification_click(window) then
        if notified_pane_id and workspace.panes[notified_pane_id] and workspace:active_pane().id ~= notified_pane_id then
          activate_pane(notified_pane_id)
        end
        notified_pane_id = nil
      end
      if panel.session_picker then panel.session_picker:step(window:time()) end
      capture_geometry_change()
      local window_visible = not window.minimized and last_tab_selected ~= false
      for _, pane in pairs(workspace.panes) do
        Terminal.state(pane.session.terminal):set_view_visibility(window_visible and pane_layouts[pane.id] ~= nil)
      end
      if options.multi_window_smoke and not options.application.multi_window_smoke_reported then
        assert(host.live_count() == 2, "same-process multi-window smoke did not retain two native windows")
        options.application.multi_window_smoke_reported = true
        io.stdout:write("Kiwi same-process multi-window smoke passed: two native window controllers share this application process.\n")
      end
      now = window:time()
      if configuration.live_config_reload and configuration_watch then
        local watched, changed = pcall(configuration_watch.take_changes, configuration_watch)
        if watched then
          configuration_status:observe(changed, now)
          if configuration_status:ready(now) then configuration_reload_requested = true end
        else
          configuration_watch = nil
          configuration_status:set_error(changed)
          io.stderr:write("Kiwi automatic configuration reload unavailable: ", tostring(changed), "\n")
        end
      end
      local observed_appearance = host.system_appearance and host.system_appearance(window) or nil
      if configuration.ambient_mode then system_appearance = observed_appearance or system_appearance
      elseif configuration.theme_mode == "system" and observed_appearance ~= nil and observed_appearance ~= system_appearance then
        system_appearance = observed_appearance
        configuration_reload_requested = true
      end
      panel.step_ambient(system_appearance)
      if window.reduce_transparency and window.reduce_transparency() ~= configuration.solid and panel.solid_asked ~= window.reduce_transparency() then
        panel.solid_asked, configuration_reload_requested = window.reduce_transparency(), true
      end
      if window.steady_cursor and window.steady_cursor() ~= (panel.steady_cursor or false) then -- Prefer non-blinking cursor
        panel.steady_cursor = window.steady_cursor()
        require("kiwi.tuning").steady_cursor = panel.steady_cursor
        for _, entry in ipairs(panel.entries()) do entry.renderer:invalidate("terminal") end
      end
      if configuration_reload_requested then
        configuration_reload_requested = false
        configuration_status:acknowledge()
        local loaded, reloaded_or_error, path = pcall(configuration_source.load)
        if not loaded then
          configuration_status:set_error(reloaded_or_error)
          if options.application.settings_rejected then options.application:settings_rejected(reloaded_or_error) end
          require("kiwi.diagnostics.log").event("config", "reload-rejected", { stage = "read" })
          io.stderr:write("Kiwi configuration reload rejected: ", tostring(reloaded_or_error), "\n")
        else
          local applied_ok, applied, reason = pcall(apply_configuration, reloaded_or_error, path)
          if not applied_ok or not applied then
            configuration_status:set_error(applied_ok and reason or applied)
            if options.application.settings_rejected then options.application:settings_rejected(applied_ok and reason or applied) end
            require("kiwi.diagnostics.log").event("config", "reload-rejected", { stage = "apply" })
            io.stderr:write("Kiwi configuration reload rejected: ", tostring(applied_ok and reason or applied), "\n")
          else
            configuration_status:set_error(nil)
            if options.application.configure_apple_script then options.application:configure_apple_script(configuration) end
            if options.application.configure_script then
              local scripted, script_reason = options.application:configure_script(configuration.script, configuration.script_source)
              if not scripted then configuration_status:set_error("script: " .. tostring(script_reason)) end
            end
            if options.application.configure_quick_terminal then
              local taken, key_reason = options.application:configure_quick_terminal(configuration)
              if not taken then configuration_status:set_error(key_reason) end
              options.application:configure_overview(configuration)
            end
            if options.application.configure_menu_bar then options.application:configure_menu_bar(configuration); options.application:configure_notch(configuration); if window.mascot_place then window.mascot_notch(configuration.mascot and configuration.mascot_place == "notch" and require("kiwi.app.mascot").levels[configuration.mascot_liveliness] or nil) end; options.application:configure_settings(configuration, configuration_path); options.application:configure_command_log(configuration) end
            if options.application.configure_agents then options.application:configure_agents(configuration) end
            if options.application.configure_text then options.application:configure_text(configuration) end
            if options.application.configure_events then options.application:configure_events(configuration) end
            configured_font_size = configuration.font_size
            require("kiwi.diagnostics.log").event("config", "reloaded")
            io.stdout:write("Kiwi configuration reloaded", configuration_path and ": " .. configuration_path or " (defaults)", "\n")
          end
        end
        sync_configuration_watch()
      end
      if power then
        power:observe(now, power_wait_state, requested_wait, power_wait_started)
      end
      if soak and soak:step(now) then window:request_close() end
      if power_synthetic_input and not synthetic_input_sent then
        synthetic_input_sent = true
        enqueue_input("power-synthetic-input\n", true)
      end

      -- Apply the drawable geometry before consuming PTY output. Grid reflow
      -- drops image placements, so a resize from the first native event must
      -- precede the first batch of shell output.
      do
        local scale_changed = math.abs(content_scale(window) - font.content_scale) > 0.001
        local drawable_width, drawable_height = window:drawable_size()
        local surface_size_changed = drawable_width > 0 and drawable_height > 0
          and (drawable_width ~= context.width or drawable_height ~= context.height)
        local previous_font
        if scale_changed then
          previous_font = font
          font = new_font(window, configuration)
          window.resized = true
          for _, pane in pairs(workspace.panes) do
            local session = pane.session
            session.metrics.font = font
            if session.renderer then
              session.renderer:destroy()
              session.renderer = nil
            end
          end
        end
        local new_columns, new_rows, padding, padding_y, reserved = dimensions(window, font, configuration)
        if (window.resized or surface_size_changed) and not context:configure_surface() then
          if previous_font then
            previous_font:destroy()
            previous_font = nil
          end
        elseif new_columns and (scale_changed or renderer == nil or new_columns ~= workspace_columns or new_rows ~= workspace_rows
          or inset ~= padding or inset_y ~= padding_y or gutter ~= reserved) then
          local started = trace and trace.clock()
          assert(refresh_workspace_layout())
          if trace then trace:record("terminal-layout", trace_window, started, new_columns, new_rows) end
          require("kiwi.diagnostics.log").event("window", "resized", { window = options.controller_id, columns = new_columns, rows = new_rows })
          if previous_font then
            previous_font:destroy()
            previous_font = nil
          end
        elseif previous_font then
          assert(refresh_workspace_layout())
          previous_font:destroy()
          previous_font = nil
        end
      end

      local function consume_session_output(session, output)
        if #output == 0 then return end
        if session == active_session then
          if pacing then pacing:output(now) end
          if power then power:output() end
          if recorder then recorder:output(output) end
        end
        local session_state = Terminal.state(session.terminal)
        session_state.widget_host = session_state.widget_host or function() return session.pty end
        local image_count = session_state.kitty_graphics:image_count()
        local image_generation = session_state.kitty_graphics.next_generation
        local placement_count = #session_state.kitty_placements.placements
        local virtual_count = session_state.kitty_placements.virtual_count
        local placement_generation = session_state.kitty_placements.next_id
        session.terminal:write(output)
        local replies = session.terminal:pop_responses()
        if #replies > 0 then session.pty:reply(table.concat(replies)) end
        session_state = Terminal.state(session.terminal)
        if kitty_graphics_report and kitty_transfer_started_at == nil and session_state.kitty_graphics.transfer ~= nil then
          kitty_transfer_started_at = now
        end
        if session_state.modes.mouse_generation ~= session.mouse_generation then
          session.mouse:reset()
          session.selection_pointer:reset()
          session.mouse_generation = session_state.modes.mouse_generation
          if session == active_session then mouse_generation = session.mouse_generation end
        end
        local kitty_graphics_changed = image_count ~= session_state.kitty_graphics:image_count()
          or image_generation ~= session_state.kitty_graphics.next_generation
          or placement_count ~= #session_state.kitty_placements.placements
          or virtual_count ~= session_state.kitty_placements.virtual_count
          or placement_generation ~= session_state.kitty_placements.next_id
        if session.renderer and (session_state.damage.dirty_count > 0 or kitty_graphics_changed) then
          session.renderer:invalidate(kitty_graphics_changed and "kitty_images" or "terminal")
        end
        return session.terminal:take_suited()
      end

      local sessions = {}
      for _, pane in pairs(workspace.panes) do sessions[#sessions + 1] = pane.session end
      -- Deliver keyboard/paste input before spending this turn on child output.
      -- Protocol responses produced below are flushed after parsing as usual.
      local function flush_input(endpoint)
        if trace and endpoint.pending_offset <= #endpoint.pending then
          local started, before = trace.clock(), endpoint.bytes_written
          endpoint:flush()
          trace:record("pty-input-flush", trace_window, started, endpoint.bytes_written - before,
            endpoint.pending_offset <= #endpoint.pending)
        else
          endpoint:flush()
        end
      end
      local drain_started = trace and trace.clock()
      local backlog, waited = 0, 0
      if trace then
        for _, session in ipairs(sessions) do
          local bytes, milliseconds = session.pty:backlog()
          backlog, waited = backlog + bytes, math.max(waited, milliseconds)
        end
      end
      local bytes_read, read_calls = output_service:exchange(sessions, flush_input, consume_session_output)
      if bytes_read > 0 and window_focused then panel.secret_check_at = now + 0.05
      elseif panel.secret_check_at and now >= panel.secret_check_at then panel.secret_check_at = nil end
      if trace and (bytes_read > 0 or output_service.pending) then
        trace:record("pty-output", trace_window, drain_started, bytes_read, read_calls, output_service.pending,
          output_service.stats.processing * 1000, output_service.stats.gathering * 1000, output_service.stats.block, backlog, waited)
      end
      if panel.view and panel.view.kind == "table" and not panel.view.result.region_ids then
        local current = state.command_table
        local view = panel.view
        if not view.native and current and current.id == view.result.id then view.result = current end
        local result = view.result
        if view.observed_rows ~= #result.rows or view.observed_finished ~= result.finished or view.observed_partial ~= result.truncated then
          view.observed_rows, view.observed_finished, view.observed_partial = #result.rows, result.finished, result.truncated
          view.dirty = true
        end
      end

      for _, pane in pairs(workspace.panes) do
        local session = pane.session
        local responses = session.terminal:pop_responses()
        if #responses > 0 then session.pty:enqueue(table.concat(responses)) end
        for _, effect in ipairs(session.terminal:pop_effects()) do
          local control = options.application.control
          if control then
            local id = options.controller_id
            if effect.kind == "title_changed" then
              control:publish("title-changed", id, session, { title = effect.value.title or "" })
            elseif effect.kind == "pwd_changed" then
              local host_name = effect.value.host
              control:publish("cwd-changed", id, session, { cwd = effect.value.path,
                host = host_name ~= nil and host_name ~= "" and host_name or nil })
            elseif effect.kind == "user_var_changed" then
              control:publish("user-var-changed", id, session, { name = effect.value.name, value = effect.value.value })
            elseif effect.kind == "program_status_changed" then
              control:publish("program-status-changed", id, session,
                require("kiwi.app.activity").event_fields(Terminal.state(session.terminal)))
            elseif effect.kind == "progress_changed" then
              local progress = require("kiwi.app.activity").progress(Terminal.state(session.terminal))
              local key = progress and (progress.state .. ":" .. tostring(progress.progress)) or "none"
              if key ~= session.control_progress_key then
                session.control_progress_key = key
                control:publish("progress-changed", id, session,
                  progress or { state = "none" })
              end
            elseif effect.kind == "bell" and now - (session.control_bell_at or -math.huge) >= 0.25 then
              session.control_bell_at = now
              control:publish("bell", id, session)
            end
          end
          if options.application.control and effect.kind == "shell_marker" then
            if effect.value.kind == "command_executed" then
              if not session.control_command_running then
                options.application.control:publish("command-started", options.controller_id, session)
              end
              session.control_command_running = true
            elseif effect.value.kind == "command_finished" and session.control_command_running then
              session.control_command_running = nil
              options.application.control:publish("command-finished", options.controller_id, session, effect.value.exit_status)
            end
          end
          if session.startup_pending and effect.kind == "shell_marker" and effect.value.kind == "prompt" then
            require("kiwi.app.projects").at_prompt(session)
          end
          if panel.follow and effect.kind == "shell_marker" and effect.value.kind == "prompt" then panel.follow_prompt(session) end
          if lifecycle and not lifecycle.prompt and session == active_session
            and effect.kind == "shell_marker" and effect.value.kind == "prompt" then
            lifecycle.prompt = effect.value
            lifecycle:mark("shell-prompt-marker-received")
          end
          if effect.kind == "browse_requested" and options.application.preview then
            options.application:preview():from_shell(options.controller_id, effect.value.name)
          end
          if effect.kind == "clipboard_write_requested" then
            local written, status = clipboard:write_osc52(effect.value.text)
            if not written then io.stderr:write("Kiwi OSC 52 clipboard write rejected: ", status, "\n") end
          elseif effect.kind == "clipboard_read_requested" then
            local reply, status = clipboard:read_osc52_reply(effect.value.selection, effect.value.maximum_bytes)
            if reply then session.pty:enqueue(reply) else io.stderr:write("Kiwi OSC 52 clipboard read rejected: ", status, "\n") end
          elseif effect.kind == "pwd_changed" and session == active_session then
            sync_represented_directory()
          elseif effect.kind == "pointer_shape_changed" and session == active_session then
            sync_pointer_shape()
          elseif effect.kind == "bell" and host.ring_bell then
            -- A burst of BEL characters rings once.
            if configuration.bell ~= "off" and now - bell_rung_at >= 0.25 then
              bell_rung_at = now
              host.ring_bell(window, configuration.bell == "system", window_focused and session == active_session)
            end
          else
            local consumed, status, first_report = configuration.host_effects:consume(effect, {
              focused = window_focused and session == active_session or session.pin ~= nil and effect.kind == "shell_marker",
              news = effect.kind == "program_status_changed" and Terminal.state(session.terminal).program_status:take_news() or nil,
              question = panel.question(effect, session),
              now = now,
              source = session,
            })
            -- A click on this notification returns to the pane that posted it.
            if consumed and status == "submitted" then notified_pane_id = pane.id end
            if consumed and first_report and (status == "invalid" or status == "unavailable" or status == "rejected") then
              local subject = effect.kind == "shell_marker" and "command-finish notification"
                or effect.kind == "program_status_changed" and "program status notification"
                or effect.kind == "notification_requested" and "OSC 9 notification" or "OSC 9 progress"
              io.stderr:write("Kiwi ", subject, " ignored: ", status, "\n")
            end
          end
        end
        if session.paste_steps then require("kiwi.app.paste_steps").pump(session) end
        session.terminal:poll_clipboard(window, session.pty, now)
        session.pty:flush()
        session.child_status = session.pty:poll_exit()
        if session.child_status and not session.activity_exit_applied then
          require("kiwi.diagnostics.log").event("pane", "exited", { pid = session.pty.pid, kind = session.child_status.kind, code = session.child_status.code or session.child_status.signal })
          session.activity_exit_applied = true
          Terminal.state(session.terminal):program_exited()
        end
        if session.child_status and not session.control_exit_reported and options.application.control then
          session.control_exit_reported = true
          local status = session.child_status
          options.application.control:publish("process-exited", options.controller_id, session,
            { exit_status = status.kind == "exit" and status.code or nil })
        end
      end
      if cwd_smoke_stage == "local" then
        local matched, reason = host.represented_directory_matches(window, "/private/tmp/kiwi-controller-smoke")
        assert(matched, "Cocoa proxy URL smoke did not receive the active local OSC 7 directory: " .. tostring(reason))
        terminal:write("\27]7;file://remote.example/private/tmp/kiwi-controller-smoke\7")
        cwd_smoke_stage = "remote"
      elseif cwd_smoke_stage == "remote" then
        local cleared, reason = host.represented_directory_matches(window, nil)
        assert(cleared, "Cocoa proxy URL smoke did not clear the active remote OSC 7 directory: " .. tostring(reason))
        cwd_smoke_stage = nil
        options.application.cwd_smoke_reported = true
        io.stdout:write("Kiwi native proxy-URL smoke passed: active local OSC 7 metadata reached the titlebar and remote metadata cleared it.\n")
      end
      local removed_pane, close_after_frame = false, false
      for _, pane in pairs(workspace.panes) do
        local session = pane.session
        if session.child_status and session.pty.eof then
          if session.attach_session_name then
            local status = session.child_status
            local code = status.kind == "exit" and status.code or status.kind == "signal" and (128 + status.signal) or 1
            if code ~= 0 then
              io.stderr:write(options.session_backend == "zellij" and "Kiwi Zellij attachment for " or "Kiwi tmux attachment for ", session.attach_session_name, " exited with status ", code, ".\n")
              options.application.exit_status = code
            end
            session.attach_session_name = nil
          end
          local closed, reason = remove_pane(pane)
          if closed then
            removed_pane = true
          else
            assert(reason == "last-pane")
            close_after_frame = true
          end
        end
      end
      if removed_pane then
        -- Children can exit while the window has no drawable size.
        assert(refresh_workspace_layout(true))
        assert(activate_pane(workspace:active_pane().id))
      end
      -- A finished window should not wait on another swapchain acquisition.
      -- First-frame and explicit capture/inspection runs still need a frame.
      if close_after_frame and metrics.frame_number > 0 and not options.inspect and not context.framebuffer_capture_requested then
        window:request_close()
        break
      end
      pending_navigation = {}
      for _, pane in pairs(workspace.panes) do
        if Terminal.state(pane.session.terminal):navigation_pending() then pending_navigation[#pending_navigation + 1] = pane.session end
      end
      if not window.minimized and #pending_navigation > 0 then
        local budget = Search.step_budget
        for index, session in ipairs(pending_navigation) do
          if budget == 0 then break end
          local share = math.max(1, math.floor(budget / (#pending_navigation - index + 1)))
          local model = Terminal.state(session.terminal)
          model:navigation_step(share)
          budget = budget - share
          if not model:navigation_pending() and session.renderer then session.renderer:invalidate("search") end
        end
      end
      panel.looked_at = window_focused and active_session or nil
      local typing_at = panel.looked_at and (not window.terminal_has_keyboard or window:terminal_has_keyboard()) and panel.looked_at or nil -- not while a sidebar has the keyboard
      if panel.typing_at ~= typing_at or panel.typing_entries ~= pane_entries then
        panel.typing_at, panel.typing_entries = typing_at, pane_entries
        for _, entry in ipairs(pane_entries) do
          local elsewhere = entry.model ~= (panel.typing_at and Terminal.state(panel.typing_at.terminal))
          if (entry.model.typing_elsewhere or false) ~= elsewhere then
            entry.model.typing_elsewhere = elsewhere
            entry.renderer:invalidate("terminal")
          end
        end
      end
      if window_focused then
        -- Finished or failed work in the pane being looked at is no longer news.
        if state.program_status:mark_seen() and options.application.control then
          options.application.control:publish("program-status-changed", options.controller_id, active_session,
            require("kiwi.app.activity").event_fields(state))
        end
      end
      panel.step_rewound()
      update_search_title()
      panel.command_timer:step(workspace.panes, state, configuration, now, window_visible)
      panel.peek.enabled = configuration.peek
      if configuration.peek then panel.peek:watch(workspace.panes, now) end
      panel.peek:step(now)
      if panel.mascot and (configuration.mascot or panel.mascot.place) or configuration.mascot and window.mascot_place and not options.quick_terminal then
        panel.mascot = panel.mascot or require("kiwi.app.mascot").new(window) -- loaded once it is wanted
        local spot = pane_layouts[workspace:active_pane().id]
        panel.mascot:step({ panes = workspace.panes, state = Terminal.state(active_session.terminal), viewport = spot and spot.viewport, font = font, configuration = configuration, now = now,
          blocked = panel.view ~= nil or panel.rewound ~= nil or state.hints.active or state.search.editing or not window_visible })
      end
      sync_accessibility()
      sync_text_input_caret()
      if native_chrome then
        native_chrome:sync({ workspace = workspace, state = state, layouts = panel.rewound and panel.chrome_layouts() or pane_layouts, font = font,
          dividers = dividers, inset = inset, inset_y = inset_y, gutter = gutter, width = context.width - PaneLayout.right_sidebar(window, font.content_scale or 1), scrollbar = configuration.scrollbar,
          command_map = configuration.command_map, progress_bar = configuration.progress_bar, now = now,
          visible = window_visible and panel.view == nil }, workspace_chrome_action)
      end

      for _, entry in ipairs(pane_entries) do
        if entry.model.kitty_graphics:advance(now) then entry.renderer:invalidate("kitty_images") end
      end

      do
        if not window.minimized then
          if window:take_shader_reload_request() then
            for _, entry in ipairs(pane_entries) do
              local reloaded, message = entry.renderer:reload_shaders(true)
              if entry.renderer == renderer then report_shader_reload(reloaded, message) end
              if reloaded then entry.renderer:invalidate("configuration") end
            end
          else
            for _, entry in ipairs(pane_entries) do
              if entry.renderer:shader_reload_enabled() then
                local reloaded, message = entry.renderer:poll_shader_reload(now)
                if entry.renderer == renderer then report_shader_reload(reloaded, message) end
              end
            end
          end
        end
        shown = panel.entries()
        local frame_paced = not window.resized and not frame_pacer:ready(window:time()) -- not now: this turn's output took milliseconds of the wait
        compositor.active, compositor.focused = renderer, window_focused
        if not frame_paced and compositor:needs_render(shown, now) and compositor:can_present(shown) then
          local frame_start = now
          local invalidation = (pacing or power) and renderer:invalidation_snapshot() or nil
          local prepare_start = window:time()
          local update_started = trace and trace.clock()
          compositor:update_models(shown)
          if trace then trace:record("model-update", trace_window, update_started) end
          local prepare_elapsed = window:time() - prepare_start
          local render_started = trace and trace.clock()
          local rendered, reason = compositor:render(shown, now, window.debug_dirty, window.debug_boundaries, pane_rectangles())
          if trace then trace:record("render", trace_window, render_started, rendered == true) end
          if rendered and not simulated_device_loss and simulated_device_loss_frame > 0 and metrics.frame_number + 1 >= simulated_device_loss_frame then
            simulated_device_loss = true
            rendered, reason = false, "native GPU error: simulated device loss"
          end
          if not rendered and reason ~= "zero-sized drawable" and reason ~= "surface occluded" then handle_render_failure(reason) end
          local frame_completed = window:time()
          if rendered and lifecycle then
            lifecycle:mark("first-present")
            local prompt = lifecycle.prompt
            if prompt and not lifecycle.stages["shell-prompt-presented"] and state:selection_scope() == prompt.scope then
              local document = state:document(prompt.scope)
              local position = document:position(prompt.line_id)
              local row = position and state:view_row(position)
              if row and row >= 0 and row < state.rows then
                local visible = state:visible_row(row)
                for column = prompt.column, state.columns - 1 do
                  local cell = visible.cells[column]
                  if cell and not cell.continuation and cell.glyph ~= " " then
                    lifecycle:mark("shell-prompt-presented")
                    break
                  end
                end
              end
            end
          end
          if rendered and panel.smoke == "blocks" then
            window.on_key(glfw.key_enter, glfw.press, 0)
            assert(panel.view and panel.view.output == "PAGER-READY\nINFO\nPAGER-READY AGAIN")
            panel.smoke = "pager"
          elseif rendered and panel.smoke == "pager" then
            assert(panel.view.model:get(0, panel.view.native_rows or 2).glyph == "P", "pager did not present its command output")
            window.on_key(string.byte("F"), glfw.press, glfw.mod_control)
            if panel.view.native_rows then panel.output_action("query", "PAGER")
            else window.on_text({ string.byte("PAGER", 1, -1) }) end
            window.on_key(glfw.key_enter, glfw.press, 0)
            window.on_key(string.byte("L"), glfw.press, glfw.mod_control)
            panel.smoke = "pager-search"
          elseif rendered and panel.smoke == "pager-search" then
            local view = panel.view
            assert(view.index == 2 and #view:output_matches().starts == 2 and #view:output_rows() == 2)
            assert(view.model:get(0, (view.native_rows or 2) + 1).glyph == "P", "pager did not present the filtered result")
            panel.smoke_table_started = window:time()
            terminal:write("\27_KiwiTable1;0123456789abcdef;b;U3RhdHVz\27\\\27_KiwiTable1;0123456789abcdef;r;cmVhZHk=\27\\\27_KiwiTable1;0123456789abcdef;e;\27\\")
            assert(handle_product_action("open-result-table"))
            assert(panel.view and panel.view.result.rows[1][1] == "ready")
            panel.smoke = "table"
          elseif rendered and panel.smoke == "table" then
            assert(panel.view.model:get(0, 2).glyph == "r", "table did not present its first result row")
            io.stdout:write(string.format("Kiwi result table smoke: first-row-present-ms=%.3f\n", (frame_completed - panel.smoke_table_started) * 1000))
            terminal:write("\27]133;A\7")
            assert(handle_product_action("compose-command"))
            assert(panel.view and panel.view.kind == "edit")
            window.on_text({ string.byte("a") })
            window.on_key(glfw.key_enter, glfw.press, 0)
            window.on_text({ string.byte("b") })
            panel.smoke = "editor"
          elseif rendered and panel.smoke == "editor" then
            assert(panel.view.text == "a\nb" and panel.view.model:get(0, 3).glyph == "b", "composer did not present edited text")
            window.on_key(glfw.key_escape, glfw.press, 0)
            panel.smoke = "return"
          elseif rendered and panel.smoke == "return" then
            panel.smoke = "complete"
            io.stdout:write("Kiwi command tools smoke passed: blocks, pager search and filter, result table, editor and live pane presented.\n")
            window:request_close()
          end
          if rendered and kitty_graphics_report and kitty_first_visible_at == nil then
            for _, entry in ipairs(pane_entries) do
              local images = entry.renderer.diagnostics.kitty_images or {}
              if images.active and images.instances > 0 and images.textures > 0 then
                kitty_first_visible_at = frame_completed
                kitty_first_visible_frame = metrics.frame_number + 1
                break
              end
            end
          end
          if rendered then frame_pacer:presented(frame_completed) end
          if rendered and options.quick_terminal then options.application.quick:presented() end
          if rendered and pacing then pacing:present(frame_start, frame_completed, invalidation.reasons) end
          if rendered and power then power:present(invalidation.reasons, renderer.extension_manager:snapshot()) end
          metrics:record(frame_completed - frame_start, prepare_elapsed, renderer)
          if window.debug_metrics then metrics:report(now) end
          if max_frames > 0 and metrics.frame_number >= max_frames then break end
        elseif power and not frame_paced and compositor:needs_render(pane_entries, now) then
          power:defer(window.minimized and "minimized" or "synchronized-output")
        end
      end
      if close_after_frame then window:request_close() end
    end
    if terminal and (transferred_away == nil or terminal ~= transferred_away.terminal) then terminal:finish() end
    if options.command_tools_smoke then assert(panel.smoke == "complete", "command tools smoke did not complete") end
    if kitty_graphics_report then
      if kitty_first_visible_at then
        local transfer_to_present_ms = kitty_transfer_started_at and (kitty_first_visible_at - kitty_transfer_started_at) * 1000 or -1
        io.stdout:write(string.format("Kiwi kitty graphics: first-visible=frame:%d transfer-to-present=%.3fms\n", kitty_first_visible_frame, transfer_to_present_ms))
      else
        io.stderr:write("Kiwi kitty graphics: first-visible=unavailable\n")
      end
    end
    if soak then
      local snapshot = soak:snapshot()
      io.stdout:write(string.format(
        "Kiwi device soak: duration=%.3fs resize=%d minimize=%d restore=%d\n",
        snapshot.duration_seconds,
        snapshot.lifecycle.resize,
        snapshot.lifecycle.minimize,
        snapshot.lifecycle.restore
      ))
    end
    if pacing then
      local path = require("kiwi.bench.pacing").write_report(root, pacing_report, pacing, renderer)
      io.stdout:write("Kiwi pacing report: ", path, "\n")
    end
    if power then
      local path = require("kiwi.bench.power").write_report(root, power_report, power, window:time())
      io.stdout:write("Kiwi power report: ", path, "\n")
    end
    if renderer and not options.release_mode and os.getenv("KIWI_GPU_TIMESTAMPS_REPORT") == "1" then report_gpu_timing(renderer) end
    if renderer and not options.release_mode and os.getenv("KIWI_PASS_BUDGETS_REPORT") == "1" then report_pass_budgets(renderer) end
    if os.getenv("KIWI_FRAMEBUFFER_CAPTURE_REPORT") == "1" then report_framebuffer_capture(context) end
    if options.inspect then
      local TextInspector = require("kiwi.diagnostics.text_inspector")
      local column = options.inspect.column or state.cursor.column
      local row = options.inspect.row or state.cursor.row
      assert(column >= 0 and column < state.columns and row >= 0 and row < state.rows, "--inspect coordinates are outside the terminal grid")
      io.stdout:write(TextInspector.format(TextInspector.describe(state, font, column, row, renderer.layout)), "\n")
    end
  end, debug.traceback)

  local lifecycle = options.lifecycle
  local close_started = lifecycle and lifecycle.clock()
  if window.clear_input_handlers then
    window:clear_input_handlers()
  elseif window.set_input_handlers then
    window:set_input_handlers(nil, nil, nil, nil)
    if window.set_drop_handler then window:set_drop_handler(nil) end
  end
  if ok and options.application.project_spaces then options.application.project_spaces:closing(options.controller_id) end
  -- Keep a closed tab's shells for undo while another tab of its group is open.
  if ok and workspace and panel.closed_panes and not panel.close_final and not options.application.quit_layout and window:should_close() then
    local place = options.application.closed_tabs:place(options.controller_id)
    local entry = place and panel.closed_panes:take_window()
    if entry then
      entry.geometry = window:geometry()
      options.application.closed_tabs:keep(options.controller_id, place, entry)
      pty, terminal, renderer = nil, nil, nil
    end
  end
  if options.application then options.application:unregister_controller(options.controller_id) end
  if panel.view and panel.close then panel.close()
  elseif panel.release then panel.release() end
  local preserve_transferred_session = options.moved_session ~= nil and not options.transfer_confirmed
  if preserve_transferred_session and options.moved_session.renderer then
    options.moved_session.renderer:destroy()
    options.moved_session.renderer = nil
  end
  if panel.closed_panes then panel.closed_panes:discard_all() end
  if workspace and destroy_session then
    for _, pane in pairs(workspace.panes) do
      if pane.session.pty and not (preserve_transferred_session and pane.session == options.moved_session) then destroy_session(pane.session) end
    end
    pty = nil
    terminal = nil
    renderer = nil
  end
  if preserve_transferred_session then
    pty = nil
    terminal = nil
    renderer = nil
  end
  if accessibility then
    accessibility:destroy()
    accessibility = nil
  end
  if panel.session_picker then panel.session_picker:close() end
  if panel.peek then panel.peek:cancel() end
  if pty then options.application:stop_child(pty) end
  if terminal then terminal:close() end
  if recorder then recorder:close() end
  if renderer then renderer:destroy() end
  if font then font:destroy() end
  if compositor then compositor:destroy() end
  if context then context:destroy() end
  window:destroy()
  configuration.host_effects = nil -- it holds the window, and the Settings window can still show these settings
  if lifecycle and lifecycle.stages["first-present"] and not lifecycle.reported then
    lifecycle.reported = true
    io.stdout:write(string.format("Kiwi lifecycle: first-present-ms=%.3f teardown-ms=%.3f\n",
      (lifecycle.stages["first-present"] - lifecycle.started) * 1000, (lifecycle.clock() - close_started) * 1000))
    for _, stage in ipairs(lifecycle.order) do
      io.stdout:write(string.format("Kiwi lifecycle stage: %s-ms=%.3f\n", stage, (lifecycle.stages[stage] - lifecycle.started) * 1000))
    end
  end
  if not ok then error(result) end
end

return Controller
