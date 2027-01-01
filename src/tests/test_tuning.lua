local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Peek = require("kiwi.app.peek")
local PreparedFrame = require("kiwi.renderer.prepared_frame")
local Rewind = require("kiwi.terminal.rewind")
local SelectionPointer = require("kiwi.input.selection_pointer")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")
local Tuning = require("kiwi.tuning")
local Wheel = require("kiwi.input.scrollback_wheel")

-- Runs with these lines applied, and puts the defaults back.
local function with(text, run)
  Tuning.apply(Config.parse(text, "test"))
  local ok, reason = xpcall(run, debug.traceback)
  Tuning.apply(Config.parse("", "test"))
  if not ok then error(reason, 0) end
end

local function word(state, column)
  local first, last = state:selection_unit("word", 0, column)
  return first.column .. "-" .. last.column
end

return {
  tuning_defaults_are_what_kiwi_did_before = function()
    local defaults = Config.parse("", "test")
    Assert.equal(table.concat({ defaults.cursor_blink_interval, defaults.mouse_scroll_multiplier, defaults.peek_delay, defaults.pin_delay, defaults.key_sequence_timeout, defaults.inbox_after,
      defaults.inbox_width, defaults.menu_bar_after, defaults.keep_awake_quiet_minutes, defaults.undo_close_count, defaults.rewind_pause, defaults.search_all_length, defaults.command_map_show,
      defaults.word_separators }, " "), "0.5 1 0.25 0.3 1 10 272 2 10 8 3 20 all paths")
    for name in pairs({ files = 1, images = 1, colors = 1, commits = 1 }) do Assert.equal(defaults.peek_show[name], true) end
  end,

  tuning_refuses_values_out_of_range_and_says_what_it_takes = function()
    for line, said in pairs({ ["cursor-blink-interval = 0"] = "0.1 to 2", ["mouse-scroll-multiplier = nan"] = "0.1 to 10", ["peek-show = files, sounds"] = "files, images, colors and commits",
      ["command-map-show = some"] = "all or failed", ["word-separators = a-"] = "without letters and digits", ["inbox-width = 100"] = "out-of-range" }) do
      local ok, reason = pcall(Config.parse, line, "test")
      Assert.equal(ok, false); Assert.truthy(reason:find(said, 1, true), line .. ": " .. reason)
    end
  end,

  tuning_says_what_ends_a_word = function()
    local terminal = Terminal.new({ columns = 60, rows = 2 })
    local state = Terminal.state(terminal)
    terminal:write("see src/a-b.lua:12 https://x.dev/a?b=1 user@host über·uns")
    Assert.equal(word(state, 6), "4-15"); Assert.equal(word(state, 22), "19-38")
    with("word-separators = words", function()
      Assert.equal(word(state, 5), "4-7"); Assert.equal(word(state, 8), "8-9"); Assert.equal(word(state, 20), "19-24")
      Assert.equal(word(state, 40), "39-43"); Assert.equal(word(state, 50), "49-57") -- other alphabets stay words
    end)
    with('word-separators = "·@"', function()
      Assert.equal(word(state, 40), "39-43"); Assert.equal(word(state, 50), "49-53"); Assert.equal(word(state, 6), "4-18") -- the colon no longer ends one
    end)
    Assert.equal(word(state, 6), "4-15")
    terminal:close()
  end,

  tuning_blinks_evenly_and_starts_over_where_the_cursor_moves = function()
    local frame, cursor = setmetatable({}, { __index = PreparedFrame }), { blink = true, column = 3, row = 1 }
    local function shown(from, to) -- drawn when it asks to be
      local text, time = {}, from
      while time < to do
        local dark, wait = frame:blink(cursor, time)
        Assert.truthy(wait > 0 and wait <= Tuning.cursor_blink_interval + 1e-6, wait)
        text[#text + 1], time = dark and "_" or "#", time + wait
      end
      return table.concat(text)
    end
    Assert.equal(shown(100.3, 105.2), "#_#_#_#_#_")
    Assert.equal(frame:blink(cursor, 100.3 + 0.7), true)
    cursor.column = 4; Assert.equal(frame:blink(cursor, 101.01), false); Assert.equal(frame:blink(cursor, 101.4), false); Assert.equal(frame:blink(cursor, 101.6), true)
    cursor.column = 5; with("cursor-blink-interval = 1.2", function() Assert.equal(shown(200, 204.7), "#_#_") end)
    cursor.blink = false; Assert.equal(frame:blink(cursor, 300.6), false)
  end,

  tuning_scales_the_wheel_but_nothing_else = function()
    local event = { kind = "wheel", delta = 2, precise_points = -10, horizontal_delta = 1 }
    Wheel.scale(event); Assert.equal(event.delta, 2)
    with("mouse-scroll-multiplier = 2.5", function()
      Wheel.scale(event); Assert.equal(event.delta, 5); Assert.equal(event.precise_points, -25); Assert.equal(event.horizontal_delta, 2.5)
      local press = { kind = "button", delta = 1 }; Wheel.scale(press); Assert.equal(press.delta, 1)
    end)
  end,

  tuning_double_clicks_as_fast_as_macos_says = function()
    local function count(gap, fast)
      local pointer = SelectionPointer.new()
      pointer:next_click({ time = 1, x = 0, y = 0, double_click = fast })
      return pointer:next_click({ time = 1 + gap, x = 0, y = 0, double_click = fast })
    end
    Assert.equal(count(0.7, 0.9), 2); Assert.equal(count(0.3, 0.2), 1); Assert.equal(count(0.35), 2); Assert.equal(count(0.45), 1)
  end,

  tuning_picks_what_peek_shows = function()
    local function found() return { paths = { { path = "a.PNG" }, { path = "b.lua" } }, hash = "abc1234" } end
    Assert.equal(#Peek.wanted(found()).paths, 2)
    with("peek-show = images", function() local left = Peek.wanted(found()); Assert.equal(#left.paths, 1); Assert.equal(left.paths[1].path, "a.PNG"); Assert.equal(left.hash, nil); Assert.equal(Peek.wanted({ color = {} }), nil) end)
    with("peek-show = none", function() Assert.equal(Peek.wanted(found()), nil) end)
  end,

  tuning_marks_only_failures_on_the_command_map = function()
    local now = 1
    local terminal = Terminal.new({ columns = 20, rows = 10, state_options = { command_regions = { clock = function() now = now + 1; return now end } } })
    for index, status in ipairs({ 0, 1, 0 }) do terminal:write(("\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=c%d\7\r\n\27]133;D;%d\7"):format(index, status)) end
    Assert.equal(#Status.marks(Terminal.state(terminal), 400), 3)
    with("command-map-show = failed", function() local marks = Status.marks(Terminal.state(terminal), 400); Assert.equal(#marks, 1); Assert.equal(marks[1].kind, "failed") end)
    terminal:close()
  end,

  tuning_changes_how_rewind_counts_pauses_from_then_on = function()
    local now = 100
    local terminal = Terminal.new({ columns = 20, rows = 3, rewind_memory = 1e6, rewind_clock = function() return now end })
    local function after(seconds, text) now = now + seconds; terminal:write(text); return terminal.rewind.activity end
    after(0, "a"); local first = after(60, "b"); Assert.near(first, 3, 1e-6)
    with("rewind-pause = 0", function()
      local second = after(1, "c"); Assert.near(after(60, "d") - second, 60, 1e-6)
    end)
    local third = after(1, "e"); Assert.near(after(60, "f") - third, 3, 1e-6)
    local rewind, last = terminal.rewind, -1
    for _, segment in ipairs(rewind.segments) do for event = 0, segment.count do -- the same again when read back
      local _, activity = rewind:describe({ segment = segment, event = event }); Assert.truthy(activity >= last, activity); last = activity
    end end
    Assert.near(last, rewind.activity, 1e-3)
    terminal:close()
  end,
}
