local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Json = require("kiwi.json")
local Notes = require("kiwi.app.notes")
local TextCompare = require("kiwi.app.text_compare")
local Terminal = require("kiwi.session.terminal")

local function world(settings, count)
  local w = { now = 10, log = {}, choices = {}, compare_choices = {}, sent = {}, windows = {}, sides = {}, notes = {} }
  local api = { notes_style = function(text) w.style = Json.decode(text) end, notes_take = function() return table.remove(w.choices, 1) end,
    notes_add = function(path, text) w.added = { path, text }; return not w.full end, notes_text = function(path) return "text of " .. path end,
    compare_set = function(side, title, text) w.sides[side] = text and { title, text } or nil end, compare_clipboard = function(side) w.sides[side] = { "Clipboard", "from the clipboard" } end,
    compare_show = function(style, front) w.compare_style, w.front = Json.decode(style), front end, compare_take = function() return table.remove(w.compare_choices, 1) end }
  w.manager = { controllers = {} }
  function w.manager:controller(id) return self.controllers[id] end
  for id = 1, count or 1 do
    w.manager.controllers[id] = { id = id, adapter = { directory = function() return w.directory end, insert_text = function(text) w.sent[#w.sent + 1] = text; return not w.refuse, w.refuse end } }
    w.windows[id] = { width = 1200, drawable_size = function(self) return self.width * 2, 1600 end, notes_has_focus = function(self) return self.focused end,
      notes_focus = function(self, wanted) self.focused = wanted end, notes_place = function(self, width) self.placed = width end, notes_show = function(self, text) self.place = Json.decode(text) end,
      notes_say = function(self, text) self.said = text end, notice = function(self, text) self.noticed = text end, notes_insert = function(self) return (self.placed or 0) > 0 end }
  end
  w.manager.compare = TextCompare.new(w.manager, api)
  w.notes = Notes.new(w.manager, api, { clock = function() return w.now end, home = "/Users/somebody" })
  w.manager.notes = w.notes
  w.configure = function(text) local configuration = Config.parse(text, "test"); w.manager.compare:configure(configuration); w.notes:configure(configuration) end
  w.configure(settings or "")
  for id, window in ipairs(w.windows) do w.notes:register(id, window) end
  function w.room(id) return w.notes:place(id or 1, w.windows[id or 1], 2) end
  function w.choose(text) w.choices[1] = text; w.notes:pump() end
  return w
end
local function terminal(text)
  local made = Terminal.new({ columns = 40, rows = 10 }); made:write(text or ""); return Terminal.state(made)
end
local function ran(command, output) return "\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=" .. command .. "\7\r\n" .. output .. "\r\n\27]133;D;0\7" end

return {
  notes_open_close_and_keep_room_on_the_right = function()
    local w = world()
    Assert.equal(w.room(), 0)
    w.notes:perform("show-notes", 1)
    Assert.equal(w.room(), 640); Assert.equal(w.windows[1].placed, 320); Assert.truthy(w.windows[1].focused)
    Assert.equal(w.windows[1].place.shared, "/Users/somebody/Library/Application Support/io.github.gongahkia.kiwi/Notes/Shared.txt")
    w.windows[1].focused = false; w.notes:perform("show-notes", 1); w.room(); Assert.truthy(w.windows[1].focused) -- open, so it only gets the keyboard
    w.choose("width 9999"); Assert.equal(w.room(), 800 * 2)
    w.notes:perform("show-notes", 1); Assert.equal(w.room(), 0); Assert.equal(w.windows[1].placed, 0)
  end,
  notes_lie_over_a_terminal_too_narrow_to_share = function()
    local w = world("", 2)
    w.windows[1].width, w.windows[2].width = 450, 450
    w.notes:perform("show-notes", 1)
    Assert.equal(w.room(1), 0); Assert.equal(w.windows[1].placed, 220)
    Assert.equal(w.room(2), 0); Assert.equal(w.windows[2].placed, nil)
  end,
  notes_leave_room_for_the_terminal_and_the_inbox = function()
    local w = world("notes-sidebar = true\nnotes-width = 600")
    w.manager.inbox = { room = function() return 272 end }
    Assert.equal(w.room(), 600 * 2); w.windows[1].width = 900
    Assert.equal(w.room(), (900 - 272 - 280) * 2)
  end,
  notes_follow_the_project_but_not_while_somebody_writes = function()
    local w = world("notes-sidebar = true\nnotes-folder = ~/n")
    local root = os.getenv("KIWI_ROOT") or "."
    w.directory = root .. "/src/kiwi"; w.room()
    local first = w.windows[1].place
    Assert.truthy(first.project:find("^/Users/somebody/n/[^/]+%-%x%x%x%x%x%x%x%x%.txt$"))
    w.windows[1].focused, w.directory = true, "/usr/lib"; w.now = 20; w.notes:update(); Assert.equal(w.windows[1].place.project, first.project)
    w.windows[1].focused = false; w.now = 20.5; w.notes:update(); Assert.equal(w.notes:timeout(9), 0.5)
    w.now = 21; w.notes:update(); Assert.equal(w.windows[1].place.title, "lib"); Assert.equal(w.notes:timeout(9), 9)
    w.choose("scope shared"); w.notes:update(); Assert.equal(w.windows[1].place.scope, "shared"); Assert.equal(w.notes:current_file(1), "/Users/somebody/n/Shared.txt")
  end,
  note_files_are_readable_and_apart = function()
    Assert.truthy(Notes.file_name("/a/kiwi"):find("^kiwi%-%x+%.txt$")); Assert.truthy(Notes.file_name("/a/kiwi") ~= Notes.file_name("/b/kiwi"))
    Assert.truthy(not Notes.file_name("/a/.config"):find("^%.")); Assert.truthy(#Notes.file_name("/" .. ("é"):rep(200)) < 80)
  end,
  text_from_notes_never_runs_by_itself = function()
    Assert.equal(Notes.typed("make test\n", {}), "make test"); Assert.equal(Notes.typed("a\tb", {}), "a  b")
    Assert.equal(Notes.typed("ls\27[201~\3\r\n", {}), "ls[201~")
    local text, reason = Notes.typed("one\ntwo", {}); Assert.equal(text, nil); Assert.truthy(reason:find("at once"))
    Assert.equal(Notes.typed("one\ntwo\n", { bracketed_paste = true }), "\27[200~one\ntwo\27[201~")
    Assert.equal(Notes.typed("x\27[201~\ry", { bracketed_paste = true }), "\27[200~x[201~\ny\27[201~")
    Assert.equal(Notes.typed(" \n", {}), nil)
  end,
  a_line_goes_to_its_window_and_a_refusal_is_said = function()
    local w = world("notes-sidebar = true"); w.room(); w.windows[1].focused = true
    w.choose("insert 1\ngit status\n"); Assert.equal(w.sent[1], "git status\n"); Assert.equal(w.windows[1].focused, false)
    w.refuse, w.windows[1].focused = "no", true; w.choose("insert 1\nx"); Assert.equal(w.windows[1].said, "no"); Assert.equal(w.windows[1].focused, true)
    w.choose("insert 7\nx") -- its window has closed
  end,
  a_selection_or_else_the_last_output_is_added = function()
    local w, state = world(), terminal(ran("make%20test", "all good"))
    Assert.truthy(w.notes:perform("add-to-notes", 1, state)); Assert.equal(w.added[2], "$ make test\nall good"); Assert.equal(w.windows[1].noticed, "Added to notes")
    state:select_all()
    w.notes:perform("add-to-notes", 1, state); Assert.truthy(w.added[2]:find("all good")); Assert.truthy(not w.added[2]:find("^%$ make"))
    w.notes:perform("add-output-to-notes", 1, state); Assert.equal(w.added[2], "$ make test\nall good")
    w.full = true; Assert.equal(w.notes:perform("add-to-notes", 1, state), nil); Assert.truthy(w.windows[1].noticed:find("cannot"))
    Assert.equal(w.notes:perform("add-to-notes", 1, terminal()), nil); Assert.truthy(w.windows[1].noticed:find("Nothing selected"))
  end,
  two_texts_are_compared_in_the_order_they_were_chosen = function()
    local w = world()
    Assert.equal(w.notes:perform("compare-with", 1, terminal(ran("b", "two"))), nil); Assert.truthy(w.windows[1].noticed:find("Compare From Here"))
    w.notes:perform("compare-from", 1, terminal(ran("a", "one"))); Assert.equal(w.front, nil)
    w.notes:perform("compare-with", 1, terminal(ran("b", "two")))
    Assert.equal(w.sides[0][2], "one"); Assert.equal(w.sides[0][1], "Output of a"); Assert.equal(w.sides[1][2], "two"); Assert.equal(w.front, true)
    w.notes:perform("compare-clipboard", 1, terminal(ran("c", "three"))); Assert.equal(w.sides[0][1], "Clipboard"); Assert.equal(w.sides[1][2], "three")
    w.choose("compare with 1\nShared notes\nline\nmore"); Assert.equal(w.sides[1][2], "line\nmore"); Assert.equal(w.sides[0][2], "one")
  end,
  the_compare_window_takes_notes_and_forgets_when_closed = function()
    local w = world()
    w.notes:perform("compare-texts", 1, terminal()); Assert.equal(w.front, true); Assert.equal(w.sides[0], nil)
    w.compare_choices = { "shared 1" }; w.manager.compare:pump(); Assert.truthy(w.sides[1][2]:find("Shared.txt$"))
    w.compare_choices = { "closed" }; w.manager.compare:pump(); w.front = nil; w.configure("compare-view = inline"); Assert.equal(w.front, nil)
    w.notes:perform("compare-texts", 1, terminal()); Assert.equal(w.compare_style.view, "inline")
  end,
  note_and_compare_settings_are_checked = function()
    for _, line in ipairs({ "notes-scope = all", "notes-width = 10", "notes-folder = here", "compare-view = three", "compare-context = -1" }) do Assert.equal(pcall(Config.parse, line, "test"), false) end
    Assert.equal(Config.parse("compare-whitespace = ignore", "test").compare_whitespace, "ignore")
  end,
}
