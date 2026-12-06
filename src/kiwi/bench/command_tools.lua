local Clipboard = require("kiwi.input.clipboard")
local Font = require("kiwi.font.system")
local Json = require("kiwi.bench.json")
local Layout = require("kiwi.text.layout")
local Metrics = require("kiwi.bench.process_metrics")
local Panel = require("kiwi.app.command_panel")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Table = require("kiwi.terminal.command_table")

local function bench_table()
  local total = 4000
  local rows = { "File\tStatus\tMessage\n" }
  for index = 1, total do rows[index + 1] = string.format("src/entry-%04d.lua\t%s\tchecked\n", index, index == total and "failed" or "passed") end
  local state = State.new(96, 28)
  local parser = Parser.new(state)
  local panel, first_row_ms
  local index = 0
  collectgarbage("collect")
  local heap, started, cpu = collectgarbage("count"), Metrics.monotonic_seconds(), os.clock()
  local count = Table.stream(function() index = index + 1; return rows[index] end, {
    write = function(_, ...) parser:feed(table.concat({ ... })) end,
    flush = function()
      if not panel and state.command_table and #state.command_table.rows == 1 then
        panel = Panel.new("table", state.command_table)
        local model = panel:draw(state, {})
        assert(model:get(0, 2).glyph == "s")
        first_row_ms = (Metrics.monotonic_seconds() - started) * 1000
      end
    end,
  }, "0123456789abcdef")
  assert(count == total)
  local stream_ms, stream_cpu_ms = (Metrics.monotonic_seconds() - started) * 1000, (os.clock() - cpu) * 1000
  collectgarbage("collect")
  local retained_kib = collectgarbage("count") - heap
  local copied
  local clipboard = Clipboard.new({ clipboard_read = function() end, clipboard_write = function(_, value) copied = value; return true end })
  local search_started = Metrics.monotonic_seconds()
  assert(panel:insert("failed"))
  panel:draw(state, {})
  assert(#panel:table_rows() == 1 and clipboard:copy_text(panel:copy_text(false)))
  assert(copied == "src/entry-4000.lua")
  return { rows = count, viewport_ready_ms = first_row_ms, stream_wall_ms = stream_ms, stream_cpu_ms = stream_cpu_ms,
    result_and_view_retained_kib = retained_kib, filter_draw_copy_ms = (Metrics.monotonic_seconds() - search_started) * 1000 }
end

local function bench_scroll(reuse)
  local font = Font.new({ pixel_height = 18 })
  local state = State.new(100, 36, { scrollback_limit = 512 })
  local layout = Layout.new(font)
  if not reuse then layout.remap_scrolled_rows = function() return false end end
  local parser = Parser.new(state)
  for index = 1, 420 do parser:feed(string.format("%03d \27[4mStyled Unicode line é and 界\27[0m %s\r\n", index, string.rep("terminal output ", 3))) end
  layout:update(state, true)
  for _ = 1, 20 do state:scroll_history(1); layout:update(state, true) end
  local started, samples, rows_reshaped = os.clock(), {}, 0
  for index = 1, 180 do
    local before = os.clock()
    assert(state:scroll_history(1))
    layout:update(state, true)
    samples[index] = (os.clock() - before) * 1000
    rows_reshaped = rows_reshaped + layout.stats.rows_reshaped
  end
  local cpu_ms = (os.clock() - started) * 1000
  table.sort(samples)
  layout:destroy(); font:destroy()
  return { steps = #samples, cpu_ms = cpu_ms, p95_cpu_ms = samples[math.ceil(#samples * 0.95)], rows_reshaped = rows_reshaped }
end

local function bench_output_search()
  local lines, expected = {}, 0
  for row = 1, 4000 do
    local label = row % 250 == 0 and "ERROR" or "INFO"
    if label == "ERROR" then expected = expected + 1 end
    lines[row] = string.format("%04d %s compiling src/entry-%04d.lua with diagnostics", row, label, row)
  end
  local output = table.concat(lines, "\n")
  assert(#output <= Panel.output_limit)
  local panel = Panel.new("output", output, { label = "build", exit_status = 1 })
  local state = State.new(100, 36)
  local keys = { key_enter = 257, mod_control = 2, mod_shift = 1, mod_super = 8 }
  panel:draw(state, {})
  local started = Metrics.monotonic_seconds()
  panel:key(string.byte("F"), keys.mod_control, keys)
  assert(panel:insert("ERROR"))
  panel:draw(state, {})
  local search_ms = (Metrics.monotonic_seconds() - started) * 1000
  started = Metrics.monotonic_seconds()
  panel:key(keys.key_enter, 0, keys)
  panel:key(string.byte("L"), keys.mod_control, keys)
  panel:draw(state, {})
  local navigate_and_filter_ms = (Metrics.monotonic_seconds() - started) * 1000
  assert(#panel:output_rows() == expected and panel.index == 2 and panel:copy_text() == output)
  return { bytes = #output, lines = #lines, matches = expected, search_ms = search_ms,
    navigate_and_filter_ms = navigate_and_filter_ms }
end

io.stdout:write(Json.encode({
  scope = "Local LuaJIT placement and filtering. First row means the in-memory view, and excludes GPU presentation and human action time.",
  result_table = bench_table(),
  command_output = bench_output_search(),
  scroll_without_row_reuse = bench_scroll(false),
  scroll_with_row_reuse = bench_scroll(true),
}), "\n")
