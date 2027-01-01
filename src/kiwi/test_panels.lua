-- Draws every panel that Kiwi makes itself with sample content, in no window, and checks what VoiceOver and the
-- keyboard find there: each control needs a name, a role and a way to reach it, and nothing on screen may be left out.
-- usage: luajit src/kiwi/test_panels.lua DIRECTORY [trees] [PATTERN] ; the pictures go to DIRECTORY
require("kiwi.runtime")
local ffi = require("ffi")
local Actions, Config, Json = require("kiwi.app.actions"), require("kiwi.config"), require("kiwi.json")
local Log, Palette, Settings, Stats = require("kiwi.session.command_log"), require("kiwi.app.palette"), require("kiwi.app.settings"), require("kiwi.app.command_stats")
local Window = require("kiwi.platform.window")
Window.never_activate()
ffi.cdef([[
int kiwi_overview_picture(const char* path, double width, double height, int dark, const char* query, double progress);
int kiwi_peek_picture(const uint8_t* json, size_t bytes, const char* path, int dark);
const char* kiwi_notes_test(void* window, const char* request);
int kiwi_notes_style(const char* json);
void kiwi_compare_set(int side, const char* title, const char* text, size_t bytes);
int kiwi_compare_show(const char* json, int front);
const char* kiwi_compare_test(const char* request);
int kiwi_inbox_set(const char* json);
int kiwi_inbox_found(const char* json);
const char* kiwi_inbox_test(void* window, const char* request);
]])
local native = ffi.load((os.getenv("KIWI_ROOT") or ".") .. "/.build/native/libkiwi_surface.dylib")
local out, trees, pattern = assert(arg[1], "a directory for the pictures"), arg[2] == "trees", arg[arg[2] == "trees" and 3 or 2]
local pwd = assert(io.popen("pwd")); local here = pwd:read("*l"); pwd:close()
if out:sub(1, 1) ~= "/" then out = here .. "/" .. out end
local failures, drawn = {}, 0

local function panel(name, draw, looks, announced) -- announced: a passing message that Kiwi says instead
  if pattern and not name:find(pattern, 1, true) then return end
  for _, look in ipairs(looks or { "light", "dark" }) do
    local ok, reason = pcall(draw, look, out .. "/" .. name .. "-" .. look .. ".png")
    if not ok or not reason then failures[#failures + 1] = name .. ": not drawn: " .. tostring(reason) end
    local audit = Window.panel_audit()
    if ok and look == "light" then
      drawn = drawn + 1
      if audit == "" and not announced then failures[#failures + 1] = name .. ": VoiceOver finds nothing in it" end
      for problem in audit:gmatch("PROBLEM ([^\n]+)") do failures[#failures + 1] = name .. ": " .. problem end
      if trees then print("== " .. name); print(audit) end
    end
  end
end
local every = { "light", "dark", "light-contrast", "dark-contrast" }
local function done(pointer) return pointer ~= nil and ffi.string(pointer) == "drawn" end

-- Inbox
local long = "Refactor the configuration loader so that every setting can be changed while the program runs, and keep the old names"
local inbox = { needs = {
    { id = 1, title = "Claude Code", place = "~/work/server", state = "permission", label = "Permission", note = "Edit src/server.ts?", since = os.time() - 240, token = 1, approve = 1, decline = 2, choices = { { number = 1, label = "Yes" }, { number = 2, label = "No" } }, reply = true },
    { id = 2, title = long, place = "~/Desktop/a/rather/long/path/to/some/project", state = "question", label = "Question", note = "Which database should the tests use, the small one in memory or the real one?", since = os.time() - 7300, token = 2, choices = { { number = 1, label = "In memory" }, { number = 2, label = "The real one, with the data of last night" } }, reply = true } },
  working = { { id = 3, title = "make test", place = "~/kiwi", state = "working", label = "Running", since = os.time() - 72, progress = 64 } },
  settled = { { id = 4, title = "npm run build", place = "~/work/site", state = "failed", label = "Exit 2", since = os.time() - 30, settles = true }, { id = 5, title = "pytest", place = "~/api", state = "done", label = "Finished", since = os.time() - 3600, settles = true } } }
local function side(width, height, listing, found)
  return function(look, path)
    assert(native.kiwi_inbox_set(Json.encode(listing)) == 1); assert(native.kiwi_inbox_found(found and Json.encode(found) or nil) == 1)
    return done(native.kiwi_inbox_test(nil, ("picture %d %d %s %s"):format(width, height, look, path)))
  end
end
local nothing = { needs = Json.array({}), working = Json.array({}), settled = Json.array({}) }
panel("inbox", side(272, 640, inbox), every); panel("inbox-narrow", side(220, 420, inbox)); panel("inbox-empty", side(272, 300, nothing))
panel("inbox-found", side(272, 420, inbox, { query = "port", pending = false, groups = { { title = "Claude Code", place = "~/work/server", total = 9, matches = { { before = "const ", match = "port", after = " = Number(process.env.PORT ?? 3000)" }, { before = "listening on ", match = "port", after = " 3000" } } } } }))

-- Notch
local notch = { serial = 1, lead = 2, items = {
  { id = 2, kind = "waiting", title = "Claude Code", note = "Edit src/server.ts?", place = "~/work/server", elapsed = 240, token = 4, options = { "Yes", "Yes, and stop asking", "No" } },
  { id = 1, kind = "running", title = "make test", place = "~/kiwi", elapsed = 72, progress = 64, working = true }, { id = 3, kind = "failed", title = "npm run build", note = "Exit 2", place = "~/work/site", ago = 30 },
  { id = 5, kind = "password", title = "Password needed", note = "sudo make install", place = "~/kiwi" }, { id = 4, kind = "pin_waiting", title = long, note = "Passed 3 times", place = "~/kiwi", ago = 300 } } }
for _, stage in ipairs({ "compact", "peek", "open" }) do
  for _, kind in ipairs({ "notch", "none" }) do
    panel("notch-" .. stage .. "-" .. kind, function(_, path) return Window.notch_test(("picture %s %s %s %s"):format(stage, kind, path, Json.encode(notch))) ~= nil end, { "light" })
  end
end

-- Palette and Command Stats
local log = Log.new({ path = "/nonexistent/history" })
for index, item in ipairs({ { "make test", 41, 0 }, { "git status", 0.1, 0 }, { "npm run build -- --mode production --sourcemap --report-to dist/report.html", 22, 1 }, { "make test", 50, 2 }, { "git commit -m 'Café menu'", 1, 0 } }) do
  log:add({ command = item[1], directory = index % 2 == 0 and "/work/site" or "/work/kiwi", seconds = item[2], status = item[3] })
end
local entries = Palette.items(Actions.palette_entries({}, { ["new-tab"] = "⌘T", ["split-right"] = "⌘D" }), { manager = { command_log = log, settings_window = true }, id = 1, configuration = Config.parse("", "test"), type = function() end })
for name, query in pairs({ empty = "", typed = "set", none = "zzqxj" }) do
  panel("palette-" .. name, function(look, path) assert(Window.palette_fill(entries)); Window.palette_test("type " .. query); Window.palette_test("picture " .. look .. " " .. path); return true end, name == "typed" and every or nil)
end
local stats = Stats.new({ command_log = log }, Window, os.clock)
panel("stats", function(look, path) stats.open = true; stats:fill(false); Window.stats_test("picture " .. look .. " " .. path); return true end, every)

-- Settings, every page and a search
local settings = Settings.new({}, Window)
settings:configure(Config.parse("theme = system", "test"), "/nonexistent/kiwi.conf", true)
local sample = settings:listing()
local function page(id) return function(look, path) Window.settings_show(Json.encode(sample), false); return Window.settings_test("picture " .. id .. " " .. look .. " " .. path) ~= nil end end
for _, item in ipairs(Settings.pages) do panel("settings-" .. item.id, page(item.id), item.id == "appearance" and every or nil) end
panel("settings-search", page("?scroll")); panel("settings-nothing", page("?zzqxj"))

-- Notes and compare
local function notes(request) return native.kiwi_notes_test(nil, request) end
local place = Json.encode({ window = 1, shared = out .. "/Shared.txt", project = out .. "/Notes/kiwi.txt", title = "a-rather-long-project-name", scope = "project" })
notes("type " .. out .. "/Notes/kiwi.txt\nRelease\n- run the window checks\n- ask before pushing\n\nmake test && ./script/check\n")
for name, size in pairs({ notes = "320 420", ["notes-narrow"] = "220 300" }) do panel(name, function(look, path) return done(notes("picture " .. size .. " " .. look .. " " .. path .. "\n" .. place)) end, every) end
panel("notes-large", function(look, path)
  native.kiwi_notes_style(Json.encode({ mono = false, size = 32, spelling = false }))
  local drawn = done(notes("picture 320 420 " .. look .. " " .. path .. "\n" .. place))
  native.kiwi_notes_style(Json.encode({ mono = true, size = 13, spelling = true }))
  return drawn
end)
local function texts(view, one, two, size)
  return function(look, path)
    native.kiwi_compare_set(0, "old.py", one, one and #one or 0); native.kiwi_compare_set(1, "new.py", two, two and #two or 0)
    assert(native.kiwi_compare_show(Json.encode({ view = view, whitespace = "exact", context = 3, words = true, size = size or 12 }), 0) == 1)
    native.kiwi_compare_test("wait"); native.kiwi_compare_test("next")
    return done(native.kiwi_compare_test("picture 820 420 " .. look .. " " .. path))
  end
end
local one = "import json\n\n" .. ("# a line that stays\n"):rep(20) .. "def port(config):\n    return config[\"port\"]\n"
local two = "import json\nimport os\n\n" .. ("# a line that stays\n"):rep(20) .. "def port(config):\n    return int(os.environ.get(\"PORT\", config[\"port\"]))\n"
panel("compare-side", texts("side", one, two), every); panel("compare-inline", texts("inline", one, two)); panel("compare-empty", texts("side", nil, nil))
local long = ("some_function_with_a_long_name(argument, another) -- 長い行 "):rep(6)
panel("compare-large", texts("side", one .. long .. "\n", two .. long .. "!\n", 24))

-- Sheets
local risky = { title = "Paste 3 lines?", chosen = 2, reasons = { { title = "Runs as soon as it is pasted", detail = "The text ends with a new line." }, { title = "Runs as administrator", detail = "sudo" }, { title = "Has a letter that looks like another", detail = "а in pаypal" } },
  choices = { { title = "As it is", preview = { { t = "sudo ", r = true }, { t = "make install\n" } } }, { title = "As one line", note = "Nothing runs until you press Return.", preview = { { t = "sudo make install" } } } } }
panel("paste", function(look, path) return Window.paste_review_picture(risky, look, path) end, every)
panel("project", function(look, path) return Window.project_picture(Json.encode({ kind = "save", folder = "/work/site", home = "/Users/me", saved = Json.array({}), update = false, save_on_close = false,
  tabs = { { { id = 1, directory = "/work/site", running = "npm run dev", command = "npm run dev" }, { id = 2, directory = "/work/site/api" } }, { { id = 3, directory = "/work/site", running = "vim" } } } }), look, path) end)
panel("reply", function(look, path) return Window.reply_picture("Claude Code", "Which database should the tests use, the small one in memory or the real one?", look, path) end)

-- Timeline and rewind
local function spans(...) local list = {}; for _, span in ipairs({ ... }) do list[#list + 1] = { phase = span[1], start = os.time() - span[2], finish = span[3] and os.time() - span[3] } end return list end
panel("timeline", function(look, path)
  Window.timeline_show(Json.encode({ tracks = { { id = 1, title = "Claude Code", place = "~/work/server", phase = "blocked", closed = false, worked = 1500, waited = 300, spans = spans({ "working", 1800, 900 }, { "blocked", 900, 600 }, { "working", 600, 120 }, { "blocked", 120 }) },
    { id = 2, title = long, place = "~/kiwi", phase = "error", closed = true, worked = 300, waited = 0, spans = spans({ "working", 1200, 900 }, { "error", 900, 800 }, { "done", 800, 500 }) } } }), false)
  return Window.timeline_test("picture " .. look .. " " .. path) == "drawn"
end, every)
panel("rewind", function(look, path) return Window.rewind_picture(760, look, path) end, every); panel("rewind-narrow", function(look, path) return Window.rewind_picture(340, look, path) end)

-- What is beside the text, and the command tools
for name, width in pairs({ find = 640, ["find-narrow"] = 300, output = 640, toast = 320 }) do
  panel(name, function(look, path) return Window.panel_draw(Window.bar_sample(name:match("^%a+"), width), look, path) end, name == "find" and every or nil, name == "toast")
end
panel("chrome", function(look, path) return Window.panel_draw(Window.chrome_sample(), look, path) end, every)
for index, name in ipairs({ "composer", "blocks", "results", "template" }) do panel("tools-" .. name, function(look, path) return Window.panel_draw(Window.tools_sample(index), look, path) end) end

-- Overview and Peek
local function card(id, group, title, state, note, selected)
  return { id = id, group = group, tab = id, title = title, place = "~/work/site", command = "npm test", state = state, note = note or "", time = "1:23", current = selected or false, label = title .. ", " .. state }
end
local overview = { groups = { { title = "Window 1", detail = "2 panes" }, { title = "Quick Terminal", detail = "1 pane" } },
  panes = { card(1, 0, "Claude Code", "waiting", "Edit src/server.ts?", true), card(2, 0, long, "failed", "Exit 2"), card(3, 1, "zsh", "idle") } }
local cells = ffi.new("uint32_t[?]", 80 * 24 * 3)
for index = 0, 80 * 24 - 1 do cells[index * 3] = index % 7 == 0 and 32 or 97 + index % 26; cells[index * 3 + 1] = 0xd0d4dc; cells[index * 3 + 2] = 0x1d2026 end
for name, query in pairs({ overview = "", ["overview-none"] = "zzqxj" }) do
  panel(name, function(look, path)
    Window.display_test(look:find("contrast") and "contrast shapes solid still" or "")
    assert(native.kiwi_overview_begin(nil, "") == 1, "no display"); assert(Window.overview_update(Json.encode(overview)))
    for id = 1, 3 do Window.overview_screen(id, cells, 80, 24, 8, 17, 0x1d2026, 3, 2, 0xffffff) end
    return native.kiwi_overview_picture(path, 1100, 700, look:find("dark") and 1 or 0, query, 1) == 1
  end, every)
end
local file = out .. "/server.ts"
local stream = assert(io.open(file, "w")); stream:write(("const port = Number(process.env.PORT ?? 3000)\n"):rep(12)); stream:close()
for name, found in pairs({ text = { paths = { { path = file, line = 4 } } }, folder = { paths = { { path = here .. "/docs" } } },
  color = { color = { r = 74, g = 144, b = 226, a = 1, hex = "#4A90E2", rgb = "rgb(74, 144, 226)", hsl = "hsl(212, 72%, 59%)" } } }) do
  panel("peek-" .. name, function(look, path)
    local json = Json.encode(found)
    return native.kiwi_peek_picture(ffi.cast("const uint8_t*", json), #json, path, look == "dark" and 1 or 0) == 1
  end)
end

for _, failure in ipairs(failures) do io.stderr:write(failure, "\n") end
if #failures > 0 then io.stderr:write(#failures, " problems in ", drawn, " panels\n"); os.exit(1) end
print(("Panel check passed: %d panels, every control named and within reach."):format(drawn))
