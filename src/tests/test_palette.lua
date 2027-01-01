local Assert = require("tests.assert")
local Actions = require("kiwi.app.actions")
local Config = require("kiwi.config")
local Log = require("kiwi.session.command_log")
local Palette = require("kiwi.app.palette")

local function world(text, more)
  local w = { typed = {}, focused = {}, shown = {}, queue = {} }
  w.log = Log.new({ path = "/nonexistent/history" })
  local function pane(controller, id, title)
    return { controller = controller, pane_id = id, card = { title = title, place = "~/work" }, view = { workspace = { active_pane = function() return { id = 1 } end } } }
  end
  local function controller(id) return { id = id, adapter = { focus_pane = function(number) w.focused[#w.focused + 1] = id .. ":" .. number; return true end, bring_forward = function() end } } end
  local here, there = controller(1), controller(2)
  w.manager = { command_log = w.log, settings_window = true, show_settings = function(_, page) w.shown[#w.shown + 1] = page; return true end,
    pane_overview = function() return { collect = function() return {}, { pane(here, 1, "this pane"), pane(here, 2, "beside"), pane(there, 1, "server") } end } end,
    projects = function() return { queue = w.queue, store = { list = function() return { { folder = "/work/site" } } end } } end }
  w.view = { manager = w.manager, id = 1, configuration = Config.parse(text or "", "test"), directory = "/work", type = function(command) w.typed[#w.typed + 1] = command; return true end }
  for key, value in pairs(more or {}) do w.view[key] = value or nil end
  function w.open() w.list, w.choose = Palette.items(Actions.palette_entries({}, { ["new-tab"] = "⌘T" }), w.view); return w.list end
  function w.find(title) for _, item in ipairs(w.list) do if item.title == title then return item end end end
  function w.kinds() local found, order = {}, {}; for _, item in ipairs(w.list) do if not found[item.kind] then order[#order + 1] = item.kind end; found[item.kind] = (found[item.kind] or 0) + 1 end; return table.concat(order, " "), found end
  return w
end

return {
  palette_lists_recent_commands_first_then_tabs_actions_projects_and_settings = function()
    local w = world("palette-recent-commands = 2")
    for _, command in ipairs({ "make", "git status", "ls", "make" }) do w.log:add({ command = command, directory = "/work", seconds = 1, status = 0 }) end
    w.open()
    local order, count = w.kinds()
    Assert.equal(order, "command tab action project setting")
    Assert.equal(w.list[1].title, "make"); Assert.equal(w.list[2].title, "ls")
    Assert.equal(w.list[2].hidden, false); Assert.equal(w.list[3].title, "git status"); Assert.equal(w.list[3].hidden, true)
    Assert.equal(count.tab, 2); Assert.equal(w.find("this pane"), nil)
    Assert.equal(w.find("New Tab").shortcut, "⌘T")
    for _, item in ipairs(w.list) do Assert.truthy(item.icon and item.icon ~= "", item.title) end
  end,

  palette_choices_reach_what_they_name_and_leave_actions_to_the_dispatcher = function()
    local w = world()
    w.log:add({ command = "echo one\necho two", directory = "/work", seconds = 1, status = 0 })
    w.open()
    Assert.equal(w.choose(w.list[1].action), true); Assert.equal(w.typed[1], "echo one\necho two")
    w.choose(w.find("server").action); Assert.equal(w.focused[1], "2:1")
    w.choose(w.find("site").action); Assert.equal(w.queue[1].folder, "/work/site"); Assert.equal(w.queue[1].id, 1)
    w.choose(w.find("Notch Settings").action); Assert.equal(w.shown[1], "notch")
    local before = w.find("Split Right").weight
    Assert.equal(w.choose("split-right"), nil)
    w.open(); Assert.truthy(w.find("Split Right").weight > before, "an action used before ranks higher")
  end,

  palette_leaves_out_what_is_turned_off_or_cannot_work = function()
    local w = world("palette-show = none")
    w.log:add({ command = "make", directory = "/work", seconds = 1, status = 0 })
    w.open(); Assert.equal((w.kinds()), "command action")
    w = world("palette-recent-commands = 0\npalette-show = tabs"); w.log:add({ command = "make", directory = "/work", seconds = 1, status = 0 })
    w.open(); Assert.equal((w.kinds()), "tab action")
    w = world("palette-show = projects", { type = false, record = true }); w.log:add({ command = "make", directory = "/work", seconds = 1, status = 0 })
    w.open(); Assert.equal((w.kinds()), "action", "no prompt and a recording")
  end,
}
