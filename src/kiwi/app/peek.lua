-- Peek: hold Command over a path, color or commit to see it in a small panel. This side finds what is
-- under the pointer and decides whether it is on this Mac; native/peek.swift reads and shows it.
local bit = require("bit")
local Tuning = require("kiwi.tuning")
local Items = require("kiwi.app.output_items")
local Json = require("kiwi.json")
local LocalDirectory = require("kiwi.process.local_directory")
local Terminal = require("kiwi.session.terminal")

local Peek = { still_delay = 0.2, next_delay = 0.08, maximum_rows = 6, maximum_line = 4096, maximum_paths = 6, sample_seconds = 0.25 }
Peek.__index = Peek

local tracking = { x10 = true, normal = true, button = true, any = true } -- as for hyperlinks: the program owns the mouse

-- Colors

local function hue(p, q, t)
  t = t % 1
  if t < 1 / 6 then return p + (q - p) * 6 * t end
  if t < 1 / 2 then return q end
  return t < 2 / 3 and p + (q - p) * (2 / 3 - t) * 6 or p
end

local function from_hsl(h, s, l)
  local q = l < 0.5 and l * (1 + s) or l + s - l * s
  local p = 2 * l - q
  return hue(p, q, h + 1 / 3) * 255, hue(p, q, h) * 255, hue(p, q, h - 1 / 3) * 255
end

local function color_values(r, g, b, a)
  local round = function(value) return math.floor(math.max(0, math.min(255, value)) + 0.5) end
  r, g, b, a = round(r), round(g), round(b), math.max(0, math.min(1, a or 1))
  local high, low = math.max(r, g, b) / 255, math.min(r, g, b) / 255
  local l, d, h, s = (high + low) / 2, high - low, 0, 0
  if d > 0 then
    s = d / (1 - math.abs(2 * l - 1))
    h = high == r / 255 and ((g - b) / 255 / d) % 6 or high == g / 255 and (b - r) / 255 / d + 2 or (r - g) / 255 / d + 4
  end
  local alpha = a < 1 and (" / %d%%"):format(a * 100 + 0.5) or ""
  return { r = r, g = g, b = b, a = a, hex = ("#%02X%02X%02X"):format(r, g, b) .. (a < 1 and ("%02X"):format(a * 255 + 0.5) or ""),
    rgb = ("rgb(%d %d %d%s)"):format(r, g, b, alpha), hsl = ("hsl(%d %d%% %d%%%s)"):format(math.floor(h * 60 + 0.5) % 360, s * 100 + 0.5, l * 100 + 0.5, alpha) }
end

local function amount(text, whole)
  local value, percent = (text or ""):match("^([%d.]+)(%%?)$")
  value = tonumber(value)
  return value and (percent == "%" and value / 100 * whole or value) or nil
end

-- The color written at a byte of a line, with the bytes it covers.
function Peek.color(line, at)
  for first, digits, last in line:gmatch("()#(%x+)()") do
    if at >= first and at < last then
      local before, after, size = line:sub(first - 1, first - 1), line:sub(last, last), #digits
      if first > 1 and before:find("[%w/&#._-]") or after:find("[%w_-]") then return nil end
      if size == 3 or size == 4 then
        if digits:find("^%d+$") and not line:sub(1, first - 1):find("[:=(\"',]%s*$") then return nil end -- #123 is an issue
        digits = digits:gsub("%x", "%0%0")
      elseif size ~= 6 and size ~= 8 then return nil end
      local part = function(index) return tonumber(digits:sub(index, index + 1), 16) end
      return color_values(part(1), part(3), part(5), #digits == 8 and part(7) / 255 or 1), first, last - 1
    end
  end
  for first, name, body, last in line:gmatch("()(%a+)%(([^()]*)%)()") do
    if at >= first and at < last then
      name = name:lower()
      if name ~= "rgb" and name ~= "rgba" and name ~= "hsl" and name ~= "hsla" then return nil end
      local parts = {}
      for part in body:gmatch("[^%s,/]+") do parts[#parts + 1] = part end
      if #parts < 3 or #parts > 4 then return nil end
      local a = parts[4] and amount(parts[4], 1) or not parts[4] and 1
      if name:sub(1, 1) == "r" then
        local r, g, b = amount(parts[1], 255), amount(parts[2], 255), amount(parts[3], 255)
        if not (r and g and b and a) then return nil end
        return color_values(r, g, b, a), first, last - 1
      end
      local h, s, l = tonumber((parts[1]:gsub("deg$", ""))), parts[2]:match("%%$") and amount(parts[2], 1), parts[3]:match("%%$") and amount(parts[3], 1)
      if not (h and s and l and a) then return nil end
      local r, g, b = from_hsl(h % 360 / 360, math.min(1, s), math.min(1, l))
      return color_values(r, g, b, a), first, last - 1
    end
  end
end

-- Paths and commits

-- The path of a file: link on this Mac and its line, or nil.
function Peek.file_url(url)
  local host, path = url:match("^[Ff][Ii][Ll][Ee]://([^/]*)(/.*)$")
  if not path then return nil end
  local line = path:match("#L?(%d+)$")
  path = LocalDirectory.path({ host = host == "localhost" and "" or host, path = (path:gsub("[?#].*$", "")) })
  if not path or path:find("%c") then return nil end
  return { path = path, line = tonumber(line) }
end

local function occurrence(line, text, at)
  local from = 1
  while true do
    local first, last = line:find(text, from, true)
    if not first then return nil end
    local suffix = line:match("^:%d+:?%d*", last + 1) or line:match("^%(%d+,%d+%)", last + 1) or ""
    if at >= first and at <= last + #suffix and not line:sub(first - 1, first - 1):find("^[%w/._~-]$") then return first, last + #suffix end
    from = first + 1
  end
end

-- What a line names at a byte: { paths, hash } or { color }, and the bytes it covers. Which of the paths
-- exists is not asked here. With `here` false, files and commits belong to another machine.
function Peek.find(line, at, here)
  local color, first, last = Peek.color(line, at)
  if color then return { color = color }, first, last end
  if not here then return nil end
  for start, url, stop in line:gmatch("()(%f[%w]%a[%w+.-]*://[^%s<>\"'`\\{}|]+)()") do
    if at >= start and at < stop then
      url = url:gsub("[.,;:!?)%]]+$", "")
      local file = Peek.file_url(url)
      if not file then return nil end -- nothing is fetched
      return { paths = { file } }, start, start + #url - 1
    end
  end
  local names, seen, paths = {}, {}, {}
  local parts = Items.find(line, { root = function() return "/" end, kind = function(name, number)
    if not seen[name] then seen[name] = true; names[#names + 1] = { path = name, line = tonumber(number) } end
  end })
  local function add(name, number, start, stop)
    if #paths >= Peek.maximum_paths or name == "" or #name > 1024 then return end
    for _, known in ipairs(paths) do if known.path == name then return end end
    paths[#paths + 1] = { path = name, line = number }
    if not first or stop - start < last - first then first, last = start, stop end -- the tightest name marks where the pointer may roam
  end
  for _, name in ipairs(names) do
    local start, stop = occurrence(line, name.path, at)
    if start then add(name.path, name.line, start, stop) end
  end
  for start, word, stop in line:gmatch("()(%S+)()") do -- a plain name, as in a listing
    if at >= start and at < stop then
      local lead = #word:match("^[%(%[<\"'`]*")
      word = word:sub(lead + 1):gsub("[%)%]>\"'`,;:.]+$", "")
      if word:find("[%w]") and at >= start + lead and at < start + lead + #word then
        add(word, nil, start + lead, start + lead + #word - 1)
        add((word:gsub("[*@=|]$", "")), nil, start + lead, start + lead + #word - 1) -- ls -F
        if word:find("^[ab]/.") then add(word:sub(3), nil, start + lead, start + lead + #word - 1) end -- git's a/ and b/
      end
    end
  end
  local hash
  for _, part in ipairs(parts) do
    local start, stop = occurrence(line, part.hash or part.item, at)
    if part.hash and start then hash, first, last = part.hash, start, stop end
  end
  if #paths == 0 and not hash then return nil end
  if line:find("%s", first) and line:find("%s", first) <= last then -- a name with spaces is only a guess: look again at the next word
    local class = line:sub(at, at):find("%s") and "%s" or "%S"
    first, last = at, at
    while first > 1 and line:find(class, first - 1) == first - 1 do first = first - 1 end
    while line:find(class, last + 1) == last + 1 do last = last + 1 end
  end
  return { paths = Json.array(paths), hash = hash }, first, last
end

local pictures = {}
for ending in ("png jpg jpeg gif webp heic heif avif tif tiff bmp ico icns"):gmatch("%a+") do pictures[ending] = true end

-- What is left of a find after the setting peek-show, or nil.
function Peek.wanted(found)
  local show = Tuning.peek_show
  if found.color then return show.colors and found or nil end
  local paths = {}
  for _, path in ipairs(found.paths) do
    if show[pictures[(path.path:match("%.(%w+)$") or ""):lower()] and "images" or "files"] then paths[#paths + 1] = path end
  end
  found.paths, found.hash = Json.array(paths), show.commits and found.hash or nil
  return (#paths > 0 or found.hash) and found or nil
end

-- The text line under a cell, with soft-wrapped rows joined, and the byte of each of its cells.
function Peek.line(state, row, column)
  local top, bottom = row, row
  while top > 0 and row - top < Peek.maximum_rows and state:visible_row(top - 1).wrapped do top = top - 1 end
  while bottom < state.rows - 1 and bottom - row < Peek.maximum_rows and state:visible_row(bottom).wrapped do bottom = bottom + 1 end
  local text, bytes, size = {}, {}, 1
  for y = top, bottom do
    local cells = state:visible_row(y).cells
    for x = 0, state.columns - 1 do
      local cell = cells[x]
      bytes[y * state.columns + x] = cell and cell.continuation and size - 1 or size
      if cell and not cell.continuation then
        local glyph = bit.band(cell.flags, 0x80) == 0 and cell.glyph or " " -- concealed text stays hidden
        text[#text + 1], size = glyph, size + #glyph
      elseif not cell then text[#text + 1], size = " ", size + 1 end
    end
    if size > Peek.maximum_line then break end
  end
  return table.concat(text), bytes, bytes[row * state.columns + column]
end

-- Remote

-- Note which commands ran while another machine had the terminal: its shell may not say so, and an
-- alias hides the name. Asks macOS for new commands, and a few times a second while output arrives.
function Peek:watch(panes, now)
  for _, pane in pairs(panes) do
    local session = pane.session
    local regions, pty = Terminal.state(session.terminal).command_regions, session.pty
    local read = pty and pty.bytes_read
    local newest, known = regions.regions[#regions.regions], session.peek_region or 0
    if newest and newest.id < known then known = 0 end -- cleared, and counting again
    local new = newest and newest.id > known
    if new or read ~= session.peek_read and now >= (session.peek_sample or 0) then
      session.peek_read, session.peek_sample = read, now + Peek.sample_seconds
      local remote = self.is_remote(pty and pty.fd)
      if new then
        for index = #regions.regions, 1, -1 do
          if regions.regions[index].id <= known then break end
          regions.regions[index].elsewhere = remote
        end
        session.peek_region = newest.id
      end
      if remote then
        session.peek_elsewhere = true -- for text that belongs to no command
        if regions.open and regions.open.output_start then regions.open.elsewhere = true end
      end
    end
  end
end

-- Whether a row's text is about this Mac, and the folder it was printed in.
function Peek:place(session, row)
  local state = Terminal.state(session.terminal)
  local ids = state:command_regions_at(row).ids
  local region = state.command_regions.by_id[ids[#ids]]
  if self.is_remote(session.pty and session.pty.fd) then return false end
  if region and (region.elsewhere or require("kiwi.process.foreground").command_is_remote(region.title)) or not region and session.peek_elsewhere then return false end
  local directory = region and region.cwd_id and state.shell.directories[region.cwd_id] or state.shell.current_directory
  if not directory then return true end
  local base = LocalDirectory.path(directory)
  return base ~= nil, base
end

-- Pointer

function Peek.new(window, is_remote)
  return setmetatable({ window = window, is_remote = is_remote or require("kiwi.process.foreground").is_remote, enabled = true }, Peek)
end

function Peek:cancel()
  if self.target then self.window:peek_hide() end
  self.target, self.pending, self.due, self.empty = nil, nil, nil, nil
end

local function holds(target, session, row, column)
  local byte = target.session == session and target.bytes[row * target.columns + column]
  return byte and byte >= target.first and byte <= target.last
end

-- The pointer moved, in points from a pane's top left. `viewport` is the pane's in pixels.
function Peek:pointer(event, session, viewport, font, now, command)
  if event.kind ~= "motion" then return self:cancel() end
  local state = Terminal.state(session.terminal)
  local scale = font.content_scale or 1
  local column, row = math.floor(event.x * scale / font.cell_width), math.floor(event.y * scale / font.cell_height)
  if not self.enabled or bit.band(event.modifiers or 0, command) == 0 or tracking[state.modes.mouse_tracking] or state.history_fraction
    or column < 0 or row < 0 or column >= state.columns or row >= state.rows then return self:cancel() end
  if self.target and holds(self.target, session, row, column) then return end
  local hopped = self.target ~= nil
  local cell = row * state.columns + column
  local pending = self.pending or self.empty
  if pending and pending.session == session and pending.cell == cell then return end
  self:cancel()
  self.pending = { session = session, row = row, column = column, cell = cell, since = now, viewport = viewport, font = font }
  self.due = now + (hopped and Peek.next_delay or Tuning.peek_delay + (event.still and Peek.still_delay or 0))
end

function Peek:show(pending, now)
  local session = pending.session
  local state = Terminal.state(session.terminal)
  if pending.row >= state.rows or pending.column >= state.columns or not self.window:peek_ready(now - pending.since) then return end
  if state:hyperlink_at(pending.row, pending.column) then return end -- Kiwi keeps web and mail links only, and nothing is fetched
  local text, bytes, at = Peek.line(state, pending.row, pending.column)
  local here, base = self:place(session, pending.row)
  local found, first, last = Peek.find(text, at, here)
  found = found and Peek.wanted(found)
  if not found then return end
  found.base, found.home = base, os.getenv("HOME")
  local left, right = pending.column, pending.column
  while left > 0 and (bytes[pending.row * state.columns + left - 1] or 0) >= first do left = left - 1 end
  while right < state.columns - 1 and (bytes[pending.row * state.columns + right + 1] or math.huge) <= last do right = right + 1 end
  self.target = { session = session, first = first, last = last, bytes = bytes, columns = state.columns, text = text, row = pending.row, column = pending.column,
    read = session.pty and session.pty.bytes_read, offset = state.history_offset }
  self:place_panel(found, pending, left, right, false)
  return true
end

function Peek:place_panel(found, at, left, right, stays)
  local font, viewport = at.font, at.viewport
  local scale = font.content_scale or 1
  self.window:peek_show(Json.encode(found), (viewport.x + left * font.cell_width) / scale, (viewport.y + at.row * font.cell_height) / scale,
    (right - left + 1) * font.cell_width / scale, font.cell_height / scale, stays)
end

-- One turn: show what the pointer rests on, or hide it once its text is gone.
function Peek:step(now)
  local target = self.target
  if target then
    local state, read = Terminal.state(target.session.terminal), target.session.pty and target.session.pty.bytes_read
    if target.offset ~= state.history_offset or target.columns ~= state.columns or target.row >= state.rows then self:cancel()
    elseif target.read ~= read then
      target.read = read
      if Peek.line(state, target.row, target.column) ~= target.text then self:cancel() end
    end
  end
  if self.pending and now >= self.due then
    local pending = self.pending
    self.pending, self.due = nil, nil
    if not pending.session.closed and not self:show(pending, now) then self.empty = pending end
  end
end

-- Space on a row of a command view shows or hides its item.
function Peek:row(view, viewport, font)
  if not self.enabled then return end
  if self.window:peek_visible() then return self.window:peek_hide() end
  local model = view.view_model
  local data, row = model:data(view.index), model.rows[view.index]
  local info = model.info or {}
  local base = data and data.hash and info.locator and info.locator.base or info.directory
  if not data or not row then return end
  local found = { base = base, home = os.getenv("HOME"), hash = base and data.hash or nil,
    paths = Json.array({ (data.file or data.dir) and { path = data.file or data.dir, line = tonumber(data.line) } or nil }) }
  if #found.paths == 0 and not found.hash then
    local first = data.item and row.text:find(data.item, 1, true)
    local color = first and Peek.color(row.text, first)
    if not color then return end
    found = { color = color }
  end
  found = Peek.wanted(found)
  if not found then return end
  local first, last = row.text:find(data.item or "", 1, true)
  local plain = first and last >= first and not row.text:find("[\128-\255]")
  self:place_panel(found, { font = font, viewport = viewport, row = view.index - view.offset + 1 }, plain and first - 1 or 0, plain and last - 1 or 0, true)
end

return Peek
