local Assert = require("tests.assert")
local LineDiff = require("kiwi.app.line_diff")

local function lines(text)
  local result = {}
  for line in text:gmatch("[^|]+") do result[#result + 1] = line end
  return result
end

local function diff(old, new, options)
  local operations, stats = LineDiff.compare(lines(old), lines(new), options)
  if not operations then return nil, stats end
  return table.concat(LineDiff.render(operations), "|"), stats
end

return {
  line_diff_reports_added_removed_and_changed_lines_in_order = function()
    local text, stats = diff("a|b|c", "a|b|c")
    Assert.equal(text, "··· 3 unchanged lines")
    Assert.equal(stats.added + stats.removed + stats.masked, 0)
    Assert.equal(diff("a|b", "a|x|b"), "  a|+ x|  b")
    Assert.equal(diff("a|x|b", "a|b"), "  a|- x|  b")
    Assert.equal(diff("a|1|2|b", "a|3|4|b"), "  a|- 1|- 2|+ 3|+ 4|  b")
    Assert.equal(diff("", "a"), "+ a")
    Assert.equal(diff("a", ""), "- a")
  end,
  line_diff_collapses_distant_unchanged_lines = function()
    Assert.equal(diff("1|2|3|4|5|old|6|7|8|9", "1|2|3|4|5|new|6|7|8|9"),
      "··· 2 unchanged lines|  3|  4|  5|- old|+ new|  6|  7|  8|  9") -- a single hidden line is shown instead
  end,
  line_diff_rebuilds_both_sides_from_a_shortest_script = function()
    local seed = 1
    local function random(limit) seed = (seed * 48271) % 2147483647; return seed % limit end
    for _ = 1, 500 do
      local a, b = {}, {}
      for index = 1, random(9) do a[index] = tostring(random(3)) end
      for index = 1, random(9) do b[index] = tostring(random(3)) end
      local operations, stats = LineDiff.compare(a, b)
      local old, new, common = {}, {}, {}
      for _, operation in ipairs(operations) do
        if operation.kind ~= "added" then old[#old + 1] = operation.text end
        if operation.kind ~= "removed" then new[#new + 1] = operation.text end
      end
      Assert.equal(table.concat(old), table.concat(a))
      Assert.equal(table.concat(new), table.concat(b))
      for i = 0, #a do
        common[i] = {}
        for j = 0, #b do
          common[i][j] = (i == 0 or j == 0) and 0 or a[i] == b[j] and common[i - 1][j - 1] + 1 or math.max(common[i - 1][j], common[i][j - 1])
        end
      end
      Assert.equal(stats.added + stats.removed, #a + #b - 2 * common[#a][#b])
    end
  end,
  line_diff_mask_hides_times_dates_and_addresses_but_not_counts_or_positions = function()
    local mask = LineDiff.mask
    for _, pair in ipairs({ { "ok (1.2 ms)", "ok (13 ms)" }, { "took 1m 2.5s.", "took 59s." }, { "at 21:10:05.1", "at 09:00:00" },
      { "2026-12-31T21:10:00Z x", "2027-01-01T00:00:59Z x" }, { "p 0xdeadBEEF", "p 0x1" }, { "9 µs", "1,200µs" },
      { "=== 2 passed in 0.12s ===", "== 2 passed in 10.12s ==" } }) do Assert.equal(mask(pair[1]), mask(pair[2])) end
    for _, line in ipairs({ "3 failed", "main.c:10:22: error", "  10:22  error", "a.lua:12:30:45", "version 1.2.3", "5 m apart", "a2s.lua" }) do
      Assert.equal(mask(line), line)
    end
    local text, stats = diff("ok 1s|3 failed", "ok 2s|2 failed", { mask = mask })
    Assert.equal(text, "  ok 2s|- 3 failed|+ 2 failed")
    Assert.equal(stats.masked, 1)
  end,
  line_diff_stops_at_its_bounds = function()
    local _, reason = diff("a|b|c", "x|y|z", { max_edits = 5 })
    Assert.equal(reason, "too-different")
    Assert.truthy(diff("a|b|c", "x|y|z", { max_edits = 6 }))
    _, reason = diff("a|b", "a|b", { max_lines = 1 })
    Assert.equal(reason, "too-different")
  end,
}
