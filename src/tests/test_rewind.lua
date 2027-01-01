local Assert = require("tests.assert")
local Attributes = require("kiwi.terminal.attributes")
local Base64 = require("kiwi.terminal.base64")
local Rewind = require("kiwi.terminal.rewind")
local Terminal = require("kiwi.session.terminal")

local cell_fields = { "glyph", "fg", "bg", "fg_slot", "bg_slot", "flags", "width", "underline_style", "underline_color",
  "underline_slot", "continuation", "anchor_column", "display_text" }
local mode_fields = { "autowrap", "origin", "left_right_margin", "insert", "newline", "cursor_visible", "cursor_style", "cursor_blink",
  "reverse_video", "reverse_wrap", "synchronized_output", "mouse_tracking", "bracketed_paste" }

-- Everything a person could see, and everything that decides what later output does.
local function signature(state)
  local out = { state.columns, state.rows, state.active_screen == state.primary and "primary" or "alternate", state.cursor_color,
    state.colors.foreground, state.colors.background, state.character_sets.g0, state.character_sets.g1, state.character_sets.gl, tostring(state.last_print_codepoint) }
  local function add(value) out[#out + 1] = tostring(value) end
  for _, field in ipairs(mode_fields) do add(state.modes[field]) end
  for column = 0, state.columns - 1 do if state.tab_stops[column] then add(column) end end
  for index = 0, 255 do if state.colors.indexed_overrides[index] then add(index .. "=" .. state.colors.indexed_overrides[index]) end end
  for _, screen in ipairs({ state.primary, state.alternate }) do
    local cursor, saved = screen.cursor, screen.saved_cursor
    for _, value in ipairs({ cursor.column, cursor.row, tostring(cursor.visible), tostring(cursor.pending_wrap), saved.column, saved.row,
      screen.top_margin, screen.bottom_margin, screen.left_margin, screen.right_margin, tostring(screen.hyperlink_id ~= nil) }) do add(value) end
    for _, attributes in ipairs({ screen.attributes, saved.attributes or Attributes.default() }) do
      local resolved = { Attributes.resolve(attributes, state.colors) }
      for index = 1, 8 do add(resolved[index]) end
    end
    for row = 0, state.rows - 1 do
      add(screen.rows[row].wrapped)
      for column = 0, state.columns - 1 do
        local cell = screen.rows[row].cells[column]
        for _, field in ipairs(cell_fields) do add(cell[field]) end
        add(cell.hyperlink_id ~= nil)
        add(cell.codepoints and not cell.continuation and table.concat(cell.codepoints, ",") or "-")
      end
    end
  end
  return table.concat(out, "\1")
end

local function first_difference(left, right)
  local a, b, index = left:gmatch("[^\1]*"), right:gmatch("[^\1]*"), 0
  while true do
    local x, y = a(), b()
    index = index + 1
    if x ~= y or x == nil then return ("field %d: %s, expected %s"):format(index, tostring(x), tostring(y)) end
  end
end

local function text(state, row)
  local glyphs = {}
  for column = 0, state.columns - 1 do glyphs[#glyphs + 1] = state.active_screen.rows[row].cells[column].glyph end
  return (table.concat(glyphs):gsub(" +$", ""))
end

local function recorded(options)
  options = options or {}
  local clock = { now = 100 }
  local terminal = Terminal.new({ columns = options.columns or 20, rows = options.rows or 6, rewind_memory = options.memory or 4 * 1024 * 1024,
    rewind_clock = function() return clock.now end, state_options = options.state_options })
  local function write(bytes, after) clock.now = clock.now + (after or 0); terminal:write(bytes) end
  return terminal, terminal.rewind, write, clock, terminal:state()
end

local function generator(seed)
  local value = seed % 2147483646 + 1
  local function random(limit) value = value * 48271 % 2147483647; return value % limit end
  local pixel = Base64.encode(string.rep("\1\2\3\255", 4))
  local words = { "hello ", "a", "wide 日本 ", "e\204\129", "\204\129", "👩\226\128\141", "💻", "┌─┐", "tail\r\n", "\r\n", "\n", "\r", "\t", "\b" }
  local function csi(final, count, limit)
    local values = {}
    for index = 1, random(count + 1) do values[index] = random(limit) end
    return "\27[" .. table.concat(values, ";") .. final
  end
  local makers = {
    function() return words[random(#words) + 1] end, function() return words[random(#words) + 1] end,
    function() return string.rep(string.char(33 + random(90)), random(40)) end,
    function() return csi(("ABCDEFGHIJKLMPSTXZ@bdfg`ae"):sub(random(26) + 1):sub(1, 1), 2, 12) end,
    function() return csi("m", 4, 110) end,
    function() return ("\27[38;2;%d;%d;%dm\27[4:%d;58;5;%dm"):format(random(256), random(256), random(256), random(6), random(256)) end,
    function() return csi("r", 2, 8) end,
    function() return "\27[?" .. ({ 1, 5, 6, 7, 25, 45, 47, 69, 1000, 1047, 1048, 1049, 2004, 2026 })[random(14) + 1] .. (random(2) == 0 and "h" or "l") end,
    function() return "\27[" .. (random(2) == 0 and "4h" or "4l") end,
    function() return ({ "\0277", "\0278", "\27D", "\27E", "\27M", "\27H", "\27(0", "\27(B", "\27)0", "\14", "\15", "\27[!p", "\27#8", "\27[3 q" })[random(14) + 1] end,
    function() return ("\27]4;%d;rgb:%02x/00/80\7"):format(random(16), random(256)) end,
    function() return ({ "\27]10;#112233\7", "\27]11;#445566\7", "\27]12;#778899\7", "\27]110\7", "\27]111\7", "\27]104\7" })[random(6) + 1] end,
    function() return ({ "\27]8;;https://example.com\7", "\27]8;;\7" })[random(2) + 1] end,
    function() return ({ "\27]133;A\7", "\27]133;B\7", "\27]133;C\7", "\27]133;D;1\7" })[random(4) + 1] end,
    function() return ("\27_Ga=T,f=32,s=2,v=2,i=%d,c=%d,r=%d%s;%s\27\\"):format(random(9) + 1, random(5) + 1, random(5) + 1, random(3) == 0 and ",C=1" or "", pixel) end,
    function() return "\27_Ga=p,i=" .. random(9) + 1 .. ",c=2,r=3;\27\\" end,
    function() return ({ "\27_Gbroken\27x", "\27_Ga=d\27\\", "\27P$qm\27\\", "\27^ignored\27\\", "\195", "\226\130", "\27[c", "\27[6n" })[random(8) + 1] end,
    function() return random(20) == 0 and "\27c" or "" end,
    function()
      local kind = ({ "progress", "ring", "spark", "line", "card", "buttons" })[random(6) + 1]
      return ("\27]5494;type=%s;id=w%d;label=W%d;value=%d;items=a,b%s;cols=%d;rows=%d\27\\"):format(kind, random(3), random(9), random(100), random(3) == 0 and ";cursor=stay" or "", random(12) + 4, random(3) + 1)
    end,
    function() return ("\27]5494;a=%s;id=w%d;value=%d;values=%d,%d\27\\"):format(({ "update", "append", "remove" })[random(3) + 1], random(3), random(100), random(9), random(9)) end,
  }
  return random, function() return makers[random(#makers) + 1]() end
end

local tests = {
  ["compression gets buffers that Intel's aligned instructions accept"] = function()
    local ffi, Snapshot = require("ffi"), require("kiwi.terminal.screen_snapshot")
    local text = ("the same line again "):rep(200)
    local packed = Snapshot.pack(ffi.cast("const uint8_t *", text), #text)
    Assert.truthy(packed.compressed)
    Assert.equal(ffi.string(Snapshot.unpack(packed), #text), text)
    local buffers = Snapshot.buffers()
    Assert.equal(#buffers, 3)
    for _, buffer in ipairs(buffers) do Assert.equal(tonumber(ffi.cast("uintptr_t", buffer) % 16), 0) end
    Snapshot.release(packed)
  end,
  ["any moment is rebuilt exactly as it was recorded live"] = function()
    for seed = tonumber(os.getenv("KIWI_REWIND_FROM")) or 1, tonumber(os.getenv("KIWI_REWIND_SEEDS")) or 8 do
      local terminal, rewind, write, clock, state = recorded({ memory = seed % 3 == 0 and 96 * 1024 or nil, state_options = { cell_width = 8, cell_height = 16 } })
      local segment_bytes, resize_seconds, frame_seconds, flood_seconds = Rewind.segment_bytes, Rewind.resize_seconds, Rewind.frame_seconds, Rewind.flood_seconds
      Rewind.segment_bytes, Rewind.resize_seconds, Rewind.frame_seconds, Rewind.flood_seconds = 300 + seed % 24 * 97, 0, 0, 0 -- many snapshots, at every kind of moment
      local random, piece = generator(seed)
      local moments, seen = {}, {}
      for _ = 1, 400 do
        local parts = {}
        for index = 1, random(5) + 1 do parts[index] = piece() end
        local bytes = table.concat(parts)
        if random(4) == 0 then bytes = bytes:sub(1, random(#bytes + 1)) end -- output splits anywhere
        clock.now = clock.now + ({ 0, 0.001, 0.004, 0.03, 0.2, 9 })[random(6) + 1]
        if random(40) == 0 then terminal:resize(random(30) + 1, random(8) + 1) end
        if #bytes > 0 then terminal:write(bytes) else rewind:settle(state, terminal:parser()) end
        terminal:pop_responses(); terminal:pop_effects()
        moments[#moments + 1] = clock.now
        seen[clock.now] = not rewind.pending and not rewind.flooding and signature(terminal:state()) or nil -- a resize inside a sequence shows once it ends
      end
      Rewind.segment_bytes, Rewind.resize_seconds, Rewind.frame_seconds, Rewind.flood_seconds = segment_bytes, resize_seconds, frame_seconds, flood_seconds
      write("\24x", 9) -- end any sequence
      Assert.truthy(rewind.last > 1, "seed " .. seed .. " took " .. rewind.last .. " snapshots")
      local oldest = rewind:describe(rewind:oldest())
      local checked = 0
      for _ = 1, 150 do
        local index = random(#moments) + 1
        local at, following = moments[index], clock.now
        for later = index + 1, #moments do if moments[later] > at then following = moments[later]; break end end
        if at > oldest and seen[at] then
          -- any time until the next output shows the same screen
          local position = rewind:locate(at + 1e-4 + (following - at - 2e-4) * random(1000) / 1000, "time")
          local actual = signature(rewind:seek(position, state.colors))
          checked = checked + 1
          if actual ~= seen[at] then
            error(("seed %d, segment %d, event %d of %d: %s"):format(seed, position.segment.number, position.event, position.segment.count, first_difference(actual, seen[at])))
          end
        end
      end
      Assert.truthy(checked > 20, "seed " .. seed .. " compared " .. checked)
      Assert.equal(signature(rewind:seek(rewind:newest(), state.colors)), signature(state), "the newest moment is now")
      terminal:close()
      Assert.equal(rewind:bytes(), 0)
    end
  end,
  ["rebuilding the past answers and changes nothing"] = function()
    local path = os.tmpname()
    local file = assert(io.open(path, "wb")); file:write(string.rep("\1\2\3\255", 4)); file:close()
    local effects = 0
    local terminal, rewind, write, _, state = recorded({ state_options = { osc52_write = true, osc52_read = true, cell_width = 8, cell_height = 16, kitty_file_transfer = true } })
    write("\27[c\27[6n\27]52;c;" .. Base64.encode("secret") .. "\7\27]52;c;?\7\27]0;title\7\27]9;note\7\27]777;notify;a;b\7\7\27]10;?\7\27[?2031h", 1)
    write("\27_Ga=T,f=32,s=2,v=2,i=1,t=t;" .. Base64.encode(path) .. "\27\\", 1)
    write("done", 1)
    terminal:pop_responses(); terminal:pop_effects()
    file = assert(io.open(path, "wb")); file:write(string.rep("\1\2\3\255", 4)); file:close()
    local revision, title = state.damage.revision, state.title
    local replay = rewind:seek(rewind:newest(), state.colors)
    replay.effect_sink = function() effects = effects + 1 end
    replay = rewind:seek(rewind:oldest(), state.colors)
    replay.effect_sink = function() effects = effects + 1 end
    replay = rewind:seek(rewind:newest(), state.colors)
    Assert.truthy(replay ~= state)
    assert(io.open(path, "rb"), "a temporary image file is left alone"):close()
    os.remove(path)
    Assert.equal(#terminal:pop_responses(), 0)
    Assert.equal(#terminal:pop_effects(), 0)
    Assert.equal(#(replay.responses or {}), 0, "a rebuilt screen never answers")
    Assert.equal(state.damage.revision, revision)
    Assert.equal(state.title, title)
    Assert.equal(text(replay, replay.cursor.row), "done")
    Assert.equal(next(replay.kitty_graphics.images or {}), nil, "no image is loaded")
    terminal:close()
  end,
  ["what was cleared and full-screen programs can be seen again"] = function()
    local terminal, rewind, write, clock, state = recorded()
    write("$ make\r\nerror: no rule\r\n", 1)
    write("\27[2J\27[3J\27[H", 5)
    write("\27[?1049h\27[Heditor", 5)
    write("\27[?1049l", 5)
    write("$ ", 1)
    Assert.equal(text(rewind:seek(rewind:locate(103, "time"), state.colors), 1), "error: no rule")
    Assert.equal(text(rewind:seek(rewind:locate(113, "time"), state.colors), 0), "editor")
    Assert.equal(text(rewind:seek(rewind:locate(clock.now, "time"), state.colors), 0), "$")
    Assert.equal(text(state, 0), "$")
    terminal:close()
  end,
  ["the recording stays within its memory and is freed with the pane"] = function()
    local memory = 256 * 1024
    local terminal, rewind, write = recorded({ memory = memory, columns = 80, rows = 24 })
    local random = generator(5)
    for _ = 1, 6000 do
      local bytes = {}
      for index = 1, 80 do bytes[index] = string.char(33 + random(90)) end
      write(table.concat(bytes) .. "\r\n", 0.05)
      Assert.truthy(rewind:bytes() <= memory + 2 * Rewind.segment_bytes)
    end
    Assert.truthy(rewind.first > 1, "the oldest output was dropped")
    Assert.equal(rewind.segments[rewind.first - 1], nil)
    local gone = { segment = { gone = true, number = 1 }, event = 3 }
    Assert.truthy(rewind:seek(gone, terminal:state().colors), "a dropped moment becomes the oldest held")
    terminal:close()
    Assert.equal(rewind:bytes(), 0)
    Assert.equal(terminal.rewind, nil)
    Assert.equal(Terminal.new({ columns = 4, rows = 2, rewind_memory = 0 }).rewind, nil)
  end,
  ["a flood keeps the screens a person could have seen"] = function()
    local terminal, rewind, write, clock, state = recorded({ columns = 80, rows = 24 })
    write("before\r\n", 1); write("", 1)
    for index = 1, 40000 do write(("%06d %s\r\n"):format(index, string.rep("x", 60)), 0.00002) end
    write("$ ", 1)
    Assert.truthy(rewind:bytes() < 300 * 1024, "kept " .. rewind:bytes())
    Assert.equal(text(rewind:seek(rewind:locate(101.0001, "time"), state.colors), 0), "before")
    local middle = tonumber(text(rewind:seek(rewind:locate(102.4, "time"), state.colors), 10):match("^%d+"))
    Assert.truthy(middle > 10000 and middle < 25000, "a screen from the middle, " .. tostring(middle))
    Assert.equal(text(rewind:seek(rewind:locate(clock.now - 0.5, "time"), state.colors), 22):match("^%d+"), "040000", "the last screen of the flood")
    write("after", 1)
    Assert.equal(rewind.flooding, nil)
    Assert.equal(signature(rewind:seek(rewind:newest(), state.colors)), signature(state))
    terminal:close()
  end,
  ["a window being resized leaves one snapshot"] = function()
    local terminal, rewind, write, clock, state = recorded()
    write("hello", 1)
    local before = rewind.last
    for columns = 21, 50 do clock.now = clock.now + 0.01; terminal:resize(columns, 6); rewind:settle(state, terminal:parser()) end
    Assert.truthy(rewind.last - before <= 2)
    write(" world", 1)
    Assert.equal(rewind:seek(rewind:locate(101.0001, "time"), state.colors).columns, 20)
    local now = rewind:seek(rewind:newest(), state.colors)
    Assert.equal(now.columns, 50); Assert.equal(text(now, 0), "hello world")
    terminal:close()
  end,
  ["an image leaves the space it took"] = function()
    local terminal, rewind, write, _, state = recorded({ state_options = { cell_width = 8, cell_height = 16 } })
    local payload = Base64.encode(string.rep("\1\2\3\255", 4))
    write("one\r\n\27_Ga=T,f=32,s=2,v=2,i=1,c=4,r=3;" .. payload .. "\27\\\r\ntwo", 1)
    Assert.equal(rewind.segments[rewind.last].pieces[1]:find(payload, 1, true), nil, "pixels are not kept")
    local replay = rewind:seek(rewind:newest(), state.colors)
    Assert.equal(text(replay, 0), "one"); Assert.equal(text(replay, 4), "two"); Assert.equal(text(state, 4), "two")
    terminal:close()
  end,
  ["a new theme colours the past, inverted text included"] = function()
    local terminal, rewind, write, _, state = recorded()
    write("\27[7mbar\27[0m \27[31mred\27[0m", 1)
    write("later", 1)
    state:configure_palette({ foreground = -0xfefeff, background = -0xfdfdfe, palette = { [1] = -0xfcfcfd } })
    local row = rewind:seek(rewind:locate(101.5, "time"), state.colors).primary.rows[0].cells
    Assert.equal(row[4].fg, -0xfcfcfd); Assert.equal(row[4].bg, -0xfdfdfe); Assert.equal(row[10].bg, -0xfdfdfe)
    write("!", 1) -- the next stretch starts from a snapshot taken in the new colours
    row = rewind:seek(rewind:oldest(), state.colors).primary.rows[0].cells
    Assert.equal(row[0].bg, -0xfdfdfe)
    terminal:close()
  end,
  ["a widget updated in place shows its earlier value in the past"] = function()
    local _, rewind, write, clock, state = recorded({ columns = 40 })
    write("\27]5494;type=progress;id=p;label=Build;value=10\27\\", 1)
    rewind:settle(state, { mode = "ground", utf8 = { remaining = 0 } })
    local early = clock.now
    write("text\r\n", 5)
    write("\27]5494;a=update;id=p;value=90\27\\", 5)
    for at, value in pairs({ [early] = 10, [clock.now] = 90 }) do
      local past = rewind:seek(rewind:locate(at + 1e-4, "time"), state.colors)
      Assert.equal(past.widgets.by_id.p.value, value)
      Assert.truthy(text(past, 0):find(value .. "%%"), text(past, 0))
      Assert.equal(past.widgets.list[1].record.index ~= nil, true)
    end
    Assert.equal(state.widgets.by_id.p.value, 90)
  end,
  ["commands leave marks, and steps follow what could be seen"] = function()
    local terminal, rewind, write, _, state = recorded({ columns = 40 })
    local function command(name, status, seconds)
      write("\27]133;A\7$ \27]133;B\7", 1); write(name, 0.5); write("\r\n\27]133;C\7", 0.5); write("output\r\n", seconds); write("\27]133;D;" .. status .. "\7", 0)
    end
    command("true", 0, 2); command("false", 1, 2)
    write("\27]133;A\7$ \27]133;B\7sleep 9\r\n\27]133;C\7", 60)
    Assert.equal(#rewind.marks, 3)
    Assert.equal(rewind.marks[1].label, "true"); Assert.equal(rewind.marks[1].kind, "succeeded")
    Assert.equal(rewind.marks[2].kind, "failed"); Assert.equal(rewind.marks[3].kind, "running")
    local oldest, newest = rewind:range()
    Assert.near(newest - oldest, 10, 0.01) -- a long pause counts as three seconds
    Assert.equal(rewind:command(newest, -1).label, "false")
    Assert.equal(rewind:command(rewind.marks[2].activity, -1).label, "true")
    Assert.equal(rewind:command(rewind.marks[2].activity, 1).label, "sleep 9")
    Assert.equal(rewind:command(rewind.marks[3].activity, 1), nil)
    local mark, running = rewind:command_at(rewind.marks[2].activity - 1)
    Assert.equal(mark.label, "false"); Assert.equal(running, true)
    local position, count = rewind:newest(), 0
    while position do position = rewind:step(position, -1); count = count + (position and 1 or 0) end
    Assert.equal(count, 9, "one step for each change on screen")
    position, count = rewind:oldest(), 0
    while position do position = rewind:step(position, 1); count = count + (position and 1 or 0) end
    Assert.equal(count, 9)
    terminal:close()
    Assert.equal(state.command_table, nil)
  end,
}

return tests
