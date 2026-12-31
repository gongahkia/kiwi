local Assert = require("tests.assert")
local SelectionPointer = require("kiwi.input.selection_pointer")
local State = require("kiwi.terminal.state")
local Terminal = require("kiwi.session.terminal")
local Utf8 = require("kiwi.terminal.utf8")

local function write_row(state, row, codepoints)
  state:set_cursor(0, row)
  for _, codepoint in ipairs(codepoints) do
    state:write_codepoint(Utf8.encode(codepoint), codepoint)
  end
end

local function button(action, row, column, time)
  return {
    action = action,
    button = 0,
    kind = "button",
    selection_column = column,
    selection_row = row,
    time = time,
    x = column * 8,
    y = row * 16,
  }
end

return {
  selection_pointer_maps_pixels_to_clamped_cells = function()
    local column, row = SelectionPointer.cell_position(13, 25, 2, 8, 10, 3, 2)
    Assert.equal(column, 2)
    Assert.equal(row, 1)
    column, row = SelectionPointer.cell_position(-1, 999, 1, 8, 10, 3, 2)
    Assert.equal(column, 0)
    Assert.equal(row, 1)
  end,

  selection_pointer_drags_forward_and_reverse_without_splitting_wide_cells = function()
    local state = State.new(6, 1)
    write_row(state, 0, { 0x41, 0x4e2d, 0x5a })
    local pointer = SelectionPointer.new()
    Assert.truthy(pointer:handle(button("press", 0, 0, 1), state, {}))
    Assert.truthy(pointer:handle({ kind = "motion", selection_row = 0, selection_column = 2 }, state, {}))
    local forward = state:selection_view()
    Assert.equal(forward.start.column, 0)
    Assert.equal(forward.finish.column, 3)
    Assert.truthy(pointer:handle(button("release", 0, 2, 1.1), state, {}))

    Assert.truthy(pointer:handle(button("press", 0, 3, 2), state, {}))
    Assert.truthy(pointer:handle({ kind = "motion", selection_row = 0, selection_column = 1 }, state, {}))
    local reverse = state:selection_view()
    Assert.equal(reverse.start.column, 1)
    Assert.equal(reverse.finish.column, 4)
  end,

  selection_pointer_expands_double_words_and_triple_lines = function()
    local state = State.new(7, 1)
    write_row(state, 0, { 0x66, 0x6f, 0x6f, 0x2e, 0x62, 0x61, 0x72 })
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 0, 1, 1), state, {})
    pointer:handle(button("release", 0, 1, 1.05), state, {})
    pointer:handle(button("press", 0, 1, 1.2), state, {})
    local word = state:selection_view()
    Assert.equal(word.start.column, 0)
    Assert.equal(word.finish.column, 7)
    pointer:handle(button("press", 0, 1, 1.3), state, {})
    local line = state:selection_view()
    Assert.equal(line.start.column, 0)
    Assert.equal(line.finish.column, 7)
  end,

  selection_pointer_only_groups_clicks_with_monotonic_timestamps = function()
    local pointer = SelectionPointer.new()
    for _, click in ipairs({ { nil, 1 }, { nil, 1 }, { 2, 1 }, { 1, 1 }, { 1.1, 2 }, { 0 / 0, 1 }, { 1.2, 1 } }) do
      Assert.equal(pointer:next_click(button("press", 0, 1, click[1])), click[2])
    end
  end,

  selection_pointer_targets_the_scrollback_viewport_and_clears_when_reflow_evicts_it = function()
    local state = State.new(3, 2, { scrollback_limit = 1 })
    write_row(state, 0, { 0x6f, 0x6e, 0x65 })
    write_row(state, 1, { 0x74, 0x77, 0x6f })
    state:scroll_up(1)
    state:scroll_history(1)
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 0, 1, 1), state, {})
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 2 }, state, {})
    local selection = state:selection_view()
    Assert.equal(selection.start.column, 1)
    Assert.equal(selection.finish.column, 3)
    state:resize(2, 2)
    Assert.truthy(not state:selection_view().active)
  end,

  selection_pointer_defers_to_application_mouse_reporting = function()
    local state = State.new(3, 1)
    write_row(state, 0, { 0x61, 0x62, 0x63 })
    local pointer = SelectionPointer.new()
    local handled = pointer:handle(button("press", 0, 1, 1), state, { mouse_sgr = true, mouse_tracking = "button" })
    Assert.truthy(not handled)
    Assert.truthy(not state:selection_view().active)
  end,
  selection_pointer_applies_shift_override_and_program_capture_policy = function()
    local state = State.new(3, 1)
    write_row(state, 0, { 0x61, 0x62, 0x63 })
    local modes = { mouse_sgr = true, mouse_tracking = "button" }
    local shifted = button("press", 0, 1, 1)
    shifted.modifiers = 0x0001
    local pointer = SelectionPointer.new()
    Assert.truthy(pointer:handle(shifted, state, modes))
    Assert.truthy(state:selection_view().active)

    state:clear_selection()
    modes.mouse_shift_escape = true
    pointer = SelectionPointer.new()
    Assert.truthy(not pointer:handle(shifted, state, modes))
    Assert.truthy(not state:selection_view().active)

    modes.mouse_shift_escape = nil
    pointer = SelectionPointer.new()
    Assert.truthy(not pointer:handle(shifted, state, modes, true))
    modes.mouse_shift_escape = false
    pointer = SelectionPointer.new()
    Assert.truthy(pointer:handle(shifted, state, modes, true))
    modes.mouse_shift_escape = true
    pointer = SelectionPointer.new()
    Assert.truthy(pointer:handle(shifted, state, modes, "never"))
    modes.mouse_shift_escape = false
    pointer = SelectionPointer.new()
    Assert.truthy(not pointer:handle(shifted, state, modes, "always"))
  end,

  selection_pointer_scrolls_while_a_drag_rests_past_the_edge = function()
    local terminal = Terminal.new({ columns = 20, rows = 3, state_options = { scrollback_limit = 100 } })
    for index = 1, 30 do terminal:write(string.format("row %02d\r\n", index)) end
    local state = Terminal.state(terminal)
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 1, 5, 1), state, {})
    local above = { kind = "motion", selection_row = 0, selection_column = 0, overshoot = -2 }
    pointer:handle(above, state, {})
    Assert.equal(pointer:scroll_wait(1), 0)
    for step = 1, 5 do Assert.truthy(pointer:scroll(state, step)) end
    Assert.truthy(not pointer:scroll(state, 5.01))
    Assert.truthy(pointer:scroll_wait(5.01) > 0)
    Assert.equal(state.history_offset, 10)
    Assert.equal(state:selection_text(1000):match("^row %d%d"), "row 19")
    Assert.equal(state:selection_text(1000):match("[^\n]*$"), "row 30")
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 0, overshoot = 0 }, state, {})
    Assert.equal(pointer:scroll_wait(6), math.huge)
    pointer:handle({ kind = "motion", selection_row = 2, selection_column = 5, overshoot = 1 }, state, {})
    for step = 7, 30 do pointer:scroll(state, step) end
    Assert.equal(state.history_offset, 0)
    pointer:handle(button("release", 2, 5, 31), state, {})
    Assert.equal(pointer:scroll_wait(31), math.huge)
  end,
  selection_pointer_keeps_the_start_of_a_drag_when_output_arrives = function()
    local terminal = Terminal.new({ columns = 20, rows = 3, state_options = { scrollback_limit = 100 } })
    for index = 1, 5 do terminal:write(string.format("row %02d\r\n", index)) end
    local state = Terminal.state(terminal)
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 0, 0, 1), state, {}) -- row 04
    terminal:write("row 06\r\nrow 07\r\n")
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 5 }, state, {})
    Assert.equal(state:selection_text(1000), "row 04\nrow 05\nrow 06")
  end,
  selection_pointer_survives_the_start_leaving_the_scrollback = function()
    local terminal = Terminal.new({ columns = 20, rows = 3, state_options = { scrollback_limit = 2 } })
    for index = 1, 5 do terminal:write(string.format("row %02d\r\n", index)) end
    local state = Terminal.state(terminal)
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 0, 0, 1), state, {})
    for index = 6, 20 do terminal:write(string.format("row %02d\r\n", index)) end
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 5 }, state, {})
    Assert.equal(state:selection_text(1000), "row 17\nrow 18\nrow 19")
  end,
  selection_pointer_drags_by_word_and_line_and_extends_with_shift = function()
    local terminal = Terminal.new({ columns = 30, rows = 4 })
    terminal:write("open ./src/a-b.lua now\r\nsecond row here\r\nlast")
    local state = Terminal.state(terminal)
    local pointer = SelectionPointer.new()
    local function clicks(count, row, column, at)
      for index = 1, count do pointer:handle(button("press", row, column, at + index / 10), state, {}) end
    end
    clicks(2, 0, 9, 1)
    Assert.equal(state:selection_text(100), "./src/a-b.lua")
    pointer:handle({ kind = "motion", selection_row = 1, selection_column = 8 }, state, {})
    Assert.equal(state:selection_text(100), "./src/a-b.lua now\nsecond row")
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 1 }, state, {})
    Assert.equal(state:selection_text(100), "open ./src/a-b.lua")
    pointer:handle(button("release", 0, 1, 2), state, {})
    clicks(3, 1, 3, 3)
    pointer:handle({ kind = "motion", selection_row = 2, selection_column = 0 }, state, {})
    pointer:handle(button("release", 2, 0, 4), state, {})
    Assert.equal(state:selection_text(100), "second row here\nlast")
    clicks(1, 0, 5, 5)
    pointer:handle({ kind = "motion", selection_row = 0, selection_column = 7 }, state, {})
    pointer:handle(button("release", 0, 7, 6), state, {})
    local shifted = button("press", 1, 5, 7)
    shifted.modifiers = 0x0001
    pointer:handle(shifted, state, {})
    pointer:handle(button("release", 1, 5, 7.1), state, {})
    Assert.equal(state:selection_text(100), "./src/a-b.lua now\nsecond")
    local option = button("press", 0, 0, 8)
    option.modifiers = 0x0004
    pointer:handle(option, state, {})
    pointer:handle({ kind = "motion", selection_row = 1, selection_column = 3 }, state, {})
    Assert.equal(state:selection_text(100), "open\nseco")
  end,
  selection_units_join_soft_wraps_and_keep_urls_whole = function()
    local terminal = Terminal.new({ columns = 10, rows = 6 })
    terminal:write("go https://a.example/x?y=1#z (ok)\r\nnext")
    local state = Terminal.state(terminal)
    local pointer = SelectionPointer.new()
    pointer:handle(button("press", 1, 2, 1), state, {})
    pointer:handle(button("press", 1, 2, 1.1), state, {})
    Assert.equal(state:selection_text(100), "https://a.example/x?y=1#z")
    pointer:handle(button("press", 1, 2, 1.2), state, {})
    Assert.equal(state:selection_text(100), "go https://a.example/x?y=1#z (ok)")
  end,
}
