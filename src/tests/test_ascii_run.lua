local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local pieces = { "\r\n", "\n", "\r", "\b", "\t", "\27[1;31m", "\27[0m", "\27[4:3;58;5;9m", "\27[7m", "\27[?7l", "\27[?7h", "\27[4h", "\27[4l",
  "\27(0", "\27(B", "\27(A", "\27[H", "\27[3;5H", "\27[2K", "\27[2J", "\27[3b", "\27[?69h\27[3;9s", "\27[?69l", "\27[2;4r", "\27[r", "\27M",
  "日本", "e\204\129", "\216\128", "\27]8;;https://example.com\27\\", "\27]8;;\27\\", "\27[?1049h", "\27[?1049l", "\27]133;C\7", "\27]133;D\7" }
local fields = { "glyph", "fg", "bg", "fg_slot", "bg_slot", "flags", "width", "continuation", "anchor_column", "display_text", "hyperlink_id",
  "underline_style", "underline_color", "underline_slot" }

local function rows(state)
  local result = {}
  local function add(row)
    local line = { tostring(row.wrapped) }
    for column = 0, state.columns - 1 do
      local cell = (row.cells or row)[column] or (row.cells or row)[column + 1] or {}
      for _, field in ipairs(fields) do line[#line + 1] = tostring(cell[field]) end
      line[#line + 1] = table.concat(cell.codepoints or {}, ",")
    end
    result[#result + 1] = table.concat(line, "|")
  end
  for index = 1, state.scrollback:size() do add(state.scrollback:get(index)) end
  for _, screen in ipairs({ state.primary, state.alternate }) do
    for row = 0, state.rows - 1 do
      local line = { tostring(screen.rows[row].wrapped), tostring(screen.rows[row].text_revision) }
      for column = 0, state.columns - 1 do
        local cell = screen:get(column, row)
        for _, field in ipairs(fields) do line[#line + 1] = tostring(cell[field]) end
        line[#line + 1] = table.concat(cell.codepoints or {}, ",")
      end
      result[#result + 1] = table.concat(line, "|")
    end
  end
  return table.concat(result, "\n")
end

local function marked(damage)
  local cells = {}
  for index = 0, damage.count - 1 do cells[index + 1] = damage.full and "1" or "0" end
  for _, range in ipairs(damage.ranges_list) do
    for index = range.first, range.first + range.count - 1 do cells[index + 1] = "1" end
  end
  return table.concat(cells)
end

return {
  ascii_run_matches_writing_each_character = function()
    math.randomseed(33)
    for _ = 1, 150 do
      local whole, single = State.new(11, 5, {}), State.new(11, 5, {})
      local whole_parser, single_parser = Parser.new(whole), Parser.new(single)
      single_parser.ascii_sink = nil
      for _ = 1, 25 do
        local input = {}
        for _ = 1, math.random(4) do
          local text = {}
          for index = 1, math.random(0, 30) do text[index] = string.char(math.random(0x20, 0x7e)) end
          input[#input + 1] = table.concat(text)
          input[#input + 1] = pieces[math.random(#pieces)]
        end
        input = table.concat(input)
        whole_parser:feed(input)
        single_parser:feed(input)
        local fast, slow = rows(whole), rows(single)
        if fast ~= slow then
          local at = 1
          while fast:sub(at, at) == slow:sub(at, at) do at = at + 1 end
          error(("cells differ after %q: %q, expected %q"):format(input, fast:sub(math.max(1, at - 60), at + 60), slow:sub(math.max(1, at - 60), at + 60)))
        end
        local left, right = whole.active_screen.cursor, single.active_screen.cursor
        Assert.equal(left.column, right.column)
        Assert.equal(left.row, right.row)
        Assert.equal(left.pending_wrap, right.pending_wrap)
        Assert.equal(whole.stats.mutations, single.stats.mutations)
        Assert.equal(whole_parser.stats.actions, single_parser.stats.actions)
        Assert.equal(marked(whole.damage), marked(single.damage))
        Assert.equal(marked(whole.text_damage), marked(single.text_damage))
        if math.random(3) == 1 then
          for _, state in ipairs({ whole, single }) do state.damage:clear(); state.text_damage:clear() end
        end
      end
    end
  end,
}
