local bit = require("bit")
local ffi = require("ffi")
local Command = require("kiwi.process.session_command")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")

ffi.cdef[[
void *opendir(const char *name);
int closedir(void *dir);
]]

local Checkpoint = {}
local maximum_bytes = 512 * 1024
local maximum_windows, maximum_panes = 32, 64
local staging_size = maximum_panes * 4
local fields = {
  "session_windows", "window_panes", "window_index", "window_active", "window_zoomed_flag",
  "window_width", "window_height", "pane_left", "pane_top", "pane_width", "pane_height",
  "pane_active", "window_name", "pane_current_path",
}
local list_format = {}
for index, name in ipairs(fields) do list_format[index] = "#{" .. name .. "}" end
list_format = table.concat(list_format, "|")

local function tmux(...)
  -- -u keeps non-ASCII session and window names intact whatever the locale.
  local arguments = { "tmux", "-u", "-L", "kiwi", ... }
  local output, status = Command.run(arguments, { TMUX = false }, maximum_bytes)
  assert(output, status)
  assert(status.kind == "exit" and status.code == 0,
    arguments[5] .. " failed" .. (output ~= "" and (": " .. output:gsub("%s+$", "")) or ""))
  return (output:gsub("[\r\n]+$", ""))
end

local function safe_text(value, maximum)
  return type(value) == "string" and #value > 0 and #value <= maximum and not value:find("[%c;]")
end

local function integer(value, low, high)
  return type(value) == "number" and value >= low and value <= high and value % 1 == 0
end

-- Infer the split tree from pane rectangles. A split in tmux is one cell wide,
-- so a cut is valid only where no pane crosses or occupies the divider.
local function split_tree(panes, x, y, width, height)
  if #panes == 1 then
    local pane = panes[1]
    assert(pane.x == x and pane.y == y and pane.w == width and pane.h == height, "inconsistent tmux pane dimensions")
    return { x = x, y = y, w = width, h = height, pane = pane }
  end
  for _, axis in ipairs({ { "x", "w" }, { "y", "h" } }) do
    local start, size = axis[1], axis[2]
    for _, candidate in ipairs(panes) do
      local cut = candidate[start] + candidate[size]
      if cut < (start == "x" and x + width - 1 or y + height - 1) then
        local low, high = {}, {}
        for _, pane in ipairs(panes) do
          if pane[start] + pane[size] <= cut then
            low[#low + 1] = pane
          elseif pane[start] > cut then
            high[#high + 1] = pane
          else
            break
          end
        end
        if #low > 0 and #high > 0 and #low + #high == #panes then
          local first, second
          if start == "x" then
            first = split_tree(low, x, y, cut - x, height)
            second = split_tree(high, cut + 1, y, x + width - cut - 1, height)
          else
            first = split_tree(low, x, y, width, cut - y)
            second = split_tree(high, x, cut + 1, width, y + height - cut - 1)
          end
          return { x = x, y = y, w = width, h = height, first = first, second = second, horizontal = start == "x" }
        end
      end
    end
  end
  error("tmux panes do not form a split layout")
end

local function validate(snapshot, require_directories)
  assert(type(snapshot) == "table" and snapshot.version == 1 and type(snapshot.windows) == "table"
    and #snapshot.windows > 0 and #snapshot.windows <= maximum_windows, "invalid tmux checkpoint version or window count")
  local pane_count, active_windows, previous_index = 0, 0, -1
  local trees = {}
  for index, window in ipairs(snapshot.windows) do
    assert(type(window) == "table" and safe_text(window.name, 512)
      and integer(window.index, previous_index + 1, 10000) and type(window.active) == "boolean"
      and integer(window.w, 2, 1000) and integer(window.h, 2, 1000) and type(window.panes) == "table"
      and #window.panes > 0, "invalid tmux checkpoint window")
    previous_index = window.index
    active_windows = active_windows + (window.active and 1 or 0)
    pane_count = pane_count + #window.panes
    assert(pane_count <= maximum_panes, "tmux checkpoint exceeds its pane limit")
    local active_panes = 0
    for _, pane in ipairs(window.panes) do
      assert(type(pane) == "table" and integer(pane.x, 0, window.w - 1) and integer(pane.y, 0, window.h - 1)
        and integer(pane.w, 1, window.w - pane.x) and integer(pane.h, 1, window.h - pane.y)
        and type(pane.active) == "boolean" and safe_text(pane.cwd, Filesystem.maximum_path_bytes)
        and pane.cwd:sub(1, 1) == "/", "invalid tmux checkpoint pane or directory")
      active_panes = active_panes + (pane.active and 1 or 0)
      if require_directories then
        local dir = ffi.C.opendir(pane.cwd)
        assert(dir ~= nil, "cannot open saved directory " .. pane.cwd)
        ffi.C.closedir(dir)
      end
    end
    assert(active_panes == 1, "tmux checkpoint needs one active pane per window")
    trees[index] = split_tree(window.panes, 0, 0, window.w, window.h)
  end
  assert(active_windows == 1, "tmux checkpoint needs one active window")
  return trees
end

local function capture(name)
  local output = tmux("list-panes", "-s", "-t", "=" .. name, "-F", list_format)
  local snapshot = { version = 1, windows = {} }
  local by_index, windows_expected = {}, nil
  for line in output:gmatch("[^\r\n]+") do
    local row = {}
    for field in (line .. "|"):gmatch("(.-)|") do row[#row + 1] = field end
    assert(#row <= #fields, "tmux window names and directories containing | cannot be saved")
    assert(#row == #fields, "tmux pane metadata contains an unsupported control character")
    for index = 1, 12 do
      assert(row[index]:match("^%d+$"), "invalid tmux pane metadata")
      row[index] = tonumber(row[index])
    end
    assert(row[5] == 0, "unzoom tmux panes before saving a checkpoint")
    local window, window_index = by_index[row[3]], row[3]
    if not window then
      window = { index = window_index, active = row[4] == 1, w = row[6], h = row[7], name = row[13],
        panes = {}, panes_expected = row[2] }
      by_index[window_index] = window
      snapshot.windows[#snapshot.windows + 1] = window
    end
    windows_expected = windows_expected or row[1]
    assert(windows_expected == row[1] and window.panes_expected == row[2], "inconsistent tmux pane counts")
    window.panes[#window.panes + 1] = {
      x = row[8], y = row[9], w = row[10], h = row[11], active = row[12] == 1, cwd = row[14],
    }
  end
  assert(windows_expected == #snapshot.windows, "incomplete tmux session listing")
  for _, window in ipairs(snapshot.windows) do
    assert(window.panes_expected == #window.panes, "incomplete tmux window listing")
    window.panes_expected = nil
  end
  table.sort(snapshot.windows, function(a, b) return a.index < b.index end)
  validate(snapshot)
  return snapshot
end

local function layout(node, ids)
  local geometry = ("%dx%d,%d,%d"):format(node.w, node.h, node.x, node.y)
  if node.pane then return geometry .. "," .. ids[node.pane]:sub(2) end
  return geometry .. (node.horizontal and "{" or "[") .. layout(node.first, ids) .. ","
    .. layout(node.second, ids) .. (node.horizontal and "}" or "]")
end

local function layout_panes(node, panes)
  if node.pane then
    panes[#panes + 1] = node.pane
  else
    layout_panes(node.first, panes)
    layout_panes(node.second, panes)
  end
  return panes
end

local function tmux_layout(tree, ids)
  local encoded = layout(tree, ids)
  local checksum = 0
  for index = 1, #encoded do
    checksum = bit.band(bit.rshift(checksum, 1) + bit.lshift(bit.band(checksum, 1), 15) + encoded:byte(index), 65535)
  end
  return ("%04x,%s"):format(checksum, encoded)
end

local function tmux_format(value)
  return (value:gsub("#", "##"))
end

local function rebuild(name, snapshot, trees)
  local parent = os.getenv("TMPDIR") or "/tmp"
  local temporary = ffi.new("char[?]", #parent + 28, parent .. "/.kiwi-restore-XXXXXX")
  assert(ffi.C.mkdtemp(temporary) ~= nil, "could not allocate a staging session name")
  local staging = "kiwi-restore-" .. ffi.string(temporary):sub(-6)
  ffi.C.rmdir(temporary)
  local created, active_window
  local ok, reason = pcall(function()
    local first = snapshot.windows[1]
    local first_panes = layout_panes(trees[1], {})
    -- Pass argv explicitly so tmux's default-command and the old pane's
    -- process do not control what the new shell runs.
    local shell = require("kiwi.process.pty").default_command()[1]
    assert(safe_text(shell, Filesystem.maximum_path_bytes), "unsupported default shell path")
    local first_pane = tmux("new-session", "-d", "-P", "-F", "#{pane_id}:#{window_index}", "-s", staging, "-n", tmux_format(first.name),
      "-x", tostring(staging_size), "-y", tostring(staging_size), "-c", tmux_format(first_panes[1].cwd), shell, "-l")
    created = true
    local pane_id, index_text = first_pane:match("^(%%%d+):(%d+)$")
    assert(pane_id, "could not identify the staged tmux pane")
    tmux("set-option", "-t", staging, "renumber-windows", "off")
    if tonumber(index_text) ~= first.index then
      tmux("move-window", "-s", staging .. ":" .. index_text, "-t", staging .. ":" .. first.index)
    end
    for index, window in ipairs(snapshot.windows) do
      local target = staging .. ":" .. window.index
      local panes = index == 1 and first_panes or layout_panes(trees[index], {})
      if index > 1 then
        pane_id = tmux("new-window", "-d", "-P", "-F", "#{pane_id}", "-t", target, "-n", tmux_format(window.name),
          "-c", tmux_format(panes[1].cwd), shell, "-l")
        assert(pane_id:match("^%%%d+$"), "could not identify the new tmux pane")
      end
      tmux("resize-window", "-t", target, "-x", tostring(staging_size), "-y", tostring(staging_size))
      local last_id = pane_id
      local ids = { [panes[1]] = last_id }
      for pane_index = 2, #panes do
        local pane = panes[pane_index]
        local id = tmux("split-window", "-d", "-P", "-F", "#{pane_id}", "-t", last_id, "-h", "-c", tmux_format(pane.cwd), shell, "-l")
        assert(id:match("^%%%d+$"), "could not identify the new tmux split")
        ids[pane], last_id = id, id
        tmux("select-layout", "-t", target, "even-horizontal")
      end
      tmux("select-layout", "-t", target, tmux_layout(trees[index], ids))
      tmux("resize-window", "-t", target, "-x", tostring(window.w), "-y", tostring(window.h))
      for _, pane in ipairs(window.panes) do
        if pane.active then tmux("select-pane", "-t", ids[pane]) end
      end
      if window.active then active_window = target end
    end
    tmux("select-window", "-t", active_window)
    local restored = capture(staging)
    for index, window in ipairs(restored.windows) do
      local expected = snapshot.windows[index]
      assert(expected and window.index == expected.index and window.name == expected.name
        and window.active == expected.active and window.w == expected.w and window.h == expected.h
        and #window.panes == #expected.panes,
        "tmux restored a different window geometry")
      local positions = {}
      for _, pane in ipairs(expected.panes) do positions[pane.x .. "," .. pane.y] = pane end
      for _, pane in ipairs(window.panes) do
        local old = positions[pane.x .. "," .. pane.y]
        assert(old and old.w == pane.w and old.h == pane.h and old.active == pane.active, "tmux restored a different split geometry")
        assert(old.cwd == pane.cwd or Filesystem.realpath(old.cwd) == pane.cwd, "tmux shell started outside its saved directory")
      end
      tmux("set-option", "-wu", "-t", staging .. ":" .. window.index, "window-size")
    end
    assert(#restored.windows == #snapshot.windows, "tmux restored the wrong number of windows")
    tmux("set-option", "-u", "-t", staging, "renumber-windows")
    -- tmux rejects renaming over an existing session, even if it appeared
    -- after validation. Only the private staging session can be rolled back.
    tmux("rename-session", "-t", "=" .. staging, name)
  end)
  if not ok and created then pcall(tmux, "kill-session", "-t", "=" .. staging) end
  assert(ok, reason)
end

-- Exposed for tests: rebuilding a layout string from rectangles is the part
-- most likely to drift from tmux's own format.
Checkpoint.split_tree, Checkpoint.validate, Checkpoint.tmux_layout = split_tree, validate, tmux_layout
Checkpoint.tmux_format = tmux_format

function Checkpoint.run(operation, name, path)
  assert(operation == "save" or operation == "restore", "usage: kiwi sessions save|restore NAME /absolute/checkpoint.json")
  assert(type(name) == "string" and #name <= 64 and name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$"), "invalid tmux session name")
  assert(safe_text(path, Filesystem.maximum_path_bytes) and path:match("^/.+[^/]$"), "enter an absolute checkpoint file path")
  if operation == "save" then
    assert(Filesystem.write_new_file(path, Json.encode(capture(name)) .. "\n"))
    return
  end
  local file, reason = io.open(path, "rb")
  assert(file, reason)
  local contents = file:read(maximum_bytes + 1)
  file:close()
  assert(contents and #contents <= maximum_bytes, "empty or oversized tmux checkpoint")
  local snapshot = Json.decode(contents, true)
  local trees = validate(snapshot, true)
  local discover = require("kiwi.process.tmux_sessions")
  local output, status = Command.run(discover.list_command(), { LC_ALL = "C", TMUX = false })
  assert(output, status)
  local sessions, message = discover.parse_list(output, status)
  assert(sessions, message)
  for _, session in ipairs(sessions) do
    assert(session.name ~= name, "a running tmux session already has this name")
  end
  rebuild(name, snapshot, trees)
end

return Checkpoint
