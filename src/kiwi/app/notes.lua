-- The notes sidebar (native/notes.swift): which file each window shows, what goes into it and what
-- comes out of it. Typing and saving happen natively; nothing here holds a note's text for long.
--
-- It is a sidebar and not a split: a split is a cell grid with a program behind it, all through the
-- workspace, its saved layouts, the overview and the control API. Notes have neither.
local Clipboard = require("kiwi.input.clipboard")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")
local Projects = require("kiwi.app.projects")

local Notes = { minimum_terminal = 280, minimum_width = 220, maximum_width = 800, interval = 1, maximum_bytes = 1024 * 1024 }
Notes.__index = Notes
Notes.actions = { ["show-notes"] = true, ["add-to-notes"] = true, ["add-output-to-notes"] = true, ["insert-from-notes"] = true,
  ["compare-from"] = true, ["compare-with"] = true, ["compare-clipboard"] = true, ["compare-texts"] = true }

-- `api`: the notes_* functions of kiwi.platform.window
function Notes.new(manager, api, options)
  return setmetatable({ manager = manager, api = api, clock = options.clock, home = options.home or os.getenv("HOME"), windows = {}, shown = {},
    folders = {}, docked = false, next_at = 0 }, Notes)
end

function Notes:configure(configuration)
  if configuration.notes_sidebar ~= self.wanted then self.wanted, self.docked = configuration.notes_sidebar, configuration.notes_sidebar end -- a changed setting ends an earlier toggle
  if configuration.notes_width ~= self.configured_width then self.configured_width, self.width = configuration.notes_width, configuration.notes_width end
  if configuration.notes_scope ~= self.configured_scope then self.configured_scope, self.scope = configuration.notes_scope, configuration.notes_scope end
  local folder = configuration.notes_folder
  if folder == "" then folder = "~/Library/Application Support/io.github.gongahkia.kiwi/Notes" end
  folder = (self.home and folder:gsub("^~", (self.home:gsub("%%", "%%%%"))) or folder):gsub("/+$", "")
  if folder ~= self.folder then self.folder, self.shown, self.next_at = folder, {}, 0 end
  local style = Json.encode({ size = configuration.notes_font_size, mono = configuration.notes_font == "mono", spelling = configuration.notes_spelling })
  if style ~= self.style then self.style = style; self.api.notes_style(style) end
end

function Notes:register(id, window) self.windows[id] = window end

-- "kiwi-1a2b3c4d.txt": readable, and different for two folders of the same name.
function Notes.file_name(folder)
  local hash = 0
  for index = 1, #folder do hash = (hash * 31 + folder:byte(index)) % 2 ^ 32 end
  local name = (folder:match("([^/]+)/*$") or "root"):gsub("[%c:/]", "-"):gsub("^%.+", "")
  if #name > 60 then
    local last = 60
    while last > 0 and name:byte(last + 1) >= 0x80 and name:byte(last + 1) < 0xc0 do last = last - 1 end
    name = name:sub(1, last)
  end
  return (name == "" and "project" or name) .. ("-%08x.txt"):format(hash)
end

-- The project of a window's pane, or nil for the home folder and for other computers.
function Notes:project(id)
  local controller = self.manager:controller(id)
  local adapter = controller and controller.adapter
  local directory = adapter and adapter.directory and adapter.directory()
  if not directory then return nil end
  local known = self.folders[directory]
  if known == nil then
    local real = Filesystem.realpath(directory)
    known = real and Projects.folder_for(real, self.home) or false
    if known and (known == "/" or known == self.home or known == (self.home and Filesystem.realpath(self.home))) then known = false end
    self.folders[directory] = known
  end
  return known or nil
end

function Notes:shared_file() return self.folder .. "/Shared.txt" end
function Notes:project_file(id)
  local project = self:project(id)
  return project and self.folder .. "/" .. Notes.file_name(project) or nil, project
end

-- The file that "Add to Notes" writes to: the one this window shows, or would show.
function Notes:current_file(id) return self.scope == "project" and self:project_file(id) or self:shared_file() end

function Notes:show(id)
  local window = self.windows[id]
  local file, project = self:project_file(id)
  local place = Json.encode({ window = id, shared = self:shared_file(), project = file, title = project and project:match("([^/]+)$") or nil, scope = self.scope })
  if place == self.shown[id] then return end
  self.shown[id] = place
  window:notes_show(place)
end

-- Each window calls this before it lays out its panes. Returns the pixels to keep clear on the right.
function Notes:place(id, window, scale)
  local pixels, height = window:drawable_size()
  if pixels <= 0 or height <= 0 then return 0 end
  local points = pixels / scale
  local free = points - (self.manager.inbox and self.manager.inbox:room(points) or 0)
  local width = math.floor(math.max(Notes.minimum_width, math.min(self.width, Notes.maximum_width, free - Notes.minimum_terminal)))
  local fits = self.docked and free - width >= Notes.minimum_terminal
  local wanted = fits and width or self.docked and self.over == id and math.min(width, points) or 0 -- over the terminal when there is no room beside it
  if wanted ~= (window.notes_width or 0) then
    window:notes_place(wanted)
    window.notes_width = wanted
    if wanted > 0 then self.shown[id] = nil; self:show(id) end
  end
  if self.focus == id then
    if wanted > 0 then window:notes_focus(true) end
    self.focus = nil
  end
  return fits and math.floor(width * scale + 0.5) or 0
end

-- Shows them and gives them the keyboard, or puts them away when they have it already.
function Notes:toggle(id)
  local window = self.windows[id]
  if self.docked and window:notes_has_focus() then self.docked, self.over = false, nil; return true end
  self.docked, self.over, self.focus = true, id, id
  return true
end

function Notes:update()
  for id in pairs(self.windows) do if not self.manager:controller(id) then self.windows[id], self.shown[id] = nil, nil end end
  if not self.docked then return end
  local now = self.clock()
  if now < self.next_at then self.pending = true; return end
  self.pending, self.next_at, self.folders = false, now + Notes.interval, {} -- a folder can become a repository
  for id, window in pairs(self.windows) do
    -- The file does not change under somebody who is writing.
    if (window.notes_width or 0) > 0 and not window:notes_has_focus() then self:show(id) end
  end
end

-- Kiwi wakes for a change of folder anyway; this only catches one that came within the interval.
function Notes:timeout(timeout)
  return self.docked and self.pending and math.min(timeout, math.max(0, self.next_at - self.clock())) or timeout
end

-- Text as if typed at the prompt, or nil and why not. Nothing in it can run by itself: without a marked
-- paste every line but the last would.
function Notes.typed(text, modes)
  text = text:gsub("\r\n?", "\n"):gsub("^\n+", ""):gsub("%s+$", "")
  text = text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", "") -- a control character is a key
  if text == "" then return nil, "There is no text in this line." end
  if not modes.bracketed_paste then
    if text:find("\n", 1, true) then return nil, "The program here would run each line at once. Choose one line." end
    text = text:gsub("\t", "  ") -- Tab would complete
  end
  return Clipboard.prepare_paste(text, modes, Clipboard.maximum_bytes)
end

local reasons = { ["over-limit"] = "Too much text", ["output-no-longer-retained"] = "That output is no longer kept",
  ["no-completed-output"] = "Nothing selected, and no finished command", ["no-selection"] = "Nothing selected, and no finished command",
  ["alternate-screen"] = "Nothing selected" }

-- The selection, or else the output of `target` or of the last command: text, title, command. Nil and why not.
function Notes.pick(state, target, maximum, only_output)
  if not only_output then
    local text, reason = state:selection_text(maximum)
    if text then return text, "Selection" end
    if reason == "over-limit" then return nil, reasons[reason] end
  end
  local text, reason, details = state:command_output(maximum, target and target.id, true)
  if not text then return nil, reasons[reason] or "There is no output here" end
  local label = details and details.label
  if label and label:find("^#%d+$") then label = nil end
  return (text:gsub("^\n", ""):gsub("\n$", "")), label and "Output of " .. label or "Command output", label or nil
end

local function tell(window, text) if window and window.notice then window:notice(text) end end

function Notes:add(id, text, command)
  text = text:gsub("%s+$", "")
  if command then text = "$ " .. command .. (text ~= "" and "\n" .. text or "") end
  if text == "" then return nil, "There is no text to add" end
  if not self.api.notes_add(self:current_file(id), (text:gsub("%z", ""))) then return nil, "This note cannot take more text" end
  return true
end

function Notes:perform(action, id, state, target)
  local window, compare = self.windows[id], self.manager.compare
  if action == "show-notes" then
    local controller = self.manager:controller(id)
    if controller and controller.adapter and controller.adapter.quick then tell(window, "Notes open in a normal window"); return nil, "no notes in the quick terminal" end
    return self:toggle(id)
  end
  if action == "insert-from-notes" then
    if window:notes_insert() then return true end
    tell(window, "Open the notes first"); return nil, "the notes are closed"
  end
  if action == "compare-texts" then return compare:open(id) end
  local adding = action == "add-to-notes" or action == "add-output-to-notes"
  local text, title, command = Notes.pick(state, target, adding and Notes.maximum_bytes or compare.maximum_bytes, action == "add-output-to-notes")
  if not text then tell(window, title); return nil, title end
  if not adding then return compare:perform(action, text, title, window, id) end
  local added, reason = self:add(id, text, command)
  tell(window, added and "Added to notes" or reason)
  return added, reason
end

function Notes:pump()
  while true do
    local choice = self.api.notes_take()
    if not choice then return end
    local verb, rest = choice:match("^(%S+) (.*)$")
    if verb == "scope" then
      self.scope, self.shown, self.next_at = rest, {}, 0
    elseif verb == "width" then
      self.width = math.max(Notes.minimum_width, math.min(Notes.maximum_width, tonumber(rest)))
    elseif verb == "close" then self.docked, self.over = false, nil
    elseif verb == "insert" then
      local id, text = rest:match("^(%d+)\n(.*)$")
      id = tonumber(id)
      local controller, window = self.manager:controller(id), self.windows[id]
      if controller and window then
        local sent, reason = controller.adapter.insert_text(text)
        if sent then window:notes_focus(false) else window:notes_say(reason) end
      end
    elseif verb == "compare" then
      local how, id, title, text = rest:match("^(%a+) (%d+)\n([^\n]*)\n(.*)$")
      self.manager.compare:perform("compare-" .. how, text, title, self.windows[tonumber(id)], tonumber(id))
    end
  end
end

return Notes
