local Assert = require("tests.assert")
local Base64 = require("kiwi.terminal.base64")
local Flood = require("kiwi.terminal.flood")
local Rewind = require("kiwi.terminal.rewind")
local Terminal = require("kiwi.session.terminal")

local fields = { "glyph", "fg", "bg", "fg_slot", "bg_slot", "flags", "width", "continuation", "anchor_column", "display_text", "hyperlink_id",
  "underline_style", "underline_color", "underline_slot" }

local function describe(row, columns, on_screen, replayed)
  local line = { tostring(row.line_id), tostring(row.wrapped or false), table.concat(row.command_region_ids or {}, ","), on_screen and tostring(row.text_revision) or "" }
  for column = 0, columns - 1 do
    local cell = row.cells[column]
    for _, field in ipairs(fields) do line[#line + 1] = tostring(replayed and field == "hyperlink_id" and cell[field] ~= nil or cell[field]) end
    line[#line + 1] = table.concat(cell.codepoints or {}, ",")
  end
  return table.concat(line, "|")
end

-- Rows are long, so say only where they first differ.
local first_seed = tonumber(os.getenv("KIWI_FLOOD_FIRST")) or 1 -- with KIWI_FLOOD_SEEDS the same, runs one seed again

local function same_row(left, right, columns, on_screen, label)
  left, right = describe(left, columns, on_screen), describe(right, columns, on_screen)
  if left == right then return end
  local fields_left, fields_right, at = {}, {}, 1
  for field in (left .. "|"):gmatch("(.-)|") do fields_left[#fields_left + 1] = field end
  for field in (right .. "|"):gmatch("(.-)|") do fields_right[#fields_right + 1] = field end
  while fields_left[at] == fields_right[at] do at = at + 1 end
  local name = ({ "line", "wrapped", "regions", "revision" })[at] or ("column %d %s"):format(math.floor((at - 5) / (#fields + 1)), fields[(at - 5) % (#fields + 1) + 1] or "codepoints")
  error(("%s: %s is %q, and %q in the fast lane"):format(label, name, tostring(fields_left[at]), tostring(fields_right[at])), 0)
end

local function same(left, right, label, screen_only)
  Assert.equal(left.scrollback:size(), right.scrollback:size(), label .. ": history rows")
  for index = 1, screen_only and 0 or left.scrollback:size() do
    same_row(left.scrollback:peek(index), right.scrollback:peek(index), left.columns, false, label .. ": history row " .. index)
  end
  for _, name in ipairs({ "primary", "alternate" }) do
    local one, other = left[name], right[name]
    for row = 0, left.rows - 1 do same_row(one.rows[row], other.rows[row], left.columns, true, label .. ": " .. name .. " row " .. row) end
    for _, field in ipairs({ "column", "row", "pending_wrap" }) do Assert.equal(one.cursor[field], other.cursor[field], label .. ": " .. name .. " cursor " .. field) end
  end
  Assert.equal(left.last_print_codepoint, right.last_print_codepoint, label .. ": last character")
  Assert.equal(left.next_line_id, right.next_line_id, label .. ": line numbers")
  Assert.equal(#left.command_regions.regions, #right.command_regions.regions)
  for index, region in ipairs(left.command_regions.regions) do
    local other = right.command_regions.regions[index]
    Assert.equal(region.row_count, other.row_count, label .. ": region rows")
    Assert.equal(region.retained_rows, other.retained_rows, label .. ": region rows kept")
  end
end

local pieces = { "\27[31m", "\27[m", "\27[0m", "\27[1;38;5;120;48;5;17m", "\27[4:3;58;5;9m", "\27[7m", "\27[38;2;1;2;3m", "\27[8m", "\27[K", "\27[0K", "\27[48;5;17m\27[K",
  "\t", "\t\t", "日本語", "é", "한글", "🎉", "→", "\r\n", "\r\n", "\r\n\r\n", "\n", "\r\r\n", ("\r\n"):rep(14) }
local rare = { "\r", "\b", "e\204\129", "👩‍💻", "🇸🇬", "\216\128x", "\27[2K", "\27[A", "\27[5;5H", "\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C\7", "\27]133;D;0\7", "\27]8;;https://a.b\7link\27]8;;\7",
  "\27(0qq\27(B", "\27[?7l", "\27[?7h", "\27[2;4r", "\27[r", "\27[?1049h", "\27[?1049l", "\255", "\27]4;1;#102030\7", "\27[3g", "\27H", "\27[4h", "\27[4l", "\7", "\27[1J", "\27[41m\27[J\27[m", "\27[3b" }

-- Characters that join others: they take the lane too, so they are not rare here.
local joined = { "e\204\129", "👩‍💻", "🇸🇬", "🇸🇬🇯🇵🇫🇷", "❤️", "❤", "👍🏽", "1️⃣", "⌚︎", "นี้", "क्षि", "ᄀ", "각", "ᄀᆨ", "각", "a\204\129\204\130\204\131", "\204\129", "\27[32m\204\129",
  "\226\128\141", "👩\226\128\141", "🇸", "🇸\27[m🇬", "é日", ("z\204\129"):rep(3), "o" .. ("\204\136"):rep(30), "\216\128x", "\226\128\139" }
-- Where rows scroll without going to history.
local places = { "", "\27[2;4r\27[4;1H", "\27[?1049h", "\27[?1049h\27[1;3r\27[3;1H", "\27[1;3r\27[3;1H", "\27[2r\27[99;1H", "\27]133;C\7\27[2r\27[99;1H" }

local function output(random, bytes, odd, joining)
  local result, size = {}, 0
  while size < bytes do
    local pick, piece = random(100), nil
    if pick <= odd then piece = rare[random(#rare)]
    elseif joining and pick <= 20 then piece = joined[random(#joined)]
    elseif pick <= 40 then piece = pieces[random(#pieces)]
    else
      local text = {}
      for index = 1, random(0, 40) do text[index] = string.char(random(0x20, 0x7e)) end
      piece = table.concat(text)
    end
    result[#result + 1], size = piece, size + #piece
  end
  return table.concat(result)
end

local compared = 0
-- What a person sees; a replay numbers its lines differently.
local function screen_of(state)
  local lines = { state.active_screen.cursor.column .. "," .. state.active_screen.cursor.row }
  for row = 0, state.rows - 1 do lines[#lines + 1] = describe(state.active_screen.rows[row], state.columns, false, true):gsub("^[^|]*|([^|]*)|[^|]*|", "%1|") end
  return table.concat(lines, "\n")
end

return {
  flood_writes_the_same_terminal_as_the_ordinary_path = function()
    if not Flood.available then return end -- needs the native library
    local least = Flood.minimum
    local taken = 0
    local original = Flood.run
    Flood.run = function(self, bytes, index)
      local next_index, due = original(self, bytes, index)
      if next_index > index then taken = taken + 1 end
      return next_index, due
    end
    local ok, problem = pcall(function()
      for seed = first_seed, tonumber(os.getenv("KIWI_FLOOD_SEEDS")) or 60 do
        math.randomseed(seed)
        local size = { columns = math.random(2, 60), rows = math.random(2, 12), scrollback_limit = ({ 20, 600, 5000 })[math.random(3)],
          state_options = { scrollback_limit = ({ 20, 600, 5000 })[seed % 3 + 1], ambiguous_width = seed % 2 + 1 } }
        local fast, slow = Terminal.new(size), Terminal.new(size)
        Terminal.parser(slow).flood = false
        for write = 1, 4 do
          local text = output(math.random, math.random(200, 12000), ({ 0, 1, 4 })[math.random(3)], seed % 2 == 0)
          if seed % 3 == 0 then text = places[math.random(#places)] .. text end
          Flood.minimum = 64
          fast:write(text)
          Flood.minimum = least
          slow:write(text)
          same(Terminal.state(slow), Terminal.state(fast), ("seed %d, write %d"):format(seed, write), write < 4) -- history is slow to compare, and keeps what went wrong
        end
        fast:close(); slow:close()
      end
    end)
    Flood.run, Flood.minimum = original, least
    assert(ok, problem)
    Assert.truthy(taken > 100, "the fast lane was used " .. taken .. " times")
  end,
  a_flood_waits_for_a_line_that_looks_empty = function()
    if not Flood.available then return end
    local fast, slow = Terminal.new({ columns = 20, rows = 6 }), Terminal.new({ columns = 20, rows = 6 })
    Terminal.parser(slow).flood = false
    for _, terminal in ipairs({ fast, slow }) do
      terminal:write("\27[6;1H\27[44m\27[K\27[m")
      terminal:resize(24, 6) -- rows forget their revision here
      terminal:write(("x"):rep(700) .. ("\r\n"):rep(10))
    end
    same(Terminal.state(slow), Terminal.state(fast), "after a resize")
    fast:close(); slow:close()
  end,
  joined_characters_wrap_at_the_same_place_in_a_flood = function()
    if not Flood.available then return end
    for _, columns in ipairs({ 2, 3, 6 }) do
      local fast, slow = Terminal.new({ columns = columns, rows = 5, state_options = { scrollback_limit = 40 } }), Terminal.new({ columns = columns, rows = 5, state_options = { scrollback_limit = 40 } })
      Terminal.parser(slow).flood = false
      local lines, least = {}, Flood.minimum
      for _, item in ipairs(joined) do for before = 0, columns do lines[#lines + 1] = ("x"):rep(before) .. item .. "yz\r\n" end end
      for first = 1, #lines - 20, 15 do
        local text = lines[first] .. table.concat(lines, "", first, first + 20)
        Flood.minimum = 64; fast:write(text); Flood.minimum = least; slow:write(text)
        same(Terminal.state(slow), Terminal.state(fast), columns .. " columns, line " .. first)
      end
      fast:close(); slow:close()
    end
  end,
  a_flood_forgets_joined_characters_when_there_are_too_many = function()
    if not Flood.available then return end
    local fast, slow = Terminal.new({ columns = 30, rows = 8 }), Terminal.new({ columns = 30, rows = 8 })
    Terminal.parser(slow).flood = false
    local random, lines = math.random, {}
    math.randomseed(7)
    for block = 1, 12 do
      for line = 1, block == 9 and 3000 or 300 do -- one block alone has more than fit
        lines[line] = string.char(random(97, 122)) .. "\204" .. string.char(random(0x80, 0xaf)) .. "\204" .. string.char(random(0x80, 0xaf)) .. " text\r\n"
      end
      local text = table.concat(lines, "", 1, block == 9 and 3000 or 300)
      fast:write(text); slow:write(text)
      same(Terminal.state(slow), Terminal.state(fast), "block " .. block)
    end
    fast:close(); slow:close()
  end,
  whole_sequences_and_characters_come_to_the_same_as_single_bytes = function()
    local moves = { "\27[3;4H", "\27[H", "\27[;5H", "\27[2;H", "\27[5G", "\27[3X", "\27[40X", "\27[1K", "\27[2K", "\27[1J", "\27[J", "\27[2J", "\27[?K", "\27[1\"q", "\27[0\"q", "\27[?2K", "\27[2P", "\27[2@", "\27[L", "\27[M", "\27[;;m", "\27[1;31;44m",
      "\27[99999999m", "\27[" .. ("1;"):rep(40) .. "m", "\27[1\24x", "\27[1\n2H", "\27[38:2::9:8:7m", "\27[", "\27", "\27[3", "\224\160", "\224\128\128", "\237\160\128", "\244\144\128\128", "\240\159", "\195\195\169", "\155" .. "2K" }
    local function ranges(damage)
      local text = { tostring(damage.full), tostring(damage.dirty_count) }
      for _, range in ipairs(damage:ranges()) do text[#text + 1] = range.first .. "+" .. range.count end
      return table.concat(text, " ")
    end
    for seed = first_seed, tonumber(os.getenv("KIWI_FLOOD_SEEDS")) or 12 do
      math.randomseed(seed)
      local size = { columns = math.random(2, 40), rows = math.random(2, 8), state_options = { scrollback_limit = 50, ambiguous_width = seed % 2 + 1 } }
      local whole, single = Terminal.new(size), Terminal.new(size)
      local one, other = Terminal.state(whole), Terminal.state(single)
      other.text_counters = {} -- every character takes the long way
      other.erase_cells = function(self, row, first, last) for column = first, last do self:erase_cell(column, row) end end
      for write = 1, 60 do
        local text = {}
        for index = 1, math.random(6) do text[index] = math.random(3) == 1 and moves[math.random(#moves)] or output(math.random, math.random(1, 30), 10, true) end
        text = table.concat(text)
        whole:write(text)
        for index = 1, #text do single:write(text:sub(index, index)) end
        local label = ("seed %d, write %d"):format(seed, write)
        same(other, one, label)
        Assert.equal(ranges(one.damage), ranges(other.damage), label .. ": damage")
        Assert.equal(ranges(one.text_damage), ranges(other.text_damage), label .. ": text damage")
        Assert.equal(one.stats.mutations, other.stats.mutations, label .. ": changes")
        one.damage:clear(); other.damage:clear(); one.text_damage:clear(); other.text_damage:clear()
      end
      whole:close(); single:close()
    end
  end,
  the_same_character_again_in_the_last_column_changes_nothing = function()
    local terminal = Terminal.new({ columns = 6, rows = 2 })
    local state = Terminal.state(terminal)
    terminal:write("\27[?7labcdef")
    state.damage:clear()
    terminal:write("f")
    Assert.equal(state.damage.dirty_count, 0)
    terminal:write("g")
    Assert.equal(state.damage.dirty_count, 1)
    terminal:close()
  end,
  flood_is_replayed_exactly_by_rewind = function()
    if not Flood.available then return end
    local least, original, taken = Flood.minimum, Flood.run, 0
    local images = { "\27_Ga=T,f=32,s=2,v=2,i=3,c=4,r=3;" .. Base64.encode(string.rep("\1\2\3\255", 4)) .. "\27\\", "\27_Ga=p,i=3,c=2,r=2;\27\\", "\27_Ga=T,f=32,s=2,v=2,i=4,c=2,r=2,C=1;" .. Base64.encode(string.rep("\9\2\3\255", 4)) .. "\27\\" }
    Flood.run = function(self, bytes, index)
      local next_index, due = original(self, bytes, index)
      if next_index > index then taken = taken + 1 end
      return next_index, due
    end
    local segment_bytes, frame_seconds, flood_seconds = Rewind.segment_bytes, Rewind.frame_seconds, Rewind.flood_seconds
    local ok, problem = pcall(function()
      Flood.minimum = 64
      for seed = first_seed, tonumber(os.getenv("KIWI_FLOOD_SEEDS")) or 30 do
        math.randomseed(seed)
        Rewind.segment_bytes, Rewind.frame_seconds, Rewind.flood_seconds = 4000 + seed % 7 * 3000, 0, 0
        local now = 1
        local terminal = Terminal.new({ columns = math.random(8, 50), rows = math.random(4, 12), rewind_memory = 8 * 1024 * 1024, rewind_clock = function() return now end,
          state_options = { scrollback_limit = 600, cell_width = 8, cell_height = 16 } })
        local rewind, state, moments = terminal.rewind, Terminal.state(terminal), {}
        for write = 1, 12 do
          now = now + 1
          local text = (seed % 3 == 0 and places[math.random(#places)] or "") .. output(math.random, math.random(100, 5000), ({ 0, 1, 3 })[math.random(3)], seed % 2 == 0)
          if math.random(2) == 1 then text = text .. images[math.random(#images)] .. output(math.random, math.random(100, 3000), 0) end
          terminal:write(text)
          terminal:pop_responses(); terminal:pop_effects()
          if not rewind.pending and not rewind.flooding then moments[#moments + 1] = { at = now, screen = screen_of(state) } end
        end
        local oldest = rewind:describe(rewind:oldest())
        for _, moment in ipairs(moments) do
          if moment.at > oldest then
            Assert.equal(screen_of((rewind:seek(rewind:locate(moment.at + 0.5, "time"), state.colors))), moment.screen, ("seed %d, moment %d"):format(seed, moment.at))
            compared = compared + 1
          end
        end
        terminal:close()
      end
    end)
    Flood.run, Flood.minimum = original, least
    Rewind.segment_bytes, Rewind.frame_seconds, Rewind.flood_seconds = segment_bytes, frame_seconds, flood_seconds
    assert(ok, problem)
    Assert.truthy(taken > 100, "the fast lane was used " .. taken .. " times")
    Assert.truthy(compared > 60, "compared " .. compared .. " moments")
  end,
}
