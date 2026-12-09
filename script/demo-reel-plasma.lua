-- A 24-bit colour plasma for script/demo-reel: two pixels per cell with half
-- blocks, redrawn every frame until interrupted. It reveals nothing about the
-- machine, unlike a process monitor.
local ffi = require("ffi")
ffi.cdef("int usleep(unsigned int usec);")
local floor, sin, sqrt = math.floor, math.sin, math.sqrt

local function size()
  local handle = io.popen("stty size < /dev/tty 2>/dev/null")
  local rows, cols = (handle and handle:read("*a") or ""):match("(%d+)%s+(%d+)")
  if handle then handle:close() end
  return tonumber(rows) or 24, tonumber(cols) or 80
end

local function colour(v)
  local r = floor(127.5 + 127.5 * sin(v * 3.14159))
  local g = floor(127.5 + 127.5 * sin(v * 3.14159 + 2.094))
  local b = floor(127.5 + 127.5 * sin(v * 3.14159 + 4.188))
  return r, g, b
end

local function sample(x, y, t)
  local v = sin(x * 0.09 + t) + sin((y * 0.11 + t) * 0.7)
    + sin((x * 0.05 + y * 0.07 + t) * 0.9)
  local cx, cy = x * 0.06 + 2 * sin(t * 0.4), y * 0.09 + 2 * sin(t * 0.3)
  v = v + sin(sqrt(cx * cx + cy * cy + 1) + t)
  return v / 4
end

local fps = 30
local function quantize(r, g, b) -- 32 levels per channel keeps runs of equal colour
  return floor(r / 8) * 8, floor(g / 8) * 8, floor(b / 8) * 8
end

io.write("\27[?25l\27[2J")
local frame = 0
local rows, cols = size()
while true do
  if frame % 30 == 0 then rows, cols = size(); io.write("\27[2J") end
  local t = frame / fps * 1.4
  -- A framed panel rather than the whole pane keeps each frame near 25 KB.
  local width = math.min(cols - 4, 44)
  local height = math.min(rows - 6, 14)
  local left = floor((cols - width) / 2)
  local top = floor((rows - height - 3) / 2)
  local out = { string.format("\27[%d;%dH\27[0;38;2;120;130;160m\226\149\173%s\226\149\174", top, left,
    string.rep("\226\148\128", width)) }
  for row = 0, height - 1 do
    out[#out + 1] = string.format("\27[%d;%dH\27[0;38;2;120;130;160m\226\148\130", top + 1 + row, left)
    local last = nil
    for col = 0, width - 1 do
      local tr, tg, tb = quantize(colour(sample(col, row * 2, t)))
      local br, bg, bb = quantize(colour(sample(col, row * 2 + 1, t)))
      local key = tr .. ";" .. tg .. ";" .. tb .. ";" .. br .. ";" .. bg .. ";" .. bb
      if key ~= last then
        out[#out + 1] = string.format("\27[38;2;%d;%d;%dm\27[48;2;%d;%d;%dm", tr, tg, tb, br, bg, bb)
        last = key
      end
      out[#out + 1] = "\226\150\128"
    end
    out[#out + 1] = "\27[0;38;2;120;130;160m\226\148\130"
  end
  out[#out + 1] = string.format("\27[%d;%dH\226\149\176%s\226\149\175", top + height + 1, left,
    string.rep("\226\148\128", width))
  out[#out + 1] = string.format("\27[%d;%dH\27[0;1;38;2;230;230;240mplasma\27[0;2m  24-bit colour · frame %d\27[0m\27[K",
    top + height + 3, left + 1, frame)
  io.write(table.concat(out))
  io.flush()
  frame = frame + 1
  ffi.C.usleep(floor(1e6 / fps))
end
