-- Project spaces: a window's tabs, splits and directories, saved for a folder.
-- The store is src/kiwi/session/project_store.lua; the sheets are
-- native/projects.swift. Palette choices and sheet answers arrive inside AppKit
-- calls, so they are only noted there and acted on in `pump`.
--
-- An AppKit tab is a window with its own controller, so a project's window is a
-- tab group. Its controllers carry `project`, the folder, and new tabs inherit it.
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")
local Pin = require("kiwi.app.pin")
local Status = require("kiwi.terminal.command_status")
local Store = require("kiwi.session.project_store")
local Template = require("kiwi.app.workspace_template")
local Terminal = require("kiwi.session.terminal")
local WindowTitle = require("kiwi.app.window_title")

local Projects = { closing_seconds = 10, maximum_listed = 70 }
Projects.__index = Projects

function Projects.new(manager, api, store)
  return setmetatable({ manager = manager, api = api, store = store or Store.new(), open_folders = {}, queue = {}, now = os.time }, Projects)
end

local function name_of(folder) return folder:match("([^/]+)/*$") or folder end

local function directory_exists(path) return path ~= nil and Filesystem.kind(path) == "dir" end

local function canonical(path)
  local place = path and Filesystem.realpath(path)
  return directory_exists(place) and place or nil
end

-- The repository around a directory, else the directory. Only looks for the name
-- `.git`; no file of the project is read. The home folder is never the answer for
-- something inside it, or dotfiles kept in a repository would claim everything.
function Projects.folder_for(directory, home)
  local candidate = directory
  while candidate and candidate ~= "" and candidate ~= home do
    if Filesystem.kind(candidate .. "/.git") then return candidate end
    candidate = candidate:match("^(.*)/[^/]+$")
  end
  return directory
end

function Projects.relative(folder, directory)
  if not directory then return "." end
  local prefix = folder == "/" and "/" or folder .. "/"
  for _, path in ipairs({ directory, Filesystem.realpath(directory) or directory }) do -- a shell reports symlinks as typed
    path = #path > 1 and path:gsub("/+$", "") or path
    if path == folder then return "." end
    if path:sub(1, #prefix) == prefix then return path:sub(#prefix + 1) end
  end
  return directory
end

-- A saved directory that has gone becomes the nearest one left in the project.
function Projects.directory(folder, saved)
  if saved == "." then return folder end
  if saved:sub(1, 1) == "/" then return directory_exists(saved) and saved or folder end
  while saved do
    local path = (folder == "/" and "" or folder) .. "/" .. saved
    if directory_exists(path) then return path end
    saved = saved:match("^(.*)/[^/]+$")
  end
  return folder
end

-- A saved pin with its folder where the project is now. One that has gone stays, and the pin says so.
function Projects.pin(folder, saved)
  local directory = type(saved) == "table" and saved.directory
  if type(directory) ~= "string" then return nil end
  if directory == "." then directory = folder
  elseif directory:sub(1, 1) ~= "/" then directory = (folder == "/" and "" or folder) .. "/" .. directory end
  local file = saved.file
  if type(file) == "string" and file:sub(1, 1) ~= "/" then file = (folder == "/" and "" or folder) .. "/" .. file end
  return (Pin.validate({ version = saved.version, command = saved.command, directory = directory, automatic = saved.automatic, every = saved.every, file = file }))
end

local function saved_pins(folder, session)
  if not session.pin then return session.space and session.space.pins end
  local pin = Pin.saved(session.pin, Terminal.state(session.terminal).user_vars)
  pin.directory = Projects.relative(folder, pin.directory)
  pin.file = pin.file and Projects.relative(folder, pin.file)
  return { pin }
end

-- One workspace template per tab, and which tab to select.
function Projects.templates(space)
  local launches, templates, active = {}, {}, 1
  for _, pane in ipairs(space.panes) do
    local launch = { id = pane.id, directory = Projects.directory(space.folder, pane.directory), profile = pane.profile,
      space = { command = pane.command, pins = pane.pins } }
    launches[pane.id] = launch
    local pin = pane.pins and Projects.pin(space.folder, pane.pins[1])
    if pin then
      launch.pin, launch.profile, launch.space.command = pin, nil, nil
      launch.directory = false -- the runner starts in Kiwi's own folder
      launch.command = Pin.command(pin, nil, arg and arg[-1] or "luajit", assert(package.searchpath("kiwi.app.main", package.path)), true)
    end
  end
  for index, tab in ipairs(space.workspace.tabs) do
    local own = {}
    local function visit(node)
      if node.kind == "leaf" then own[node.pane_id] = launches[node.pane_id] else visit(node.first); visit(node.second) end
    end
    visit(tab.root)
    templates[index] = { version = 2, workspace = { active_tab_id = tab.id, tabs = { tab } }, launches = own, initial_pane = tab.active_pane_id }
    if tab.id == space.workspace.active_tab_id then active = index end
  end
  return templates, active
end

local function plain(folder)
  return { version = 1, folder = folder, opened_at = 0, save_on_close = false,
    workspace = { active_tab_id = 1, tabs = { { id = 1, active_pane_id = 1, root = { kind = "leaf", pane_id = 1 } } } },
    panes = { { id = 1, directory = "." } } }
end

-- A pane opened from a project: type the command the user saved for it, at the
-- first prompt or at once when the shell will not report one.
function Projects.adopt(session, launch)
  session.space = launch.space or {}
  if launch.pin then session.pin, session.pty.startup_command, session.pty.startup_directory = launch.pin, nil, launch.pin.directory; return end
  if not session.space.command then return end
  if session.pty.integrated then session.startup_pending = true
  else session.pty:enqueue(session.space.command .. "\r") end
end

function Projects.at_prompt(session)
  if not session.startup_pending then return end
  session.startup_pending = nil
  session.pty:enqueue(session.space.command .. "\r")
end

-- The controllers in one window, in tab order, and the selected one.
function Projects:group(controller)
  local function membership(item) if item.adapter and item.adapter.native_tab then return item.adapter.native_tab() end end
  local id = membership(controller)
  if not id then return { controller }, controller end
  local places, group, selected = {}, {}, controller
  for _, item in ipairs(self.manager.controllers) do
    local other, index, _, front = membership(item)
    if other == id then
      group[#group + 1], places[item] = item, index
      if front then selected = item end
    end
  end
  table.sort(group, function(a, b) return places[a] < places[b] end)
  return group, selected
end

function Projects:members(folder, except)
  local found = {}
  for _, controller in ipairs(self.manager.controllers) do
    if controller.project == folder and controller.id ~= except then found[#found + 1] = controller end
  end
  return found
end

-- The window with most of a project's tabs: one dragged out does not take the project along.
function Projects:window_of(folder)
  local best, best_selected, most = nil, nil, 0
  for _, controller in ipairs(self:members(folder)) do
    if controller.adapter then
      local group, selected = self:group(controller)
      local count = 0
      for _, item in ipairs(group) do if item.project == folder then count = count + 1 end end
      if count > most then best, best_selected, most = group, selected, count end
    end
  end
  return best, best_selected
end

function Projects:bring_forward(folder)
  local _, selected = self:window_of(folder)
  if selected then selected.adapter.bring_forward() end
  return true
end

-- Describe a window as a space, and list its sessions by the pane numbers used there.
function Projects:capture(group, selected, folder, save_on_close)
  local tabs, panes, sessions, pages, active = {}, {}, {}, {}, nil
  for _, controller in ipairs(group) do
    local workspace, snapshot = controller.adapter.workspace(), controller.adapter.snapshot().workspace
    local page = self.manager.browser and self.manager.browser:remembered(controller.id)
    if page then
      page.tab, page.path = #tabs + 1, page.path and Projects.relative(folder, page.path)
      pages[#pages + 1] = page
    end
    for _, tab in ipairs(snapshot.tabs) do
      local numbers = {}
      local function visit(node)
        if node.kind == "split" then return { kind = "split", direction = node.direction, ratio = node.ratio, first = visit(node.first), second = visit(node.second) } end
        local session = workspace.panes[node.pane_id].session
        local id = #panes + 1
        numbers[node.pane_id], sessions[id] = id, session
        local space = session.space or {}
        panes[id] = { id = id, directory = Projects.relative(folder, Template.directory(session)),
          profile = session.profile and session.profile.name, command = not session.pin and space.command or nil, pins = saved_pins(folder, session) }
        return { kind = "leaf", pane_id = id }
      end
      local root = visit(tab.root)
      tabs[#tabs + 1] = { id = #tabs + 1, root = root, active_pane_id = numbers[tab.active_pane_id] }
      if controller == selected and tab.id == snapshot.active_tab_id then active = #tabs end
    end
  end
  local geometry = selected.adapter.snapshot().geometry
  local space = { version = pages[1] and 2 or 1, pages = pages[1] and pages or nil, folder = folder, bookmark = self.api.project_bookmark(folder), opened_at = self.now(),
    save_on_close = save_on_close == true, geometry = geometry and { x = geometry.x, y = geometry.y, width = geometry.width, height = geometry.height },
    workspace = { active_tab_id = active or 1, tabs = tabs }, panes = panes }
  if not Store.validate(space) then space.geometry = nil end -- a window too small to come back to
  return space, sessions
end

-- One sheet at a time. `answer` runs in a later `pump`, or never if the window closes first.
function Projects:ask(id, request, answer)
  local controller = self.manager:controller(id)
  if self.answer then return nil, "answer the open project question first" end
  if not controller or not controller.window or not self.api.project_begin(controller.window, Json.encode(request)) then
    return nil, "this window cannot show the project sheet"
  end
  self.answer, self.asker = answer, id
  return true
end

function Projects:tell(id, title, text)
  if self:ask(id, { kind = "ask", title = title, text = text, buttons = { "OK" } }, function() end) then return end
  io.stderr:write("Kiwi project: ", title, " ", text, "\n")
end

local function changed_folder(self, space, place)
  local previous = space.folder
  space.folder, space.bookmark = place, self.api.project_bookmark(place)
  local saved, reason = self.store:save(space)
  if not saved then return nil, reason end
  self.store:forget(previous)
  return true
end

-- Where a missing folder went, if macOS still knows it. One in the Trash was deleted.
function Projects:moved(space)
  local place = space and space.bookmark and canonical(self.api.project_resolve(space.bookmark))
  if not place or place:find("/.Trash", 1, true) then return nil end
  if self.store:load(place) then return place end
  return changed_folder(self, space, place) and place or nil
end

-- What opening `place` takes: its space or a plain shell, and its lock.
-- Returns nil and "elsewhere" when another Kiwi has it open.
function Projects:prepare(place)
  local space, reason = self.store:load(place)
  local note = reason == "damaged" and "Its saved tabs could not be read. The file was kept beside the others with “damaged” in its name."
    or reason == "newer" and "A newer version of Kiwi saved its tabs, so they were left alone." or reason == "unavailable" and "Its saved tabs could not be opened." or nil
  local lock = self.store:lock(place)
  if not lock then return nil, "elsewhere" end
  local saved = space ~= nil
  space = space or plain(place)
  local templates, active = Projects.templates(space)
  if self.manager:window_count() + #templates > self.manager.maximum_windows then
    Store.unlock(lock)
    return nil, "It has " .. #templates .. " tabs, and Kiwi can have " .. self.manager.maximum_windows .. " tabs and windows open in all."
  end
  if saved then
    space.opened_at = self.now()
    self.store:save(space)
  end
  return { folder = place, lock = lock, templates = templates, active = active, geometry = space.geometry, pages = space.pages, save_on_close = space.save_on_close, note = note }
end

function Projects:start(plan, required)
  local first, source
  local pages = {}
  for _, page in ipairs(plan.pages or {}) do pages[page.tab] = page end
  for index, template in ipairs(plan.templates) do
    local controller, reason = self.manager:start_project_window(template, plan.geometry, source, required)
    if not controller then return nil, reason end
    controller.project = plan.folder
    first, source = first or controller, controller
    local page = pages[index]
    if page and self.manager.preview_configuration then
      if page.path and page.path:sub(1, 1) ~= "/" then page = setmetatable({ path = (plan.folder == "/" and "" or plan.folder) .. "/" .. page.path }, { __index = page }) end
      self.manager:preview():restore(controller.id, page)
    end
  end
  self.open_folders[plan.folder] = { lock = plan.lock, save_on_close = plan.save_on_close }
  if #plan.templates > 1 then self.manager:select_tab_later(source, plan.active) end
  self.api.project_listen()
  return first
end

function Projects:open(id, folder)
  local place = canonical(folder)
  if not place then
    local space = self.store:load(folder)
    place = self:moved(space)
    if not place then return self:missing(id, folder, space) end
  end
  if #self:members(place) > 0 then return self:bring_forward(place) end
  local plan, reason = self:prepare(place)
  if not plan then
    if reason == "elsewhere" then self.api.project_announce(place); return true end
    self:tell(id, "“" .. name_of(place) .. "” could not be opened.", reason)
    return true
  end
  local started, failure = self:start(plan)
  if not started then return nil, failure end
  if plan.note then self:tell(id, "“" .. name_of(place) .. "” opened without its tabs.", plan.note) end
  return true
end

function Projects:missing(id, folder, space)
  if not space then self:tell(id, "The folder could not be found.", folder); return true end
  return self:ask(id, { kind = "ask", title = "“" .. name_of(folder) .. "” could not be found.",
    text = "The folder was moved or deleted:\n" .. WindowTitle.fallback(folder, os.getenv("HOME")) .. "\n\nIts tabs are still saved. If it moved, show Kiwi where it is.",
    buttons = { "Locate…", "Cancel", "Forget Project" } }, function(answer)
    if answer.button == 3 then self.store:forget(folder)
    elseif answer.button == 1 then
      self:ask(id, { kind = "choose", prompt = "Locate", message = "Where is “" .. name_of(folder) .. "” now?" }, function(chosen)
        local place = canonical(chosen.folder)
        if not place then return end
        if self.store:load(place) then return self:tell(id, "“" .. name_of(place) .. "” already has saved tabs.", "Open it instead, or forget the missing project.") end
        local changed, reason = changed_folder(self, space, place)
        if changed then self:open(id, place) else self:tell(id, "The project could not be saved.", reason) end
      end)
    end
  end)
end

local function label(text, maximum) -- the end of a path tells folders apart
  if text:find("[\128-\255]") and not pcall(Json.decode, "\"" .. text .. "\"") then text = text:gsub("[\128-\255]", "?") end
  if #text <= maximum then return text end
  local start = #text - maximum + 4
  while start < #text and text:byte(start) >= 0x80 and text:byte(start) < 0xc0 do start = start + 1 end
  return "…" .. text:sub(start)
end

local function counted(count, word) return count .. " " .. word .. (count == 1 and "" or "s") end

-- The Open Project palette.
function Projects:choose(id)
  local controller = self.manager:controller(id)
  if not controller or not controller.window or not controller.window.show_cocoa_command_palette then return nil, "this window has no palette" end
  if self.manager.options.record then return nil, "projects are unavailable while --record is active" end
  local spaces, damaged = self.store:list()
  local entries, requests, home = {}, {}, os.getenv("HOME")
  local function add(title, description, request)
    entries[#entries + 1] = { action = tostring(#entries + 1), title = label(title, 120), description = label(description, 240) }
    requests[#entries] = request
  end
  for index = 1, math.min(#spaces, Projects.maximum_listed) do
    local space = spaces[index]
    local state = #self:members(space.folder) > 0 and " · Open now" or not directory_exists(space.folder) and " · Folder not found" or ""
    add(name_of(space.folder), WindowTitle.fallback(space.folder, home) .. " · " .. counted(#space.workspace.tabs, "tab") .. ", "
      .. counted(#space.panes, "pane") .. state, { kind = "open", folder = space.folder })
  end
  add("Open Folder…", "Choose a folder. Its tabs come back if you saved it before.", { kind = "folder" })
  if #spaces == 0 then add("Save This Window as a Project…", "Keep its tabs, splits and directories for next time.", { kind = "save" }) end
  local heading = "Open Project" .. (damaged > 0 and " (" .. counted(damaged, "damaged file") .. " set aside)" or "")
  return controller.window:show_cocoa_command_palette(entries, function(action)
    local request = requests[tonumber(action)]
    if request then request.id = id; self.queue[#self.queue + 1] = request end
  end, heading)
end

-- For later: a sheet cannot open from inside the palette or menu that asked for it.
function Projects:request(kind, id)
  self.queue[#self.queue + 1] = { kind = kind, id = id }
  return true
end

function Projects:save(id)
  local controller = self.manager:controller(id)
  if not controller or not controller.adapter then return nil, "unknown window" end
  if controller.options.quick_terminal then return nil, "the quick terminal cannot be saved as a project" end
  local home = os.getenv("HOME")
  local group, selected = self:group(controller)
  local current = controller.project and self:window_of(controller.project)
  local belongs = false
  for _, item in ipairs(current or {}) do belongs = belongs or item == controller end
  current = belongs and controller.project or nil
  local folder = current or Projects.folder_for(canonical(controller.adapter.directory()) or canonical(home) or "/", canonical(home))
  local open = current and self.open_folders[current]
  local space, sessions = self:capture(group, selected, folder, false)
  local tabs, saved = {}, {}
  for index, tab in ipairs(space.workspace.tabs) do
    local panes = {}
    local function visit(node)
      if node.kind == "split" then visit(node.first); visit(node.second); return end
      local pane, session = space.panes[node.pane_id], sessions[node.pane_id]
      local region = Status.running(Terminal.state(session.terminal).command_regions)
      local running = not session.pin and region and Store.valid_command(region.command_text) and region.command_text or nil -- only the exact typed text
      panes[#panes + 1] = { id = pane.id, directory = Template.directory(session) or folder, running = running, command = pane.command, profile = session.profile and session.profile.label }
    end
    visit(tab.root)
    tabs[index] = panes
  end
  for _, other in ipairs((self.store:list())) do if other.folder ~= current then saved[#saved + 1] = other.folder end end
  return self:ask(id, { kind = "save", folder = folder, home = home, tabs = tabs, saved = Json.array(saved), update = current ~= nil,
    save_on_close = open ~= nil and open.save_on_close }, function(answer) self:finish_save(controller, current, sessions, answer) end)
end

function Projects:finish_save(controller, previous, sessions, answer)
  if not answer.folder then return end -- cancelled
  local id, place = controller.id, canonical(answer.folder)
  if not place then return self:tell(id, "The project was not saved.", "Its folder could not be found.") end
  local group, selected = self:group(controller)
  local inside = {}
  for _, item in ipairs(group) do inside[item] = true end
  for _, member in ipairs(self:members(place)) do
    if not inside[member] then return self:tell(id, "The project was not saved.", "“" .. name_of(place) .. "” is open in another window. Save it there.") end
  end
  local open = self.open_folders[place]
  local lock = open and open.lock or self.store:lock(place)
  if not lock then return self:tell(id, "The project was not saved.", "“" .. name_of(place) .. "” is open in another copy of Kiwi. Save it there.") end
  for number, session in ipairs(sessions) do
    session.space = session.space or {}
    session.space.command = nil
    for _, entry in ipairs(answer.commands) do
      if entry.id == number and Store.valid_command(entry.command) then session.space.command = entry.command end
    end
  end
  local saved, reason = self.store:save((self:capture(group, selected, place, answer.save_on_close)))
  if not saved then
    if not open then Store.unlock(lock) end
    return self:tell(id, "The project was not saved.", tostring(reason))
  end
  self.open_folders[place] = { lock = lock, save_on_close = answer.save_on_close == true }
  for _, item in ipairs(group) do item.project = place end
  if previous and previous ~= place then self:release(previous) end
  self.api.project_listen()
end

function Projects:release(folder)
  local open = self.open_folders[folder]
  if open and #self:members(folder) == 0 then
    Store.unlock(open.lock)
    self.open_folders[folder] = nil
  end
end

-- A window or tab is about to close, with its panes still there. Closing a window
-- closes its tabs one by one, as does typing `exit` in each, so what counts is how
-- the window looked before the first of them went, up to ten seconds ago.
function Projects:closing(id)
  local controller = self.manager:controller(id)
  if self.asker == id and self.answer then
    self.answer, self.asker = nil, nil
    if controller.window then self.api.project_cancel(controller.window) end
  end
  local folder = controller and controller.project
  local open = folder and self.open_folders[folder]
  if not open or not open.save_on_close then return end
  local group, selected = self:window_of(folder)
  local inside = false
  for _, item in ipairs(group or {}) do inside = inside or item == controller end
  if inside and not (open.closing and self.now() - open.closing.at < Projects.closing_seconds) then
    open.closing = { at = self.now(), space = self:capture(group, selected, folder, true) }
  end
  if #self:members(folder, id) > 0 or not open.closing then return end
  local saved, reason = self.store:save(open.closing.space)
  if not saved then io.stderr:write("Kiwi project: ", folder, " was not saved: ", tostring(reason), "\n") end
end

function Projects:timeout(timeout) return #self.queue > 0 and 0 or timeout end

function Projects:pump()
  while true do
    local text = self.api.project_take()
    if not text then break end
    local message = Json.decode(text)
    if message.kind == "show" then self:bring_forward(message.folder)
    elseif self.answer then
      local answer = self.answer
      self.answer, self.asker = nil, nil
      answer(message)
    end
  end
  local queue = self.queue
  self.queue = {}
  for _, request in ipairs(queue) do
    local done, reason
    if request.kind == "open" then done, reason = self:open(request.id, request.folder)
    elseif request.kind == "save" then done, reason = self:save(request.id)
    else
      done, reason = self:ask(request.id, { kind = "choose", prompt = "Open", message = "Choose a project folder" }, function(answer)
        if answer.folder then self:open(request.id, answer.folder) end
      end)
    end
    if not done then io.stderr:write("Kiwi project: ", tostring(reason), "\n") end
  end
end

-- `kiwi --project FOLDER`, before any window exists. Returns a plan, or nil and a
-- message, and whether that is no failure because the project is already open.
function Projects:launch(folder)
  local place = canonical(folder)
  if not place then
    if folder:sub(1, 1) ~= "/" then folder = (os.getenv("PWD") or "") .. "/" .. folder:gsub("^%./", "") end
    folder = folder:gsub("(.)/+$", "%1")
    place = self:moved(self.store:load(folder))
    if not place then return nil, "there is no folder at " .. folder end
  end
  local plan, reason = self:prepare(place)
  if plan then
    if plan.note then io.stderr:write("Kiwi project: ", plan.note, "\n") end
    return plan
  end
  if reason ~= "elsewhere" then return nil, reason end
  self.api.project_announce(place)
  return nil, name_of(place) .. " is already open in Kiwi; asked its window to come forward.", true
end

return Projects
