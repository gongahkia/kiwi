-- Comparing any two texts: remembers the first one and hands both to the window (native/text_compare.swift),
-- which finds the changes away from Kiwi's own thread. Comparing two runs of a command is apart from this
-- and stays in the terminal: see command_compare.lua.
local Json = require("kiwi.json")

local TextCompare = { maximum_bytes = 16 * 1024 * 1024 }
TextCompare.__index = TextCompare

-- `api`: the compare_* functions of kiwi.platform.window
function TextCompare.new(manager, api) return setmetatable({ manager = manager, api = api }, TextCompare) end

function TextCompare:configure(configuration)
  self.style = Json.encode({ view = configuration.compare_view, whitespace = configuration.compare_whitespace, context = configuration.compare_context,
    words = configuration.compare_words, size = configuration.compare_font_size })
  if self.visible then self.api.compare_show(self.style, false) end
end

local function fill(self, side, text, title) self.api.compare_set(side, title, text) end

function TextCompare:open(id)
  self.origin = id
  if not self.visible then
    self.api.compare_set(0, "", nil); self.api.compare_set(1, "", nil)
    if self.first then fill(self, 0, self.first.text, self.first.title) end
  end
  self.visible = true
  self.api.compare_show(self.style, true)
  return true
end

function TextCompare:perform(action, text, title, window, id)
  if text == "" then
    if window then window:notice("There is no text to compare") end
    return nil, "no text to compare"
  end
  if action == "compare-from" then
    self.first = { text = text, title = title }
    if window then window:notice("Now choose the other text and Compare With This") end
    return true
  end
  if action == "compare-with" and not self.first then
    if window then window:notice("Choose Compare From Here on the first text") end
    return nil, "no first text"
  end
  self.api.compare_set(0, "", nil); self.api.compare_set(1, "", nil) -- or the old text would be compared for nothing
  fill(self, 1, text, title)
  if action == "compare-clipboard" then self.api.compare_clipboard(0) else fill(self, 0, self.first.text, self.first.title) end
  self.visible, self.origin = true, id
  self.api.compare_show(self.style, true)
  return true
end

-- The terminal window the compare window was opened from decides what "Project Notes" are.
function TextCompare:pump()
  while true do
    local choice = self.api.compare_take()
    if not choice then return end
    local verb, side = choice:match("^(%a+) ?(%d*)$")
    if verb == "closed" then self.visible = false
    else
      local notes, file, title = self.manager.notes, nil, "Shared notes"
      if verb == "notes" then
        local project
        file, project = notes:project_file(self.origin)
        title = project and "Notes for " .. project:match("([^/]+)$") or title
      end
      fill(self, tonumber(side), self.api.notes_text(file or notes:shared_file()), title)
    end
  end
end

return TextCompare
