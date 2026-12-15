local Assert = require("tests.assert")
local Checkpoint = require("kiwi.process.tmux_checkpoint")

-- A 2x2 grid as tmux 3.8 lays out `split -h; split -v` on each side of an
-- 80x24 window. The layout string below was accepted by tmux 3.8's
-- select-layout, which checks the checksum.
local function grid()
  return { { x = 0, y = 0, w = 40, h = 12 }, { x = 0, y = 13, w = 40, h = 11 },
    { x = 41, y = 0, w = 39, h = 12 }, { x = 41, y = 13, w = 39, h = 11 } }
end

local function window(panes, fields)
  local result = { index = 0, active = true, w = 80, h = 24, name = "main", panes = panes }
  for key, value in pairs(fields or {}) do result[key] = value end
  for index, pane in ipairs(panes) do
    pane.cwd = pane.cwd or "/"
    if pane.active == nil then pane.active = index == 1 end
  end
  return result
end

local function rejects(snapshot, needle)
  local ok, reason = pcall(Checkpoint.validate, snapshot)
  Assert.equal(ok, false)
  Assert.truthy(tostring(reason):find(needle, 1, true), tostring(reason))
end

return {
  split_tree_matches_tmux_layout_string_and_checksum = function()
    local panes = grid()
    local tree = Checkpoint.split_tree(panes, 0, 0, 80, 24)
    Assert.equal(tree.horizontal, true)
    Assert.equal(tree.first.horizontal, false)
    local ids = { [panes[1]] = "%0", [panes[2]] = "%3", [panes[3]] = "%1", [panes[4]] = "%2" }
    Assert.equal(Checkpoint.tmux_layout(tree, ids),
      "1742,80x24,0,0{40x24,0,0[40x12,0,0,0,40x11,0,13,3],39x24,41,0[39x12,41,0,1,39x11,41,13,2]}")
  end,

  split_tree_handles_a_single_pane_and_uneven_nesting = function()
    local only = { x = 0, y = 0, w = 80, h = 24 }
    Assert.equal(Checkpoint.split_tree({ only }, 0, 0, 80, 24).pane, only)
    -- Left column whole, right column split in three.
    local panes = { { x = 0, y = 0, w = 30, h = 24 }, { x = 31, y = 0, w = 49, h = 7 },
      { x = 31, y = 8, w = 49, h = 7 }, { x = 31, y = 16, w = 49, h = 8 } }
    local tree = Checkpoint.split_tree(panes, 0, 0, 80, 24)
    Assert.equal(tree.first.pane, panes[1])
    Assert.equal(tree.second.horizontal, false)
  end,

  split_tree_rejects_layouts_tmux_cannot_express = function()
    -- A pinwheel has no straight cut through the whole window.
    local pinwheel = { { x = 0, y = 0, w = 50, h = 10 }, { x = 51, y = 0, w = 29, h = 15 },
      { x = 30, y = 16, w = 50, h = 8 }, { x = 0, y = 11, w = 29, h = 13 }, { x = 30, y = 11, w = 20, h = 4 } }
    Assert.equal(pcall(Checkpoint.split_tree, pinwheel, 0, 0, 80, 24), false)
    -- Panes that do not cover their space.
    local gap = { { x = 0, y = 0, w = 30, h = 24 }, { x = 41, y = 0, w = 39, h = 24 } }
    Assert.equal(pcall(Checkpoint.split_tree, gap, 0, 0, 80, 24), false)
  end,

  validate_accepts_a_well_formed_snapshot = function()
    local snapshot = { version = 1, windows = { window(grid()),
      window({ { x = 0, y = 0, w = 80, h = 24 } }, { index = 3, active = false, name = "café ☕ #1" }) } }
    local trees = Checkpoint.validate(snapshot)
    Assert.equal(#trees, 2)
  end,

  validate_rejects_malformed_or_unsafe_snapshots = function()
    rejects({ version = 2, windows = { window(grid()) } }, "version")
    rejects({ version = 1, windows = {} }, "window count")
    local windows = {}
    for index = 1, 33 do windows[index] = window({ { x = 0, y = 0, w = 80, h = 24 } }, { index = index, active = index == 1 }) end
    rejects({ version = 1, windows = windows }, "window count")
    rejects({ version = 1, windows = { window(grid()), window(grid(), { index = 1 }) } }, "one active window")
    rejects({ version = 1, windows = { window(grid()), window(grid(), { index = 0, active = false }) } }, "invalid tmux checkpoint window")
    local none = grid()
    for _, pane in ipairs(none) do pane.active = false end
    rejects({ version = 1, windows = { window(none) } }, "one active pane")
    local relative = grid()
    relative[2].cwd = "home/user"
    rejects({ version = 1, windows = { window(relative) } }, "directory")
    local injected = grid()
    injected[2].cwd = "/tmp;rm -rf ~"
    rejects({ version = 1, windows = { window(injected) } }, "directory")
    local control = grid()
    control[2].cwd = "/tmp/\27]0;x\7"
    rejects({ version = 1, windows = { window(control) } }, "directory")
    rejects({ version = 1, windows = { window(grid(), { name = "a\nb" }) } }, "invalid tmux checkpoint window")
    rejects({ version = 1, windows = { window(grid(), { name = "" }) } }, "invalid tmux checkpoint window")
    local outside = grid()
    outside[4].w = 60
    rejects({ version = 1, windows = { window(outside) } }, "pane")
    local panes = {}
    for index = 1, 65 do panes[index] = { x = 0, y = 0, w = 80, h = 24 } end
    rejects({ version = 1, windows = { window(panes) } }, "pane limit")
  end,

  tmux_format_escapes_hashes_so_names_are_not_expanded = function()
    Assert.equal(Checkpoint.tmux_format("a#{pane_id}b#c"), "a##{pane_id}b##c")
    Assert.equal(Checkpoint.tmux_format("plain"), "plain")
  end,

  run_rejects_bad_arguments_before_touching_tmux = function()
    for _, case in ipairs({
      { "delete", "work", "/tmp/x.json", "usage" },
      { "save", "-bad", "/tmp/x.json", "invalid tmux session name" },
      { "save", "has space", "/tmp/x.json", "invalid tmux session name" },
      { "save", ("a"):rep(65), "/tmp/x.json", "invalid tmux session name" },
      { "save", "work", "relative.json", "absolute checkpoint" },
      { "save", "work", "/tmp/dir/", "absolute checkpoint" },
    }) do
      local ok, reason = pcall(Checkpoint.run, case[1], case[2], case[3])
      Assert.equal(ok, false)
      Assert.truthy(tostring(reason):find(case[4], 1, true), tostring(reason))
    end
  end,
}
