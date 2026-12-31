local LineDiff = require("kiwi.app.line_diff")
local TestResults = require("kiwi.app.test_results")

local Compare = { maximum_names = 8 }

local function output_lines(text)
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  if #lines > 1 and lines[1] == "" then table.remove(lines, 1) end -- the line break after the typed command
  while lines[#lines] and not lines[#lines]:find("%S") do lines[#lines] = nil end
  return lines
end

local function counted(count, noun) return count .. " " .. noun .. (count == 1 and "" or "s") end

local function named(title, names)
  local shown = table.concat(names, ", ", 1, math.min(#names, Compare.maximum_names))
  local more = #names > Compare.maximum_names and ", and " .. #names - Compare.maximum_names .. " more" or ""
  return title .. " (" .. #names .. "): " .. shown .. more
end

local function command_text(state, id)
  local region = state.command_regions.by_id[id]
  return region and region.command_text and region.command_text:match("^%s*(.-)%s*$")
end

local function directory(state, id)
  local region = state.command_regions.by_id[id]
  local entry = region and state.shell.directories[region.cwd_id]
  return entry and entry.path
end

-- The exact command line decides when both runs have one, else the label.
local function previous_run(state, blocks, position)
  local row = blocks.rows[position]
  local text, label = command_text(state, blocks.region_ids[row]), row[1]
  for index = position + 1, #blocks.rows do
    local candidate = blocks.rows[index]
    local id = blocks.region_ids[candidate]
    local other = command_text(state, id)
    if text and other then
      if text == other then return id end
    elseif label == candidate[1] and not label:find("^#%d+$") then return id end
  end
  local regions = state.command_regions.regions
  for index = #regions, 1, -1 do
    local region = regions[index]
    if text and region.id < blocks.region_ids[row] and region.state == "completed" and command_text(state, region.id) == text then return nil, "gone" end
  end
end

-- Returns text, nil, details for the output pager. Only a missing command returns nil, reason.
function Compare.build(state, region_id, limit)
  local blocks, reason = state:command_blocks()
  if not blocks then return nil, reason end
  local target = region_id or (state.command_region_navigation and state.command_region_navigation.id) or blocks.region_ids[blocks.rows[1]]
  local position
  for index, row in ipairs(blocks.rows) do if blocks.region_ids[row] == target then position = index; break end end
  if not position then return nil, "no-completed-output" end
  local new, new_reason, details = state:command_output(limit, target, true)
  if not new and new_reason ~= "over-limit" then return nil, new_reason end
  details = { title = "Compare", label = blocks.rows[position][1], exit_status = details and details.exit_status }
  local previous, gone = previous_run(state, blocks, position)
  if not previous then
    return gone and "The earlier run has scrolled out of this pane's history." or "No earlier run of this command in this pane.", nil, details
  end
  local old, old_reason, old_details = state:command_output(limit, previous, true)
  if not new or not old then
    return (not new and new_reason or old_reason) == "over-limit"
      and "The output is too long to compare (over " .. math.floor(limit / 1024) .. " KiB)."
      or "The earlier output is no longer kept.", nil, details
  end
  details.previous_exit_status = old_details.exit_status
  local old_lines, new_lines = output_lines(old), output_lines(new)
  local operations, stats = LineDiff.compare(old_lines, new_lines, { mask = LineDiff.mask })
  if not operations then return "The two runs are too different to compare line by line.", nil, details end
  local lines, tones = {}, {}
  if stats.added == 0 and stats.removed == 0 then
    lines[1] = stats.masked == 0 and "Nothing changed since the previous run."
      or "Nothing changed since the previous run, apart from times, dates or addresses."
  else
    details.added, details.removed = stats.added, stats.removed
    lines[1] = counted(stats.added, "line") .. " added, " .. stats.removed .. " removed, " .. #new_lines - stats.added .. " unchanged since the previous run."
    local failing, passing = TestResults.changes(old_lines, new_lines)
    if #failing > 0 then lines[#lines + 1] = named("Newly failing", failing); tones[#lines] = "removed" end
    if #passing > 0 then lines[#lines + 1] = named("Newly passing", passing); tones[#lines] = "added" end
  end
  local here, there = directory(state, target), directory(state, previous)
  if here and there and here ~= there then lines[#lines + 1] = "The previous run was in " .. there end
  if details.added then
    lines[#lines + 1] = ""
    local body, kinds = LineDiff.render(operations)
    for index, line in ipairs(body) do lines[#lines + 1], tones[#lines + 1] = line, kinds[index] end
  end
  details.tones = tones
  return table.concat(lines, "\n"), nil, details
end

-- What changed between two outputs, as a line or two with a tone each. Nil when nothing did.
function Compare.summary(old, new)
  local old_lines, new_lines = output_lines(old), output_lines(new)
  local operations, stats = LineDiff.compare(old_lines, new_lines, { mask = LineDiff.mask })
  if not operations then return { { "Very different from last time" } } end
  if stats.added == 0 and stats.removed == 0 then return nil end
  local lines = {}
  local failing, passing = TestResults.changes(old_lines, new_lines)
  if #failing > 0 then lines[#lines + 1] = { named("Newly failing", failing), "removed" } end
  if #passing > 0 then lines[#lines + 1] = { named("Newly passing", passing), "added" } end
  if #lines == 0 then lines[1] = { "Changed: " .. counted(stats.added, "line") .. " added, " .. stats.removed .. " removed" } end
  return lines
end

return Compare
