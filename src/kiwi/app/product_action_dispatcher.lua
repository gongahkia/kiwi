-- Product actions are host-neutral application intents. Native menus, the
-- command palette, local keybindings, and future automation adapters all
-- enter through this dispatcher rather than growing controller-specific paths.
local Actions = require("kiwi.app.actions")
local Config = require("kiwi.config")
local Filesystem = require("kiwi.platform.filesystem")
local Interaction = require("kiwi.app.interaction_actions")

local Dispatcher = {}
Dispatcher.__index = Dispatcher

local function report(context, message)
  if type(context.report) == "function" then context.report(message) end
end

local function rejected(context, subject, reason)
  report(context, "Kiwi " .. subject .. " rejected: " .. (reason or "unavailable"))
end

function Dispatcher.new(context)
  assert(type(context) == "table", "product action dispatcher needs a context")
  return setmetatable({ context = context }, Dispatcher)
end

local function function_capability(context, subject, name)
  local callback = context[name]
  if type(callback) == "function" then return callback end
  rejected(context, subject, "missing " .. name)
end

local function application_capability(context, subject, name)
  local application = context.application
  local callback = type(application) == "table" and application[name] or nil
  if type(callback) == "function" then return application, callback end
  rejected(context, subject, "missing application." .. name)
end

local function initial_working_directory(context)
  local callback = context.initial_working_directory
  if type(callback) ~= "function" then return nil end
  local cwd = callback()
  if type(cwd) == "string" and #cwd <= 2048 and cwd:sub(1, 1) == "/" and not cwd:find("\0", 1, true) then return cwd end
  return nil
end

local window_actions = {
  ["new-tab"] = { callback = "create_tab", subject = "tab creation" },
  ["close-pane"] = { callback = "close_active_pane", subject = "pane closure" },
  ["undo-close"] = { callback = "undo_close", subject = "undo close" },
  ["split-right"] = { callback = "create_split", argument = "vertical", subject = "vertical split" },
  ["split-down"] = { callback = "create_split", argument = "horizontal", subject = "horizontal split" },
}

function Dispatcher:perform_window_action(action, request)
  local context = self.context
  local operation = window_actions[action]
  if operation then
    local callback = context[operation.callback]
    if type(callback) ~= "function" then return nil, "missing " .. operation.callback, action end
    local completed, reason
    if request and action == "new-tab" then completed, reason = callback(nil, request.profile, request.cwd)
    elseif request and operation.argument then completed, reason = callback(operation.argument, request.profile, request.cwd)
    elseif operation.argument then completed, reason = callback(operation.argument)
    elseif action == "close-pane" then completed, reason = callback(request and request.final)
    else completed, reason = callback() end
    return completed, reason, operation.subject
  end
  if action == "new-window" then
    local application = context.application
    if not application or type(application.request_window) ~= "function" then
      return nil, "missing application.request_window", action
    end
    if type(context.configuration_path) ~= "function" then return nil, "missing configuration_path", action end
    local opened, reason = application:request_window(context.configuration_path(),
      request or { initial_cwd = initial_working_directory(context), kind = "standalone" })
    return opened, reason, "new-window request"
  end
  return nil, "unknown window action", action
end

function Dispatcher:handle(action)
  local context = self.context
  local script_action = Actions.lua_action(action)
  if script_action then
    local callback = function_capability(context, action, "run_script_action")
    if callback then callback(script_action) end
    return true, false
  end
  local mode = Actions.mode_action(action)
  if mode or action == "exit-mode" then
    local callback = function_capability(context, action, "set_key_mode")
    if callback then callback(mode) end
    return true, false
  end
  if action == "quit-application" then
    local application, quit = application_capability(context, "quit", "quit")
    if quit then quit(application) end
    return true, false
  end
  local interaction_kind = Interaction.kinds[action]
  if interaction_kind then
    local callback = function_capability(context, action, "perform_" .. interaction_kind .. "_action")
    if callback == nil then return true, false end
    local changed, reason = callback(action)
    if changed == nil then rejected(context, action, reason) end
    return true, interaction_kind == "workspace" and changed == true and action ~= "toggle-pane-zoom"
  end
  if action == "command-palette" then
    local host = context.host
    local configuration = function_capability(context, "command palette", "configuration")
    local application, mark_layout_dirty = application_capability(context, "command palette", "mark_layout_dirty")
    if type(host) ~= "table" or type(host.show_command_palette) ~= "function" or context.window == nil or configuration == nil or application == nil then
      report(context, "Kiwi command palette unavailable: this host has no native palette bridge")
      return true, false
    end
    local shortcuts = context.shortcut_labels and context.shortcut_labels()
    local current = configuration()
    local entries = Actions.palette_entries(current.command_palette_entries, shortcuts,
      context.session_picker ~= nil, context.save_workspace_template ~= nil,
      context.open_profile ~= nil and #(current.profiles or {}) > 0)
    local choose
    if context.script_entries then entries = context.script_entries(entries, shortcuts) end
    if context.palette then entries, choose = context.palette(entries) end
    local opened, reason = host.show_command_palette(context.window, entries, function(selected)
      if choose and choose(selected) then return end
      local handled, layout_changed = self:handle(selected)
      if handled and layout_changed then mark_layout_dirty(application) end
    end)
    if not opened then report(context, "Kiwi command palette unavailable: " .. (reason or "unknown error")) end
    return true, false
  end
  if action == "open-profile" then
    local choose = function_capability(context, "profile picker", "open_profile")
    if choose then
      local opened, reason = choose()
      if not opened then rejected(context, "profile picker", reason) end
    end
    return true, false
  end
  if action == "reconnect-session" then
    local picker = context.session_picker
    if picker then picker:request()
    else rejected(context, "session picker", "unavailable on this host") end
    return true, false
  end
  if action == "save-workspace-template" then
    local save = function_capability(context, "workspace template", "save_workspace_template")
    if save then
      local opened, reason = save()
      if not opened then rejected(context, "workspace template", reason) end
    end
    return true, false
  end
  if action == "next-tab" then
    local focus_next_tab = function_capability(context, "next-tab", "focus_next_tab")
    return true, focus_next_tab and focus_next_tab() == true or false
  end
  if window_actions[action] or action == "new-window" then
    local completed, reason, subject = self:perform_window_action(action)
    if not completed then rejected(context, subject, reason) end
    return true, completed == true and action ~= "new-window"
  end
  if action == "open-configuration" then
    local host = context.host
    local configuration_path = function_capability(context, "configuration opener", "configuration_path")
    local set_configuration_path = function_capability(context, "configuration opener", "set_configuration_path")
    if type(host) ~= "table" or type(host.open_text_file) ~= "function" or context.window == nil or configuration_path == nil or set_configuration_path == nil then
      report(context, "Kiwi configuration opener unavailable: this host has no text-file opener")
      return true, false
    end
    local path = Config.edit_path(context.explicit_configuration_path, configuration_path())
    if path == nil then
      report(context, "Kiwi configuration opener unavailable: no default configuration path")
      return true, false
    end
    if configuration_path() == nil then
      local initialized, reason = (context.ensure_configuration_file or Filesystem.ensure_new_file)(path, Config.edit_template)
      if not initialized then
        rejected(context, "configuration initialization", reason)
        return true, false
      end
      set_configuration_path(path)
    end
    local opened, reason = host.open_text_file(context.window, path)
    if not opened then rejected(context, "configuration opener", reason) end
    return true, false
  end
  local target_index = Actions.session_target_index(action)
  if target_index ~= nil then
    local selection = self.pending_session_target_selection
    self.pending_session_target_selection = nil
    if selection == nil then
      rejected(context, "session target selection", "no active destination chooser")
      return true, false
    end
    if selection.source_id ~= context.controller_id then
      rejected(context, "session target selection", "source window changed")
      return true, false
    end
    local target = selection.targets[target_index]
    if target == nil then
      rejected(context, "session target selection", "unknown selected target")
      return true, false
    end
    local application, transfer = application_capability(context, "session target selection", selection.operation == "move" and "move_active_to_window" or "duplicate_active_to_window")
    if application == nil then return true, false end
    local completed, reason = transfer(application, selection.source_id, target.id)
    if not completed then rejected(context, "session target selection", reason) end
    return true, completed == true
  end
  if action == "move-session-select-window" or action == "duplicate-session-select-window" then
    local active_session = function_capability(context, "session target selection", "active_session")
    local application, session_targets = application_capability(context, "session target selection", "session_targets")
    local host = context.host
    if active_session == nil or application == nil then return true, false end
    if type(active_session()) ~= "table" then
      rejected(context, "session target selection", "no active terminal session")
      return true, false
    end
    if type(host) ~= "table" or type(host.show_command_palette) ~= "function" or context.window == nil then
      rejected(context, "session target selection", "this host has no native destination chooser")
      return true, false
    end
    local targets, reason = session_targets(application, context.controller_id)
    if targets == nil or type(targets) ~= "table" or #targets == 0 then
      rejected(context, "session target selection", reason or "no-other-window")
      return true, false
    end
    local operation = action == "move-session-select-window" and "move" or "duplicate"
    local entries = Actions.session_target_entries(targets, operation)
    self.pending_session_target_selection = { operation = operation, source_id = context.controller_id, targets = targets }
    local opened, open_reason = host.show_command_palette(context.window, entries, function(selected)
      local handled, layout_changed = self:handle(selected)
      local mark_layout_dirty = type(context.application) == "table" and context.application.mark_layout_dirty or nil
      if handled and layout_changed and type(mark_layout_dirty) == "function" then mark_layout_dirty(context.application) end
    end)
    if not opened then
      self.pending_session_target_selection = nil
      rejected(context, "session target selection", open_reason)
    end
    return true, false
  end
  if action == "move-session-new-window" or action == "move-session-next-window" then
    local active_session = function_capability(context, "session move", "active_session")
    local application, move_session = application_capability(context, "session move", action == "move-session-next-window" and "move_active_to_next_window" or "move_active_to_new_window")
    if active_session == nil or application == nil then return true, false end
    local session = active_session()
    if type(session) ~= "table" then
      rejected(context, "session move", "no active terminal session")
      return true, false
    end
    if context.session_move_smoke_requester then session.session_move_smoke_source_id = context.controller_id end
    local moved, reason
    if action == "move-session-next-window" then
      moved, reason = move_session(application, context.controller_id)
    else
      moved, reason = move_session(application, context.controller_id)
    end
    if not moved then rejected(context, "session move", reason) end
    return true, moved == true
  end
  if action == "duplicate-session-new-window" or action == "duplicate-session-next-window" then
    local duplicated, reason
    if action == "duplicate-session-next-window" then
      local application, duplicate_active_to_next_window = application_capability(context, "session duplication", "duplicate_active_to_next_window")
      if application == nil then return true, false end
      duplicated, reason = duplicate_active_to_next_window(application, context.controller_id)
    else
      local application, request_window = application_capability(context, "session duplication", "request_window")
      local configuration_path = function_capability(context, "session duplication", "configuration_path")
      if application == nil or configuration_path == nil then return true, false end
      duplicated, reason = request_window(application, configuration_path(), {
        initial_cwd = initial_working_directory(context),
        kind = "standalone",
      })
    end
    if not duplicated then rejected(context, "session duplication", reason) end
    return true, false
  end
  if action == "reload-config" then
    local request_configuration_reload = function_capability(context, "reload-config", "request_configuration_reload")
    if request_configuration_reload == nil then return true, false end
    request_configuration_reload()
    return true, false
  end
  return false, false
end

return Dispatcher
