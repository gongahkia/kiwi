local Assert = require("tests.assert")
local Changes = require("kiwi.app.agent_changes")
local Json = require("kiwi.json")
local Panel = require("kiwi.app.command_panel")

local zero, one = ("0"):rep(40), ("1"):rep(40)
local diff = table.concat({
  ":100644 100644 " .. one .. " " .. one .. " M\tsrc/a.lua", ":000000 100644 " .. zero .. " " .. one .. " A\t\"caf\\303\\251.txt\"",
  ":100644 000000 " .. one .. " " .. zero .. " D\tgone", ":100644 100644 " .. one .. " " .. one .. " R090\told name\tnew name",
  ":100644 120000 " .. one .. " " .. one .. " T\tlink", ":000000 100644 " .. zero .. " " .. one .. " A\tbin",
  "2\t1\tsrc/a.lua", "1\t0\t\"caf\\303\\251.txt\"", "0\t1\tgone", "1\t1\told name => new name", "1\t1\tlink", "-\t-\tbin", "",
  "diff --git a/src/a.lua b/src/a.lua", "index 1..1 100644", "--- a/src/a.lua", "+++ b/src/a.lua", "@@ -1,2 +1,3 @@", " keep", "-diff --git a/fake b/fake", "+++ new", "+more",
  "diff --git \"a/caf\\303\\251.txt\" \"b/caf\\303\\251.txt\"", "new file mode 100644", "@@ -0,0 +1 @@", "+x",
  "diff --git a/gone b/gone", "deleted file mode 100644", "@@ -1 +0,0 @@", "-bye",
  "diff --git a/old name b/new name", "similarity index 90%", "rename from old name", "rename to new name", "@@ -1 +1 @@", "-a", "+b",
  "diff --git a/link b/link", "deleted file mode 100644", "@@ -1 +0,0 @@", "-text", "diff --git a/link b/link", "new file mode 120000", "@@ -0,0 +1 @@", "+target",
  "diff --git a/bin b/bin", "new file mode 100644", "Binary files /dev/null and b/bin differ", "" }, "\n")

local function api()
  local calls, results = {}, {}
  return { calls = calls, answer = function(result) results[#results + 1] = Json.encode(result) end,
    changes_start = function(id, directory, base) calls[#calls + 1] = { id = id, directory = directory, base = base } end,
    changes_take = function() return table.remove(results, 1) end }
end

return {
  agent_changes_reads_every_kind_of_change = function()
    local files = Changes.parse(diff)
    Assert.equal(#files, 6)
    Assert.equal(files[1].path, "src/a.lua"); Assert.equal(files[1].added, 2); Assert.equal(files[1].removed, 1)
    Assert.truthy(files[1].patch:find("+more", 1, true) and not files[1].patch:find("caf", 1, true))
    Assert.equal(files[2].path, "café.txt"); Assert.truthy(files[2].patch:find("+x", 1, true))
    Assert.equal(files[3].status, "D")
    Assert.equal(files[4].path, "new name"); Assert.equal(files[4].old, "old name")
    Assert.truthy(files[5].patch:find("-text", 1, true) and files[5].patch:find("+target", 1, true))
    Assert.equal(files[6].binary, true); Assert.truthy(files[6].patch:find("^diff %-%-git a/bin"))
    Assert.equal(#Changes.parse(""), 0)
    Changes.parse(diff:sub(1, 700)) -- a cut diff is still read
  end,

  agent_changes_shows_a_list_and_then_one_file = function()
    local model = Changes.model({ root = "/work", diff = diff }, { app = "Claude Code", time = "10:42" })
    Assert.equal(#model.rows, 6); Assert.equal(model.label, "+5 -4 since Claude Code was given its last prompt at 10:42"); Assert.equal(model.status, nil)
    Assert.truthy(model.rows[1].text:find("^changed%s+%+2 %-1%s+src/a.lua$")); Assert.truthy(model.rows[4].text:find("old name → new name", 1, true))
    local _, keys = model:keys(1)
    Assert.truthy(keys.enter and keys.o and keys.y); Assert.equal(keys.e, nil) -- an agent has no prompt to type commands at
    _, keys = model:keys(3)
    Assert.equal(keys.o, nil) -- a deleted file cannot be opened
    Assert.equal(model:data(1).file, "/work/src/a.lua")
    local panel = Panel.new("view", model)
    local lines = panel:layout(100, 12, nil, "OSX")
    Assert.truthy(lines[1]:find("Changed Files  1/6", 1, true)); Assert.truthy(lines[2]:find("Show changes", 1, true))
    local text, details = Changes.patch(model:data(1))
    Assert.equal(text:match("^[^\n]*"), "@@ -1,2 +1,3 @@"); Assert.equal(details.tones[3], "removed"); Assert.equal(details.tones[4], "added"); Assert.equal(details.tones[2], nil)
    Assert.equal((Changes.patch(model:data(6))), "Binary files /dev/null and b/bin differ")
    Assert.truthy(Changes.patch(model:data(4)):find("^rename from old name\nrename to new name\n@@"))
    Assert.equal((Changes.patch({ patch = "diff --git a/e b/e\nnew file mode 100644" })), "This file is empty.")
  end,

  agent_changes_says_what_it_cannot_know = function()
    local context = { app = "Codex", time = "9:00", others = true }
    Assert.truthy(Changes.model({ root = "/w", diff = diff }, context).status:find("Another agent", 1, true))
    Assert.truthy(Changes.model({ root = "/w", diff = diff, truncated = true }, context).status:find("too much", 1, true))
    Assert.equal(Changes.model({ root = "/w", diff = "" }, { time = "9:00" }).status, "Nothing has changed here since the agent was given its last prompt at 9:00.")
  end,

  agent_changes_compares_with_the_moment_of_the_prompt = function()
    local native = api()
    local changes, shown, failed = Changes.new(native), nil, nil
    local function done(model, reason) shown, failed = model, reason end
    local track, other = { app = "claude-code" }, {}
    changes:list(nil, {}, done); Assert.truthy(failed:find("No agent here", 1, true))
    changes:list(track, { track }, done); Assert.truthy(failed)
    changes:prompted(track, nil)
    changes:list(track, { track }, done); Assert.truthy(failed:find("not on this Mac", 1, true))
    changes:prompted(track, "/work/src"); failed = nil
    Assert.equal(native.calls[1].directory, "/work/src"); Assert.equal(native.calls[1].base, nil)
    changes:list(track, { track, other }, done) -- asked before the snapshot is ready
    Assert.equal(shown, nil); Assert.equal(#native.calls, 1)
    native.answer({ id = 1, root = "/work", tree = one }); changes:pump()
    Assert.equal(native.calls[2].directory, "/work"); Assert.equal(native.calls[2].base, one)
    native.answer({ id = 2, root = "/work", tree = one, diff = diff }); changes:pump()
    Assert.equal(#shown.rows, 6); Assert.equal(failed, nil)
    changes:prompted(track, "/tmp")
    native.answer({ id = 3, error = "This folder is not in a Git repository" }); changes:pump()
    changes:list(track, { track }, done); Assert.equal(failed, "This folder is not in a Git repository")
    Assert.equal(next(changes.requests), nil)
  end,
}
