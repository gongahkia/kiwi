local Assert = require("tests.assert")
local Clipboard = require("kiwi.input.clipboard")
local Panel = require("kiwi.app.command_panel")
local Table = require("kiwi.terminal.command_table")
local Interaction = require("kiwi.app.interaction_actions")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Base64 = require("kiwi.terminal.base64")

local function marker(value) return "\27]133;" .. value .. "\7" end
local keys = { key_backspace = 259, key_enter = 257, key_escape = 256, key_page_down = 267,
  mod_control = 2, mod_super = 8, mod_shift = 1 }

return {
  uses_retained_input_as_the_block_label_and_marks_the_active_field = function()
    local state = State.new(60, 8)
    Parser.new(state):feed(marker("A") .. "fish> " .. marker("B") .. "printf ready" .. marker("C")
      .. "\r\nready" .. marker("D;0"))
    local blocks = assert(state:command_blocks())
    Assert.equal(blocks.rows[1][1], "printf ready")
    local panel = Panel.new("table", blocks)
    local model = panel:draw(state, {}, "OSX")
    local first = model:get(0, 2).bg
    local after_first = panel.column_widths[1]
    Assert.truthy(first ~= model:get(after_first, 2).bg)
    panel.column = 2
    panel:draw(state, {}, "OSX")
    Assert.equal(model:get(after_first, 2).bg, first)
    Assert.truthy(model:get(0, 2).bg ~= first)
  end,
  opens_a_filtered_older_command_block_by_its_retained_identity = function()
    local state = State.new(40, 5)
    Parser.new(state):feed(marker("A") .. marker("C") .. "compile failed" .. marker("D;2") .. "\r\n"
      .. marker("A") .. marker("C") .. "tests passed" .. marker("D;0"))
    local blocks = assert(state:command_blocks())
    Assert.equal(#blocks.rows, 2)
    Assert.equal(blocks.rows[1][3], "tests passed")
    local panel = Panel.new("table", blocks)
    Assert.truthy(panel:insert("compile"))
    panel:draw(state, {})
    local keys = { key_enter = 257, mod_control = 2, mod_super = 8, mod_shift = 1 }
    local action, region = panel:key(keys.key_enter, 0, keys)
    Assert.equal(action, "open-block")
    Assert.equal(state:command_output(4096, region), "compile failed")
  end,
  pages_only_the_selected_command_with_its_own_label_and_exit_status = function()
    local state = State.new(72, 8)
    Parser.new(state):feed(marker("A") .. "$ " .. marker("B") .. "build old" .. marker("C")
      .. "\r\nold result" .. marker("D;2") .. "\r\n" .. marker("A") .. "$ " .. marker("B") .. "build new"
      .. marker("C") .. "\r\nnew result" .. marker("D;0"))
    local blocks = assert(state:command_blocks())
    local output, _, details = state:command_output(1024, blocks.region_ids[blocks.rows[2]], true)
    Assert.equal(output, "\nold result")
    Assert.equal(details.label, "build old")
    Assert.equal(details.exit_status, 2)
    local panel = Panel.new("output", output, details)
    local lines = panel:layout(72, 8, state.width_policy)
    Assert.truthy(lines[1]:find("build old", 1, true))
    Assert.equal(lines[4], "old result")
  end,
  labels_blocks_whose_shell_emits_both_boundaries_after_input = function()
    local state = State.new(40, 5)
    Parser.new(state):feed(marker("A") .. "prompt> buildlog\r\n" .. marker("B") .. marker("C")
      .. "failed\r\n" .. marker("D;7"))
    local text, _, details = state:command_output(1024, nil, true)
    Assert.equal(text, "failed\n")
    Assert.equal(details.label, "prompt> buildlog")
    Assert.equal(details.exit_status, 7)
    Assert.equal(assert(state:command_blocks()).rows[1][1], details.label)
  end,
  reserves_native_toolbar_rows_and_preserves_match_navigation = function()
    local state = State.new(72, 8)
    local panel = Panel.new("output", "info\nERROR first\nerror second", { label = "build", exit_status = 7 })
    panel.native_rows = 3
    panel:set_output_query("error")
    panel:key(keys.key_enter, 0, keys)
    panel:key(string.byte("L"), keys.mod_control, keys)
    local lines, caret, highlight = panel:layout(state.columns, state.rows, state.width_policy)
    Assert.equal(lines[1], nil)
    Assert.equal(lines[3], nil)
    Assert.equal(lines[4], "ERROR first")
    Assert.equal(lines[5], "error second")
    Assert.equal(caret, nil)
    Assert.equal(highlight.row, 5)
    Assert.equal(panel:output_search_status(), "Match 2 of 2  ·  2 matching lines")
    Assert.equal(panel:output_heading(), "Exit 7  ·  build")
  end,
  searches_occurrences_filters_lines_and_preserves_the_unfiltered_copy = function()
    local state = State.new(80, 7)
    local output = "info\nERROR one error two\nskept on exit\ninfo\ninfo\ninfo\nerror three\ntrailer"
    local panel = Panel.new("output", output, { label = "make check", exit_status = 1 })
    Assert.equal(panel:insert("leaked"), false)
    panel:key(string.byte("F"), keys.mod_control, keys)
    Assert.truthy(panel:insert("Error"))
    local lines, _, highlight = panel:layout(80, 7, state.width_policy)
    local header = lines[1]
    Assert.truthy(lines[2]:find("1/3 matches", 1, true))
    Assert.equal(highlight.first, 0)
    panel:key(keys.key_enter, 0, keys)
    lines, _, highlight = panel:layout(80, 7, state.width_policy)
    Assert.equal(highlight.first, 10)
    panel:key(keys.key_enter, 0, keys)
    lines, _, highlight = panel:layout(80, 7, state.width_policy)
    Assert.equal(lines[highlight.row], "error three")
    Assert.equal(lines[1], header)
    panel:key(keys.key_enter, 0, keys)
    Assert.equal(panel.index, 1)
    panel:key(keys.key_enter, keys.mod_shift, keys)
    Assert.equal(panel.index, 3)
    panel:key(string.byte("L"), keys.mod_control, keys)
    lines = panel:layout(80, 7, state.width_policy)
    Assert.truthy(lines[2]:find("2 matching lines", 1, true))
    Assert.equal(lines[3], "ERROR one error two")
    Assert.equal(lines[4], "error three")
    Assert.equal(lines[5], nil)
    Assert.equal(panel:copy_text(), output)
    Assert.truthy(panel:insert(".+"))
    lines = panel:layout(80, 7, state.width_policy)
    Assert.truthy(lines[2]:find("No matches", 1, true))
    Assert.equal(lines[3], nil)
    Assert.equal(panel:key(keys.key_escape, 0, keys), nil)
    lines = panel:layout(80, 7, state.width_policy)
    Assert.equal(lines[3], "info")
    Assert.equal(panel:key(keys.key_escape, 0, keys), "close")
  end,
  reveals_a_wide_match_and_keeps_following_cells_when_highlighting_the_first_column = function()
    local state = State.new(26, 7)
    local panel = Panel.new("output", string.rep("界", 30) .. "é[!]. tail")
    panel:pointer(1, 0)
    Assert.truthy(panel:insert("́[!]"))
    local model = panel:draw(state, {})
    local lines, _, highlight = panel:layout(state.columns, state.rows, state.width_policy)
    Assert.truthy(panel.horizontal > 0)
    Assert.equal(model:get(highlight.first, 2).glyph, "é")
    Assert.truthy(lines[3]:find("é[!]", 1, true))
    panel = Panel.new("output", "hit tail")
    panel:key(string.byte("F"), keys.mod_control, keys)
    assert(panel:insert("hit"))
    model = panel:draw(state, {})
    Assert.equal(model:get(4, 2).glyph, "t")
    Assert.truthy(model:get(0, 2).bg ~= model:get(4, 2).bg)
    panel:key(keys.key_backspace, 0, keys)
    Assert.equal(panel.text, "hi")
    model = panel:draw(State.new(8, 3), {})
    Assert.equal(model.modes.cursor_visible, false)
  end,
  copies_a_selected_command_at_the_right_margin_without_disturbing_selection = function()
    local state = State.new(4, 4)
    Parser.new(state):feed(marker("A") .. marker("B") .. marker("C") .. "abcd" .. marker("D;0")
      .. "\r\n" .. marker("A") .. marker("B") .. marker("C") .. "xy" .. marker("D;0"))
    Assert.equal(state:command_output(8), "xy")
    state.command_region_navigation = { id = 1, role = "output" }
    state:set_selection(0, 1, 1, 1)
    local selection = state:selection_text(8)
    local copied
    local clipboard = Clipboard.new({ clipboard_read = function() end, clipboard_write = function(_, text) copied = text; return true end })
    Assert.truthy(Interaction.terminal("copy-command-output", state, clipboard))
    Assert.equal(copied, "abcd")
    Assert.equal(state:selection_text(8), selection)
    local text, reason = state:command_output(3)
    Assert.equal(text, nil)
    Assert.equal(reason, "over-limit")
  end,
  opens_a_multiline_editor_and_submits_only_for_the_original_foreground_prompt = function()
    local state = State.new(80, 8)
    local parser = Parser.new(state)
    parser:feed(marker("A") .. "\27[?2004h")
    local panel = Panel.new("edit")
    local prompt = state.command_regions.open
    Assert.truthy(panel:insert("echo 'é'\n" .. "echo second"))
    Assert.equal(panel:insert("\27[201~"), false)
    panel:draw(state, {})
    panel:pointer(2, 0)
    Assert.equal(panel.gap, 1)
    Assert.truthy(panel:insert("# first\n"))
    Assert.equal(panel:submission(state, prompt, false, true), nil)
    Assert.equal(panel:submission(state, prompt, true, false), "\27[200~# first\necho 'é'\necho second\27[201~")
    Assert.equal(panel:submission(state, prompt, true, true), "\27[200~# first\necho 'é'\necho second\27[201~\r")
    parser:feed(marker("B") .. marker("C"))
    Assert.equal(panel:submission(state, prompt, true, true), nil)
  end,
  accepts_a_native_input_boundary_until_command_execution_begins = function()
    local state = State.new(40, 4)
    local parser = Parser.new(state)
    local panel = Panel.new("edit")
    assert(panel:insert("echo ready"))
    parser:feed(marker("A;click_events=1") .. "fish> " .. marker("B") .. "\27[?2004h")
    local prompt = assert(Panel.prompt(state, true))
    Assert.equal(panel:submission(state, prompt, true, false), "\27[200~echo ready\27[201~")
    parser:feed(marker("C;cmdline_url=echo%20ready") .. "ready\r\n" .. marker("D;0"))
    Assert.equal(panel:submission(state, prompt, true, true), nil)
    Assert.equal(state:command_output(64), "ready\n")
    parser:feed(marker("B"))
    Assert.equal(Panel.prompt(state, true), nil)
  end,
  command_table_streams_into_the_pane_filters_and_copies_fields = function()
    local source = { "Name\tSta", "tus\nalpha\tpass\n", "beta\tfail\n" }
    local state = State.new(80, 8)
    local parser, chunks = Parser.new(state), 0
    local sink = { write = function(_, ...) parser:feed(table.concat({ ... })) end, flush = function()
      chunks = chunks + 1
      if chunks == 2 then Assert.equal(state.command_table.rows[1][1], "alpha") end
    end }
    local count = Table.stream(function() return table.remove(source, 1) end, sink, "0123456789abcdef")
    Assert.equal(count, 2)
    Assert.truthy(state.command_table.finished)
    Assert.equal(state:get(0, 0).glyph, " ")
    local panel = Panel.new("table", state.command_table)
    Assert.truthy(panel:insert("fail"))
    panel:draw(state, {})
    Assert.equal(#panel:table_rows(), 1)
    Assert.equal(panel:copy_text(false), "beta")
    Assert.equal(panel:copy_text(true), "beta\tfail")
    local prior = state.command_table
    Table.apply(prior, "aaaaaaaaaaaaaaaa;r;YQli")
    Assert.equal(#prior.rows, 2)
    state:reset()
    Assert.equal(state.command_table, nil)
  end,
  rejects_oversized_and_mismatched_table_rows_without_discarding_valid_rows = function()
    local source = { "x\ty\n1\t2\n", string.rep("a", Table.max_row_bytes + 1), "\n" }
    local state = State.new(20, 5)
    local parser = Parser.new(state)
    local sink = { write = function(_, ...) parser:feed(table.concat({ ... })) end, flush = function() end }
    Assert.equal(Table.stream(function() return table.remove(source, 1) end, sink, "0123456789abcdef"), nil)
    Assert.equal(#state.command_table.rows, 1)
    Assert.truthy(state.command_table.finished)
    Assert.truthy(state.command_table.truncated)
    Assert.equal(Table.fields("a\tb\27"), nil)
  end,
  editor_keeps_the_caret_outside_newly_joined_graphemes = function()
    local panel = Panel.new("edit")
    local state = State.new(32, 5)
    local keys = { key_backspace = 259, mod_control = 2, mod_super = 8, mod_shift = 1 }
    assert(panel:insert("‍💻"))
    panel:draw(state, {})
    panel:pointer(2, 0)
    assert(panel:insert("👩"))
    Assert.equal(panel.text, "👩‍💻")
    Assert.equal(panel.gap, #panel.text + 1)
    panel:key(keys.key_backspace, 0, keys)
    Assert.equal(panel.text, "")
    Assert.equal(panel.gap, 1)
  end,
  editor_retains_the_draft_across_rejected_submissions = function()
    local state = State.new(80, 5)
    local parser = Parser.new(state)
    parser:feed(marker("A"))
    local prompt = state.command_regions.open
    local panel = Panel.new("edit")
    local _, reason = panel:submission(state, prompt, true, true)
    Assert.equal(reason, "Shell needs bracketed paste")
    parser:feed("\27[?2004h")
    _, reason = panel:submission(state, prompt, true, true)
    Assert.equal(reason, "Enter a command")
    assert(panel:insert("show\r\nmore"))
    Assert.equal(panel:insert(string.rep("z", Panel.edit_limit)), false)
    parser:feed("\27[?1049h")
    _, reason = panel:submission(state, prompt, true, true)
    Assert.equal(reason, "Prompt changed")
    Assert.equal(panel.text, "show\nmore")
  end,
  validates_native_drafts_at_the_original_shell_prompt = function()
    local state = State.new(80, 5)
    local parser = Parser.new(state)
    parser:feed(marker("A") .. "\27[?2004h")
    local prompt = state.command_regions.open
    local panel = Panel.new("edit")
    Assert.equal(panel:submission(state, prompt, true, false, "echo one\r\necho two"),
      "\27[200~echo one\necho two\27[201~")
    Assert.equal(panel:submission(state, prompt, true, true, "\27[201~"), nil)
    parser:feed(marker("A"))
    local bytes, reason = panel:submission(state, prompt, true, true, "echo stale")
    Assert.equal(bytes, nil)
    Assert.equal(reason, "Prompt changed")
  end,
  evicted_block_does_not_open_a_newer_commands_output = function()
    local state = State.new(32, 2, { scrollback_limit = 1 })
    local parser = Parser.new(state)
    parser:feed(marker("A") .. marker("C") .. "old" .. marker("D;0"))
    local blocks = assert(state:command_blocks())
    local old = blocks.region_ids[blocks.rows[1]]
    parser:feed("\r\n\r\n\r\n" .. marker("A") .. marker("C") .. "new" .. marker("D;0"))
    Assert.equal(state:command_output(1024), "new")
    Assert.equal(state:command_output(1024, old), nil)
    Assert.equal(#assert(state:command_blocks()).rows, 1)
  end,
  table_ignores_late_frames_when_replaced_even_with_bytewise_input = function()
    local state = State.new(24, 4)
    local parser = Parser.new(state)
    local function send(id, kind, body)
      local bytes = "\27_" .. Table.prefix .. id .. ";" .. kind .. ";" .. Base64.encode(body or "") .. "\27\\"
      for index = 1, #bytes do parser:feed(bytes:sub(index, index)) end
    end
    local first, next_id = "0123456789abcdef", "1111111111111111"
    send(first, "b", "Name\tStatus")
    send(first, "r", "old\tOK")
    local old = state.command_table
    send(next_id, "b", "\tinvalid")
    Assert.equal(state.command_table, old)
    send(next_id, "b", "Name\tStatus")
    send(first, "r", "late\tOK")
    send(first, "e")
    Assert.equal(#state.command_table.rows, 0)
    Assert.equal(state.command_table.finished, nil)
    send(next_id, "r", "界 é\t")
    send(next_id, "e")
    send(next_id, "r", "extra\tOK")
    Assert.equal(#state.command_table.rows, 1)
    Assert.equal(state.command_table.rows[1][1], "界 é")
    Assert.equal(state.command_table.rows[1][2], "")
    Assert.truthy(state.command_table.finished)
  end,
  table_sorting_and_copy_include_new_matching_rows = function()
    local rows = { { "b", "PASS" }, { "z", "fail" }, { "B", "pass" } }
    local panel = Panel.new("table", { columns = { "Name", "Status" }, rows = rows })
    local keys = { mod_control = 2, mod_super = 8, mod_shift = 1 }
    local clipboard = { copy_text = function(_, text) Assert.equal(text, "a\tpass"); return true end }
    assert(panel:insert("pass"))
    panel:key(string.byte("S"), keys.mod_control, keys)
    Assert.equal(panel:table_rows()[1], rows[1])
    Assert.equal(panel:table_rows()[2], rows[3])
    rows[4] = { "a", "pass" }
    Assert.equal(panel:table_rows()[1], rows[4])
    panel:key(string.byte("C"), keys.mod_control + keys.mod_shift, keys, clipboard)
    Assert.equal(panel.status, "Copied")
  end,
  compare_heading_shows_exit_change_and_counts = function()
    local function heading(details, native)
      local panel = Panel.new("output", "x", details)
      panel.native_rows = native
      return panel:output_heading()
    end
    Assert.equal(heading({ label = "make", exit_status = 0 }), "Exit 0  ·  make")
    Assert.equal(heading({ title = "Compare", label = "make", exit_status = 0, previous_exit_status = 1, added = 2, removed = 9 }),
      "Exit 1 → 0  ·  +2 −9  ·  make")
    Assert.equal(heading({ title = "Compare", label = "make", exit_status = 1, previous_exit_status = 1 }, 2), "Compare  ·  Exit 1  ·  make")
    local panel = Panel.new("output", "x", { title = "Compare", label = "make" })
    Assert.equal(panel:layout(60, 6, State.new(60, 6).width_policy)[1], "Compare  ·  make")
  end,
  compare_lines_take_the_themes_red_and_green_through_scrolling_and_filtering = function()
    local state = State.new(40, 7)
    local green, red, plain = state.colors:resolve_color({ kind = "indexed", index = 2 }, "foreground"),
      state.colors:resolve_color({ kind = "indexed", index = 1 }, "foreground"), state.colors.foreground
    local panel = Panel.new("output", "1 line added\n\n  12345678same\n- 12345678same\n+ 12345678same\n  end",
      { title = "Compare", label = "t", tones = { [4] = "removed", [5] = "added" } })
    local function colors() -- of the first character in rows 3 to 6
      local model, result = panel:draw(state, {}, "OSX"), {}
      for row = 2, 5 do result[#result + 1] = model:get(0, row).fg end
      return result
    end
    local function expect(...) for index, color in ipairs(colors()) do Assert.equal(color, (select(index, ...))) end end
    expect(plain, plain, plain, red)
    panel:scroll(2)
    expect(plain, red, green, plain)
    panel:key(263, 0, setmetatable({ key_right = 263 }, { __index = keys })) -- past the marks, the rows read the same
    expect(plain, red, green, plain)
    panel:set_output_query("same")
    panel:key(string.byte("L"), keys.mod_control, keys)
    panel.offset = 0
    expect(plain, red, green, plain)
    Assert.equal(panel.model:get(0, 6).fg, plain)
  end,
}
