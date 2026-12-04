local Assert = require("tests.assert")
local Clipboard = require("kiwi.input.clipboard")
local Panel = require("kiwi.app.command_panel")
local Table = require("kiwi.terminal.command_table")
local Interaction = require("kiwi.app.interaction_actions")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Base64 = require("kiwi.terminal.base64")

local function marker(value) return "\27]133;" .. value .. "\7" end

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
}
