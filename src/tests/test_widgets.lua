local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Widget = require("kiwi.terminal.widget")
local Widgets = require("kiwi.terminal.widgets")

local function seq(payload) return "\27]5494;" .. payload .. "\27\\" end

-- A program in the foreground of a pane, as the PTY tells it.
local function program()
  local host = { group = 40, keys = true, alive = {}, sent = {} }
  function host:foreground_group() return self.group end
  function host:is_shell(group) return group == 1 end
  function host:group_exists(group) return self.alive[group] ~= false end
  function host:reads_keys(group) return self.group == group and self.keys end
  function host:enqueue(bytes) self.sent[#self.sent + 1] = bytes end
  return host
end

local function pane(columns, rows, options)
  options = options or {}
  options.cell_width, options.cell_height = 8, 16
  local state = State.new(columns or 60, rows or 8, options)
  local host = program()
  state.widget_host = function() return host end
  return state, Parser.new(state), host
end

local function line(state, row)
  local text = {}
  for column = 0, state.columns - 1 do text[#text + 1] = state:visible_row(row).cells[column].glyph end
  return (table.concat(text):gsub(" +$", ""))
end

local drawn
local function frame(state)
  drawn = {}
  local view = state:kitty_placements_view()
  Widgets.prepare(state, view, function(widget, _, look) drawn[#drawn + 1] = { widget = widget, look = look }; return "pixels" end)
  return view
end

local function shown(state)
  if not state.widgets then return 0 end
  local count = 0
  for _, placement in ipairs(frame(state).placements) do if placement.visible then count = count + 1 end end
  return count
end

local function event(kind, column, row, action)
  return { kind = kind, button = kind == "button" and 0 or nil, action = action, selection_column = column, selection_row = row }
end

local function click(state, column, row)
  local taken = Widgets.pointer(state, event("button", column, row, "press"))
  Widgets.pointer(state, event("button", column, row, "release"))
  return taken
end

return {
  widget_sequence_accepts_only_well_formed_fields = function()
    local patch = Widget.parse("a=place;type=line;label=50%25%3B%20ok;values=1,-2.5,3e2;future=x;cols=20")
    Assert.equal(patch.label, "50%; ok")
    Assert.equal(patch.values[3], 300)
    for _, payload in ipairs({ "type=line;values=1,,2", "type=line;values=nan", "type=line;values=0x10", "type=line;values=inf", "type=line;values=1e99",
      "type=pie", "a=run", "type=line;cols=0", "type=line;cols=9999", "type=line;rows=25", "type=line;keep=100000", "type=line;id=a b",
      "type=line;id=" .. ("x"):rep(33), "a=update;value=1", "type=line;label=%zz", "type=line;label=%ff", "type=line;label=%c0%80",
      "type=line;ref=70000", "type=line;color=#fff", "nonsense", "type=line;values=" .. ("1,"):rep(512) .. "1", "type=card;items=" .. ("a,"):rep(24) .. "b" }) do
      Assert.equal(Widget.parse(payload), nil, payload)
    end
    Assert.equal(Widget.parse("?").query, true)
  end,

  widget_text_drops_controls_and_direction_overrides = function()
    Assert.equal(Widget.clean("a\27[31m\nb\0c\127"), "a[31mbc")
    Assert.equal(Widget.clean("safe\226\128\174exe\226\129\166x\226\128\139y\239\187\191\194\155"), "safeexexy")
    Assert.equal(#Widget.clean(("é"):rep(500)) , 160)
    local text = "a;b%c,d\27é"
    Assert.equal(Widget.parse("type=ring;label=" .. Widget.escape(text)).label, "a;b%c,dé")
  end,

  widget_takes_rows_of_text_and_moves_below = function()
    local state, parser = pane()
    parser:feed("one\r\n" .. seq("type=progress;value=62;label=Build") .. "two")
    Assert.equal(line(state, 0), "one")
    Assert.equal(line(state, 1), "Build: 62%")
    Assert.equal(line(state, 2), "two")
    Assert.equal(shown(state), 1)
    Assert.equal(drawn[1].look.columns, 40)
    Assert.equal(state:get(0, 1).flags, 0x80)
    parser:feed("\r\n\27[1;1H" .. seq("type=spark;cursor=stay;cols=10") .. "x")
    Assert.equal(state.cursor.column, 1)
    Assert.equal(state.cursor.row, 0)
  end,

  widget_updates_by_name_without_moving_the_cursor = function()
    local state, parser = pane()
    parser:feed(seq("id=b;type=progress;value=1") .. "abc")
    parser:feed(seq("id=b;type=progress;value=99") .. seq("a=update;id=b;label=Go") .. "d")
    Assert.equal(line(state, 0), "Go: 99%")
    Assert.equal(line(state, 1), "abcd")
    Assert.equal(#state.widgets.list, 1)
    parser:feed(seq("a=place;id=b;type=progress;value=5"))
    Assert.equal(#state.widgets.list, 2)
    Assert.equal(line(state, 0), "Go: 99%")
    parser:feed(seq("a=update;id=nobody;value=5") .. seq("a=append;id=nobody;values=5"))
    Assert.equal(#state.widgets.list, 2)
  end,

  widget_named_again_after_a_new_prompt_is_a_new_one = function()
    local state, parser = pane()
    parser:feed("\27]133;A\7$ \27]133;B\7run\r\n\27]133;C\7" .. seq("id=b;type=progress;value=1") .. seq("id=b;type=progress;value=50"))
    Assert.equal(#state.widgets.list, 1)
    parser:feed("\27]133;D;0\7\27]133;A\7$ \27]133;B\7run\r\n\27]133;C\7" .. seq("id=b;type=progress;value=2"))
    Assert.equal(#state.widgets.list, 2)
    Assert.equal(line(state, 1), "50%")
  end,

  widget_series_rolls = function()
    local state, parser = pane()
    parser:feed(seq("id=c;type=line;keep=3;values=1,2;unit=ms;rows=3"))
    parser:feed(seq("a=append;id=c;values=7,4"))
    local widget = state.widgets.by_id.c
    Assert.equal(table.concat(widget.values, ","), "2,7,4")
    Assert.equal(line(state, 0), "4 ms")
    Assert.equal(line(state, 1), "(min 2, max 7, 3 values)")
  end,

  widget_scrolls_into_history_and_updates_there = function()
    local state, parser = pane(40, 4)
    parser:feed(seq("id=b;type=progress;value=10;label=Old") .. ("line\r\n"):rep(8))
    Assert.equal(shown(state), 0)
    parser:feed(seq("a=update;id=b;value=80"))
    state:scroll_history(100)
    Assert.equal(line(state, 0), "Old: 80%")
    Assert.equal(shown(state), 1)
  end,

  widget_leaves_with_its_history = function()
    local state, parser = pane(40, 4, { scrollback_limit = 5 })
    parser:feed(seq("type=progress;value=10") .. ("line\r\n"):rep(30))
    shown(state)
    Assert.equal(#state.widgets.list, 0)
    Assert.equal(#state.kitty_placements.placements, 0)
  end,

  widget_goes_when_it_is_erased_or_written_over = function()
    for _, change in ipairs({ "\27[2J", "\27[1;1H\27[K", "\27[1;5Hx", "\27[1;3H\27[2P", "\27[1;1H\27[4X", "\27[1;1H\27[2M", "\27c" }) do
      local state, parser = pane()
      parser:feed(seq("id=k;type=card;label=Status;items=a,b"))
      parser:feed(change)
      Assert.equal(shown(state), 0, "still shown after " .. change:gsub("\27", "ESC"))
      for row = 0, state.rows - 1 do
        for column = 0, state.columns - 1 do Assert.equal(state:get(column, row).flags, 0) end -- nothing is left unseen
      end
    end
    local state, parser = pane()
    parser:feed(seq("type=progress;value=5;cols=10;cursor=stay") .. "\27[1;20Hbeside")
    Assert.equal(shown(state), 1)
  end,

  widget_removal_blanks_its_rows = function()
    local state, parser = pane()
    parser:feed(seq("id=k;type=progress;value=5;label=x;cursor=stay") .. "\27[1;45Hkeep" .. seq("a=remove;id=k"))
    Assert.equal(line(state, 0), (" "):rep(44) .. "keep")
    Assert.equal(#state.widgets.list, 0)
  end,

  widget_survives_resizing = function()
    local state, parser = pane(60, 8)
    parser:feed(("a long line that wraps when the pane is narrow "):rep(2) .. "\r\n" .. seq("id=b;type=progress;value=62;label=Build;cols=50") .. "after")
    for _, columns in ipairs({ 30, 12, 60, 80 }) do
      state:resize(columns, 8)
      Assert.equal(shown(state), 1, "lost at " .. columns)
      Assert.equal(state.widgets.by_id.b.record.columns, math.min(50, columns))
    end
    local found = 0
    for row = 0, 7 do if line(state, row) == "Build: 62%" then found = found + 1; Assert.equal(line(state, row + 1), "after") end end
    Assert.equal(found, 1)
    parser:feed(seq("a=update;id=b;value=63"))
    Assert.equal(shown(state), 1)
  end,

  widget_on_the_alternate_screen_survives_resizing = function()
    local state, parser = pane(60, 8)
    parser:feed("\27[?1049h" .. seq("id=b;type=progress;value=62;cols=50"))
    state:resize(20, 8)
    Assert.equal(shown(state), 1)
    state:resize(70, 8)
    Assert.equal(state.widgets.by_id.b.record.columns, 50)
    parser:feed("\27[?1049l")
    Assert.equal(shown(state), 0)
  end,

  widget_survives_a_configuration_reload = function()
    local Transaction = require("kiwi.terminal.state_transaction")
    local state, parser, host = pane()
    parser:feed(("line\r\n"):rep(10) .. seq("id=b;type=progress;value=62;label=Build") .. seq("id=q;type=buttons;items=Yes"))
    frame(state)
    local dropped = Transaction.new(state, { columns = 30, rows = 6 })
    dropped:seal()
    dropped:abort() -- the live pane is as it was
    Assert.equal(shown(state), 2)
    local reload = Transaction.new(state, { columns = 44, rows = 6 })
    reload:seal()
    reload:commit()
    Assert.equal(shown(state), 2)
    parser:feed(seq("a=update;id=b;value=70"))
    Assert.equal(line(state, state.cursor.row - 2), "Build: 70%")
    Assert.equal(click(state, 1, state.cursor.row - 1), true)
    Assert.equal(#host.sent, 1)
  end,

  widgets_are_not_images_a_program_can_delete = function()
    local state, parser = pane()
    parser:feed(seq("type=progress;value=5") .. "\27_Ga=d\27\\\27_Ga=d,d=A\27\\\27_Ga=d,d=i,i=8589934593\27\\")
    Assert.equal(shown(state), 1)
  end,

  widget_count_and_memory_are_bounded = function()
    local state, parser = pane(80, 24)
    for index = 1, 100 do parser:feed(seq("a=place;type=progress;label=n" .. index .. ";value=1")) end
    Assert.equal(#state.widgets.list, Widgets.maximum)
    state:scroll_history(1000)
    Assert.equal(line(state, 0), "n1: 1%")
    Assert.equal(state:visible_row(0).cells[0].flags, 0) -- it reads as text now
    state:scroll_history(-1000)
    state, parser = pane(240, 24)
    state.cell_width, state.cell_height = 60, 120
    for _ = 1, 6 do parser:feed("\27[H" .. seq("a=place;type=line;cols=240;rows=24;cursor=stay")) end
    frame(state)
    for _, entry in ipairs(drawn) do Assert.truthy(entry.widget.picture.bytes <= Widgets.maximum_widget_bytes) end
  end,

  widget_is_drawn_again_only_when_it_changes = function()
    local state, parser = pane()
    parser:feed(seq("id=b;type=progress;value=1"))
    Assert.equal(shown(state), 1)
    Assert.equal(#drawn, 1)
    parser:feed("text")
    frame(state)
    Assert.equal(#drawn, 0)
    for value = 1, 50 do parser:feed(seq("a=update;id=b;value=" .. value)) end
    frame(state)
    Assert.equal(#drawn, 1)
  end,

  widgets_can_be_turned_off = function()
    local state, parser = pane(60, 8, { widgets = false })
    parser:feed(seq("type=progress;value=1") .. seq("?") .. "text")
    Assert.equal(state.widgets, nil)
    Assert.equal(line(state, 0), "text")
    Assert.equal(#state:pop_responses(), 0)
    state:configure_widgets(true)
    parser:feed(seq("?"))
    Assert.equal(state:pop_responses()[1], "\27[?5494:1n")
  end,

  widget_button_answers_the_program_that_drew_it = function()
    local state, parser, host = pane()
    parser:feed(seq("id=q;type=buttons;label=Go?;items=Yes,No;ref=7"))
    Assert.equal(line(state, 0), "Go? [ Yes ] [ No ]")
    Assert.equal(Widgets.pointer(state, event("motion", 5, 0)), false)
    Assert.equal(state.widgets.hover.index, 1)
    Assert.equal(click(state, 14, 0), true)
    Assert.equal(host.sent[1], "\27[?5494:7:2n")
    Widgets.pointer(state, event("button", 5, 0, "press")) -- let go elsewhere
    Widgets.pointer(state, event("button", 30, 3, "release"))
    Assert.equal(#host.sent, 1)
    Assert.equal(click(state, 30, 3), false)
    parser:feed(seq("a=update;id=q;done=2"))
    Assert.equal(line(state, 0), "Go? [ Yes ] [✓No ]")
    Assert.equal(click(state, 14, 0), false)
    Assert.equal(#host.sent, 1)
  end,

  widget_button_is_inert_without_its_program = function()
    local cases = {
      function(host) host.group = 41 end,
      function(host) host.keys = false end,
      function(host) host.alive[40] = false; host.group = 41 end,
      function(_, parser) parser:feed("\27]133;A\7") end,
      function(_, parser) parser:feed("\27[?2004h") end,
      function(host) host.group = nil end,
    }
    for index, change in ipairs(cases) do
      local state, parser, host = pane()
      parser:feed(seq("id=q;type=buttons;items=Yes,No"))
      frame(state)
      Assert.equal(drawn[1].look.live, true)
      change(host, parser)
      Assert.equal(click(state, 1, 0), false)
      Assert.equal(#host.sent, 0, "sent in case " .. index)
      frame(state)
      Assert.equal(drawn[1].look.live, false)
      Assert.equal(drawn[1].look.hover, 0)
    end
  end,

  widget_button_never_answers_a_shell_at_its_prompt = function()
    local state, parser, host = pane()
    host.group = 1
    parser:feed(seq("type=buttons;items=Yes"))
    Assert.equal(click(state, 1, 0), false)
    parser:feed("\27]133;A\7$ \27]133;B\7run\r\n\27]133;C\7" .. seq("type=buttons;items=Yes"))
    local row = state.cursor.row - 1
    Assert.equal(click(state, 1, row), true)
    parser:feed("\27]133;D;0\7\27]133;A\7$ ")
    Assert.equal(click(state, 1, row), false)
    Assert.equal(#host.sent, 1)
  end,

  widget_sequences_mixed_with_anything_keep_the_state_sound = function()
    local seed = 7
    local function random(limit) seed = (seed * 1103515245 + 12345) % 2147483648; return math.floor(seed / 65536) % limit end
    local kinds = { "progress;value=5", "line;values=1,2;rows=3", "card;items=a,b,c,d", "buttons;items=Yes,No,Maybe later", "ring;value=3" }
    for _ = 1, 25 do
      local state, parser = pane(30, 8, { scrollback_limit = 12 })
      for _ = 1, 150 do
        local step = random(12)
        if step < 4 then parser:feed(seq("a=" .. (random(2) == 0 and "place" or "show") .. ";id=w" .. random(4) .. ";type=" .. kinds[random(#kinds) + 1] .. (random(2) == 0 and ";cursor=stay" or "")))
        elseif step == 4 then parser:feed(seq("a=append;id=w" .. random(4) .. ";values=" .. random(50)))
        elseif step == 5 then parser:feed(seq("a=remove;id=w" .. random(4)))
        elseif step == 6 then parser:feed(("\27[%d;%dH"):format(random(8) + 1, random(30) + 1) .. ({ "\27[K", "\27[2L", "\27[3P", "\27[J", "\27[4@", "宽" })[random(6) + 1])
        elseif step == 7 then state:resize(random(40) + 4, random(10) + 2)
        elseif step == 8 then parser:feed(random(2) == 0 and "\27[?1049h" or "\27[?1049l")
        elseif step == 9 then state:scroll_history(random(9) - 4)
        elseif step == 10 then Widgets.pointer(state, event(random(2) == 0 and "motion" or "button", random(state.columns), random(state.rows), "press"))
        else parser:feed("text and more\r\n") end
        if random(3) == 0 then shown(state) end
        for _, placement in ipairs(state.kitty_placements.placements) do
          Assert.truthy(placement.column + placement.columns <= state.columns, "a widget is wider than the pane")
        end
      end
      shown(state)
      Assert.truthy(not state.widgets or #state.widgets.list <= #state.kitty_placements.placements)
    end
  end,

  widget_command_reads_its_arguments = function()
    local Cli = require("kiwi.app.widget_cli")
    local function fields(...)
      local list = {}
      for _, field in ipairs((Cli.fields(Cli.parse({ "widget", ... })))) do list[#list + 1] = field[1] .. "=" .. field[2] end
      return table.concat(list, ";")
    end
    Assert.equal(fields("progress", "3/12", "--label", "a;b"), "type=progress;label=a%3Bb;value=3;max=12")
    Assert.equal(fields("ring", "42%"), "type=ring;value=42")
    Assert.equal(fields("card", "a,b", "c"), "type=card;items=a%2Cb,c")
    for _, bad in ipairs({ { "progress", "x" }, { "card", "a" }, { "buttons" }, { "line", "1", "--cols", "0" }, { "line", "--nope", "1" }, { "ring", "1", "--color", "red;a=remove" } }) do
      Assert.equal(pcall(fields, unpack(bad)), false, table.concat(bad, " "))
    end
    local parse = Cli.reader()
    Assert.equal(table.concat(parse("1 2\n3"), " "), "1 2")
    Assert.equal(table.concat(parse("4,x 5\n"), " "), "34 5")
    Assert.equal(#parse(nil), 0)
  end,

  widget_command_knows_which_terminals_draw = function()
    local Cli = require("kiwi.app.widget_cli")
    local function draws(environment) return Cli.draws(function(name) return environment[name] end, function() return "asked" end) end
    Assert.equal(draws({ TERM_PROGRAM = "Kiwi", KIWI_WIDGETS = "1" }), true)
    Assert.equal(draws({ TERM_PROGRAM = "Kiwi", KIWI_WIDGETS = "0" }), false)
    Assert.equal(draws({ TERM_PROGRAM = "vscode", KIWI_WIDGETS = "1" }), false)
    Assert.equal(draws({ TERM_PROGRAM = "Kiwi", KIWI_WIDGETS = "1", TMUX = "x" }), false)
    Assert.equal(draws({}), "asked")
  end,
}
