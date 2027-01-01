-- Run by script/test-agent-changes, which makes the repositories.
local ffi = require("ffi")
local Changes = require("kiwi.app.agent_changes")
ffi.cdef("void kiwi_never_activate(void);")
local native = ffi.load((os.getenv("KIWI_ROOT") or ".") .. "/.build/native/libkiwi_surface.dylib")
native.kiwi_never_activate()
ffi.cdef [[
void kiwi_changes_start(int id, const char* directory, const char* base);
const char* kiwi_changes_take(void);
void kiwi_changes_finish(void);
void kiwi_keep_awake(int on);
int usleep(unsigned int microseconds);
int getpid(void);
]]
local repo, work = arg[1], arg[2]
local api = { changes_start = function(id, directory, base) native.kiwi_changes_start(id, directory, base) end,
  changes_take = function() local text = native.kiwi_changes_take(); if text ~= nil then return ffi.string(text) end end }
local changes, track = Changes.new(api), { app = "claude-code" }
local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end
local function run(command) local pipe = assert(io.popen("cd " .. quote(repo) .. " && " .. command)); local text = pipe:read("*a"); pipe:close(); return text end
local function wait(ready)
  for _ = 1, 6000 do changes:pump(); if ready() then return end ffi.C.usleep(5000) end
  error("git gave no answer in 30 seconds")
end
local function prompt(directory) changes:prompted(track, directory); wait(function() return not track.baseline.pending end) end
local function list()
  local model, reason
  changes:list(track, { track }, function(...) model, reason = ... end)
  wait(function() return model or reason end)
  return model, reason
end
local function paths(model) local names = {}; for index, row in ipairs(model.rows) do names[index] = row.text:gsub("%s+", " ") end return table.concat(names, "; ") end
local function equal(actual, wanted) if actual ~= wanted then error("expected " .. tostring(wanted) .. "\ngot " .. tostring(actual), 2) end end

run("echo mine >before-the-prompt; echo staged >>tracked; git add tracked")
prompt(repo .. "/deep/er") -- a pane below the root
assert(not track.baseline.error, track.baseline.error)
equal(#list().rows, 0)
run([[printf 'two\nthree\n' >tracked; echo new >"sp ace.txt"; git mv moved renamed; rm gone; echo secret >ignored.log; printf '\0\1' >bin]])
-- A hook, a monitor or a pager in the repository's settings must not run.
run("git config core.fsmonitor 'touch " .. work .. "/ran; false'; git config diff.external 'touch " .. work .. "/ran'; git config core.pager 'touch " .. work .. "/ran'")
local function everything() return run("find . -type f | LC_ALL=C sort | tr '\\n' '\\0' | xargs -0 shasum; stat -f '%m %z' .git/index") end
local before = everything()
local model = list()
equal(paths(model), "new binary bin; deleted +0 -1 gone; renamed +0 -0 moved → renamed; new +1 -0 sp ace.txt; changed +1 -2 tracked")
equal(everything(), before) -- not one byte of the repository changed
equal(io.open(work .. "/ran"), nil)
assert(Changes.patch(model:data(5)):find("+three", 1, true))
run("git checkout -q -f HEAD && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m next") -- commits and checkouts do not disturb it
assert(not select(2, list()))
prompt(work .. "/empty"); assert(not track.baseline.error, track.baseline.error); equal(#list().rows, 0) -- no commit yet
prompt(work); equal(track.baseline.error, "This folder is not in a Git repository")
prompt(work .. "/missing"); equal(track.baseline.error, "This folder is not in a Git repository")

local function assertions() return tonumber(run("pmset -g assertions | grep -c 'pid " .. ffi.C.getpid() .. "(.*PreventUserIdleSystemSleep' || true")) end
native.kiwi_keep_awake(1); native.kiwi_keep_awake(1); equal(assertions(), 1)
native.kiwi_keep_awake(0); equal(assertions(), 0)
local function stores() return run("ls -d \"${TMPDIR:-/tmp/}\"kiwi-changes-" .. ffi.C.getpid() .. " 2>/dev/null || true") end
assert(stores() ~= ""); native.kiwi_changes_finish(); equal(stores(), "")
print("Agent change tests passed: real repositories, nothing written to them, nothing left behind, sleep held and released.")
