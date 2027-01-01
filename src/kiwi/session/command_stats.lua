-- What a list of finished commands (kiwi.session.command_log) adds up to. Pure: callers pass the time.
local Stats = { maximum_rows = 100, maximum_folders = 12, interrupted = 130 }

Stats.periods = { "day", "week", "month", "all" }
Stats.sorts = { "used", "slow", "failed", "time" }

local day = 86400

-- Local midnight `back` days before `now`; os.time puts a day below 1 into the month before.
local function midnight(now, back)
  local date = os.date("*t", now)
  return os.time({ year = date.year, month = date.month, day = date.day - back, hour = 0 })
end

local function median(values)
  if #values == 0 then return nil end
  table.sort(values)
  local middle = math.floor((#values + 1) / 2)
  return #values % 2 == 1 and values[middle] or (values[middle] + values[middle + 1]) / 2
end

local wrappers = { sudo = true, time = true, env = true, command = true, nohup = true, exec = true, builtin = true, noglob = true, caffeinate = true }

-- "git" for "FOO=1 sudo /usr/bin/git status".
function Stats.program(command)
  for word in command:gmatch("%S+") do
    if not word:find("^[%a_][%w_]*=") and not wrappers[word] and not word:find("^%-") then
      local name = word:gsub("^[({\"']+", ""):gsub("[\"');}]+$", "")
      return name:match("[^/]+$") or name
    end
  end
  return command:match("%S+") or command
end

-- Whether it failed; nil when that is unknown. Control-C is the user's doing, not a failure.
local function failure(entry)
  if entry.status == nil or entry.status == Stats.interrupted then return nil end
  return entry.status ~= 0
end

local function inside(directory, folder) return directory == folder or directory:sub(1, #folder + 1) == folder .. "/" end

-- The chart's steps, oldest first: { from, step = "hour" | "day" | "week" | "month" }.
local function buckets(period, first, now)
  local list, step = {}, period == "day" and "hour" or "day"
  if step == "hour" then
    local from = midnight(now, 0)
    while from <= now do list[#list + 1] = { from = from }; from = from + 3600 end
    return list, step
  end
  local days = period == "week" and 7 or period == "month" and 30 or math.max(7, math.floor((now - first) / day) + 1)
  local width = days <= 31 and 1 or days <= 217 and 7 or 30
  step = width == 1 and "day" or width == 7 and "week" or "month"
  for index = math.min(120, math.ceil(days / width)), 1, -1 do list[#list + 1] = { from = midnight(now, index * width - 1) } end
  return list, step
end

-- `query`: period, sort, by ("command" or "program"), folder (nil for all; what is below it counts).
function Stats.compute(entries, query, now)
  local from = query.period == "day" and midnight(now, 0) or query.period == "week" and midnight(now, 6) or query.period == "month" and midnight(now, 29) or 0
  local folders, folder_list, chosen, oldest = {}, {}, {}, now
  for _, entry in ipairs(entries) do
    if entry.at >= from then
      if entry.directory ~= "" then
        local folder = folders[entry.directory]
        if not folder then folder = { path = entry.directory, count = 0 }; folders[entry.directory], folder_list[#folder_list + 1] = folder, folder end
        folder.count = folder.count + 1
      end
      if not query.folder or inside(entry.directory, query.folder) then chosen[#chosen + 1] = entry; oldest = math.min(oldest, entry.at) end
    end
  end
  table.sort(folder_list, function(a, b) if a.count ~= b.count then return a.count > b.count end return a.path < b.path end)
  for index = #folder_list, Stats.maximum_folders + 1, -1 do folder_list[index] = nil end

  local chart, step = buckets(query.period, oldest, now)
  for _, bar in ipairs(chart) do bar.count, bar.failed = 0, 0 end
  local totals, groups, rows, durations = { count = #chosen, judged = 0, failed = 0, seconds = 0 }, {}, {}, {}
  for _, entry in ipairs(chosen) do
    local name = query.by == "program" and Stats.program(entry.command) or entry.command
    local group = groups[name]
    if not group then group = { name = name, count = 0, judged = 0, failed = 0, seconds = 0, last = 0, durations = {} }; groups[name], rows[#rows + 1] = group, group end
    local failed = failure(entry)
    group.count, group.last = group.count + 1, math.max(group.last, entry.at)
    if failed ~= nil then
      group.judged, totals.judged = group.judged + 1, totals.judged + 1
      if failed then group.failed, totals.failed = group.failed + 1, totals.failed + 1 end
    end
    if not entry.full_screen then -- an editor or pager waits for the user, not the other way round
      group.seconds, totals.seconds = group.seconds + entry.seconds, totals.seconds + entry.seconds
      group.durations[#group.durations + 1], durations[#durations + 1] = entry.seconds, entry.seconds
    end
    local low, high = 1, #chart
    while low < high do
      local middle = math.ceil((low + high) / 2)
      if chart[middle].from <= entry.at then low = middle else high = middle - 1 end
    end
    if chart[low] then chart[low].count = chart[low].count + 1; if failed then chart[low].failed = chart[low].failed + 1 end end
  end
  totals.typical, totals.different = median(durations), #rows
  for _, group in ipairs(rows) do group.typical, group.durations = median(group.durations), nil end

  local sort, kept = query.sort, {}
  for _, group in ipairs(rows) do
    if sort == "used" or (sort == "failed" and group.failed > 0) or ((sort == "slow" or sort == "time") and group.typical) then kept[#kept + 1] = group end
  end
  local value = ({ used = function(g) return g.count end, slow = function(g) return g.typical end, time = function(g) return g.seconds end, failed = function(g) return g.failed end })[sort]
  local second = sort == "failed" and function(g) return g.failed / g.judged end or function(g) return g.last end
  table.sort(kept, function(a, b)
    local left, right = value(a), value(b)
    if left ~= right then return left > right end
    left, right = second(a), second(b)
    if left ~= right then return left > right end
    return a.name < b.name
  end)
  for index = #kept, Stats.maximum_rows + 1, -1 do kept[index] = nil end
  return { totals = totals, chart = chart, step = step, folders = folder_list, rows = kept }
end

return Stats
