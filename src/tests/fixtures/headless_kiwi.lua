-- A Kiwi without windows for tests of the control API: real workspaces, shells, settings, agents, notes and
-- socket, with only AppKit's part replaced. Prints "ready" and runs until the file quit appears in KIWI_TEST_DIR.
local ffi = require("ffi")
require("kiwi.process.pty")
local Terminal = require("kiwi.session.terminal")
local Workspace = require("kiwi.session.workspace")
local Pty = require("kiwi.process.pty")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local Filesystem = require("kiwi.platform.filesystem")
local Manager = require("kiwi.app.window_manager")
local Status = require("kiwi.terminal.command_status")
local clock = require("kiwi.bench.process_metrics").monotonic_seconds
require("kiwi.platform.window").clock = clock -- what command regions and the API measure with

local directory = assert(os.getenv("KIWI_TEST_DIR"))
local path = directory .. "/config"
local function write(name, text) local file = assert(io.open(directory .. "/" .. name, "ab")); file:write(text, "\n"); file:close() end
local function none() end
local function read(name) local file = io.open(name, "rb"); local text = file and file:read("*a"); if file then file:close() end; return text end
local api = setmetatable({ clock = clock, notes_text = function(file) return read(file) end, notes_add = function(file, text)
  local out = io.open(file, "ab"); if not out then return false end; out:write(text, "\n"); out:close(); return true end }, { __index = function() return none end })
api.quick_screen = nil
local Window = require("kiwi.platform.window") -- the script's menus are the real ones, in a stand-in menu bar
for _, name in ipairs({ "script_menu_set", "script_menu_take", "apple_script_listen", "apple_script_take", "apple_script_reply" }) do api[name] = Window[name] end
local menu_keys
api.menu_shortcuts = function() return menu_keys end
assert(Window.script_menu_test("stand-in"))

local manager = Manager.new(none, { config = path }, { window_api = api, clock = clock })
local transport = assert(require("kiwi.platform.control_socket").listen(os.getenv("KIWI_TEST_CONTROL")))
manager.control = require("kiwi.app.workspace_control").new(manager, transport)
manager.control.access = assert(require("kiwi.app.control_schema").access(os.getenv("KIWI_TEST_ACCESS") or "full"))
manager.project_spaces = require("kiwi.app.projects").new(manager, api, require("kiwi.session.project_store").new(directory .. "/projects"))
manager.command_log = require("kiwi.session.command_log").new({ path = directory .. "/history" })
manager.command_history = Status.new_history()
-- The surfaces that need a screen, as switches.
manager.quick = { visible = false }
function manager:toggle_quick_terminal() self.quick.visible = not self.quick.visible; return true end
manager.overview = { active = false, toggle = function(self) self.active = not self.active; return true end }

local configuration
local reload = true
local function new_session(cwd)
  local session = { terminal = Terminal.new({ columns = 80, rows = 20, rewind_memory = 1024 * 1024, rewind_clock = nil,
    state_options = { shell_integration = { clock = clock }, command_regions = { clock = clock } } }) }
  session.pty = Pty.spawn({ "/bin/zsh", "-i" }, 80, 20, { TERM = "xterm-kiwi", ZDOTDIR = directory, HISTFILE = "" }, { cwd = cwd or directory })
  return session
end
local function window(id)
  local workspace = Workspace.new()
  assert(workspace:new_tab(new_session()))
  local controller = { id = id, options = {}, state = "waiting", window = setmetatable({}, { __index = function() return none end }) }
  local function focus(pane) return workspace:focus_pane(pane) end
  local function split(direction, cwd, command)
    local session = new_session(cwd)
    if command then session.pin = command end
    return workspace:split(direction, session)
  end
  local dispatcher
  dispatcher = require("kiwi.app.product_action_dispatcher").new({ application = manager, controller_id = id,
    create_split = function(direction, _, cwd) return split(direction, cwd) end,
    create_tab = function(_, _, cwd) return workspace:new_tab(new_session(cwd)) end,
    close_active_pane = function() local pane = workspace:active_pane(); pane.session.pty:hangup(); return workspace:close_pane(pane.id) end,
    report = function(message) dispatcher.rejection = message end,
    run_script_action = function(name) local pane = workspace:active_pane()
      return manager:run_script_action(name, { window_id = id, tab_id = pane.tab_id, pane_id = manager.control:pane_id(pane.session) }) end,
    perform_terminal_action = function(action) return require("kiwi.app.interaction_actions").terminal(action, Terminal.state(workspace:active_pane().session.terminal)) end,
    perform_workspace_action = function(action) return require("kiwi.app.interaction_actions").workspace(action, workspace, 80, 20) end })
  controller.adapter = { snapshot = none, workspace = function() return workspace end, looked_at = none, focus_pane = focus, bring_forward = none,
    directory = function() return Pty.local_working_directory(Terminal.state(workspace:active_pane().session.terminal).shell.current_directory) end,
    reload_configuration = function() reload = true end,
    control = { workspace = function() return workspace end, profiles = function() return configuration.profiles end, focus = focus, request_focus = none,
      describe_pane = function(session) local state = Terminal.state(session.terminal)
        return { pid = tonumber(session.pty.pid), title = session.control_title or state.title, cwd = Pty.local_working_directory(state.shell.current_directory) } end,
      perform = function(action, request) return dispatcher:perform_window_action(action, request) end,
      pane_layout = function(action) return require("kiwi.app.interaction_actions").workspace(action, workspace, 80, 20) end,
      focus_tab = function(tab) return workspace:focus_tab(tab) end, close_tab = function(tab) return workspace:close_tab(tab) end,
      rename = function(pane, title) workspace.panes[pane].session.control_title = title end,
      send_text = function(pane, text, paste) local session = workspace.panes[pane].session
        local bytes = require("kiwi.app.pane_text").input(Terminal.state(session.terminal), text, paste)
        return session.pty:enqueue(bytes) and #bytes or nil, "the program is not reading input" end,
      get_text = function(pane, first, last, maximum) return require("kiwi.app.pane_text").read(Terminal.state(workspace.panes[pane].session.terminal), first, last, maximum) end,
      user_vars = function(pane) return Terminal.state(workspace.panes[pane].session.terminal).user_vars end,
      program_status = function(pane) return Terminal.state(workspace.panes[pane].session.terminal).program_status:list() end,
      notify = function(_, title, body) write("notifications", title .. ": " .. body); return true end,
      open_pin = function(definition) return split("vertical", definition.directory, definition) end,
      run_action = function(action) dispatcher.rejection = nil; local handled = dispatcher:handle(action)
        if dispatcher.rejection then return nil, dispatcher.rejection end
        return handled or nil, "this window cannot do that" end } }
  manager.controllers[#manager.controllers + 1] = controller
end

local menu_generation
local function configure()
  local ok, loaded = pcall(Config.load, path, none, { appearance = "dark" })
  if not ok then return manager:settings_rejected(loaded) end
  configuration = loaded
  manager:configure_settings(loaded, path)
  manager:configure_command_log(loaded)
  manager:configure_menu_bar(loaded); manager:configure_notch(loaded)
  manager:configure_agents(loaded); manager:configure_text(loaded); manager.notes:register(1, manager.controllers[1].window)
  manager:configure_apple_script(loaded)
  manager:configure_script(loaded.script, loaded.script_source)
  manager:configure_events(loaded)
end

local function read_panes(controller)
  for _, pane in pairs(controller.adapter.workspace().panes) do
    local session = pane.session
    local output = session.pty:read_available()
    if #output > 0 then session.terminal:write(output) end
    local state = Terminal.state(session.terminal)
    for _, response in ipairs(state:pop_responses()) do session.pty:enqueue(response) end
    Status.observe(state, manager.command_history, function(region)
      manager.command_log:observe(region, state)
      manager.control:publish("command-finished", controller.id, session, region.exit_status)
    end)
    session.pty:flush()
    if not session.gone and session.pty:poll_exit() and session.pty.eof then
      session.gone = true
      manager.control:publish("process-exited", controller.id, session, session.pty.exit_status.code)
    end
  end
end

local answers = { menu = Window.script_menu_test, access = function(wanted) manager.control.access = assert(require("kiwi.app.control_schema").access(wanted)) end }

Filesystem.ensure_new_file(path, "")
window(1)
io.stdout:write("ready\n"); io.stdout:flush()
while not Filesystem.kind(directory .. "/quit") do
  if reload then reload = false; configure() end
  manager.control:drain()
  if manager.apple_script then manager.apple_script:pump() end
  for _, controller in ipairs(manager.controllers) do read_panes(controller) end
  manager.agents:update()
  manager.control:flush()
  if manager.scripting then
    manager:pump_script_menu()
    manager.scripting:run()
    if menu_generation ~= manager.scripting.generation then
      menu_generation = manager.scripting.generation
      menu_keys = require("kiwi.app.actions").new(manager.scripting:keys(configuration.keybindings), require("kiwi.ffi.glfw").constants, "OSX"):menu_shortcuts()
    end
    manager:show_script_menu()
  end
  for name, answer in pairs(answers) do -- what a test asks in a file
    local file = directory .. "/" .. name .. "-"
    local asked = read(file .. "request")
    if asked then
      os.remove(file .. "request")
      write(name .. "-answer.part", answer(asked) or "none")
      os.rename(file .. "answer.part", file .. "answer")
    end
  end
  local source = read(directory .. "/apple-request") -- AppleScript, which this very process runs and answers
  if source then os.remove(directory .. "/apple-request") end
  local said = Window.apple_script_test(source)
  if said then write("apple-answer.part", said); os.rename(directory .. "/apple-answer.part", directory .. "/apple-answer") end
  ffi.C.usleep(2000)
end
if manager.apple_script then Window.apple_script_listen(""); manager.apple_script:stop() end
assert(manager.control.waiting == 0 and manager.control.looking == 0, "waiting clients leaked")
if manager.scripting then write("titles", manager.scripting:title("window")) end
transport:close()
for _, controller in ipairs(manager.controllers) do for _, pane in pairs(controller.adapter.workspace().panes) do pane.session.pty:shutdown() end end
