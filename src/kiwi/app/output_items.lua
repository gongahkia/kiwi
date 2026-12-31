-- Finds the things in a command's output that can be acted on: files (with a line), folders,
-- links, commits, processes, ports and the cells of an aligned table. Pure apart from `exists`.
local Width = require("kiwi.terminal.width")
local Utf8 = require("kiwi.terminal.utf8")

local Items = { maximum_parts = 8, maximum_lookups = 4000 }

-- Offered wherever a row has these fields, in every view. The first usable entry for a key wins.
Items.keys = {
  { key = "enter", title = "View", command = "less -N +{line} {file}" },
  { key = "enter", title = "View", command = "less {file}" },
  { key = "enter", title = "Go to folder", command = "cd {dir}" },
  { key = "enter", title = "Open link", action = "open-url", when = "url" },
  { key = "enter", title = "Show commit", command = "git show {hash} --" },
  { key = "enter", title = "Show process", command = "ps -o pid,ppid,user,%cpu,%mem,lstart,command -p {pid}" },
  { key = "enter", title = "Who uses it", command = "lsof -nP -i :{port}" },
  { key = "e", title = "Edit", command = [[sh -c '${EDITOR:-vi} "$@"' - +{line} {file}]] }, -- sh, so EDITOR may hold arguments in any shell
  { key = "e", title = "Edit", command = [[sh -c '${EDITOR:-vi} "$@"' - {file}]] },
  { key = "l", title = "List", command = "ls -la {dir}" },
  { key = "o", title = "Open in app", action = "open-file", when = "file" },
  { key = "o", title = "Open link", action = "open-url", when = "url" },
  { key = "x", title = "Quit process", command = "kill {pid}", confirm = true },
  { key = "i", title = "Insert", action = "insert", when = "item" },
  { key = "y", title = "Copy", action = "copy", when = "item" },
}

-- `exists(path)` answers "file", "dir" or nil for an absolute path; nil when the folder is not on this Mac.
function Items.locator(base, exists)
  local cache, left = {}, Items.maximum_lookups
  local locator = { base = base }
  function locator.kind(path)
    if not base or not exists or path == "" or #path > 1024 or path:find("%c") then return nil end
    if path:sub(1, 1) ~= "/" then path = base .. "/" .. path end
    if cache[path] == nil then
      if left == 0 then return nil end
      left, cache[path] = left - 1, exists(path) or false
    end
    return cache[path] or nil
  end
  function locator.root()
    if locator.found_root == nil then
      local directory = base
      while directory and directory ~= "" and not locator.kind(directory .. "/.git") do directory = directory:match("^(.+)/[^/]*$") end
      locator.found_root = directory and directory ~= "" and directory or false
    end
    return locator.found_root or nil
  end
  return locator
end

-- Turns `data.path` into `file` or `dir` once it is known to exist. `prefix` is a -C folder, `from_root` a path git printed from the top.
function Items.locate(data, locator, prefix)
  data.file, data.dir = nil, nil
  local path = data.path
  if type(path) ~= "string" or path == "" then return data end
  if data.from_root and path:sub(1, 1) ~= "/" then
    local root = locator.root()
    if not root then return data end
    if root ~= locator.base or prefix then path = root .. "/" .. path end
  end
  local kind = locator.kind(path)
  if not kind then return data end
  if prefix and path:sub(1, 1) ~= "/" then path = prefix .. "/" .. path end
  if kind == "dir" then
    data.dir = path:match("^[/.]") and path or "./" .. path -- so CDPATH and names like - are not special
  else
    data.file = path:match("^[-+]") and "./" .. path or path -- less and editors read a leading + as a command
  end
  return data
end

local function trim(text) return text:match("^%s*(.-)%s*$") end
Items.trim = trim

function Items.lines(text)
  local lines = {}
  for line in (text:gsub("\r", "") .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  return lines
end

local function clean_url(url)
  while true do
    local last = url:sub(-1)
    if last:find("[.,;:!?*]") then url = url:sub(1, -2)
    elseif last == ")" and select(2, url:gsub("%(", "")) < select(2, url:gsub("%)", "")) then url = url:sub(1, -2)
    elseif last == "]" and not url:find("[", 1, true) then url = url:sub(1, -2)
    else return url end
  end
end

-- Every actionable part of one line, most specific first.
function Items.find(line, locator)
  local parts, seen = {}, {}
  local function add(part)
    if part.item == nil or part.item == "" or seen[part.item] or #parts >= Items.maximum_parts then return end
    seen[part.item] = true
    parts[#parts + 1] = part
  end
  local function path(name, number, column)
    if not locator.kind(name, number) then return false end
    add({ item = name, path = name, line = number, column = column })
    return true
  end
  local whole = trim(line)
  if whole == "" or #line > 8192 then return parts end
  if path(whole) or path((whole:gsub("[/*@=|]$", ""))) then return parts end
  local rest = line:gsub("%f[%w][Hh][Tt][Tt][Pp][Ss]?://[^%s<>\"'`\\{}]+", function(url)
    url = clean_url(url)
    if url:match("^%a+://[^/?#]") then add({ item = url, url = url }) end
    return (" "):rep(#url)
  end)
  -- Names with spaces only work from the start of the line, where a tool prints FILE:LINE.
  local name, number, column = whole:match("^(.-):(%d+):(%d+)")
  if not (name and path(name, number, column)) then
    name, number = whole:match("^(.-):(%d+)%f[^%d]")
    if name then path(name, number) end
  end
  for quoted, at in rest:gmatch('File "([^"]+)", line (%d+)') do path(quoted, at) end
  for quoted in rest:gmatch("[\"'`]([^\"'`]+)[\"'`]") do
    if quoted:find("[/.]") then path(quoted) end
  end
  for token in rest:gmatch("%S+") do
    token = token:gsub("^file://", ""):gsub("^[%(%[<\"'`]+", ""):gsub("[%]>\"'`,;]+$", "")
    local file, at, across = token:match("^(.-)%((%d+),(%d+)%)")
    if not file then
      token = token:gsub("%)[:.]?$", "")
      file, at, across = token:match("^(.-):(%d+):(%d+)")
      if not file then file, at = token:match("^(.-):(%d+)%f[^%d]") end
    end
    if file and file ~= "" and path(file, at, across) then -- done
    else
      token = token:gsub("[:.]+$", "")
      if not (token:find("[/.]") and token ~= "/" and token:find("%w") and path(token)) then
        local before = token:match("^([^:]+):.") -- grep without line numbers
        if before and before:find("[/.]") then path(before) end
      end
    end
  end
  if locator.root() then
    for hash in rest:gmatch("%f[%w](%x+)%f[^%w]") do
      if #hash >= 7 and #hash <= 40 and hash:find("%d") and hash:find("%l") and not hash:find("%u") then add({ item = hash, hash = hash }) end
    end
  end
  local lower = rest:lower()
  for pid in lower:gmatch("%f[%w]pid%s*[:=]?%s*(%d+)%f[%W]") do add({ item = pid, pid = pid }) end
  for port in lower:gmatch("%f[%w]port%s*[:=]?%s*(%d+)%f[%W]") do add({ item = port, port = port }) end
  for port in lower:gmatch("[%w%]*]:(%d+) %(listen%)") do add({ item = port, port = port }) end
  for host, port in lower:gmatch("(%f[%w][%w.]+):(%d+)%f[%W]") do
    if host == "localhost" or host == "0.0.0.0" or host:match("^127%.") then add({ item = port, port = port }) end
  end
  return parts
end

-- Byte offsets by display column, for lines whose glyphs are not one column each.
local function columns_of(line)
  if not line:find("[\128-\255]") then return nil end
  local map, column, byte = {}, 0, 1
  local decoder = Utf8.Decoder.new(function(point, glyph)
    local width = (point >= 0x300 and point <= 0x36f or point == 0x200d or point >= 0xfe00 and point <= 0xfe0f) and 0 or Width.columns({ point })
    for offset = 0, width - 1 do map[column + offset] = byte end
    column, byte = column + width, byte + #glyph
  end)
  for index = 1, #line do decoder:feed_byte(line:byte(index)) end
  decoder:finish()
  map.width = column
  return map
end

local function slice(line, map, first, last)
  if not map then return line:sub(first + 1, last) end
  if first >= map.width then return "" end
  return line:sub(map[first], last and last < map.width and map[last] - 1 or -1)
end

local function field_name(header) return (header:lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")) end

local function upper_header(line)
  local count = 0
  for word in line:gmatch("%S+") do
    if not word:match("^[%u%%#][%u%d%%/()_#:-]*$") then return false end
    count = count + 1
  end
  return count >= 2
end

-- Reads a table whose first line is a header. `wanted` names headers in mixed case; without it only an ALL CAPITALS header counts.
function Items.table(lines, wanted)
  local top
  for index = 1, math.min(#lines, 8) do
    local line = lines[index]
    if wanted then
      local at = 1
      for _, header in ipairs(wanted) do
        local first, last = line:find(header, at, true)
        at = first and last + 1
        if not at then break end
      end
      if at then top = index; break end
    elseif upper_header(line) then top = index; break end
  end
  if not top then return nil end
  local starts, names, single, single_names = {}, {}, {}, {}
  for first, word in lines[top]:gmatch("()(%S+)") do single[#single + 1], single_names[#single_names + 1] = first - 1, word end
  local at = 1
  while true do -- header cells are separated by two spaces, words inside one by a single space
    local first = lines[top]:find("%S", at)
    if not first then break end
    local gap = lines[top]:find("%s%s", first) or #lines[top] + 1
    starts[#starts + 1], names[#names + 1] = first - 1, lines[top]:sub(first, gap - 1)
    at = gap
  end
  if wanted then starts, names = single, single_names end
  local body = {}
  for index = top + 1, #lines do
    if lines[index]:find("%S") then body[#body + 1] = { text = lines[index], columns = columns_of(lines[index]) } end
  end
  if #body == 0 then return nil end
  -- A row that does not line up is shown without fields: a wrong cell would be the wrong target.
  local function fits(line)
    for column = 2, #starts do
      if slice(line.text, line.columns, starts[column] - 1, starts[column]):find("%S") then return false end
    end
    return true
  end
  local aligned = 0
  for index = 1, math.min(#body, 64) do if fits(body[index]) then aligned = aligned + 1 end end
  local by_position = #starts >= 2 and aligned >= 0.8 * math.min(#body, 64)
  if not by_position then
    if lines[top]:find("%u ID%f[%W]") then return nil end -- CONTAINER ID is one column, which counting words gets wrong
    starts, names = single, single_names
  end
  local rows = {}
  for _, line in ipairs(body) do
    local row = { text = line.text, cells = {} }
    if by_position and fits(line) then
      for column = 1, #starts do row.cells[column] = trim(slice(line.text, line.columns, column == 1 and 0 or starts[column], starts[column + 1])) end
    elseif not by_position then -- right-aligned numbers: count words, and let the last column keep its spaces
      local position = 1
      for column = 1, #names do
        local first, last = line.text:find(column == #names and "%S.*" or "%S+", position)
        if not first then break end
        row.cells[column], position = trim(line.text:sub(first, last)), last + 1
      end
    end
    for column, cell in ipairs(row.cells) do
      local name = field_name(names[column])
      if name ~= "" and name ~= "text" and name ~= "cells" and row[name] == nil and cell ~= "" then row[name] = cell end
    end
    rows[#rows + 1] = row
  end
  return rows, names, lines[top]
end

local identity = { pid = 1, container_id = 2, image_id = 3, id = 4, name = 5, names = 6 }

-- The view for any command nothing more specific knows.
function Items.rows(text, locator, maximum)
  local lines = Items.lines(text)
  local found, names = Items.table(lines)
  local rows = {}
  if found and #names >= 2 then
    for _, entry in ipairs(found) do
      if #rows >= maximum then return rows, true end
      local parts, best = {}, nil
      for column, cell in ipairs(entry.cells) do
        local name = field_name(names[column])
        local inner = cell ~= "" and Items.find(cell, locator)[1]
        if cell ~= "" then
          local part = inner and (inner.port or inner.item == cell) and inner or { item = cell }
          if (name == "pid" or name == "port") and cell:match("^%d+$") then part[name] = cell end
          parts[#parts + 1] = part
          if identity[name] and (not best or identity[name] < best.rank) then best = { rank = identity[name], index = #parts } end
        end
      end
      if #parts == 0 then parts = Items.find(entry.text, locator) end
      rows[#rows + 1] = { text = entry.text, parts = parts, part = best and best.index or 1 }
    end
    return rows
  end
  for _, line in ipairs(lines) do
    local parts = Items.find(line, locator)
    if #parts > 0 then
      if #rows >= maximum then return rows, true end
      rows[#rows + 1] = { text = line, parts = parts }
    end
  end
  return rows
end

return Items
