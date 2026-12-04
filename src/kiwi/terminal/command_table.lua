local Base64 = require("kiwi.terminal.base64")
local Utf8 = require("kiwi.terminal.utf8")

local Table = { prefix = "KiwiTable1;", max_row_bytes = 3000, max_bytes = 1024 * 1024, max_rows = 4096, max_columns = 16 }

function Table.fields(payload)
  if #payload > Table.max_row_bytes or payload:find("[%z\1-\8\10-\31\127]") then return nil end
  local valid = true
  local decoder = Utf8.Decoder.new(function(point, _, replaced)
    if replaced or (point >= 128 and point <= 159) then valid = false end
  end)
  for index = 1, #payload do decoder:feed_byte(payload:byte(index)) end
  decoder:finish()
  if not valid then return nil end
  local fields = {}
  for value in (payload .. "\t"):gmatch("([^\t]*)\t") do
    fields[#fields + 1] = value
    if #fields > Table.max_columns then return nil end
  end
  return fields
end

function Table.apply(current, message)
  local id, kind, encoded = message:match("^([a-f0-9]+);([brxe]);([A-Za-z0-9+/=]*)$")
  if not id or #id ~= 16 then return current end
  if kind == "e" or kind == "x" then
    if current and current.id == id and encoded == "" and not current.finished then
      current.finished = true
      current.truncated = current.truncated or kind == "x"
    end
    return current
  end
  if kind == "r" and (not current or current.id ~= id or current.finished) then return current end
  if #encoded > 4 * math.ceil(Table.max_row_bytes / 3) then return current end
  local decoded, raw = pcall(Base64.decode, encoded)
  local fields = decoded and Table.fields(raw)
  if kind == "b" then
    if not fields then return current end
    for _, label in ipairs(fields) do if label == "" then return current end end
    return { id = id, columns = fields, rows = {}, bytes = #raw }
  end
  if not fields or #fields ~= #current.columns or #current.rows >= Table.max_rows or current.bytes + #raw > Table.max_bytes then
    current.truncated = true
    return current
  end
  current.rows[#current.rows + 1] = fields
  current.bytes = current.bytes + #raw
  return current
end

local function send(output, id, kind, row)
  output:write("\27_", Table.prefix, id, ";", kind, ";", row and Base64.encode(row) or "", "\27\\")
  output:flush()
end

-- Read with a row-sized buffer so a missing newline cannot allocate unbounded memory.
local function row_reader(read_chunk)
  local pending, eof = "", false
  return function()
    while true do
      local newline = pending:find("\n", 1, true)
      if newline then
        local row = pending:sub(1, newline - 1):gsub("\r$", "")
        pending = pending:sub(newline + 1)
        return row
      end
      if #pending > Table.max_row_bytes + 1 then return nil, "row too large" end
      if eof then
        local last = pending
        pending = ""
        if last ~= "" then return last end
        return nil
      end
      local bytes, reason = read_chunk()
      if reason then return nil, reason end
      if bytes then pending = pending .. bytes else eof = true end
    end
  end
end

function Table.stream(read_chunk, output, id)
  local next_row = row_reader(read_chunk)
  local header = next_row()
  local fields = header and Table.fields(header)
  if not fields then return nil, "expected a TSV header" end
  for _, label in ipairs(fields) do if label == "" then return nil, "empty column name" end end
  send(output, id, "b", header)
  local row_count, bytes = 0, #header
  while true do
    local row, reason = next_row()
    if not row then
      send(output, id, reason and "x" or "e")
      return not reason and row_count or nil, reason
    end
    local values = Table.fields(row)
    if not values or #values ~= #fields or row_count >= Table.max_rows or bytes + #row > Table.max_bytes then
      send(output, id, "x")
      return nil, "table limit or invalid TSV row after " .. row_count .. " rows"
    end
    send(output, id, "r", row)
    row_count, bytes = row_count + 1, bytes + #row
  end
end

return Table
