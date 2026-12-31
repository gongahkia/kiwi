local Assert = require("tests.assert")
local Rewind = require("kiwi.app.rewind")
local Terminal = require("kiwi.session.terminal")

local keys = { press = 1, release = 0, repeat_action = 2, key_escape = 256, key_left = 263, key_right = 262, key_home = 268, key_end = 269,
  mod_alt = 4, mod_super = 8, mod_control = 2, mod_shift = 1 }

local function text(state, row)
  local glyphs = {}
  for column = 0, state.columns - 1 do glyphs[#glyphs + 1] = state.active_screen.rows[row].cells[column].glyph end
  return (table.concat(glyphs):gsub(" +$", ""))
end

local function pane(options)
  options = options or {}
  local clock, shown = { now = 1000 }, { fonts = 0, renderers = 0 }
  local terminal = Terminal.new({ columns = options.columns or 30, rows = 8, rewind_memory = 1024 * 1024, rewind_clock = function() return clock.now end })
  local function write(bytes, after) clock.now = clock.now + (after or 0); terminal:write(bytes) end
  local window = {
    rewind_height = function(width) return width >= 230 and (width >= 560 and 50 or 80) or 0 end,
    place_rewind = function(_, x, y, width, height) shown.place = { x = x, y = y, width = width, height = height } end,
    update_rewind = function(_, position, playing, speed, headline, detail)
      shown.position, shown.playing, shown.speed, shown.headline, shown.detail = position, playing, speed, headline, detail
    end,
    mark_rewind = function(_, marks) shown.marks = marks end,
    tick_rewind = function(_, ticks) shown.ticks = ticks end,
    hide_rewind = function(_, animated) shown.hidden = animated and "slid" or "gone" end,
  }
  local function open()
    return Rewind.open({ window = window, recording = terminal.rewind, state = terminal:state(), parser = terminal:parser(),
      new_font = function(pixels)
        shown.fonts = shown.fonts + 1
        return { pixels = pixels, cell_width = math.floor(pixels * 0.6), cell_height = math.ceil(pixels * 1.3), destroy = function() shown.fonts = shown.fonts - 1 end }
      end,
      new_renderer = function()
        shown.renderers = shown.renderers + 1
        return { invalidate = function() shown.drawn = true end, destroy = function() shown.renderers = shown.renderers - 1 end }
      end })
  end
  local function command(name, status, seconds)
    write("\27]133;A\7$ \27]133;B\7", 1); write(name, 0.5); write("\r\n\27]133;C\7", 0.5); write("out of " .. name .. "\r\n", seconds); write("\27]133;D;" .. status .. "\7", 0)
  end
  return { terminal = terminal, write = write, clock = clock, shown = shown, open = open, command = command }
end

local rectangle = { x = 0, y = 0, width = 800, height = 600 }

return {
  ["ages read naturally"] = function()
    for _, case in ipairs({ { 0.2, "1 second" }, { 12, "12 seconds" }, { 60, "1 minute" }, { 150, "2 minutes" }, { 3600, "1 hour" }, { 3900, "1 hour 5 minutes" },
      { 30000, "8 hours" }, { 200000, "2 days" } }) do Assert.equal(Rewind.age(case[1]), case[2]) end
  end,
  ["the pane shows its past while the program goes on"] = function()
    local test = pane()
    test.command("true", 0, 2); test.command("false", 1, 2); test.write("$ ", 130)
    local view = assert(test.open())
    assert(view:place(rectangle, rectangle, 1, 20, function() end))
    view:update()
    local shown = test.shown
    Assert.equal(shown.headline, "Now"); Assert.equal(shown.position, 1)
    Assert.equal(#shown.marks, 2); Assert.equal(shown.marks[2].kind, "failed"); Assert.truthy(shown.marks[2].label:find("^false\nExit 1 at %d+:%d+:%d+$"))
    Assert.equal(shown.ticks[1].label, "now")
    view:key(keys.key_left, keys.press, keys.mod_alt, keys); view:update()
    Assert.equal(shown.headline, "Viewing 2 minutes ago"); Assert.truthy(shown.detail:find("exit 1 · after false", 1, true), shown.detail)
    Assert.truthy(shown.position < 0.9 and shown.position > 0.4)
    view:key(keys.key_left, keys.press, keys.mod_alt, keys); view:update()
    Assert.equal(text(view.state, 1), "out of true"); Assert.equal(text(view.state, 2), "")
    test.write("still running", 1)
    Assert.equal(text(view.state, 2), "", "new output does not disturb the past")
    Assert.equal(text(test.terminal:state(), 4), "$ still running", "and reaches the live screen")
    view:key(keys.key_right, keys.press, keys.mod_alt, keys); view:update()
    Assert.equal(text(view.state, 3), "out of false")
    view:key(keys.key_end, keys.press, 0, keys); view:update()
    Assert.equal(text(view.state, 4), "$ still running")
    test.write("!", 1); view:update()
    Assert.equal(text(view.state, 4), "$ still running!", "now follows the program")
    Assert.equal(view:key(keys.key_escape, keys.press, 0, keys), "close")
    Assert.equal(view:act("now", 0), "close")
    view:close()
    Assert.equal(shown.hidden, "slid"); Assert.equal(shown.fonts, 0); Assert.equal(shown.renderers, 0)
    test.terminal:close()
  end,
  ["dragging finds any moment and holds the scale still"] = function()
    local test = pane()
    for index = 1, 20 do test.write("\27[2J\27[Hscreen " .. index, 1) end
    local view = assert(test.open())
    assert(view:place(rectangle, rectangle, 1, 20, function() end))
    view:act("scrub", 0.5); view:update()
    Assert.equal(text(view.state, 0), "screen 10")
    test.write("\27[2J\27[Hscreen 21", 3)
    view:act("scrub", 0.5); view:update()
    Assert.equal(text(view.state, 0), "screen 10", "output during a drag does not move it")
    Assert.near(test.shown.position, 0.5, 0.001)
    view:act("release", 0.5); view:update()
    Assert.truthy(test.shown.position < 0.5)
    view:key(keys.key_right, keys.press, 0, keys); view:update()
    Assert.equal(text(view.state, 0), "screen 11")
    view:scroll(Rewind.scroll_points * 3); view:update()
    Assert.equal(text(view.state, 0), "screen 8")
    view:act("scrub", 1); view:update()
    Assert.equal(text(view.state, 0), "screen 21")
    view:act("scrub", 0); view:update()
    Assert.equal(text(view.state, 0), "screen 1")
    view:key(keys.key_left, keys.press, 0, keys); view:update() -- already at the start
    view:close(); test.terminal:close()
  end,
  ["it plays, pauses and catches up with now"] = function()
    local test = pane()
    for index = 1, 10 do test.write("\27[2J\27[Hscreen " .. index, 1) end
    local view = assert(test.open())
    assert(view:place(rectangle, rectangle, 1, 20, function() end))
    view:text(" "); view:update()
    Assert.equal(test.shown.playing, true); Assert.equal(text(view.state, 0), "screen 1")
    test.clock.now = test.clock.now + 3.5; view:update()
    Assert.equal(text(view.state, 0), "screen 4")
    Assert.truthy(view:wait() <= Rewind.frame)
    view:act("speed", 0); view:update()
    Assert.equal(test.shown.speed, 4)
    test.clock.now = test.clock.now + 1; view:update()
    Assert.equal(text(view.state, 0), "screen 8")
    view:text(" "); view:update()
    Assert.equal(test.shown.playing, false)
    test.clock.now = test.clock.now + 5; view:update()
    Assert.equal(text(view.state, 0), "screen 8")
    view:text(" "); test.clock.now = test.clock.now + 5; view:update()
    Assert.equal(test.shown.headline, "Now"); Assert.equal(test.shown.playing, false)
    view:close(); test.terminal:close()
  end,
  ["typing says how to leave, and resting asks for no work"] = function()
    local test = pane()
    test.write("one", 1); test.write(" two", 1)
    local view = assert(test.open())
    assert(view:place(rectangle, rectangle, 1, 20, function() end))
    view:step(-1); view:update()
    view:text("ls"); view:update()
    Assert.equal(test.shown.headline, "Press Esc to go back to now")
    test.clock.now = test.clock.now + 2; view:update()
    Assert.truthy(test.shown.headline:find("^Viewing"))
    Assert.truthy(view:wait() > 0.5, "it sleeps between label changes")
    Assert.equal(#test.terminal:pop_responses(), 0)
    view:close(); test.terminal:close()
  end,
  ["the whole past screen fits above the timeline at any size"] = function()
    local test = pane({ columns = 100 })
    test.write("wide", 1); test.terminal:resize(30, 8); test.write("narrow", 5); test.write(" now", 5)
    local view = assert(test.open())
    local area = { x = 10, y = 10, width = 30 * 12, height = 8 * 26 }
    assert(view:place(area, area, 1, 20, function() end))
    local entry = view:entry()
    Assert.truthy(entry.viewport.y + entry.viewport.height <= 10 + 8 * 26 - 80)
    view:key(keys.key_home, keys.press, 0, keys); view:update()
    entry = view:entry()
    Assert.equal(entry.model.columns, 100)
    Assert.truthy(entry.viewport.width <= area.width and entry.viewport.x >= 10)
    for _, name in ipairs({ "x", "y", "width", "height" }) do Assert.equal(entry.viewport[name] % 1, 0) end
    Assert.equal(test.shown.fonts, 1); Assert.equal(test.shown.renderers, 1)
    local event = { x = entry.viewport.x - area.x + view.font.cell_width * 50.5, y = view.font.cell_height * 2.5 }
    view:map_pointer(event, area, { cell_width = 12, cell_height = 26 })
    Assert.equal(math.floor(event.x / 12), 50); Assert.equal(math.floor(event.y / 26), 2)
    local placed, reason = view:place({ x = 0, y = 0, width = 100, height = 600 }, area, 1, 20)
    Assert.equal(placed, nil); Assert.equal(reason, "this pane is too small to rewind")
    view:close(); test.terminal:close()
  end,
  ["what is selected or searched for is in the past"] = function()
    local test = pane()
    test.write("\27[2J\27[Halpha beta", 1); test.write("\27[2J\27[Hgamma beta", 1); test.write("\27[2J\27[Hgone", 1)
    local view = assert(test.open())
    assert(view:place(rectangle, rectangle, 1, 20, function() end))
    view:step(-1); view:update()
    view.state:search_begin("forward"); view.state:search_append("beta"); view.state:search_submit(); view:update()
    Assert.equal(view.state:search_view().match_count, 1)
    view:step(-1); view:update()
    Assert.equal(text(view.state, 0), "alpha beta")
    Assert.equal(view.state:search_view().query, "beta"); Assert.equal(view.state:search_view().match_count, 1)
    view.state:select_all()
    Assert.truthy(view.state:selection_text(4096):find("alpha beta", 1, true))
    Assert.equal(test.terminal:state():selection_view().active, false)
    view:close(); test.terminal:close()
  end,
  ["mouse and key modes of the past do not come back with it"] = function()
    local test = pane()
    test.write("\27[?1049h\27[?1002h\27[?1006h\27[?1004h\27[>1u\27[?2026heditor", 1); test.write("\27[?2026l", 0.03); test.write("more", 1)
    local view = assert(test.open())
    view:step(-1); view:update()
    Assert.equal(view.state.modes.mouse_tracking, "none"); Assert.equal(view.state.modes.synchronized_output, false); Assert.equal(view.state.modes.keyboard_flags, 0)
    Assert.equal(test.terminal:state().modes.mouse_tracking ~= "none", true)
    view:close(); test.terminal:close()
  end,
  ["a pane that keeps nothing says so"] = function()
    local terminal = Terminal.new({ columns = 10, rows = 2 })
    local view, reason = Rewind.open({ recording = terminal.rewind, state = terminal:state(), parser = terminal:parser() })
    Assert.equal(view, nil); Assert.truthy(reason:find("rewind%-memory"))
    terminal:set_rewind(1024)
    view, reason = Rewind.open({ recording = terminal.rewind, state = terminal:state(), parser = terminal:parser() })
    Assert.equal(view, nil); Assert.equal(reason, "nothing to rewind to yet")
    terminal:close()
  end,
}
