-- `kiwi widget`: draws a widget (kiwi.terminal.widget) from a shell. In other
-- terminals, and when the output is not a terminal, it prints text instead.
-- It needs no native library.
local ffi = require("ffi")
local bit = require("bit")
local Widget = require("kiwi.terminal.widget")

ffi.cdef[[
typedef struct { unsigned long iflag, oflag, cflag, lflag; unsigned char cc[20]; unsigned long ispeed, ospeed; } KiwiWidgetModes;
typedef struct { unsigned short rows, columns, x, y; } KiwiWidgetSize;
typedef struct { int32_t bits[32]; } KiwiWidgetSet;
typedef struct { long seconds; int microseconds; } KiwiWidgetWait;
typedef struct { long seconds, nanoseconds; } KiwiWidgetTime;
int isatty(int fd);
int open(const char *path, int flags, ...);
int close(int fd);
long read(int fd, void *buffer, unsigned long count);
long write(int fd, const void *buffer, unsigned long count);
int getpid(void);
int getpgrp(void);
int tcgetpgrp(int fd);
int kiwi_widget_select(int count, KiwiWidgetSet *read, KiwiWidgetSet *write, KiwiWidgetSet *except, KiwiWidgetWait *timeout) __asm__("select");
int kiwi_widget_get_modes(int fd, KiwiWidgetModes *modes) __asm__("tcgetattr");
int kiwi_widget_set_modes(int fd, int when, const KiwiWidgetModes *modes) __asm__("tcsetattr");
int kiwi_widget_ioctl(int fd, unsigned long request, ...) __asm__("ioctl");
int kiwi_widget_clock(int id, KiwiWidgetTime *time) __asm__("clock_gettime");
]]

local Cli = {}

Cli.help = [=[Usage: kiwi widget progress|ring [VALUE|VALUE/MAX|-] [options]
       kiwi widget spark|line|bar [VALUE...|-] [options]
       kiwi widget card KEY VALUE [KEY VALUE...] [options]
       kiwi widget buttons LABEL... [--label QUESTION]
       kiwi widget append ID VALUE...
       kiwi widget remove ID
       kiwi widget query

Draws a chart, progress or status in Kiwi. Elsewhere it prints text.

  --id NAME        Name the widget; the same command with this name updates it
  --new            Place a new widget even if this name is on screen
  --label TEXT     Title, or the question for buttons
  --text TEXT      Note beside the value
  --unit TEXT      Unit of a chart's values, such as ms
  --min N, --max N Ends of the scale (progress and ring: 0 and 100)
  --color NAME     blue, green, yellow, red, magenta, cyan
  --cols N         Width in cells
  --rows N         Height in cells
  --keep N         How many values a chart shows (120)

`-` reads numbers from stdin until it ends and draws them as they come; a chart
with no values does so by itself. `buttons` waits for a click or a number key,
prints the label chosen, and exits with 0, or with 130 for Escape or Ctrl-C.
`query` exits with 0 where widgets are drawn and 1 elsewhere.
]=]

local options = { id = true, label = true, text = true, unit = true, min = true, max = true, color = true, cols = true, rows = true, keep = true }
local texts = { label = true, text = true, unit = true }
local buffer = ffi.new("uint8_t[4096]")

local function fail(message) error({ message = message }, 0) end

local function now()
  local time = ffi.new("KiwiWidgetTime[1]")
  ffi.C.kiwi_widget_clock(6, time) -- CLOCK_MONOTONIC
  return tonumber(time[0].seconds) + tonumber(time[0].nanoseconds) / 1e9
end

local function wait(fd, seconds) -- select, as poll fails on /dev/tty
  local set, timeout = ffi.new("KiwiWidgetSet"), nil
  set.bits[math.floor(fd / 32)] = bit.lshift(1, fd % 32)
  if seconds then
    seconds = math.max(0, seconds)
    timeout = ffi.new("KiwiWidgetWait", math.floor(seconds), math.floor(seconds % 1 * 1e6))
  end
  return ffi.C.kiwi_widget_select(fd + 1, set, nil, nil, timeout) > 0
end

-- Bytes, "" when interrupted, nil at the end.
local function read(fd)
  local count = tonumber(ffi.C.read(fd, buffer, 4096))
  if count > 0 then return ffi.string(buffer, count) end
  if count < 0 and (ffi.errno() == 4 or ffi.errno() == 35) then return "" end -- EINTR, EAGAIN
end

local function send(fd, text)
  while #text > 0 do
    local count = tonumber(ffi.C.write(fd, text, #text))
    if count > 0 then text = text:sub(count + 1)
    elseif ffi.errno() ~= 4 then fail("cannot write to the terminal") end
  end
end

local function columns_of(fd)
  local size = ffi.new("KiwiWidgetSize[1]")
  if ffi.C.kiwi_widget_ioctl(fd, 0x40087468, size) == 0 and size[0].columns > 0 then return size[0].columns end -- TIOCGWINSZ
  return 80
end

-- Run fn with keys read one at a time. Ctrl-C arrives as a byte, so the terminal is always put back.
local function with_keys(fd, fn)
  local saved, modes = ffi.new("KiwiWidgetModes[1]"), ffi.new("KiwiWidgetModes[1]")
  if ffi.C.kiwi_widget_get_modes(fd, saved) ~= 0 then fail("cannot read the terminal's modes") end
  ffi.copy(modes, saved, ffi.sizeof(saved))
  modes[0].lflag = bit.band(modes[0].lflag, bit.bnot(0x188ULL)) -- ICANON, ECHO, ISIG
  modes[0].cc[16], modes[0].cc[17] = 1, 0 -- VMIN, VTIME
  if ffi.C.kiwi_widget_set_modes(fd, 0, modes) ~= 0 then fail("cannot change the terminal's modes") end
  local ok, result = pcall(fn)
  ffi.C.kiwi_widget_set_modes(fd, 0, saved)
  if not ok then error(result, 0) end
  return result
end

local function ask(fd)
  if ffi.C.tcgetpgrp(fd) ~= ffi.C.getpgrp() then return false end -- a background job may not read keys
  return with_keys(fd, function()
    send(fd, "\27]5494;?\27\\\27[c") -- every terminal answers the second, so there is no need to wait long
    local reply, deadline = "", now() + 1
    while now() < deadline and wait(fd, deadline - now()) do
      reply = reply .. (read(fd) or "")
      if reply:find("\27%[%?5494:%d+n") then
        while not reply:find("\27%[%?[%d;]*c") and wait(fd, 0.2) do reply = reply .. (read(fd) or "") end
        return true
      end
      if reply:find("\27%[%?[%d;]*c") or #reply > 4096 then return false end
    end
    return false
  end)
end

-- Whether the terminal behind fd draws widgets. Kiwi says so in the environment, so
-- a script that updates often does not read what is being typed.
function Cli.draws(getenv, query)
  local setting, program = getenv("KIWI_WIDGETS"), getenv("TERM_PROGRAM")
  if program == "" then program = nil end
  if setting == "0" or getenv("TERM") == "dumb" then return false end
  for _, name in ipairs({ "TMUX", "STY", "ZELLIJ" }) do if (getenv(name) or "") ~= "" then return false end end
  if program and program ~= "Kiwi" then return false end
  if setting == "1" or program == "Kiwi" then return true end
  return query()
end

local function valid(key, raw)
  local patch = Widget.parse("a=place;" .. key .. "=" .. raw)
  return patch and patch[key]
end

local function encode_text(text, what)
  local clean = Widget.clean(text)
  if not clean then fail(what .. " is not UTF-8 text") end
  return Widget.escape(clean)
end

-- { action, positional, fields = { { key, raw } }, new }
function Cli.parse(arguments)
  local result = { action = arguments[2], positional = {}, fields = {}, new = false }
  local index, plain = 3, false
  while index <= #arguments do
    local argument = arguments[index]
    local name = not plain and argument:match("^%-%-(%l+)$")
    if argument == "--" and not plain then plain = true
    elseif name == "new" then result.new = true
    elseif name then
      local value = arguments[index + 1]
      if not options[name] then fail("unknown option: " .. argument) end
      if value == nil then fail(argument .. " needs a value") end
      local raw = texts[name] and encode_text(value, argument) or value
      if raw:find("[;%c]") or not valid(name, raw) then fail(("%s cannot be %q"):format(argument, value)) end
      result.fields[#result.fields + 1], index = { name, raw }, index + 1
    else result.positional[#result.positional + 1] = argument end
    index = index + 1
  end
  return result
end

local function numbers(list)
  for _, raw in ipairs(list) do if raw == "" or not Widget.number(raw) then fail("not a number: " .. raw) end end
  return list
end

local function emit(fields)
  local text = Widget.encode(fields)
  if #text > 4096 then fail("that is too much text for one widget") end
  return text
end

-- Fields of a widget, as { key, raw } pairs, and the values left for later sequences.
function Cli.fields(request)
  local kind, positional, stream = request.action, request.positional, false
  local fields = { { "type", kind } }
  for _, field in ipairs(request.fields) do fields[#fields + 1] = field end
  if positional[1] == "-" and #positional == 1 and kind ~= "card" and kind ~= "buttons" then positional, stream = {}, true end
  if kind == "progress" or kind == "ring" then
    if #positional > 1 then fail(kind .. " takes one value") end
    local value, maximum = (positional[1] or ""):match("^([^/]+)/([^/]+)$")
    value = value or positional[1]
    if value then fields[#fields + 1] = { "value", numbers({ (value:gsub("%%$", "")) })[1] } end
    if maximum then fields[#fields + 1] = { "max", numbers({ maximum })[1] } end
  elseif kind == "card" or kind == "buttons" then
    local maximum = kind == "card" and Widget.limits.items or Widget.limits.buttons
    if #positional == 0 or kind == "card" and #positional % 2 ~= 0 then
      fail(kind == "card" and "card takes pairs of a name and a value" or "buttons takes at least one label")
    end
    if #positional > maximum then fail(("%s takes at most %d"):format(kind, kind == "card" and maximum / 2 or maximum)) end
    local items = {}
    for index, text in ipairs(positional) do items[index] = encode_text(text, "a label") end
    fields[#fields + 1] = { "items", table.concat(items, ",") }
  else numbers(positional) end
  local rest = (kind == "spark" or kind == "line" or kind == "bar") and positional or {}
  return fields, rest, stream
end

-- "values" fields of a few hundred bytes each, as one sequence has a size limit.
local function batches(values)
  local result, first = {}, 1
  while first <= #values do
    local last, bytes = first, #values[first]
    while values[last + 1] and bytes + #values[last + 1] < 2000 and last - first < Widget.limits.values - 1 do
      last = last + 1; bytes = bytes + #values[last] + 1
    end
    result[#result + 1], first = table.concat(values, ",", first, last), last + 1
  end
  return result
end

-- Splits numbers out of chunks of text; anything else is skipped.
function Cli.reader()
  local rest = ""
  return function(chunk)
    local values = {}
    local text = chunk and rest .. chunk or rest .. "\n"
    local body, tail = text:match("^(.*[%s,;])(.-)$")
    if not body then rest = #text <= 64 and text or "x"; return values end
    rest = #tail <= 64 and tail or "x"
    for token in body:gmatch("[^%s,;]+") do if Widget.number(token) then values[#values + 1] = token end end
    return values
  end
end

local function print_text(widget, terminal)
  local lines = terminal and Widget.drawing(widget, columns_of(1)) or Widget.lines(widget, 80)
  io.stdout:write(table.concat(lines, "\n"), "\n")
end

local function apply(widget, action, fields)
  local payload = Widget.encode(fields):match("^\27%]5494;(.*)\27\\$")
  local patch = Widget.parse("a=" .. action .. ";id=x;" .. payload)
  if not patch then fail("a value is out of range") end
  if not widget then return Widget.new(patch) end
  Widget.apply(widget, patch)
end

local function show(request)
  local fields, values, stream = Cli.fields(request)
  local chart = request.action == "spark" or request.action == "line" or request.action == "bar"
  local terminal = ffi.C.isatty(1) == 1
  if chart and #values == 0 and not stream then
    if ffi.C.isatty(0) == 1 then fail("give values, or pipe numbers in") end
    stream = true
  end
  local draws = terminal and Cli.draws(os.getenv, function() return ask(1) end)
  local id
  for _, field in ipairs(fields) do if field[1] == "id" then id = field[2] end end
  local widget = apply(nil, "place", fields)
  if chart then widget.rows = 1 end -- as text it is one line
  local function sequence(action, list)
    if action then table.insert(list, 1, { "a", action }) end
    io.stdout:write(emit(list))
  end
  if draws then
    if not id and (stream or #values > 0) then
      id = ("kiwi-%d-%d"):format(ffi.C.getpid(), math.floor(now() * 1000) % 1000000)
      fields[#fields + 1] = { "id", id }
    end
    if chart then fields[#fields + 1] = { "values", "" } end
    sequence(request.new and "place" or "show", fields)
  end
  local shown = 0
  local function add(list)
    if #list == 0 then return end
    if not chart then list = { list[#list] } end
    for _, batch in ipairs(batches(list)) do
      local field = { chart and "values" or "value", batch }
      apply(widget, chart and "append" or "update", { field })
      if draws then sequence(chart and "append" or "update", { { "id", id }, field }) end
    end
    if terminal and not draws and stream then
      io.stdout:write("\r\27[K", (Widget.drawing(widget, columns_of(1) - 1)[1]:gsub("\n", " ")))
    end
    io.stdout:flush()
    shown = now()
  end
  add(values)
  io.stdout:flush()
  if stream then
    local parse, pending = Cli.reader(), {}
    while true do
      local left = #pending > 0 and shown + 1 / 30 - now() or nil
      if left and left <= 0 then add(pending); pending = {}
      elseif wait(0, left) then
        local chunk = read(0)
        for _, value in ipairs(chunk ~= "" and parse(chunk) or {}) do pending[#pending + 1] = value end
        if #pending > Widget.limits.values then pending = { unpack(pending, #pending - Widget.limits.values + 1) } end
        if not chunk then break end
      end
    end
    add(pending)
    if terminal and not draws then io.stdout:write("\n") end
  end
  if not draws and not (terminal and stream) then print_text(widget, terminal) end
  return 0
end

-- The number a click or a key chose, or nil to cancel.
local function choose(fd, ref, count)
  local input = ""
  while true do
    if input:sub(1, 1) == "\27" then
      local reply_ref, number, last = input:match("^\27%[%?5494:(%d+):(%d+)n()")
      local other = input:match("^\27%[[%d:;?<>=]*[@-~]()") or input:match("^\27O.()")
      if reply_ref then
        number, input = tonumber(number), input:sub(last)
        if tonumber(reply_ref) == ref and number >= 1 and number <= count then return number end
      elseif other then input = input:sub(other) -- an arrow key, or a report the program asked for
      elseif #input > 256 then input = ""
      elseif wait(fd, 0.1) then input = input .. (read(fd) or fail("the terminal closed"))
      else return nil end
    elseif input ~= "" then
      local key = input:sub(1, 1)
      input = input:sub(2)
      if key == "\3" or key == "\4" then return nil end
      local number = key:match("%d") and tonumber(key)
      if number and number >= 1 and number <= count then return number end
    else
      wait(fd)
      input = read(fd) or fail("the terminal closed")
    end
  end
end

local function buttons(request)
  local fields = Cli.fields(request)
  local fd = ffi.C.open("/dev/tty", 2) -- stdout is for the answer
  if fd < 0 then fail("buttons need a terminal") end
  if ffi.C.tcgetpgrp(fd) ~= ffi.C.getpgrp() then fail("buttons need to run in the foreground") end
  local widget = apply(nil, "place", fields)
  local draws = Cli.draws(os.getenv, function() return ask(fd) end)
  local ref = (ffi.C.getpid() * 31 + math.floor(now() * 1000)) % 65535 + 1
  local id = ("kiwi-%d"):format(ref)
  local number = with_keys(fd, function()
    if draws then
      for _, field in ipairs(fields) do if field[1] == "id" then id = field[2] end end
      fields[#fields + 1] = { "id", id }; fields[#fields + 1] = { "ref", tostring(ref) }; fields[#fields + 1] = { "a", "place" }
      send(fd, emit(fields))
    else
      local lines = { (widget.label or "") ~= "" and widget.label or nil }
      for index, label in ipairs(widget.items) do lines[#lines + 1] = ("  %d  %s"):format(index, label) end
      send(fd, table.concat(lines, "\r\n") .. ("\r\nPress 1-%d: "):format(#widget.items))
    end
    local chosen = choose(fd, ref, #widget.items)
    if draws then send(fd, emit({ { "a", "update" }, { "id", id }, { "done", tostring(chosen or 0) } }))
    else send(fd, (chosen and widget.items[chosen] or "cancelled") .. "\r\n") end
    return chosen
  end)
  ffi.C.close(fd)
  if not number then return 130 end
  io.stdout:write(request.positional[number], "\n")
  return 0
end

local function change(request)
  local id = table.remove(request.positional, 1)
  if not id or not valid("id", id) then fail(request.action .. " needs the name of a widget") end
  local values = numbers(request.positional)
  local terminal = ffi.C.isatty(1) == 1
  local draws = terminal and Cli.draws(os.getenv, function() return ask(1) end)
  if request.action == "remove" then
    if draws then io.stdout:write(emit({ { "a", "remove" }, { "id", id } })) end
    return 0
  end
  if #values == 0 then fail("append needs a value") end
  if not draws then io.stdout:write(id, ": ", table.concat(values, " "), "\n") end
  for _, batch in ipairs(draws and batches(values) or {}) do io.stdout:write(emit({ { "a", "append" }, { "id", id }, { "values", batch } })) end
  return 0
end

-- Returns the exit code, or nil and a reason.
function Cli.run(arguments)
  local action = arguments[2]
  if not action or action == "--help" or action == "-h" or action == "help" then
    io.stdout:write(Cli.help)
    return 0
  end
  local ok, result = pcall(function()
    local request = Cli.parse(arguments)
    if action == "query" then
      local draws = ffi.C.isatty(1) == 1 and Cli.draws(os.getenv, function() return ask(1) end)
      io.stdout:write(draws and "widgets are drawn here\n" or "widgets are shown as text here\n")
      return draws and 0 or 1
    end
    if action == "append" or action == "remove" then return change(request) end
    if action == "buttons" then return buttons(request) end
    if not Widget.types[action] then fail("unknown widget: " .. action .. "; see kiwi widget --help") end
    return show(request)
  end)
  if ok then return result end
  return nil, type(result) == "table" and result.message or tostring(result)
end

return Cli
