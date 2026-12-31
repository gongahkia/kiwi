-- A plain click in the command being typed moves the shell's cursor there. Shells have no
-- "move to" request, so this sends arrow keys, or the click itself where the shell asked for it.
local PromptClick = {}

local bit = require("bit")
local Attributes = require("kiwi.terminal.attributes")

local bright_black = 9 -- palette slots are stored one up

function PromptClick.region(state)
  if state.active_screen ~= state.primary or state.history_offset ~= 0 or state.history_fraction then return nil end
  local region = state.command_regions.open
  if region and (region.state == "prompt" or region.state == "command" and region.prompt_start) then return region end
end

-- Most shells do not say where the prompt ends. The cursor's place when typing starts does.
function PromptClick.note_input(state)
  local region = PromptClick.region(state)
  if not region or region.input_start or region.command_start then return end
  local cursor = state.primary.cursor
  region.input_start = { column = cursor.column, line_id = state.primary.rows[cursor.row].line_id, scope = "primary" }
end

local function before(first_row, first_column, row, column)
  return first_row < row or first_row == row and first_column < column
end

-- A shell's suggestion is not typed yet, and the right arrow would accept it.
local function suggested(cell)
  return cell.fg_slot == bright_black or bit.band(cell.flags, Attributes.flags.faint) ~= 0
end

function PromptClick.bytes(state, row, column)
  local region = PromptClick.region(state)
  if not region then return nil end
  if region.click_events then return ("\27[<0;%d;%dM"):format(column + 1, row + 1) end
  local start = region.command_start or region.input_start
  if not start then return nil end
  local rows, cursor = state.primary.rows, state.primary.cursor
  local first, last = cursor.row, cursor.row -- only the wrapped line the cursor is on
  while first > 0 and rows[first - 1].wrapped do first = first - 1 end
  while last < state.rows - 1 and rows[last].wrapped do last = last + 1 end
  if row < first or row > last then return nil end
  for index = first, last do
    if rows[index].line_id == start.line_id then
      if before(row, column, index, start.column) then row, column = index, start.column end
      break
    end
  end
  local target = rows[row].cells[column]
  while column > 0 and target and target.continuation do
    column = column - 1
    target = rows[row].cells[column]
  end
  local forward = before(cursor.row, cursor.column, row, column)
  local at_row, at_column, steps = cursor.row, cursor.column, 0
  if not forward then at_row, at_column, row, column = row, column, cursor.row, cursor.column end
  while before(at_row, at_column, row, column) do
    if at_column >= state.columns then
      at_row, at_column = at_row + 1, 0
    else
      local cell = rows[at_row].cells[at_column]
      if forward and (not cell or cell.codepoints == nil and not cell.continuation or suggested(cell)) then break end
      if cell and not cell.continuation then steps = steps + 1 end
      at_column = at_column + 1
    end
  end
  if steps == 0 then return nil end
  return (state.modes.application_cursor and "\27O" or "\27[") .. (forward and "C" or "D"), steps
end

return PromptClick
