-- A reference history that keeps every row as an object, for comparing with
-- the compact one. install() puts it behind an ordinary State, which then
-- also reflows cell by cell.
local Cell = require("kiwi.terminal.cell")
local History = {}
History.__index = History

local function copy(row)
  local result = {}
  for key, value in pairs(row) do result[key] = value end
  for _, key in ipairs({ "command_region_ids", "kitty_placement_ids" }) do if row[key] then result[key] = { unpack(row[key]) } end end
  result.cells = {}
  for column, cell in pairs(row.cells) do result.cells[column] = Cell.clone(cell) end
  return result
end

function History.new(limit) return setmetatable({ limit = limit, memory_limit = math.huge, rows = {} }, History) end
function History.install(state)
  state.scrollback = History.new(state.scrollback.limit)
  state.history_reflow = { run = function() end }
  state:bind_scrollback()
  return state
end
function History:size() return #self.rows end
function History:clear() self.rows = {} end
function History:trim() if #self.rows > self.limit then return table.remove(self.rows, 1) end end
function History:push(row)
  if self.limit == 0 then return row end
  local stored = copy(row)
  if self.owner then stored.palette_generation = self.owner.palette_generation end -- screen colours are current
  self.rows[#self.rows + 1] = stored
  return self:trim()
end
function History:get(index)
  local row = assert(self.rows[index])
  if self.resolve_row then self.resolve_row(self.owner, row) end
  return row
end
History.peek, History.metadata = History.get, History.get
function History:line_id(index) return self.rows[index].line_id end
function History:position(line_id) for index, row in ipairs(self.rows) do if row.line_id == line_id then return index end end end
function History:fits() return false end
function History:unbounded()
  local result = History.new(math.huge)
  result.owner, result.resolve_row = self.owner, self.resolve_row
  return result
end
function History:fork()
  local fork = self:unbounded()
  fork.limit = self.limit
  for index, row in ipairs(self.rows) do fork.rows[index] = copy(row) end
  return fork
end
function History:truncate(count) for index = #self.rows, count + 1, -1 do self.rows[index] = nil end end
function History:rows_with(kind, callback)
  local key = kind == "kitty" and "kitty_placement_ids" or "command_region_ids"
  for index, row in ipairs(self.rows) do if row[key] then callback(row, index) end end
end
function History:count_regions(counts)
  self:rows_with("regions", function(row) for _, id in ipairs(row.command_region_ids) do counts[id] = (counts[id] or 0) + 1 end end)
end

return History
