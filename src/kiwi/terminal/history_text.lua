-- The text of a whole pane, newest part first, for searching. native/history_text.c reads the
-- compact history; rows it cannot read, and the screen, are put together here.
local bit = require("bit")
local ffi = require("ffi")

ffi.cdef[[
uint32_t kiwi_history_text(const void *index, const uint8_t *body, uint32_t from, uint32_t count, uint32_t columns,
  uint8_t *out, uint32_t capacity, uint32_t *starts);
]]
local HistoryText = { capacity = 1024 * 1024 }
local root = os.getenv("KIWI_ROOT") or "."
local loaded, native = pcall(ffi.load, os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib")
loaded = loaded and pcall(function() return native.kiwi_history_text end)
HistoryText.native = loaded
local buffer, starts -- made at the first search

-- A row as the native reader writes it.
function HistoryText.row(row)
  local glyphs, cells, last = {}, row.cells, -1
  for column = 0, cells[0] and #cells or -1 do
    local cell = cells[column]
    glyphs[#glyphs + 1] = cell.continuation and "" or cell.glyph
    last = column
  end
  local text = last >= 0 and table.concat(glyphs) or ""
  return row.wrapped and text or text:gsub(" +$", "") .. "\n"
end

-- `offsets[i]` is where row `first + i` begins in `text`, from 0, and `offsets[count]` its end.
local function visit_rows(rows, first, count, visit)
  local parts, offsets, used = {}, {}, 0
  for index = 0, count - 1 do
    parts[index + 1], offsets[index] = HistoryText.row(rows(first + index)), used
    used = used + #parts[index + 1]
  end
  offsets[count] = used
  return visit(table.concat(parts), offsets, first, count)
end

-- Calls visit(text, offsets, first, count) for each part of `state`'s rows, the newest first.
-- Rows count from 1 at the oldest; visit must not keep `offsets`. Returning false stops it.
function HistoryText.each(state, scope, visit)
  local history = state.scrollback
  local size = scope == "primary" and history:size() or 0
  local screen = scope == "primary" and state.primary or state.alternate
  if visit_rows(function(index) return screen.rows[index - size - 1] end, size + 1, state.rows, visit) == false or size == 0 then return end
  history:each_entry(function(entry, first)
    local chunk, at = entry.chunk, entry.count
    if not loaded or chunk.object or entry.overrides then
      while at > 0 do
        local count = math.min(at, 256)
        at = at - count
        if visit_rows(function(index) return history:peek(index) end, first + at, count, visit) == false then return false end
      end
      return
    end
    buffer, starts = buffer or ffi.new("uint8_t[?]", HistoryText.capacity), starts or ffi.new("uint32_t[?]", 257)
    while at > 0 do
      local count = math.min(at, 256)
      local done = native.kiwi_history_text(chunk.index, chunk.body, entry.from + at - count, count, entry.columns, buffer, HistoryText.capacity, starts)
      if done < count then return visit_rows(function(index) return history:peek(index) end, first, at, visit) end
      at = at - count
      if visit(ffi.string(buffer, starts[count]), starts, first + at, count) == false then return false end
    end
  end)
end

return HistoryText
