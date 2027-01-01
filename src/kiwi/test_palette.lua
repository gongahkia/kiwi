-- Checks the searching and the lists of native/palette.swift without opening a window.
require("kiwi.runtime")
local Assert = require("tests.assert")
local Actions = require("kiwi.app.actions")
local Config = require("kiwi.config")
local Log = require("kiwi.session.command_log")
local Metrics = require("kiwi.bench.process_metrics")
local Palette = require("kiwi.app.palette")
local Window = require("kiwi.platform.window")

local log = Log.new({ path = "/nonexistent/history" })
local function add(command) log:add({ command = command, directory = "/work", seconds = 1, status = 0 }) end
for index = 1, 6000 do add("./script/task-" .. index .. " --stage build --module kiwi/app/module_" .. index * 7919 % 1000 .. ".lua") end
for _, command in ipairs({ "git log --oneline", "make test", "git commit -m 'Café menu'", "echo 一二三", "git status" }) do add(command) end
local manager = { command_log = log, settings_window = true }
local entries = Palette.items(Actions.palette_entries({}, { ["new-tab"] = "⌘T" }), { manager = manager, id = 1, configuration = Config.parse("", "test"), type = function() end })
Window.palette_fill(entries) -- AppKit's own start
local started = Metrics.monotonic_seconds()
Assert.truthy(Window.palette_fill(entries))
local filled = Metrics.monotonic_seconds() - started

local function rows(request)
  local found = {}
  for line in Window.palette_test(request):gmatch("[^\n]+") do found[#found + 1] = line end
  table.remove(found, 1)
  return found
end
local function title(row) return row and row:match("^[^|]*|([^|]*)") end
local function first(query, wanted) Assert.equal(title(rows("type " .. query)[1]), wanted, query) end

local empty = rows("type ")
Assert.equal(empty[1], "# Recent Commands"); Assert.equal(title(empty[2]), "git status"); Assert.equal(empty[10], "# Actions"); Assert.equal(empty[11]:match("[^|]*$"), "⌘T")
first("nt", "New Tab"); first("new tab", "New Tab"); first("TAB NEW", "New Tab"); first("gst", "git status"); first("gcm", "git commit -m 'Café menu'")
first("cafe", "git commit -m 'Café menu'"); first("二", "echo 一二三"); first("opn conf", "Open Configuration"); first("split r", "Split Right"); first("notch", "Notch Settings")
first("minimum contrast", "Appearance Settings") -- by what is on the page
Assert.equal(#rows("type zzqxj"), 0); Assert.equal(#rows("type task"), 200)
Assert.equal(Window.palette_test("invoke"), nil); Assert.equal(Window.palette_test("choose New Tab"), nil) -- nothing is open

local slowest = 0
for _, query in ipairs({ "k", "ki", "kiwi", "script build lua", "task 59" }) do
  started = Metrics.monotonic_seconds(); Window.palette_test("type " .. query); slowest = math.max(slowest, Metrics.monotonic_seconds() - started)
end
Assert.truthy(filled < 0.5 and slowest < 0.25, ("filled in %.0f ms, slowest search %.0f ms"):format(filled * 1000, slowest * 1000))
print(("Palette check passed: %d entries filled in %.0f ms, slowest search %.0f ms."):format(#entries, filled * 1000, slowest * 1000))
