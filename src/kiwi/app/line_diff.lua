local LineDiff = { maximum_lines = 20000, maximum_edits = 500 }

local units = {}
for unit in ("ns us \194\181s \206\188s ms s sec secs second seconds min mins minute minutes m h hr hrs hour hours"):gmatch("%S+") do units[unit] = true end

local function duration(space, unit)
  if units[unit] and not (space ~= "" and (unit == "m" or unit == "h")) then return "<duration>" end -- "5 m" is rarely minutes
end

-- Hides what differs between two runs of the same thing: times, dates and addresses.
-- A bare 12:34 stays, because linters print line:column that way.
function LineDiff.mask(line)
  if not line:find("%d") then return line end
  local masked = line:gsub("%f[%w]0x%x+", "<address>")
    :gsub("%f[%w]%d%d%d%d%-%d%d%-%d%d[T ]%d%d:%d%d[%d:.,]*", "<time>")
    :gsub("%f[%w]%d%d%d%d%-%d%d%-%d%d%f[%W]", "<date>")
    :gsub("%f[%w:.]%d%d?:%d%d:%d%d%f[^%d][.,]?%d*", "<time>")
    :gsub("%f[%w:.]%d%d?:%d%d ?[AaPp][Mm]%f[%W]", "<time>")
    :gsub("%f[%w.]%d+h ?%d+m ?[%d.]*s?%f[%W]", "<duration>"):gsub("%f[%w.]%d+m ?[%d.]+s%f[%W]", "<duration>")
    :gsub("%f[%w.]%d[%d.,]*( ?)([%a\194\206\181\188]+)%f[%W]", duration)
  if masked == line then return line end
  return (masked:gsub("%s+", " "):gsub("==+", "=="):gsub("%-%-+", "--")) -- padding moves with the width of a time
end

-- Returns operations { kind, text } in order, then { added, removed, masked }.
function LineDiff.compare(old, new, options)
  options = options or {}
  local maximum_lines, maximum_edits = options.max_lines or LineDiff.maximum_lines, options.max_edits or LineDiff.maximum_edits
  if #old > maximum_lines or #new > maximum_lines then return nil, "too-different" end
  local a, b = old, new
  if options.mask then
    a, b = {}, {}
    for index, line in ipairs(old) do a[index] = options.mask(line) end
    for index, line in ipairs(new) do b[index] = options.mask(line) end
  end
  local prefix, old_last, new_last = 0, #a, #b
  while prefix < old_last and prefix < new_last and a[prefix + 1] == b[prefix + 1] do prefix = prefix + 1 end
  while old_last > prefix and new_last > prefix and a[old_last] == b[new_last] do old_last, new_last = old_last - 1, new_last - 1 end
  local n, m = old_last - prefix, new_last - prefix
  local reach, trace, edits = { [1] = 0 }, {}, nil
  for depth = 0, math.min(maximum_edits, n + m) do
    local before = {}
    for diagonal = -depth - 1, depth + 1 do before[diagonal] = reach[diagonal] end
    trace[depth] = before
    for diagonal = -depth, depth, 2 do
      local x
      if diagonal == -depth or (diagonal ~= depth and reach[diagonal - 1] < reach[diagonal + 1]) then x = reach[diagonal + 1]
      else x = reach[diagonal - 1] + 1 end
      local y = x - diagonal
      while x < n and y < m and a[prefix + x + 1] == b[prefix + y + 1] do x, y = x + 1, y + 1 end
      reach[diagonal] = x
      if x >= n and y >= m then edits = depth; break end
    end
    if edits then break end
  end
  if not edits then return nil, "too-different" end
  local kept, x, y = {}, n, m -- new line -> old line
  for depth = edits, 0, -1 do
    local before, diagonal = trace[depth], x - y
    local down = diagonal == -depth or (diagonal ~= depth and before[diagonal - 1] < before[diagonal + 1])
    local previous = down and diagonal + 1 or diagonal - 1
    local previous_x = depth == 0 and 0 or before[previous]
    local previous_y = depth == 0 and 0 or previous_x - previous
    while x > previous_x and y > previous_y do kept[prefix + y], x, y = prefix + x, x - 1, y - 1 end
    x, y = previous_x, previous_y
  end
  local operations, stats, old_index, new_index = {}, { added = 0, removed = 0, masked = 0 }, 1, 1
  local function add(kind, text) operations[#operations + 1] = { kind = kind, text = text } end
  while old_index <= #old or new_index <= #new do
    local match = new_index <= prefix and new_index or new_index > new_last and new_index - new_last + old_last or kept[new_index]
    if new_index > #new then match = nil end
    if match and match == old_index then
      if old[old_index] ~= new[new_index] then stats.masked = stats.masked + 1 end
      add("same", new[new_index])
      old_index, new_index = old_index + 1, new_index + 1
    else -- all removed lines of a change, then all added ones
      local stop = new_index
      while stop <= new_last and not kept[stop] do stop = stop + 1 end
      local old_stop = stop <= new_last and kept[stop] or old_last + 1
      while old_index < old_stop do add("removed", old[old_index]); old_index, stats.removed = old_index + 1, stats.removed + 1 end
      while new_index < stop do add("added", new[new_index]); new_index, stats.added = new_index + 1, stats.added + 1 end
    end
  end
  return operations, stats
end

local marks = { added = "+ ", removed = "- ", same = "  " }

-- Returns lines, and the kind of each line that changed.
function LineDiff.render(operations, context)
  context = context or 3
  local near, lines, kinds = {}, {}, {}
  for index, operation in ipairs(operations) do
    if operation.kind ~= "same" then for row = index - context, index + context do near[row] = true end end
  end
  local index = 1
  while index <= #operations do
    local stop = index
    while operations[stop] and not near[stop] do stop = stop + 1 end
    if stop - index > 1 then
      lines[#lines + 1], index = "··· " .. (stop - index) .. " unchanged lines", stop
    else
      local operation = operations[index]
      lines[#lines + 1] = marks[operation.kind] .. operation.text
      if operation.kind ~= "same" then kinds[#lines] = operation.kind end
      index = index + 1
    end
  end
  return lines, kinds
end

return LineDiff
