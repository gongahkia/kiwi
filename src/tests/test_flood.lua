local Assert = require("tests.assert")
local Flood = require("kiwi.terminal.flood")
local Terminal = require("kiwi.session.terminal")

local fields = { "glyph", "fg", "bg", "fg_slot", "bg_slot", "flags", "width", "continuation", "anchor_column", "display_text", "hyperlink_id",
  "underline_style", "underline_color", "underline_slot" }

local function describe(row, columns, on_screen)
  local line = { tostring(row.line_id), tostring(row.wrapped or false), table.concat(row.command_region_ids or {}, ","), on_screen and tostring(row.text_revision) or "" }
  for column = 0, columns - 1 do
    local cell = row.cells[column]
    for _, field in ipairs(fields) do line[#line + 1] = tostring(cell[field]) end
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
  Assert.equal(left.next_line_id, right.next_line_id, label .. ": line numbers")
  Assert.equal(#left.command_regions.regions, #right.command_regions.regions)
  for index, region in ipairs(left.command_regions.regions) do
    local other = right.command_regions.regions[index]
    Assert.equal(region.row_count, other.row_count, label .. ": region rows")
    Assert.equal(region.retained_rows, other.retained_rows, label .. ": region rows kept")
  end
end

local pieces = { "\27[31m", "\27[m", "\27[0m", "\27[1;38;5;120;48;5;17m", "\27[4:3;58;5;9m", "\27[7m", "\27[38;2;1;2;3m", "\27[8m", "\27[K", "\27[0K", "\27[48;5;17m\27[K",
  "\t", "\t\t", "日本語", "é", "한글", "🎉", "→", "\r\n", "\r\n", "\r\n\r\n", "\n", "\r\r\n" }
local rare = { "\r", "\b", "e\204\129", "👩‍💻", "🇸🇬", "\216\128x", "\27[2K", "\27[A", "\27[5;5H", "\27]133;A\7$ \27]133;B\7ls\r\n\27]133;C\7", "\27]133;D;0\7", "\27]8;;https://a.b\7link\27]8;;\7",
  "\27(0qq\27(B", "\27[?7l", "\27[?7h", "\27[2;4r", "\27[r", "\27[?1049h", "\27[?1049l", "\255", "\27]4;1;#102030\7", "\27[3g", "\27H", "\27[4h", "\27[4l", "\7", "\27[1J", "\27[41m\27[J\27[m" }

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
}
