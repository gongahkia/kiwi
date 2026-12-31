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

local function same(left, right, label)
  Assert.equal(left.scrollback:size(), right.scrollback:size(), label .. ": history rows")
  for index = 1, left.scrollback:size() do
    same_row(left.scrollback:peek(index), right.scrollback:peek(index), left.columns, false, label .. ": history row " .. index)
  end
  for row = 0, left.rows - 1 do
    same_row(left.primary.rows[row], right.primary.rows[row], left.columns, true, label .. ": screen row " .. row)
  end
  for _, field in ipairs({ "column", "row", "pending_wrap" }) do Assert.equal(left.primary.cursor[field], right.primary.cursor[field], label .. ": cursor " .. field) end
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

local function output(random, bytes, odd)
  local result, size = {}, 0
  while size < bytes do
    local pick, piece = random(100), nil
    if pick <= odd then piece = rare[random(#rare)]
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
      for seed = 1, tonumber(os.getenv("KIWI_FLOOD_SEEDS")) or 60 do
        math.randomseed(seed)
        local size = { columns = math.random(2, 60), rows = math.random(2, 12), scrollback_limit = ({ 20, 600, 5000 })[math.random(3)],
          state_options = { scrollback_limit = ({ 20, 600, 5000 })[seed % 3 + 1], ambiguous_width = seed % 2 + 1 } }
        local fast, slow = Terminal.new(size), Terminal.new(size)
        Terminal.parser(slow).flood = false
        for write = 1, 4 do
          local text = output(math.random, math.random(200, 12000), ({ 0, 1, 4 })[math.random(3)])
          Flood.minimum = 64
          fast:write(text)
          Flood.minimum = least
          slow:write(text)
          same(Terminal.state(slow), Terminal.state(fast), ("seed %d, write %d"):format(seed, write))
        end
        fast:close(); slow:close()
      end
    end)
    Flood.run, Flood.minimum = original, least
    assert(ok, problem)
    Assert.truthy(taken > 100, "the fast lane was used " .. taken .. " times")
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
      for seed = 1, tonumber(os.getenv("KIWI_FLOOD_SEEDS")) or 30 do
        math.randomseed(seed)
        Rewind.segment_bytes, Rewind.frame_seconds, Rewind.flood_seconds = 4000 + seed % 7 * 3000, 0, 0
        local now = 1
        local terminal = Terminal.new({ columns = math.random(8, 50), rows = math.random(4, 12), rewind_memory = 8 * 1024 * 1024, rewind_clock = function() return now end,
          state_options = { scrollback_limit = 600, cell_width = 8, cell_height = 16 } })
        local rewind, state, moments = terminal.rewind, Terminal.state(terminal), {}
        for write = 1, 12 do
          now = now + 1
          local text = output(math.random, math.random(100, 5000), ({ 0, 1, 3 })[math.random(3)])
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
