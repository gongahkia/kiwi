local Assert = require("tests.assert")
local Tuning = require("kiwi.tuning")
local HistoryText = require("kiwi.terminal.history_text")
local SearchAll = require("kiwi.app.search_all")
local Terminal = require("kiwi.session.terminal")

local function searcher(...)
  local panes = {}
  for index, terminal in ipairs({ ... }) do panes[index] = { session = { terminal = terminal }, id = index } end
  return SearchAll.new({ panes = function() return { unpack(panes) } end, clock = os.clock })
end
local function run(search, query)
  search:start(query)
  while search:pending() do search:step() end
  return search.results
end
local function terminal(columns, rows, limit)
  return Terminal.new({ columns = columns, rows = rows, scrollback_limit = limit or 1000, state_options = { scrollback_limit = limit or 1000 } })
end

return {
  search_all_finds_lines_in_history_and_on_screen_newest_first = function()
    local one, two = terminal(20, 3), terminal(20, 3)
    one:write("Error: first\r\nplain\r\n" .. ("filler\r\n"):rep(300) .. "an error: last")
    two:write("nothing here")
    local results = run(searcher(two, one), "error")
    Assert.equal(#results, 1); Assert.equal(results[1].pane.id, 2); Assert.equal(results[1].total, 2)
    Assert.equal(results[1].matches[1].text, "an error: last"); Assert.equal(results[1].matches[1].match, 3)
    Assert.equal(results[1].matches[2].text, "Error: first")
    Assert.equal(run(searcher(one), "Error")[1].total, 1) -- a capital asks for capitals
    Assert.equal(#run(searcher(one), "  "), 0)
  end,
  search_all_selects_the_match_it_shows = function()
    for _, line in ipairs({ "xx needle yy", "日本 needle 語", ("w"):rep(17) .. " needle", ("é"):rep(50) .. "needle" }) do
      local pane = terminal(20, 3)
      pane:write(line .. "\r\n" .. ("filler\r\n"):rep(600))
      local match = run(searcher(pane), "needle")[1].matches[1]
      local state = Terminal.state(pane)
      Assert.truthy(SearchAll.reveal(state, match, #"needle"))
      Assert.equal(state:selection_text(100), "needle"); Assert.truthy(state.history_offset > 0)
      state:clear_scrollback()
      Assert.equal(SearchAll.reveal(state, match, #"needle"), nil)
    end
  end,
  search_all_limits_what_it_lists = function()
    local pane = terminal(20, 3, 5000)
    pane:write(("match\r\n"):rep(300) .. ("long "):rep(200) .. "needle" .. (" tail"):rep(200))
    local result = run(searcher(pane), "match")[1]
    Assert.equal(#result.matches, Tuning.search_all_length); Assert.equal(result.total, 300)
    local match = run(searcher(pane), "needle")[1].matches[1]
    Assert.truthy(#match.text < 200); Assert.equal(match.text:sub(match.match + 1, match.match + match.length), "needle")
  end,
  search_all_reads_the_screen_a_program_took_over = function()
    local pane = terminal(20, 3)
    pane:write("before\r\n\27[?1049hinside")
    Assert.equal(run(searcher(pane), "inside")[1].total, 1); Assert.equal(#run(searcher(pane), "before"), 0)
  end,
  native_history_text_is_the_text_of_the_rows = function()
    if not HistoryText.native then return end
    local pieces = { "a", "word ", "日本", "é", "e\204\129", "👩‍👩‍👧", "\t", "\27[31m", "\27[0m", "\27[K", "\r\n", "\r\n", "\27[5C", "🇸🇬", "  ", "\27]8;;http://a.b\7link\27]8;;\7", "\27]133;A\7" }
    for seed = 1, 40 do
      math.randomseed(seed)
      local pane = terminal(math.random(2, 50), math.random(2, 8), ({ 30, 2000 })[seed % 2 + 1])
      for _ = 1, 3 do
        local out = {}
        for index = 1, 1500 do out[index] = pieces[math.random(#pieces)] end
        pane:write(table.concat(out))
        if seed % 3 == 0 then pane:resize(math.random(2, 50), math.random(2, 8)) end
        local state, seen = Terminal.state(pane), nil
        for index = 1, math.min(5, state.scrollback:size()) do state.scrollback:get(index) end
        HistoryText.each(state, "primary", function(text, offsets, first, count)
          Assert.equal(first + count, seen or state.scrollback:size() + state.rows + 1); seen = first
          for index = 0, count - 1 do
            Assert.equal(text:sub(offsets[index] + 1, offsets[index + 1]), HistoryText.row(state:document("primary"):row(first + index).row), "seed " .. seed)
          end
        end)
        Assert.equal(seen, 1)
      end
    end
  end,
}
