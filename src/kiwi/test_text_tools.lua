-- Run by script/test-text-tools with a folder to work in, and with a second one to draw pictures into.
local ffi = require("ffi")
local Json = require("kiwi.json")
local LineDiff = require("kiwi.app.line_diff")
ffi.cdef("void kiwi_never_activate(void);")
local native = ffi.load((os.getenv("KIWI_ROOT") or ".") .. "/.build/native/libkiwi_surface.dylib")
native.kiwi_never_activate()
ffi.cdef [[
const char* kiwi_notes_test(void* window, const char* request);
int kiwi_notes_style(const char* json);
int kiwi_notes_add(const char* path, const char* text);
void kiwi_notes_finish(void);
void kiwi_compare_set(int side, const char* title, const char* text, size_t bytes);
void kiwi_compare_clipboard(int side);
int kiwi_compare_show(const char* json, int front);
const char* kiwi_compare_test(const char* request);
char* kiwi_cocoa_test_pasteboard_create(void);
void kiwi_cocoa_test_pasteboard_destroy(char* name);
int chmod(const char* path, unsigned short mode);
int getuid(void);
]]
local work, pictures = arg[1], arg[2]
local function equal(actual, wanted) if actual ~= wanted then error("expected " .. tostring(wanted) .. "\ngot " .. tostring(actual), 2) end end
local function notes(request) return ffi.string(native.kiwi_notes_test(nil, request)) end
local function compare(request) return ffi.string(native.kiwi_compare_test(request)) end
local function read(path) local file = io.open(path, "rb"); if not file then return nil end local text = file:read("*a"); file:close(); return text end
local function write(path, text) local file = assert(io.open(path, "wb")); file:write(text); file:close() end
local function others(stem) local pipe = io.popen("ls -A '" .. work .. "' | grep -F '" .. stem .. "' || true"); local text = pipe:read("*a"); pipe:close(); return text end
local function settled(path) for _ = 1, 200 do if not notes("state " .. path):find("^saving") and not notes("state " .. path):find("^dirty") then return end notes("spin 0.02") end error("not saved: " .. notes("state " .. path)) end

-- Typing is saved soon, without a word from anybody.
local file = work .. "/Notes/a.txt"
notes("type " .. file .. "\nfirst line")
equal(read(file), nil); equal(notes("state " .. file), "dirty")
settled(file); equal(read(file), "first line"); equal(notes("state " .. file), "saved")
-- Undo, redo, and text that Kiwi adds.
equal(native.kiwi_notes_add(file, "$ make\nok é 漢字"), 1); settled(file); equal(read(file), "first line\n\n$ make\nok é 漢字\n")
notes("undo " .. file); settled(file); equal(read(file), "first line")
notes("redo " .. file); settled(file); equal(read(file), "first line\n\n$ make\nok é 漢字\n")
-- Two windows show the same text at once.
equal(notes("two " .. file .. "\nboth"), "first line\n\n$ make\nok é 漢字\nboth"); settled(file)
equal(notes("views " .. file), "1") -- closed windows leave nothing behind
-- After a restart it is there again, and quitting saves what was typed a moment ago.
notes("forget"); equal(notes("text " .. file), "first line\n\n$ make\nok é 漢字\nboth")
notes("type " .. file .. "\n, last"); native.kiwi_notes_finish(); equal(read(file), "first line\n\n$ make\nok é 漢字\nboth, last")
-- The line with the cursor, or the selection.
equal(notes("choose " .. file .. " 2 0"), "first line\n"); equal(notes("choose " .. file .. " 0 5"), "first")
-- Another program's change is taken over, can be undone, and is kept if something was typed here too.
write(file, "from elsewhere"); notes("reload " .. file); equal(notes("text " .. file), "from elsewhere")
notes("type " .. file .. "\n, mine"); write(file, "theirs"); notes("save " .. file); settled(file)
equal(read(file), "from elsewhere, mine"); assert(notes("state " .. file):find("other version"), notes("state " .. file))
local pipe = io.popen("cat '" .. work .. "/Notes/'*'other version'*"); equal(pipe:read("*a"), "theirs"); pipe:close()
-- A deleted file comes back with the next change; an emptied note is an empty file.
os.remove(file); notes("type " .. file .. "\n!"); settled(file); equal(read(file), "from elsewhere, mine!")
-- Links stay links and permissions stay.
write(work .. "/real.txt", "linked"); os.execute("chmod 640 '" .. work .. "/real.txt'; ln -s real.txt '" .. work .. "/link.txt'")
notes("type " .. work .. "/link.txt\n!"); settled(work .. "/link.txt"); equal(read(work .. "/real.txt"), "linked!")
pipe = io.popen("cd '" .. work .. "'; readlink link.txt; stat -f %Lp real.txt"); equal(pipe:read("*a"), "real.txt\n640\n"); pipe:close()
-- What is not text is left alone.
write(work .. "/binary.txt", "a\255b"); assert(notes("state " .. work .. "/binary.txt"):find("read%-only")); equal(native.kiwi_notes_add(work .. "/binary.txt", "x"), 0)
-- A folder that cannot be written to: it is said, nothing is lost, and it is saved once it can be.
if ffi.C.getuid() ~= 0 then
  os.execute("mkdir '" .. work .. "/shut'"); ffi.C.chmod(work .. "/shut", 0x140)
  notes("type " .. work .. "/shut/b.txt\nkept"); notes("spin 1"); assert(notes("state " .. work .. "/shut/b.txt"):find("Not saved"))
  ffi.C.chmod(work .. "/shut", 0x1c0); notes("save " .. work .. "/shut/b.txt"); settled(work .. "/shut/b.txt"); equal(read(work .. "/shut/b.txt"), "kept")
  -- A file that could not be read for a while can be written in again.
  local shut = work .. "/shut/b.txt"
  ffi.C.chmod(shut, 0); notes("reload " .. shut); equal(notes("state " .. shut), "saved read-only\nThis note cannot be read."); equal(notes("text " .. shut), "kept")
  ffi.C.chmod(shut, 0x180); notes("reload " .. shut); equal(notes("state " .. shut), "saved")
end
equal(others("kiwi-note"), "") -- no temporary files left
print("notes: saving, undo, two windows, restart, conflicts, links and failures passed")

local style = { view = "side", whitespace = "exact", context = 0, words = true, size = 12 }
local function show(changes) for key, value in pairs(changes or {}) do style[key] = value end equal(native.kiwi_compare_show(Json.encode(style), 0), 1) end
local function set(old, new) native.kiwi_compare_set(1, "new", nil, 0); native.kiwi_compare_set(0, "old", old, #old); native.kiwi_compare_set(1, "new", new, #new); return compare("wait") end
show()
equal(set("a\nb\nc\n", "a\nb\nc\n"), "The two texts are the same."); equal(set("a\n", "a"), "Only spaces or line ends differ."); equal(set("", ""), "The two texts are the same.")
equal(set("one\ntwo words here\nthree\n", "one\ntwo other here\nthree\nfour\n"), "2 changes  ·  −1  +2")
equal(compare("describe"), "2 changes  ·  −1  +2\n  one\n- two words here\n+ two other here\n  three\n+ four"); equal(compare("marks"), "words > other\n > ")
equal(compare("next"), "1 of 2 changes  ·  −1  +2"); equal(compare("change 0"), "two words here"); equal(compare("change 1"), "two other here")
equal(compare("previous"), "2 of 2 changes  ·  −1  +2")
show({ view = "inline" }); compare("wait"); equal(compare("marks"), "words > \n > other\n > ")
-- Spaces
show({ view = "side" }); set("if x:\n  go()  \n", "if x:\n    go()\n"); assert(compare("describe"):find("1 change "))
show({ whitespace = "ends" }); compare("wait"); assert(compare("describe"):find("1 change ")); show({ whitespace = "ignore" }); equal(compare("wait"), "Only spaces or line ends differ.")
equal(set("a  b c", "a b d"), "1 change  ·  −1  +1"); equal(compare("marks"), "c > d")
-- Folding, and copying lines with what is folded between them
show({ whitespace = "exact", context = 1 })
local lines = {}; for index = 1, 20 do lines[index] = "line " .. index end
local old = table.concat(lines, "\n"); lines[2], lines[18] = "changed", "changed too"; set(old, table.concat(lines, "\n"))
assert(compare("describe"):find("\n13 unchanged lines\n", 1, true), compare("describe"))
compare("choose 1 1 5"); equal(compare("chosen"), table.concat(lines, "\n", 2, 18))
compare("choose 0 1 2"); equal(compare("chosen"), "line 2\nline 3"); compare("open 2"); assert(not compare("describe"):find("unchanged lines"))
-- The clipboard: a private one here
local board = native.kiwi_cocoa_test_pasteboard_create(); compare("pasteboard " .. ffi.string(board))
native.kiwi_compare_clipboard(0); assert(compare("wait"):find("no text on the clipboard"))
compare("close"); set("x\ny", "x\nz"); compare("next"); compare("copy"); equal(compare("board"), "z"); native.kiwi_compare_clipboard(0); equal(compare("wait"), "1 change  ·  −0  +1")
native.kiwi_cocoa_test_pasteboard_destroy(board)
-- Files
write(work .. "/binary", "a\0b"); compare("file 0 " .. work .. "/binary"); assert(compare("wait"):find("not a text file")); compare("file 0 " .. work); assert(compare("wait"):find("not a file"))
write(work .. "/one file.txt", "x\r\nz\r\n"); compare("file 0 " .. work .. "/one file.txt"); equal(compare("wait"), "Only spaces or line ends differ.")
-- Random texts: as few changes as line_diff.lua finds, and both texts come out whole.
show({ context = 0, view = "inline" }); math.randomseed(7)
for _ = 1, 400 do
  local function text() local out = {}; for index = 1, math.random(0, 25) do out[index] = string.char(96 + math.random(6)):rep(3) end return out end
  local a, b = text(), text()
  local _, stats = LineDiff.compare(a, b); set(table.concat(a, "\n"), table.concat(b, "\n"))
  if stats.added + stats.removed > 0 and #a > 0 and #b > 0 then
    local said, from, to = compare("describe"), {}, {}
    assert(said:find("−" .. stats.removed .. "  +" .. stats.added, 1, true), said)
    for mark, line in said:gsub("^[^\n]*\n", "\n"):gmatch("\n([ +-]) ([^\n]*)") do
      if mark ~= "+" then from[#from + 1] = line end
      if mark ~= "-" then to[#to + 1] = line end
    end
    equal(table.concat(from, "\n"), table.concat(a, "\n")); equal(table.concat(to, "\n"), table.concat(b, "\n"))
  end
end
-- Large texts: off the main thread, and nothing may take long.
local clock = require("kiwi.bench.process_metrics").monotonic_seconds
local function timed(name, a, b)
  a, b = table.concat(a, "\n"), table.concat(b, "\n")
  native.kiwi_compare_set(1, "new", nil, 0)
  local start = clock(); native.kiwi_compare_set(0, "old", a, #a); native.kiwi_compare_set(1, "new", b, #b); local handed = clock()
  local said = compare("wait"); local done = clock()
  print(("compare: %s, %.1f MB a side: main thread held %.0f ms to start and %s ms to show, result after %.0f ms, %s"):format(name, #a / 1e6, (handed - start) * 1000, compare("held"), (done - start) * 1000, said))
  assert(done - start < 20, name)
end
show({ view = "side", context = 3 })
local a, b = {}, {}; for index = 1, 200000 do a[index] = "2027-01-01 request " .. index .. " took " .. index % 97 .. " ms"; b[index] = index % 50 == 0 and a[index] .. " again" or a[index] end
timed("200,000 lines, every 50th changed", a, b)
for index = 1, 200000 do b[index] = "nothing like it " .. index end; timed("200,000 lines, all different", a, b)
for index = 1, 200000 do a[index], b[index] = tostring(math.random(5)), tostring(math.random(5)) end; timed("200,000 lines of five kinds", a, b)
compare("close")
print("compare: changes, words, spaces, folds, clipboard, files and large texts passed")

if pictures then
  local place = Json.encode({ window = 1, shared = work .. "/Shared.txt", project = work .. "/Notes/kiwi.txt", title = "kiwi", scope = "project" })
  local empty = Json.encode({ window = 1, shared = work .. "/Shared.txt", project = work .. "/Notes/new.txt", title = "a-rather-long-project-name", scope = "project" })
  notes("type " .. work .. "/Notes/kiwi.txt\nRelease\n- run the window checks\n- ask before pushing\n\nmake test && ./script/check\ngit log --oneline main..HEAD\n\n$ du -sh .build\n412M\t.build\n\nThe soak failed on Intel once, see run 5298. Look at the seperate log first.\n")
  for _, mode in ipairs({ "light", "dark" }) do
    equal(notes("picture 320 560 " .. mode .. " " .. pictures .. "/notes-" .. mode .. ".png\n" .. place), "drawn")
    equal(notes("picture 260 300 " .. mode .. " " .. pictures .. "/notes-empty-" .. mode .. ".png\n" .. empty), "drawn")
    local one = "import json\n\ndef load(path):\n    with open(path) as file:\n        return json.load(file)\n\n" .. ("# a line that stays\n"):rep(30) .. "def port(config):\n    return config[\"port\"]\n\nprint(port(load('settings.json')))\n"
    local two = "import json\nimport os\n\ndef load(path):\n    with open(path, encoding=\"utf-8\") as file:\n        return json.load(file)\n\n" .. ("# a line that stays\n"):rep(30) .. "def port(config):\n    return int(os.environ.get(\"PORT\", config[\"port\"]))\n\n# 漢字 and a\ttab, and a line that is long enough to wrap around in the half of the window that it has for itself, which takes some words\nprint(port(load('settings.json')))\n"
    for _, view in ipairs({ "side", "inline" }) do
      show({ view = view, context = 3 }); set(one, two); compare("next"); compare("next")
      equal(compare("picture 980 520 " .. mode .. " " .. pictures .. "/compare-" .. view .. "-" .. mode .. ".png"), "drawn")
    end
    native.kiwi_compare_set(1, "", nil, 0); show(); equal(compare("picture 760 300 " .. mode .. " " .. pictures .. "/compare-empty-" .. mode .. ".png"), "drawn")
  end
end
