local Window = require("kiwi.platform.window")
local Store = require("kiwi.session.layout_store")
local History = require("kiwi.session.workspace_history")
local Launch = require("kiwi.session.launch")
local ClosedTabs = require("kiwi.app.closed_tabs")

local Manager = {}
Manager.__index = Manager

local function positive_integer(value, name)
  assert(type(value) == "number" and value >= 1 and value % 1 == 0, name .. " must be a positive integer")
end

local function copy_options(options)
  local copy = {}
  for name, value in pairs(options) do copy[name] = value end
  return copy
end

local function clear_one_shot_smokes(options)
  options.startup_tabs = nil
  options.startup_template = nil
  options.project = nil
  options.attach_session_name = nil
  options.profile_name = nil
  options.initial_profile = nil
  options.automation_smoke = false
  options.cwd_smoke = false
  options.key_sequence_smoke = false
  options.interaction_smoke = false
  options.menu_smoke = false
  options.palette_smoke = false
  options.toolbar_smoke = false
end

local function window_request(manager, request)
  if request == nil then return { kind = "standalone" } end
  if type(request) ~= "table" then return nil, "invalid-window-request" end
  local initial_cwd = request.initial_cwd
  if initial_cwd ~= nil and (type(initial_cwd) ~= "string" or #initial_cwd > 2048 or initial_cwd:sub(1, 1) ~= "/" or initial_cwd:find("\0", 1, true)) then
    return nil, "invalid-working-directory"
  end
  local profile = request.profile
  if profile ~= nil and (type(profile) ~= "table" or not Launch.valid_profile_name(profile.name)) then
    return nil, "invalid-profile"
  end
  local command = request.command
  if command ~= nil then
    if profile ~= nil or not Launch.validate({ command = command }) then return nil, "invalid-command" end
    local copy = {}
    for index = 1, #command do
      if command[index] == nil then return nil, "invalid-command" end
      copy[index] = command[index]
    end
    command = copy
  end
  if request.kind == "standalone" and request.source_controller_id == nil then
    return { initial_cwd = initial_cwd, kind = "standalone", profile = profile, command = command }
  end
  if request.kind ~= "host-tab" then return nil, "invalid-window-request" end
  local source_controller_id = request.source_controller_id
  if type(source_controller_id) ~= "number" or source_controller_id < 1 or source_controller_id % 1 ~= 0 then
    return nil, "invalid-source-window"
  end
  if manager:controller(source_controller_id) == nil then return nil, "unknown-source-window" end
  return { initial_cwd = initial_cwd, kind = "host-tab", source_controller_id = source_controller_id,
    profile = profile, command = command }
end

function Manager.new(run_window, options, dependencies)
  assert(type(run_window) == "function", "live window manager needs a window controller")
  options = options or {}
  dependencies = dependencies or {}
  local maximum_windows = options.maximum_windows or tonumber(os.getenv("KIWI_MAX_WINDOWS")) or 16
  positive_integer(maximum_windows, "live window manager maximum windows")
  assert(maximum_windows <= 16, "live window manager maximum windows must not exceed 16")
  local manager = setmetatable({
    controllers = {},
    layout_dirty = false,
    legacy_layout_path = dependencies.legacy_layout_path,
    layout_path = dependencies.layout_path,
    layout_store = dependencies.layout_store,
    maximum_windows = maximum_windows,
    next_controller_id = 0,
    options = options,
    run_window = run_window,
    window_api = dependencies.window_api or Window,
    clock = dependencies.clock,
  }, Manager)
  manager.closed_tabs = ClosedTabs.new(manager)
  return manager
end

-- Ordinary windows; the quick terminal is not one.
function Manager:window_count()
  local count = 0
  for _, controller in ipairs(self.controllers) do
    if not controller.options.quick_terminal then count = count + 1 end
  end
  return count
end

function Manager:controller(id)
  for _, controller in ipairs(self.controllers) do
    if controller.id == id then return controller end
  end
end

function Manager:_start(options)
  if not options.quick_terminal and self:window_count() >= self.maximum_windows then return nil, "window-limit" end
  self.next_controller_id = self.next_controller_id + 1
  options.controller_id = self.next_controller_id
  local controller = { id = options.controller_id, options = options, state = "new" }
  controller.thread = coroutine.create(function()
    self.run_window(options)
  end)
  self.controllers[#self.controllers + 1] = controller
  return controller
end

function Manager:register_controller(id, adapter)
  local controller = self:controller(id)
  if controller == nil then return nil, "unknown-window" end
  assert(type(adapter) == "table" and type(adapter.snapshot) == "function", "live window controller needs a layout snapshot adapter")
  controller.adapter = adapter
  self:mark_layout_dirty()
  return true
end

function Manager:unregister_controller(id)
  local controller = self:controller(id)
  if controller == nil then return nil, "unknown-window" end
  local registered = 0
  for _, item in ipairs(self.controllers) do
    if item.adapter and not item.options.quick_terminal then registered = registered + 1 end
  end
  if registered == 1 and controller.adapter and not controller.options.quick_terminal and not self.quit_layout then self.final_layout = self:snapshot(true) end
  controller.adapter = nil
  self:mark_layout_dirty()
  return true
end

-- Count jobs other than idle shells across every window, for the quit confirmation.
function Manager:running_jobs()
  local count = 0
  for _, controller in ipairs(self.controllers) do
    if controller.adapter and controller.adapter.running_jobs then count = count + controller.adapter.running_jobs() end
  end
  return count
end

function Manager:quit()
  if self.quit_layout then return end
  if self.confirm_quit then
    local jobs = self:running_jobs()
    if jobs > 0 and self.confirm_quit(jobs) == false then return end
  end
  self.quit_layout = self:snapshot(true)
  self.layout_dirty = true
  for _, controller in ipairs(self.controllers) do
    if controller.window then controller.window:request_close() end
  end
end

-- The configuration's Lua script. Hooks need the event stream, so this
-- creates the workspace control layer even without a control socket.
function Manager:configure_script(path, source)
  if source == nil and not self.scripting then return true end
  if not self.control then
    self.control = require("kiwi.app.workspace_control").new(self, nil)
  end
  self.scripting = self.scripting or require("kiwi.app.scripting").new(self.control)
  local loaded, reason = self.scripting:configure(path, source)
  if reason then reason = tostring(reason):gsub("^.-:(%d+): ", "line %1: ", 1) end
  -- Every window applies the configuration; report each broken script once.
  if not loaded and self.script_failure ~= source then
    self.control:record_event({ kind = "script-rejected", message = require("kiwi.app.control_schema").clean_text(reason, 1024) })
    self.script_failure = source
    io.stderr:write("Kiwi script rejected: ", tostring(reason), "\n")
  elseif loaded then
    self.script_failure = nil
  end
  return loaded, reason
end

-- AppleScript and Shortcuts, which ask through the same control layer. See kiwi.app.apple_script.
function Manager:configure_apple_script(configuration)
  local access = configuration.macos_applescript and configuration.macos_applescript_access or nil
  if access == self.apple_script_access then return end
  self.apple_script_access = access
  if not access then
    self.window_api.apple_script_listen("") -- tells those that wait
    if self.apple_script then self.apple_script:stop() end
    return
  end
  local AppleScript = require("kiwi.app.apple_script")
  if self.apple_script then self.apple_script:configure(access) else
    self.apple_script = AppleScript.new({ access = access, clock = self.clock, version = require("kiwi.build").info().version, take = self.window_api.apple_script_take, reply = self.window_api.apple_script_reply,
      control = function()
        self.control = self.control or require("kiwi.app.workspace_control").new(self, nil)
        return self.control
      end,
      front = function() return self.last_used and self.last_used.id end,
      frontmost = function()
        for _, controller in ipairs(self.controllers) do if controller.adapter and controller.adapter.looked_at and controller.adapter.looked_at() then return true end end
        return false
      end })
  end
  self.window_api.apple_script_listen(AppleScript.events())
end

function Manager:run_script_action(name, context)
  if not self.scripting then return false end
  return self.scripting:queue_action(name, context)
end

-- The script's menus in the main menu. A choice goes through the window used last, as a key would.
function Manager:pump_script_menu()
  local action = self.window_api.script_menu_take()
  while action do
    local controller, best = nil, 0
    for _, candidate in ipairs(self.controllers) do
      local perform = candidate.adapter and candidate.adapter.control and candidate.adapter.control.run_action
      local rank = perform and (candidate.adapter.looked_at() and 3 or candidate == self.last_used and 2 or 1) or 0
      if rank > best then controller, best = candidate, rank end
    end
    local name = require("kiwi.app.actions").lua_action(action)
    if controller then controller.adapter.control.run_action(action)
    elseif name then self.scripting:queue_action(name, {})
    elseif action == "new-window" then self:request_window(self.options.config, { kind = "standalone" }) end
    action = self.window_api.script_menu_take()
  end
end

function Manager:show_script_menu()
  local scripting, keys = self.scripting, self.window_api.menu_shortcuts()
  if self.script_menu_shown == scripting.menu_generation and self.script_menu_keys == keys then return end
  if scripting.menu_generation == 0 then return end -- it never had one
  self.script_menu_shown, self.script_menu_keys = scripting.menu_generation, keys
  self.window_api.script_menu_set(require("kiwi.json").encode(scripting:main_menu(keys or {})))
end

local function quick_terminal(self)
  if not self.quick then
    self.clock = self.clock or require("kiwi.bench.process_metrics").monotonic_seconds
    self.quick = require("kiwi.app.quick_terminal").new(self, self.window_api, self.clock)
  end
  return self.quick
end

-- Every window applies the configuration, and the last one counts. A launch for one command does
-- not take the key, or Kiwi would stay after that command.
function Manager:configure_quick_terminal(configuration)
  local settings = {}
  for name, value in pairs(configuration) do
    if type(name) == "string" and name:find("^quick_terminal_") then settings[name] = value end
  end
  if self.options.command or self.options.record then settings.quick_terminal_key = nil end
  self.quick_settings = settings
  if not self.quick and not settings.quick_terminal_key then return true end
  return quick_terminal(self):configure(settings)
end

function Manager:toggle_quick_terminal(wanted)
  if self.options.record then return nil, "the quick terminal is unavailable while --record is active" end
  if not self.quick then quick_terminal(self):configure(assert(self.quick_settings, "quick terminal settings are missing")) end
  self.quick:request(wanted or "toggle")
  return true
end

-- Shows every pane of every window; see overview.lua.
function Manager:pane_overview()
  if not self.overview then
    self.clock = self.clock or require("kiwi.bench.process_metrics").monotonic_seconds
    self.overview = require("kiwi.app.overview").new(self, self.window_api, self.clock)
  end
  return self.overview
end

function Manager:configure_overview(configuration)
  self:configure_merge(configuration)
  if self.window_api.overview_watch_pinch then self:pane_overview():configure(configuration.overview_pinch) end
end

function Manager:configure_merge(configuration)
  if not self.window_api.merge_configure then return end
  self.merge = self.merge or require("kiwi.app.window_merge").new(self)
  self.window_api.merge_configure(self.options.record and "never" or configuration.drag_to_merge, function(...) return self.merge:handle(...) end)
end

-- Every window applies the configuration. A launch for one command shows no item unless asked.
function Manager:configure_menu_bar(configuration)
  self.menu_bar = self.menu_bar or require("kiwi.app.menu_bar").new(self, self.window_api)
  local wanted = configuration.menu_bar_item and not (self.options.command or self.options.record)
  self.menu_bar:configure(wanted == true, configuration.menu_bar_commands, require("kiwi.app.menu_bar").look(configuration), configuration.menu_bar_states)
end

function Manager:configure_notch(configuration)
  if not self.window_api.notch_set then return end
  self.notch = self.notch or require("kiwi.app.notch").new(self, self.window_api)
  local wanted = configuration.notch_panel and not (self.options.command or self.options.record)
  self.notch:configure(wanted == true, configuration.notch_show, configuration.notch_when == "always", configuration.menu_bar_commands,
    configuration.notch_after, require("kiwi.app.notch").look(configuration))
end

-- The commands that finished, for the palette and Command Stats.
function Manager:configure_command_log(configuration)
  self.command_log = self.command_log or require("kiwi.session.command_log").new()
  self.command_log:configure(configuration.command_history, configuration.command_history_days)
end

function Manager:show_command_stats(source)
  if not self.window_api.stats_show or not self.command_log then return nil, "command stats are unavailable" end
  self.clock = self.clock or require("kiwi.bench.process_metrics").monotonic_seconds
  self.command_stats = self.command_stats or require("kiwi.app.command_stats").new(self, self.window_api, self.clock)
  return self.command_stats:show(source)
end

-- Stands in for the Settings window until something asks for it: its module is large, and most launches never do.
local unopened = { configure = function(self, configuration, path, explicit) self.configuration, self.path, self.explicit = configuration, path, explicit end,
  pump = function() end, rejected = function() end }
local unopened_settings = { __index = function(self, key)
  return unopened[key] or setmetatable(self, require("kiwi.app.settings"))[key]
end }

function Manager:configure_settings(configuration, path)
  if not self.window_api.settings_show then return end
  self.settings_window = self.settings_window or setmetatable({ manager = self, api = self.window_api }, unopened_settings)
  self.settings_window:configure(configuration, path, self.options.config)
end

-- Tells the API and the script which settings changed. Every window applies them; the first one tells.
function Manager:configure_events(configuration)
  local known, Keys, Config = self.known_settings, require("kiwi.config_keys"), require("kiwi.config")
  if not self.control then self.known_settings = nil; return end
  self.known_settings = {}
  local names = {}
  for _, key in ipairs(Keys.list) do
    local value = key.many and configuration[Keys.many_fields[key.name]] or Keys.text(configuration, key.name, Config.lists) or false
    if type(value) == "table" then value = require("kiwi.json").encode(Keys.plain(value)) end
    self.known_settings[key.name] = value
    if known and known[key.name] ~= value then names[#names + 1] = key.name end
  end
  for index = 0, 255 do
    local name = "palette-" .. index
    self.known_settings[name] = configuration.palette[index] or false
    if known and known[name] ~= self.known_settings[name] then names[#names + 1] = name end
  end
  if #names > 0 then self.control:record_event({ kind = "settings-changed", names = require("kiwi.json").array(names) }) end
end

function Manager:show_settings(page)
  if not self.settings_window then return nil, "the Settings window is unavailable" end
  return self.settings_window:show(page)
end

-- Bring back the window used last, or any.
function Manager:show_windows()
  local chosen
  for _, controller in ipairs(self.controllers) do
    if controller.adapter and controller.adapter.bring_forward and not controller.options.quick_terminal
      and (not chosen or controller == self.last_used) then chosen = controller end
  end
  if not chosen then return self:request_window(nil, { kind = "standalone" }) end
  chosen.adapter.bring_forward()
  return true
end

function Manager:settings_rejected(reason)
  if self.control and self.rejection ~= reason then -- each window tries
    self.control:record_event({ kind = "settings-rejected", message = require("kiwi.app.control_schema").clean_text(tostring(reason):gsub("^.-configuration line", "line"), 1024) })
  end
  self.rejection = reason
  if self.settings_window then self.settings_window:rejected(reason) end
end

function Manager:reload_configuration()
  self.rejection = nil
  for _, controller in ipairs(self.controllers) do
    if controller.adapter and controller.adapter.reload_configuration then controller.adapter.reload_configuration() end
  end
end

function Manager:toggle_notch()
  if not self.notch then return nil, "the notch panel is unavailable" end
  self.notch:toggle()
  return true
end
function Manager:focus_notch()
  if not self.notch or not self.notch.present or not self.window_api.notch_focus() then return nil, "the notch panel is off" end
  return true
end

-- What programs that report their work did, for the features in kiwi.app.agents.
function Manager:configure_agents(configuration)
  local api = self.window_api
  if not api.changes_start then return end
  if not self.agents then
    self.clock = self.clock or require("kiwi.bench.process_metrics").monotonic_seconds
    self.changes = require("kiwi.app.agent_changes").new(api)
    self.agents = require("kiwi.app.agents").new(self, { clock = self.clock, awake = api.keep_awake,
      prompted = function(track, session)
        if not self.track_changes then return end
        local directory = session.pty and session.pty.fd and require("kiwi.process.foreground").directory(session.pty.fd)
        self.changes:prompted(track, directory or require("kiwi.process.local_directory").path(track.directory))
      end })
    self.timeline = require("kiwi.app.agent_timeline").new(self.agents, api)
    if api.inbox_set then self.inbox = require("kiwi.app.inbox").new(self, api, { clock = self.clock }) end
  end
  if self.inbox then self.inbox:configure(configuration.inbox) end
  self.agents.keep_awake, self.track_changes = configuration.keep_awake_while_working, configuration.agent_changes
end

-- The notes sidebar, the compare window and the browser preview.
function Manager:configure_text(configuration)
  self.preview_configuration = configuration
  if self.browser then self.browser:configure(configuration) end
  local api = self.window_api
  if not api.notes_place then return end
  if not self.notes then
    self.clock = self.clock or require("kiwi.bench.process_metrics").monotonic_seconds
    self.compare = require("kiwi.app.text_compare").new(self, api)
    self.notes = require("kiwi.app.notes").new(self, api, { clock = self.clock })
  end
  self.compare:configure(configuration)
  self.notes:configure(configuration)
end

-- The browser preview. Nothing of it is loaded before the first page opens.
function Manager:preview()
  if not self.browser then
    self.browser = require("kiwi.app.browser").new(self, { load = function() return require("kiwi.platform.browser").live() end,
      requests = function() return require("kiwi.platform.browser").requests() end })
    self.browser:configure(self.preview_configuration)
  end
  return self.browser
end

-- A project's page waits until its window is there and the settings are read.
function Manager:restore_page(id, page)
  self.saved_pages = self.saved_pages or {}
  self.saved_pages[id] = page
end
function Manager:restore_pages()
  for id, page in pairs(self.saved_pages) do
    local controller = self:controller(id)
    if not controller or controller.window and self.preview_configuration then
      self.saved_pages[id] = nil
      if controller then self:preview():restore(id, page) end
    end
  end
  if not next(self.saved_pages) then self.saved_pages = nil end
end

-- An answer from a notification or the menu bar item.
function Manager:answer(token, text)
  local sent, reason = self.agents:answer(token, text)
  if not sent then io.stderr:write("Kiwi sent no answer: ", tostring(reason), "\n") end
  return sent, reason
end

function Manager:pump_agents()
  while true do
    local answer = self.window_api.notification_take_answer()
    if not answer then break end
    local token, text = answer:match("^(%d+) (.*)$")
    self:answer(tonumber(token), text)
  end
  self.changes:pump()
  self.timeline:pump()
  if self.inbox then self.inbox:pump() end
end

function Manager:toggle_menu_bar()
  self.menu_bar:toggle()
  return true
end

function Manager:projects()
  self.project_spaces = self.project_spaces or require("kiwi.app.projects").new(self, self.window_api)
  return self.project_spaces
end

-- One tab of a project. `required` means Kiwi was launched for it and fails with it.
function Manager:start_project_window(template, geometry, source, required)
  local options = copy_options(self.options)
  options.application = self
  options.command = template.launches[template.initial_pane].command
  options.multi_window_smoke_requester = false
  options.session_move_smoke_requester = false
  options.workspace_smoke = false
  clear_one_shot_smokes(options)
  options.startup_template, options.project = template, true
  options.initial_cwd = template.launches[template.initial_pane].directory
  options.geometry = geometry
  options.host_tab = source ~= nil
  options.host_tab_source_id = source and source.id
  local controller, reason = self:_start(options)
  if controller and not required then controller.requested_window = true end
  return controller, reason
end

-- Once a group's windows exist, show this one of its tabs.
function Manager:select_tab_later(controller, index)
  self.pending_selections = self.pending_selections or {}
  self.pending_selections[#self.pending_selections + 1] = { controller = controller, index = index }
end

function Manager:start_quick_terminal(frame)
  local options = copy_options(self.options)
  options.application, options.quick_terminal, options.geometry = self, true, frame
  options.command, options.initial_cwd = nil, nil
  options.multi_window_smoke, options.multi_window_smoke_requester = false, false
  options.session_move_smoke, options.session_move_smoke_requester = false, false
  options.workspace_smoke, options.lifecycle = false, nil
  clear_one_shot_smokes(options)
  local controller, reason = self:_start(options)
  if controller then controller.requested_window = true end
  return controller, reason
end

function Manager:resume_controller(controller)
  for index, candidate in ipairs(self.controllers) do
    if candidate == controller then return self:_resume(index) end
  end
end

function Manager:mark_layout_dirty()
  self.layout_dirty = true
  if self.control then self.control.workspace_dirty = true end
end

function Manager:snapshot(with_history)
  local windows, groups, native_groups = {}, {}, {}
  local version, budget = Store.schema_version, History.maximum_bytes
  for _, controller in ipairs(self.controllers) do
    if controller.adapter and not controller.options.quick_terminal then
      local snapshot = controller.adapter.snapshot()
      assert(type(snapshot) == "table" and type(snapshot.geometry) == "table" and type(snapshot.workspace) == "table", "live window controller returned an invalid layout snapshot")
      local entry = { geometry = snapshot.geometry, workspace = snapshot.workspace }
      windows[#windows + 1] = entry
      if with_history and self.options.layout_persistence ~= false and controller.adapter.capture_history then
        local history, used = controller.adapter.capture_history(budget)
        if history then
          entry.history, version = history, Store.history_schema_version
          budget = budget - used
        end
      end
      if controller.adapter.native_tab then
        local id, index, count, selected = controller.adapter.native_tab()
        if id then
          local group = groups[id]
          if not group then
            group = { windows = {}, count = count, seen = 0 }
            groups[id] = group
          end
          group.windows[index], group.seen = #windows, group.seen + 1
          if selected then group.selected = index end
        end
      end
    end
  end
  for _, group in pairs(groups) do
    if group.seen == group.count and group.selected then
      native_groups[#native_groups + 1] = { windows = group.windows, selected = group.selected }
    end
  end
  table.sort(native_groups, function(a, b) return a.windows[1] < b.windows[1] end)
  return { schema_version = version, windows = windows,
    native_groups = #native_groups > 0 and native_groups or nil }
end

function Manager:_write_layout()
  if not self.layout_dirty or not self.layout_store or self.options.layout_persistence == false then return true end
  local snapshot = self.quit_layout or self.final_layout or self:snapshot(true)
  if #snapshot.windows == 0 and self.quick then self.layout_dirty = false; return true end -- keep the last window's
  local written, reason = self.layout_store.write(self.layout_path, snapshot)
  if not written then return nil, reason end
  self.final_layout = nil
  self.layout_dirty = false
  return true
end

function Manager:_read_layout()
  if not self.layout_store or self.options.layout_restore == false or self.options.record then return nil end
  local snapshot, reason, migrated = self.layout_store.load(self.layout_path)
  if snapshot then
    if migrated then self.layout_dirty = true end
    return snapshot
  end
  if reason == "missing" and self.legacy_layout_path ~= nil then
    local legacy, legacy_reason = self.layout_store.load(self.legacy_layout_path)
    if legacy then
      self.layout_dirty = true
      return legacy
    end
    if legacy_reason ~= "missing" then reason = legacy_reason end
  end
  if reason ~= "missing" then io.stderr:write("Kiwi layout restore skipped: ", reason or "unavailable", "\n") end
  return nil
end

local function moved_window_geometry(adapter)
  local snapshot = adapter.snapshot()
  local geometry = snapshot.geometry
  return {
    height = geometry.height,
    width = geometry.width,
    x = math.max(-32768, math.min(32768, geometry.x + 36)),
    y = math.max(-32768, math.min(32768, geometry.y + 36)),
  }
end

function Manager:move_active_to_new_window(source_id)
  if self.options.record then return nil, "session moves are unavailable while --record is active" end
  local source = self:controller(source_id)
  if source == nil or source.adapter == nil then return nil, "unknown-window" end
  if self:window_count() >= self.maximum_windows then return nil, "window-limit" end
  local session, reason = source.adapter.begin_transfer()
  if session == nil then return nil, reason end
  local options = copy_options(self.options)
  options.application = self
  options.command = nil
  options.geometry = moved_window_geometry(source.adapter)
  options.moved_session = session
  options.host_tab = false
  options.host_tab_source_id = nil
  options.transfer_source_id = source.id
  options.workspace_smoke = false
  options.multi_window_smoke_requester = false
  options.session_move_smoke_requester = false
  local target, target_reason = self:_start(options)
  if target == nil then
    assert(source.adapter.restore_transfer(session))
    return nil, target_reason
  end
  self.layout_dirty = true
  return true
end

local function transfer_endpoints(manager, source_id, destination_id)
  local source = manager:controller(source_id)
  local destination = manager:controller(destination_id)
  if source == nil or source.adapter == nil then return nil, "unknown-source-window" end
  if destination == nil or destination.adapter == nil then return nil, "unknown-target-window" end
  if source.id == destination.id then return nil, "same-window-target" end
  if type(destination.adapter.accept_transfer) ~= "function" then return nil, "target-transfer-unavailable" end
  return source, destination
end

function Manager:session_targets(source_id)
  if self.options.record then return nil, "session moves are unavailable while --record is active" end
  local source = self:controller(source_id)
  if source == nil or source.adapter == nil then return nil, "unknown-source-window" end
  local targets = {}
  for _, candidate in ipairs(self.controllers) do
    if candidate.id ~= source.id and candidate.adapter ~= nil and type(candidate.adapter.accept_transfer) == "function" then
      targets[#targets + 1] = { id = candidate.id, title = "Window " .. candidate.id }
    end
  end
  if #targets == 0 then return nil, "no-other-window" end
  return targets
end

function Manager:move_active_to_window(source_id, destination_id, placement)
  if self.options.record then return nil, "session moves are unavailable while --record is active" end
  local source, destination_or_reason = transfer_endpoints(self, source_id, destination_id)
  if source == nil then return nil, destination_or_reason end
  local destination = destination_or_reason
  if placement then
    if not destination.adapter.can_accept_split then return nil, "target-split-unavailable" end
    local fits, reason = destination.adapter.can_accept_split(placement)
    if not fits then return nil, reason end
  end
  if type(source.adapter.begin_transfer) ~= "function" or type(source.adapter.restore_transfer) ~= "function" or type(source.adapter.complete_transfer) ~= "function" then
    return nil, "source-transfer-unavailable"
  end
  local session, reason = source.adapter.begin_transfer(placement and placement.source_pane_id)
  if session == nil then return nil, reason end
  local accepted, accept_reason = destination.adapter.accept_transfer(session, placement)
  if not accepted then
    assert(source.adapter.restore_transfer(session), "failed session transfer must restore the source exactly once")
    return nil, accept_reason
  end
  assert(source.adapter.complete_transfer(session))
  self:mark_layout_dirty()
  return true
end

function Manager:move_active_to_next_window(source_id)
  local targets, reason = self:session_targets(source_id)
  if targets == nil then return nil, reason end
  return self:move_active_to_window(source_id, targets[1].id)
end

function Manager:duplicate_active_to_window(source_id, destination_id)
  if self.options.record then return nil, "session duplication is unavailable while --record is active" end
  local source, destination_or_reason = transfer_endpoints(self, source_id, destination_id)
  if source == nil then return nil, destination_or_reason end
  local destination = destination_or_reason
  if type(source.adapter.new_session) ~= "function" or type(source.adapter.destroy_session) ~= "function" then return nil, "source-duplication-unavailable" end
  local session, session_reason = source.adapter.new_session()
  if session == nil then return nil, session_reason or "session-create-failed" end
  local accepted, reason = destination.adapter.accept_transfer(session)
  if not accepted then source.adapter.destroy_session(session); return nil, reason end
  self:mark_layout_dirty()
  return true
end

function Manager:duplicate_active_to_next_window(source_id)
  local targets, reason = self:session_targets(source_id)
  if targets == nil then return nil, reason end
  return self:duplicate_active_to_window(source_id, targets[1].id)
end

function Manager:confirm_transfer(target_id)
  local target = self:controller(target_id)
  if target == nil or target.options.transfer_source_id == nil or target.options.moved_session == nil then return nil, "unknown-transfer" end
  local source = self:controller(target.options.transfer_source_id)
  if source == nil or source.adapter == nil then return nil, "transfer-source-closed" end
  assert(source.adapter.complete_transfer(target.options.moved_session))
  target.options.transfer_confirmed = true
  self:mark_layout_dirty()
  return true
end

function Manager:_restore_failed_transfer(controller)
  if controller.options.transfer_confirmed or controller.options.moved_session == nil or controller.options.transfer_source_id == nil then return end
  local source = self:controller(controller.options.transfer_source_id)
  if source and source.adapter then
    local restored = source.adapter.restore_transfer(controller.options.moved_session)
    if restored then controller.options.moved_session = nil end
  end
end

function Manager:request_window(configuration_path, request)
  if self.options.record then return nil, "new windows are unavailable while --record is active" end
  local intent, intent_reason = window_request(self, request)
  if intent == nil then return nil, intent_reason end
  local options = copy_options(self.options)
  options.application = self
  options.command = intent.command
  options.multi_window_smoke_requester = false
  options.session_move_smoke_requester = false
  options.workspace_smoke = false
  options.host_tab = intent.kind == "host-tab"
  options.host_tab_source_id = intent.source_controller_id
  options.initial_cwd = intent.initial_cwd
  clear_one_shot_smokes(options)
  options.initial_profile = intent.profile
  options.config = configuration_path or self.options.config
  local controller, reason = self:_start(options)
  if controller == nil then return nil, reason end
  controller.requested_window = true
  controller.project = intent.source_controller_id and self:controller(intent.source_controller_id).project
  return true, controller.id
end

-- Open a tab closed from the source window's group again, with its live shells.
function Manager:reopen_tab(source_id, configuration_path)
  if self:window_count() >= self.maximum_windows then return nil, "window-limit" end
  local entry = self.closed_tabs:take(source_id)
  if not entry then return nil, "nothing-to-undo" end
  local options = copy_options(self.options)
  options.application = self
  options.command = nil
  options.multi_window_smoke_requester = false
  options.session_move_smoke_requester = false
  options.workspace_smoke = false
  clear_one_shot_smokes(options)
  options.config = configuration_path or self.options.config
  options.geometry = entry.geometry
  options.host_tab = true
  options.host_tab_source_id = source_id
  options.reopened_tab = entry
  local controller = assert(self:_start(options))
  controller.requested_window = true
  controller.project = self:controller(source_id) and self:controller(source_id).project
  return true, controller.id
end

function Manager:await_events(window, timeout)
  assert(window ~= nil, "live window controller yielded without a native window")
  assert(type(timeout) == "number" and timeout >= 0, "live window controller yielded an invalid timeout")
  return coroutine.yield({ kind = "wait-events", timeout = timeout, window = window })
end

function Manager:stop_child(pty)
  if not self.child_shutdown then self.child_shutdown = require("kiwi.process.pty").shutdown_queue() end
  self.child_shutdown:add(pty)
end

function Manager:_remove(index)
  local controller = self.controllers[index]
  self:_restore_failed_transfer(controller)
  -- A window that failed to open never took over the shells it was given.
  if controller.options.reopened_tab then self.closed_tabs:discard(controller.options.reopened_tab) end
  table.remove(self.controllers, index)
  if controller.project then self:projects():release(controller.project) end
  if self.quick then self.quick.wake_at = true end
end

function Manager:_resume(index)
  local controller = self.controllers[index]
  if controller == nil then return true end
  local ok, signal = coroutine.resume(controller.thread)
  if not ok then
    self:_restore_failed_transfer(controller)
    return nil, signal
  end
  if coroutine.status(controller.thread) == "dead" then
    self:_remove(index)
    return true
  end
  if type(signal) ~= "table" or signal.kind ~= "wait-events" or signal.window == nil or type(signal.timeout) ~= "number" or signal.timeout < 0 then
    return nil, "live window controller yielded an invalid scheduler signal"
  end
  controller.window = signal.window
  controller.timeout = signal.timeout
  controller.state = "waiting"
  return true
end

function Manager:_start_pending()
  local index = 1
  while index <= #self.controllers do
    if self.controllers[index].state == "new" then
      local controller = self.controllers[index]
      local resumed, reason = self:_resume(index)
      if not resumed and not controller.requested_window then return nil, reason end
      if not resumed then
        self:_remove(index)
        io.stderr:write("Kiwi could not open a requested window: ", tostring(reason), "\n")
      end
      if self.controllers[index] == controller and controller.state == "new" then
        return nil, "live window controller did not enter the event scheduler"
      end
      if self.controllers[index] == controller then index = index + 1 end
    else
      index = index + 1
    end
  end
  return true
end

function Manager:_wait_for_controllers()
  local windows = {}
  local timeout
  for _, controller in ipairs(self.controllers) do
    if controller.state == "waiting" then
      windows[#windows + 1] = controller.window
      timeout = timeout and math.min(timeout, controller.timeout) or controller.timeout
    end
  end
  if #windows == 0 then
    if not self.quick or #self.controllers > 0 then return true end
    timeout = math.huge
  end
  if self.child_shutdown then
    local child_timeout = self.child_shutdown:poll()
    timeout = math.min(timeout, child_timeout)
  end
  if self.control then timeout = self.control:timeout(timeout) end
  if self.scripting then timeout = self.scripting:timeout(timeout) end
  if self.quick then timeout = self.quick:timeout(timeout) end
  if self.overview then timeout = self.overview:timeout(timeout) end
  if self.menu_bar then timeout = self.menu_bar:timeout(timeout) end
  if self.notch then timeout = self.notch:timeout(timeout) end
  if self.command_stats then timeout = self.command_stats:timeout(timeout) end
  if self.project_spaces then timeout = self.project_spaces:timeout(timeout) end
  if self.agents then timeout = self.timeline:timeout(self.agents:timeout(timeout)) end
  if self.inbox then timeout = self.inbox:timeout(timeout) end
  if self.notes then timeout = self.notes:timeout(timeout) end
  if self.browser then timeout = self.browser:timeout(timeout) end
  -- GLFW owns one process-wide event queue, so controllers yield here rather than polling independently.
  local trace = self.options.performance_trace
  local started = trace and trace.clock()
  self.window_api.wait_events_for(timeout or 0, windows)
  self.window_api.poll_events_for(windows)
  if trace then trace:record("event-wait", 0, started, (timeout or 0) * 1000, #windows) end
  return true
end

function Manager:_run_controllers()
  local index = 1
  while index <= #self.controllers do
    local controller = self.controllers[index]
    if controller.state == "waiting" then
      local resumed, reason = self:_resume(index)
      if not resumed then return nil, reason end
    end
    -- Closing a controller shifts its successor into this slot.
    if self.controllers[index] == controller then index = index + 1 end
  end
  return true
end

local function run(self)
  if self.options.record and self.options.multi_window_smoke then error("--multi-window-smoke is unavailable while --record is active") end
  local restored = not self.project_plan and self:_read_layout()
  if self.project_plan then
    local started, reason = self:projects():start(self.project_plan, true)
    if started == nil then error(reason) end
  elseif restored then
    local grouped = {}
    local function start_window(index, source)
      local item = restored.windows[index]
      local options = copy_options(self.options)
      options.application = self
      options.command = nil
      options.geometry = item.geometry
      options.restored_workspace = item.workspace
      options.restored_history = item.history
      options.layout_restored = true
      options.host_tab = source ~= nil
      options.host_tab_source_id = source and source.id
      options.workspace_smoke = false
      options.multi_window_smoke_requester = false
      options.session_move_smoke_requester = false
      local started, reason = self:_start(options)
      if started == nil then error(reason) end
      return started
    end
    for _, group in ipairs(restored.native_groups or {}) do
      local source
      for _, index in ipairs(group.windows) do
        grouped[index] = true
        source = start_window(index, source)
      end
      self:select_tab_later(source, group.selected)
    end
    for index in ipairs(restored.windows) do
      if not grouped[index] then start_window(index) end
    end
  else
    local initial = copy_options(self.options)
    initial.application = self
    initial.multi_window_smoke_requester = initial.multi_window_smoke == true
    initial.session_move_smoke_requester = initial.session_move_smoke == true
    local started, reason = self:_start(initial)
    if started == nil then error(reason) end
  end
  local window_api = self.window_api
  while #self.controllers > 0 or self.quick and self.quick:keeps_running() do
    if self.quick and window_api.hold then window_api.hold(self.quick:keeps_running()) end
    local pool = window_api.begin_turn and window_api.begin_turn()
    local pending, pending_reason = self:_start_pending()
    if not pending then error(pending_reason) end
    if self.pending_selections then
      for _, group in ipairs(self.pending_selections) do
        local window = group.controller.window
        if window and window.cocoa_select_window_tab and group.controller.adapter and group.controller.adapter.native_tab then
          window:cocoa_select_window_tab(group.index)
        end
      end
      self.pending_selections = nil
    end
    local waited, wait_reason = self:_wait_for_controllers()
    if not waited then error(wait_reason) end
    if self.quick then self.quick:pump() end
    if self.overview then self.overview:pump() end
    if self.menu_bar then self.menu_bar:pump() end
    if self.notch then self.notch:pump() end
    if self.settings_window then self.settings_window:pump() end
    if self.command_stats then self.command_stats:pump() end
    if self.project_spaces then self.project_spaces:pump() end
    if self.agents then self:pump_agents() end
    if self.notes then self.notes:pump(); self.compare:pump() end
    if self.saved_pages then self:restore_pages() end
    if self.browser then self.browser:pump() end
    if self.scripting then self:pump_script_menu() end
    if self.control then self.control:drain() end
    if self.apple_script then self.apple_script:pump() end
    local ran, run_reason = self:_run_controllers()
    if not ran then error(run_reason) end
    if self.agents then self.agents:update(); self.timeline:update() end
    if self.inbox then self.inbox:update() end
    if self.notes then self.notes:update() end
    if self.menu_bar and #self.controllers > 0 then self.menu_bar:update() end
    if self.notch then self.notch:update() end
    if self.options.welcome and self.settings_window then
      self.options.welcome, self.settings_window.welcome = nil, true
      self.settings_window:show()
    end
    if self.control then self.control:flush() end
    if self.scripting then self.scripting:run(); self:show_script_menu() end
    local written, write_reason = self:_write_layout()
    if not written then io.stderr:write("Kiwi layout persistence failed: ", write_reason or "unavailable", "\n") end
    if pool then window_api.end_turn(pool) end
  end
  local written, write_reason = self:_write_layout()
  if not written then io.stderr:write("Kiwi layout persistence failed: ", write_reason or "unavailable", "\n") end
end

function Manager:run()
  local ok, reason = xpcall(run, debug.traceback, self)
  self.closed_tabs:discard_all()
  if self.child_shutdown then self.child_shutdown:finish() end
  if self.apple_script then self.window_api.apple_script_listen(""); self.apple_script:stop() end
  if self.menu_bar then self.menu_bar:remove() end
  if self.notch then self.notch:remove() end
  if self.notes then self.window_api.notes_finish() end
  if self.browser then self.browser:quit() end
  if self.agents then self.window_api.keep_awake(false); self.window_api.changes_finish() end
  if self.quick then
    if self.quick.registered then self.window_api.quick_set_key(nil) end
    if self.window_api.hold then self.window_api.hold(false) end
  end
  if not ok then error(reason, 0) end
end

return Manager
