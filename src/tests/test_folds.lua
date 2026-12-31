local Accessibility = require("kiwi.accessibility.model")
local Assert = require("tests.assert")
local Commands = require("kiwi.app.command_actions")
local Folds = require("kiwi.terminal.folds")
local Parser = require("kiwi.terminal.parser")
local Selection = require("kiwi.renderer.selection")
local SelectionPointer = require("kiwi.input.selection_pointer")
local ScrollView = require("kiwi.renderer.scroll_view")
local Scrollbar = require("kiwi.renderer.scrollbar")
local State = require("kiwi.terminal.state")
local Status = require("kiwi.terminal.command_status")
local Transaction = require("kiwi.terminal.state_transaction")

local function session(columns, rows, options)
  local state = State.new(columns or 40, rows or 8, options)
  local parser = Parser.new(state)
  local shell = { state = state }
  function shell.feed(text) parser:feed(text) end
  function shell.run(line, output, status)
    parser:feed("\27]133;A\7$ \27]133;B\7" .. line .. "\r\n\27]133;C\7" .. output .. "\27]133;D;" .. (status or 0) .. "\7")
  end
  function shell.prompt() parser:feed("\27]133;A\7$ \27]133;B\7") end
  return shell
end
local function lines(name, count)
  local text = {}
  for index = 1, count do text[index] = name .. " " .. index .. "\r\n" end
  return table.concat(text)
end
local function text_of(row, columns)
  local text = {}
  for column = 0, columns - 1 do
    local cell = row.cells[column]
    if not cell.continuation then text[#text + 1] = cell.glyph end
  end
  return (table.concat(text):gsub("%s+$", ""))
end
local function screen(state)
  local shown = {}
  for row = 0, state.rows - 1 do shown[row + 1] = text_of(state:visible_row(row), state.columns) end
  return shown
end
local function commands(state)
  local said = {}
  return Commands.new({ state = function() return state end, changed = function() end, say = function(kind) said[#said + 1] = kind end }), said
end
local function same(actual, wanted) Assert.equal(table.concat(actual, "\n"), table.concat(wanted, "\n")) end
local function region(state, id) return state.command_regions.by_id[id] end
local function to_top(state) state:scroll_history(state.scrollback:size()) end

local function sample(rows)
  local shell = session(40, rows or 8)
  shell.run("one", lines("alpha", 20))
  shell.run("two", "error: bad\r\nbeta 2\r\nbeta 3\r\nerror[E1]: worse\r\nbeta 5\r\n", 3)
  shell.run("three", lines("gamma", 30))
  shell.prompt()
  return shell.state, shell
end

-- What a folded view must show, worked out the slow way: { document row or fold }, oldest first.
local function expected(state)
  local rows, document = {}, state:document("primary")
  local index, count = 1, document:count()
  while index <= count do
    local fold = Folds.at(state, index)
    rows[#rows + 1] = { index = index, fold = fold }
    index = (fold and fold.last or index) + 1
  end
  return rows
end

return {
  folds_show_one_line_for_the_output_and_nothing_else_changes = function()
    local state = sample()
    to_top(state)
    same(screen(state), { "$ one", "alpha 1", "alpha 2", "alpha 3", "alpha 4", "alpha 5", "alpha 6", "alpha 7" })
    Assert.equal(Folds.toggle(state), "closed") -- the topmost command shown
    same(screen(state), { "$ one", "▸ 20 lines · click to open", "$ two", "error: bad", "beta 2", "beta 3", "error[E1]: worse", "beta 5" })
    Folds.set(state, region(state, 2), true)
    same(screen(state), { "$ one", "▸ 20 lines · click to open", "$ two", "▸ 5 lines · 2 errors · exit 3", "$ three", "gamma 1", "gamma 2", "gamma 3" })
    Assert.equal(state:command_output(1000, 1), (lines("alpha", 20):gsub("\r", "")))
    Assert.equal(state:view_history_size(), state.scrollback:size() - 19 - 4)
    Assert.equal(state:view_offset(), state:view_history_size())
    state:scroll_history(-1)
    Assert.equal(screen(state)[1], "▸ 20 lines · click to open")
    Assert.equal(state:visible_row(0).command_region_ids[1], 1)
    Assert.truthy(state:visible_row(0).line_id < 0)
    state:scroll_history(-state:view_history_size())
    Assert.equal(state.history_offset, 0)
    Assert.equal(screen(state)[8], "$")
  end,
  folds_open_again_from_their_line_or_their_mark = function()
    local state = sample()
    to_top(state)
    Folds.toggle(state, region(state, 1))
    Assert.equal(Folds.clicked(state, 1, 30), region(state, 1))
    Assert.equal(Folds.clicked(state, 0, 30), nil)
    Assert.equal(Folds.toggle(state, Folds.clicked(state, 1, 5)), "opened")
    Assert.equal(screen(state)[1], "$ one                       ▾ 20 lines")
    Assert.equal(screen(state)[2], "alpha 1")
    Assert.equal(Folds.clicked(state, 0, 30), region(state, 1))
    Assert.equal(Folds.clicked(state, 0, 3), nil)
    Assert.equal(state:range_text({ scope = "primary", start = { row_index = 1, column = 0 }, finish = { row_index = 1, column = 40 } }, 99), "$ one")
    Assert.equal(Folds.toggle(state, Folds.clicked(state, 0, 30)), "closed")
  end,
  folds_never_touch_the_rows_on_screen = function()
    local shell = session(40, 8)
    shell.run("long", lines("row", 12))
    shell.prompt()
    local state, before = shell.state, screen(shell.state)
    local result, hidden = Folds.toggle(state)
    Assert.equal(result, "closed")
    Assert.equal(hidden, state.scrollback:size() - 1)
    same(screen(state), before)
    to_top(state)
    Assert.equal(screen(state)[2], "▸ " .. hidden .. " lines · click to open")
    state:scroll_history(-9999)
    shell.feed(lines("more", 20)) -- the rest folds as it leaves the screen
    to_top(state)
    Assert.equal(screen(state)[2], "▸ 12 lines · click to open")
  end,
  folds_from_the_prompt_go_to_the_folded_line = function()
    local state = sample()
    local actions, said = commands(state)
    Assert.truthy(actions:perform("toggle-fold"))
    same({ screen(state)[1], screen(state)[2] }, { "$ three", "▸ 23 lines · click to open" }) -- seven are still on screen
    Assert.truthy(actions:perform("toggle-fold")) -- the one in view
    Assert.equal(screen(state)[2], "gamma 1")
    Assert.truthy(actions:hover(0, 30)); Assert.equal(actions:hover(0, 31), false); Assert.truthy(actions:hover(1, 0))
    Assert.truthy(actions:click(0, 30))
    Assert.equal(actions:at(1).id, 3); Assert.equal(actions:at(0).id, 3)
    Assert.equal(actions:click(0, 1), false)
    to_top(state)
    actions.target = region(state, 2)
    actions:perform("toggle-fold")
    Assert.equal(region(state, 2).fold, "closed")
    actions.target = nil
    state:scroll_history(-999)
    actions:perform("fold-all")
    same(said, { "folded" })
    local empty, words = commands(State.new(20, 5))
    Assert.equal(empty:perform("toggle-fold"), nil); Assert.equal(empty:perform("fold-all"), nil)
    same(words, { "fold_none", "fold_none" })
    local short = session(40, 8)
    short.run("one", "a\r\nb\r\n")
    actions, said = commands(short.state)
    actions:perform("toggle-fold")
    same(said, { "fold_waits" })
  end,
  folds_refuse_what_has_no_finished_output = function()
    local shell = session(40, 8)
    local state = shell.state
    Assert.equal(select(2, Folds.toggle(state)), "no-completed-output")
    shell.run("short", "one\r\n")
    Assert.equal(select(2, Folds.toggle(state)), "output-too-short")
    Assert.equal(select(2, Folds.toggle_all(state)), "no-completed-output")
    shell.feed("\27]133;A\7$ run\r\n\27]133;C\7" .. lines("busy", 30))
    Assert.equal(select(2, Folds.set(state, region(state, 2), true)), "no-completed-output")
    shell.feed("\27[?1049h")
    Assert.equal(select(2, Folds.toggle(state)), "alternate-screen")
    Assert.equal(select(2, Folds.toggle_all(state)), "alternate-screen")
  end,
  folds_all_close_and_then_all_open = function()
    local state = sample()
    same({ Folds.toggle_all(state) }, { "closed", 3 })
    to_top(state)
    Assert.equal(screen(state)[4], "▸ 5 lines · 2 errors · exit 3")
    same({ Folds.toggle_all(state) }, { "opened", 3 })
    Assert.equal(state:view_history_size(), state.scrollback:size())
  end,
  folds_keep_the_command_in_sight_when_closed_from_inside = function()
    local state = sample()
    to_top(state)
    state:scroll_history(-10)
    Assert.equal(screen(state)[1], "alpha 10")
    Folds.toggle(state)
    Assert.equal(screen(state)[1], "$ one")
  end,
  folds_open_for_a_search_inside_them = function()
    local state = sample()
    Folds.toggle_all(state)
    state:search_begin("forward")
    state:search_append("alpha 7")
    state:search_submit("forward")
    while state:search_pending() do state:search_step() end
    Assert.equal(region(state, 1).fold, "open")
    Assert.equal(region(state, 2).fold, "closed")
    Assert.equal(screen(state)[1], "alpha 7")
  end,
  folds_are_copied_whole = function()
    local state = sample()
    to_top(state)
    Folds.set(state, region(state, 1), true)
    state:set_selection(0, 0, 2, 5)
    Assert.equal(state:selection_text(9999), "$ one\n" .. lines("alpha", 20):gsub("\r", "") .. "$ two")
    local descriptor = Selection.descriptor(state)
    same({ descriptor.start_row, descriptor.finish_row }, { 0, 2 })
    local pointer = SelectionPointer.new()
    local function event(kind, row, column, action)
      return { kind = kind, button = 0, action = action, selection_row = row, selection_column = column, x = column, y = row * 9, time = row }
    end
    pointer:handle(event("button", 1, 4, "press"), state, state.modes)
    pointer:handle(event("motion", 2, 1), state, state.modes)
    Assert.equal(state:selection_text(9999), lines("alpha", 20):gsub("\r", "") .. "$ ")
    pointer:handle(event("button", 0, 2, "release"), state, state.modes)
    Assert.equal(state:selection_text(9999), "one\n" .. lines("alpha", 20):gsub("\r", ""):sub(1, -2))
    Assert.equal(Selection.descriptor(state).finish_column, 40)
    pointer:reset()
    pointer:handle(event("button", 1, 4, "press"), state, state.modes)
    pointer:handle(event("button", 1, 9, "release"), state, state.modes)
    Assert.truthy(pointer.clicked)
  end,
  folds_let_the_vi_cursor_rest_and_open_when_it_enters = function()
    local state = sample()
    Folds.toggle_all(state)
    state:vi_toggle()
    state.vi:motion(state, "top")
    state.vi:motion(state, "down")
    Assert.equal(state.vi:view(state).row, 1)
    Assert.equal(region(state, 1).fold, "closed")
    state.vi:motion(state, "down")
    Assert.equal(screen(state)[state.vi:view(state).row + 1], "$ two")
    state.vi:motion(state, "up")
    state.vi:motion(state, "right")
    Assert.equal(region(state, 1).fold, "open")
    Assert.equal(state.vi.cursor.row_index, 2)
    Assert.equal(Folds.toggle(state), "closed") -- the command the cursor is in
    Assert.equal(region(state, 1).fold, "closed")
  end,
  folds_label_links_on_the_rows_that_show_them = function()
    local shell = session(40, 8)
    shell.run("one", lines("alpha", 20))
    shell.run("two", "see https://example.test/x\r\n" .. lines("beta", 9))
    shell.prompt()
    local state = shell.state
    Folds.set(state, region(state, 1), true)
    to_top(state)
    state.hints:begin(state, "open")
    while state.hints.job do state.hints:step(state) end
    Assert.equal(#state.hints.matches, 1)
    Assert.equal(state.hints.matches[1].first, 3 * 40 + 4)
    Assert.equal(state.hints.matches[1].uri, "https://example.test/x")
  end,
  folds_read_out_their_line = function()
    local state = sample()
    Folds.set(state, region(state, 1), true)
    to_top(state)
    local model = Accessibility.new()
    local text = model:visible_text(state)
    Assert.equal(text[2].text:gsub("%s+$", ""), "▸ 20 lines · click to open")
  end,
  folds_shorten_the_scroll_bar_and_the_command_map = function()
    local state = sample()
    Folds.toggle_all(state)
    local bar = Scrollbar.descriptor(state)
    Assert.equal(bar.history_size, state:view_history_size())
    local marks = Status.marks(state, 4 * (state:view_history_size() + state.rows)) -- one step a row
    Assert.equal(marks[1].y, 0)
    Assert.equal(marks[2].y, 8) -- two rows below: the prompt after one folded line
  end,
  folds_happen_by_themselves_only_when_asked_and_never_by_surprise = function()
    local shell = session(40, 8)
    for index = 1, 3 do shell.run("cmd", lines("row", 30)) end
    Assert.equal(shell.state.folds.count, 0)
    local function auto(prepare)
      local other = session(40, 8, { fold_long_output = 10 })
      other.run("a", lines("a", 30))
      other.run("failed", lines("b", 30), 1)
      other.run("short", lines("c", 4))
      if prepare then prepare(other.state) end
      other.run("d", lines("d", 30))
      local folded = {}
      for index = 1, 4 do folded[index] = other.state.command_regions.by_id[index].fold or "-" end
      return table.concat(folded, " "), other
    end
    Assert.equal((auto()), "closed - - -")
    Assert.equal((auto(function(state) state:set_selection(2, 3, 2, 3) end)), "closed - - -", "a click selects nothing")
    local text, other = auto()
    local first = region(other.state, 1)
    Folds.toggle(other.state, first)
    other.run("e", lines("e", 30))
    Assert.equal(first.fold, "open") -- opened by hand, so it stays
    Assert.equal(region(other.state, 4).fold, "closed")
    local quiet = session(40, 8, { fold_long_output = 10 })
    quiet.run("a", lines("a", 30))
    for _, busy in ipairs({ function(state) state:scroll_history(5) end, function(state) state:set_selection(1, 0, 2, 3) end,
      function(state) state:vi_toggle() end, function(state) state:search_begin("forward") end }) do
      local waiting = session(40, 8, { fold_long_output = 10 })
      waiting.run("a", lines("a", 30))
      busy(waiting.state)
      waiting.run("b", lines("b", 30))
      Assert.equal(region(waiting.state, 1).fold, nil)
    end
  end,
  folds_survive_a_settings_change_and_keep_apart = function()
    local state = sample()
    Folds.toggle_all(state)
    to_top(state)
    local before = screen(state)
    local change = Transaction.new(state)
    Folds.toggle_all(change.state)
    same(screen(state), before)
    change:seal(); change:commit()
    Assert.equal(screen(state)[2], "alpha 1")
  end,
  folds_forget_output_that_left_the_history = function()
    local shell = session(40, 8, { scrollback_limit = 20 })
    shell.run("one", lines("alpha", 25))
    shell.run("two", lines("beta", 10))
    shell.prompt()
    local state = shell.state
    Folds.toggle_all(state)
    to_top(state)
    Assert.truthy(screen(state)[1]:find("^▸ %d+ lines"))
    shell.feed("\r\n" .. lines("later", 60))
    state:scroll_history(-999); to_top(state)
    Assert.equal(state:view_history_size(), 20)
    Assert.equal(state.folds.count, 2) -- until their regions go
  end,
  folds_agree_with_the_unfolded_history_at_random = function()
    math.randomseed(20261231)
    local random = math.random
    for _ = 1, tonumber(os.getenv("KIWI_FOLD_ROUNDS")) or 15 do
      local columns, rows, limit = random(12, 50), random(3, 12), random(3) == 1 and random(20, 80) or 5000
      local folded, plain = session(columns, rows, { scrollback_limit = limit, cell_width = 8, cell_height = 16 }), session(columns, rows, { scrollback_limit = limit })
      local both, state, other = { folded, plain }, folded.state, plain.state
      local function run()
        local output = {}
        for index = 1, random(0, 30) do output[index] = ("x"):rep(random(0, columns * 2)) .. (random(4) == 1 and " needle" or "") .. (random(6) == 1 and " 漢字" or "") .. "\r\n" end
        output = table.concat(output) .. (random(5) == 1 and "tail" or "")
        for _, shell in ipairs(both) do shell.run("cmd", output, random(0, 1)) end
      end
      for _ = 1, random(2, 6) do run() end
      for _ = 1, 25 do
        local action = random(9)
        if action == 1 then run()
        elseif action <= 3 then
          local regions = state.command_regions.regions
          Folds.toggle(state, regions[random(#regions)])
        elseif action == 4 then Folds.toggle_all(state)
        elseif action == 5 then
          columns, rows = random(12, 50), random(3, 12)
          state:resize(columns, rows); other:resize(columns, rows)
        elseif action == 6 then state:scroll_history_precisely(random() * 20 - 8)
        elseif action == 7 then
          for _, shell in ipairs(both) do
            shell.state:search_begin("forward"); shell.state:search_append("needle"); shell.state:search_submit("forward")
            while shell.state:search_pending() do shell.state:search_step() end
          end
          local direction = random(2) == 1 and "forward" or "backward"
          local match, expect = state:search_navigate(direction), other:search_navigate(direction)
          Assert.equal(match and match.row_index, expect and expect.row_index)
          Assert.equal(match and match.start_column, expect and expect.start_column)
          Assert.equal(#state.search.matches, #other.search.matches)
          if match then
            Assert.equal(Folds.at(state, match.row_index), nil)
            local shown = state:view_row(match.row_index)
            Assert.truthy(shown >= 0 and shown < state.rows)
          end
          state:clear_search(); other:clear_search()
        else state:scroll_history(random(-30, 30)) end
        -- The view is the document with each folded output as one row.
        local rows_shown = expected(state)
        local size = state:view_history_size()
        Assert.equal(#rows_shown, size + state.rows)
        Assert.truthy(state:view_offset() >= 0 and state:view_offset() <= size)
        Assert.equal(Folds.document_offset(state, state:view_offset()), state.history_offset > 0 and state.scrollback:size() + 1 - state:document():top() or 0)
        local top, document, reference = size - state:view_offset(), state:document(), other:document()
        Assert.equal(document:count(), reference:count())
        for row = 0, state.rows - 1 do
          local want, visible = rows_shown[top + row + 1], state:visible_row(row)
          Assert.equal(state:document_row(row), want.index)
          Assert.equal(state:view_row(want.index), row)
          if want.fold then
            Assert.equal(state:view_row(want.fold.last), row)
            Assert.truthy(text_of(visible, columns):find("^▸"))
          else
            local text = text_of(visible, columns)
            local source = text_of(reference:row(want.index).row, columns)
            if text ~= source then Assert.equal(text:sub(1, #source), source); Assert.truthy(text:find("▾", 1, true)) end
          end
        end
        if ScrollView.shift(state) then
          local view = ScrollView.new(state)
          ScrollView.update(view, state, 0)
          Assert.equal(view:document():top(), rows_shown[top].index)
          Assert.equal(view:visible_row(1).line_id, state:visible_row(0).line_id)
        end
        -- A drag over the view copies what the unfolded history holds between its ends.
        local from, to = random(0, state.rows - 1), random(0, state.rows - 1)
        if from > to then from, to = to, from end
        local first, last = rows_shown[top + from + 1], rows_shown[top + to + 1]
        state:set_selection(from, 0, to, columns)
        local copied = state:selection_text(1024 * 1024)
        Assert.equal(copied, other:range_text({ scope = "primary", start = { row_index = first.index, column = 0 },
          finish = { row_index = last.fold and last.fold.last or last.index, column = columns } }, 1024 * 1024))
        local mark = Selection.descriptor(state)
        Assert.equal(mark.start_row, from); Assert.equal(mark.finish_row, to)
        state:clear_selection()
        for _, item in ipairs(state.command_regions.regions) do
          Assert.equal((state:command_output(1024 * 1024, item.id)), (other:command_output(1024 * 1024, item.id)))
        end
      end
    end
  end,
  a_widget_in_a_fold_is_hidden_and_one_below_it_moves_up = function()
    local Widgets = require("kiwi.terminal.widgets")
    local state = State.new(60, 8, { cell_width = 8, cell_height = 16 })
    local parser = Parser.new(state)
    local function run(command, output) parser:feed("\27]133;A\7$ \27]133;B\7" .. command .. "\r\n\27]133;C\7" .. output .. "\27]133;D;0\7") end
    run("first", ("x\r\n"):rep(4) .. "\27]5494;type=progress;value=10;label=Hidden\27\\\r\nend\r\n")
    run("second", "\27]5494;type=progress;value=20;label=Below\27\\\r\nend\r\n")
    run("third", ("y\r\n"):rep(20))
    local function shown()
      local view, places = state:kitty_placements_view(), {}
      Widgets.prepare(state, view, function() return "pixels" end)
      for _, placement in ipairs(view.placements) do if placement.visible then places[#places + 1] = placement.rows[1].row end end
      return table.concat(places, " ")
    end
    state:scroll_history(state.scrollback:size())
    Assert.equal(shown(), "5")
    Folds.set(state, state.command_regions.regions[1], true)
    state:scroll_history(state.scrollback:size())
    Assert.equal(shown(), "3") -- under its own command, below the first one and its folded line
    Folds.set(state, state.command_regions.regions[1], false)
    state:scroll_history(state.scrollback:size())
    Assert.equal(shown(), "5")
  end,
}
