local Assert = require("tests.assert")
local Codec = require("kiwi.terminal.history_codec")
local Config = require("kiwi.config")
local ObjectHistory = require("tests.fixtures.object_history")
local Parser = require("kiwi.terminal.parser")
local Scrollback = require("kiwi.terminal.scrollback")
local Snapshot = require("kiwi.terminal.snapshot")
local State = require("kiwi.terminal.state")
local StateTransaction = require("kiwi.terminal.state_transaction")
local Terminal = require("kiwi.session.terminal")

local fields = { "glyph", "fg", "bg", "fg_slot", "bg_slot", "flags", "width", "underline_style", "underline_color",
  "underline_slot", "continuation", "anchor_column", "display_text", "hyperlink_id" }

local function ids(row, key) return table.concat(row[key] or {}, ",") end
local function same_row(left, right, columns, label)
  Assert.equal(left.line_id, right.line_id, label .. " line id")
  Assert.equal(left.wrapped or false, right.wrapped or false, label .. " wrapped")
  Assert.equal(left.command_regions_truncated or false, right.command_regions_truncated or false, label .. " truncated")
  Assert.equal(ids(left, "command_region_ids"), ids(right, "command_region_ids"), label .. " regions")
  Assert.equal(ids(left, "kitty_placement_ids"), ids(right, "kitty_placement_ids"), label .. " images")
  for column = 0, columns - 1 do
    local a, b = left.cells[column], right.cells[column]
    for _, field in ipairs(fields) do
      if a[field] ~= b[field] then Assert.equal(b[field], a[field], label .. ":" .. column .. " " .. field) end
    end
    if not a.continuation then
      Assert.equal(table.concat(b.codepoints or { "none" }, ","), table.concat(a.codepoints or { "none" }, ","), label .. ":" .. column .. " codepoints")
    end
  end
end

-- New line ids follow the order rows are made in, which the two reflows do
-- not share, so ids are compared through a mapping that must stay one-to-one.
local function compare(expected, actual, map, back)
  local count = expected.scrollback:size()
  Assert.equal(actual.scrollback:size(), count, "history size")
  local function check(left, right, label)
    if map[left.line_id] or back[right.line_id] then
      Assert.equal(map[left.line_id], right.line_id, label .. " identity")
      Assert.equal(back[right.line_id], left.line_id, label .. " identity")
    end
    map[left.line_id], back[right.line_id] = right.line_id, left.line_id
    local renamed = setmetatable({ line_id = right.line_id }, { __index = left })
    same_row(renamed, right, expected.columns, label)
  end
  for index = 1, count do
    local row = actual.scrollback:peek(index)
    check(expected.scrollback:get(index), row, "history " .. index)
    Assert.equal(actual.scrollback:position(row.line_id), index, "position")
    Assert.equal(actual.scrollback:line_id(index), row.line_id)
  end
  for row = 0, expected.rows - 1 do check(expected.primary.rows[row], actual.primary.rows[row], "screen " .. row) end
  local function snapshot(state) return (Snapshot.encode(state):gsub('"line_id":%d+', "")) end
  Assert.equal(snapshot(actual), snapshot(expected), "snapshot")
  local function text(state)
    return state:range_text({ scope = "primary", start = { row_index = 1, column = 0 },
      finish = { row_index = state.scrollback:size() + state.rows, column = state.columns } }, 2 ^ 24)
  end
  Assert.equal(text(actual), text(expected), "document text")
  Assert.equal((actual:selection_text(2 ^ 20)), (expected:selection_text(2 ^ 20)), "selection text")
  Assert.equal((actual:command_output(2 ^ 20)), (expected:command_output(2 ^ 20)), "command output")
end

local function search(state, query, mode)
  state:search_begin("forward", mode)
  state:search_append(query)
  local _, status = state:search_submit("forward")
  while status == "searching" do _, status = state:search_step() end
  local found = { status }
  for _, match in ipairs(state:search_view().matches) do
    found[#found + 1] = match.row_index .. ":" .. match.start_column .. "-" .. match.finish_row_index .. ":" .. match.finish_column
  end
  state:clear_search()
  return table.concat(found, " ")
end

local words = { "a", "hello ", "x y  z", "漢字", "🙂", "é", "e\204\129", "\204\129", "界界界", "─", "❤\239\184\143", "\t", "\r\n", "\r\n", "\r\n",
  "\r", "\b", "longlonglonglonglong" }
local styles = { "0", "1", "31", "44", "38;5;200", "38;2;1;2;3", "48;2;9;8;7", "4:3", "58:5:9", "58:2::1:2:3", "7", "8", "39;49", "38;2;255;255;255" }
local controls = { "\27[K", "\27[1K", "\27[2J", "\27[3X", "\27[L", "\27[M", "\27M", "\27[S", "\27[2@", "\27[P", "\27[2;3r", "\27[r", "\27[3;5H", "\27[H",
  "\27[?1049h", "\27[?1049l", "\27[?1049l", "\27[3J", "\27]104\7", "\27]8;;https://example.com/a\7", "\27]8;;\7",
  "\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C\7out\r\n\27]133;D;0\7", "\27]133;A\7", "\27]133;C\7", "\27]133;D;1\7",
  "\27_Ga=T,f=24,s=1,v=1,i=1,c=3,r=2;AAAA\27\\", "\27_Ga=T,f=24,s=1,v=1,i=2,c=1,r=1;AAAA\27\\" }

local function run_case(seed)
  local function random(count)
    seed = (seed * 48271) % 2147483647
    return seed % count + 1
  end
  local function output()
    local parts = {}
    for _ = 1, random(40) do
      local kind = random(8)
      parts[#parts + 1] = kind <= 4 and words[random(#words)] or kind <= 6 and "\27[" .. styles[random(#styles)] .. "m"
        or kind == 7 and controls[random(#controls)]
        or random(3) > 1 and ("line " .. random(100) .. " "):rep(random(5)) .. "\r\n"
        or string.format("\27]%s;#%06x\7", ({ "4;1", "4;200", "10", "11" })[random(4)], random(0xffffff))
    end
    return table.concat(parts)
  end
  local columns, rows, limit = random(20) + 1, random(6), ({ 0, 1, 5, 40, 300 })[random(5)]
  local states, parsers, map, back = {}, {}, {}, {}
  for index = 1, 2 do states[index] = State.new(columns, rows, { scrollback_limit = limit, cell_width = 10, cell_height = 20 }) end
  ObjectHistory.install(states[1])
  for index = 1, 2 do parsers[index] = Parser.new(states[index]) end
  local function both(action) for index = 1, 2 do action(states[index]) end end
  for _ = 1, 24 do
    local kind = random(12)
    if kind <= 6 then
      local bytes = output()
      for index = 1, 2 do parsers[index]:feed(bytes) end
    elseif kind <= 8 then
      local width, height = random(9) == 1 and 1 or random(20) + 1, random(6)
      both(function(state) state:resize(width, height) end)
    elseif kind == 9 then
      local lines, first, last = random(30) - 8, random(20) - 1, random(20)
      both(function(state)
        state:scroll_history(lines)
        state:set_selection(0, first, state.rows - 1, last)
      end)
    elseif kind == 10 then
      local query, mode = ({ "line", "l+o", "界", "x y" })[random(4)], "literal"
      if query == "l+o" then mode = "regex" end
      Assert.equal(search(states[2], query, mode), search(states[1], query, mode), "search results")
    elseif kind == 11 then
      local width, height = states[1].columns, states[1].rows
      if random(2) == 1 then width, height = random(20) + 1, random(6) end
      local configuration = Config.parse(string.format("background = #%06x", random(0xffffff)))
      both(function(state)
        local transaction = StateTransaction.new(state, { columns = width, rows = height })
        transaction.state:configure_palette(configuration)
        transaction:seal(); transaction:commit(); transaction:publish_effects()
      end)
    elseif states[1].scrollback:size() > 0 then
      local row, column, field = random(states[1].scrollback:size()), random(states[1].columns) - 1, random(3)
      both(function(state)
        local cell = state.scrollback:get(row).cells[column]
        if not cell.codepoints or cell.width ~= 1 then return end
        if field == 1 then cell.glyph, cell.codepoints = "Q", { 81 }
        elseif field == 2 then cell.fg, cell.fg_slot = 42, nil
        else cell.display_text = "shown" end
      end)
    end
    compare(states[1], states[2], map, back)
  end
  both(function(state) state:clear_scrollback() end)
end

local function fill(terminal, first, last)
  for line = first, last do terminal:write("line " .. line .. "\r\n") end
end

return {
  compact_history_matches_object_rows_for_random_output_resizes_and_edits = function()
    for case = 1, 60 do
      local seed = case * 7919
      local ok, message = pcall(run_case, seed)
      if not ok then error("history seed " .. seed .. ": " .. tostring(message), 0) end
    end
  end,
  history_keeps_changes_to_fetched_rows_after_many_later_reads = function()
    local terminal = Terminal.new({ columns = 20, rows = 2, state_options = { scrollback_limit = 1000 } })
    fill(terminal, 1, 600)
    local history = Terminal.state(terminal).scrollback
    history:get(5).cells[0].glyph = "X"
    history:get(6).cells[3].fg = 42
    history:get(7).command_region_ids = { 3, 900 }
    history:get(8).cells[1].width = 3
    for index = 100, 500 do history:get(index) end
    Assert.equal(history.live[history.first + 4], nil)
    Assert.equal(history:get(5).cells[0].glyph, "X")
    Assert.equal(history:peek(6).cells[3].fg, 42)
    Assert.equal(history:metadata(7).command_region_ids[2], 900)
    Assert.equal(history:peek(8).cells[1].width, 3)
    local fork = history:fork()
    Assert.equal(fork:get(5).cells[0].glyph, "X")
    fork:get(5).cells[0].glyph = "Y"
    fill(terminal, 601, 603)
    Assert.equal(history:get(5).cells[0].glyph, "X")
    Assert.equal(history:get(9).cells[5].glyph, "9")
    terminal:close()
  end,
  history_rows_survive_cell_values_outside_the_compact_format = function()
    local history = Scrollback.new(10)
    local cell = { glyph = "A", fg = 1.5, bg = 2, flags = 0, width = 1 }
    history:push({ line_id = 1, cells = { [0] = cell } })
    history:push({ line_id = 2, cells = { [0] = { glyph = "B", fg = 0xffffffff, bg = 2, flags = 0, width = 1, codepoints = { 66 } } } })
    history:push({ line_id = 3, cells = { [0] = { glyph = "C", fg = 7, bg = 2, flags = 0, width = 1, codepoints = { 0x43 } } } })
    Assert.equal(history:get(1).cells[0].fg, 1.5)
    Assert.equal(history:get(2).cells[0].fg, 0xffffffff)
    Assert.equal(history:peek(3).cells[0].fg_slot, nil)
    Assert.equal(history:position(3), 3)
  end,
  history_memory_bound_drops_the_oldest_rows_and_releases_their_references = function()
    local state = State.new(40, 2, { scrollback_limit = 100000, scrollback_memory = 256 * 1024 })
    local parser = Parser.new(state)
    parser:feed("\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C\7")
    for line = 1, 3000 do
      local parts = {}
      for column = 1, 38 do parts[column] = string.format("\27[38;2;%d;%d;%dmx", column, line % 256, line % 7) end
      parser:feed(table.concat(parts) .. "\r\n")
    end
    Assert.truthy(state.scrollback:size() < 3000 and state.scrollback:size() > 100)
    Assert.truthy(state.scrollback:bytes() <= 256 * 1024)
    local counts, region = {}, state.command_regions.regions[1]
    state.scrollback:count_regions(counts)
    local visible = 0
    for row = 0, 1 do if ids(state.primary.rows[row], "command_region_ids") == "1" then visible = visible + 1 end end
    Assert.equal(region.retained_rows, counts[1] + visible)
    Assert.equal(state.scrollback:position(state.scrollback:line_id(1)), 1)
  end,
  history_chunks_are_freed_on_eviction_clear_close_and_aborted_reloads = function()
    local live, seal, release = 0, Codec.seal, Codec.release
    Codec.seal = function(builder) live = live + 1; return seal(builder) end
    Codec.release = function(chunk)
      local held = chunk.block ~= nil
      release(chunk)
      if held and not chunk.block then live = live - 1 end
    end
    local ok, message = pcall(function()
      local terminal = Terminal.new({ columns = 20, rows = 2, state_options = { scrollback_limit = 600 } })
      local state = Terminal.state(terminal)
      fill(terminal, 1, 5000)
      Assert.truthy(live <= 4, "evicted chunks stayed allocated: " .. live)
      state:resize(8, 3); state:resize(5, 3); state:resize(20, 2)
      Assert.truthy(live <= 8, "reflow kept old chunks: " .. live)
      local held = live
      local staged = StateTransaction.new(state, { columns = 6, rows = 2 })
      staged:abort()
      Assert.truthy(live <= held + 1, "an aborted reload kept chunks")
      staged = StateTransaction.new(state)
      staged:seal(); staged:commit()
      state:clear_scrollback()
      Assert.equal(live, 0)
      fill(terminal, 1, 1000)
      Assert.truthy(live > 0)
      terminal:close()
      Assert.equal(live, 0)
    end)
    Codec.seal, Codec.release = seal, release
    assert(ok, message)
  end,
  long_history_stays_within_its_memory_budget = function()
    collectgarbage("collect")
    local before = collectgarbage("count") * 1024
    local terminal = Terminal.new({ columns = 110, rows = 40, state_options = { scrollback_limit = 20000 } })
    for line = 1, 20100 do terminal:write("\27[32mfile-" .. line .. "\27[0m  the quick brown fox jumps over the lazy dog\r\n") end
    local state = Terminal.state(terminal)
    collectgarbage("collect")
    local used = collectgarbage("count") * 1024 - before + state.scrollback:bytes()
    Assert.equal(state.scrollback:size(), 20000)
    Assert.truthy(used < 8 * 1024 * 1024, "20,000 lines used " .. math.floor(used / 1024) .. " KiB")
    terminal:close()
  end,
}
