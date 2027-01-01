-- What a pane's command regions say about its commands: which one runs, for how
-- long, how long it should take, which failed, and where each one sits in the
-- history. Views share this. It draws nothing and reads no clock; callers pass the time.
local Folds = require("kiwi.terminal.folds")
local Tuning = require("kiwi.tuning")
local Status = { history_limit = 256, sample_limit = 8, minimum_samples = 3, mark_step = 4 }
local History = {}
History.__index = History

-- Durations of successful runs by command line and directory, in memory only.
function Status.new_history(limit)
  return setmetatable({ limit = limit or Status.history_limit, entries = {}, count = 0, tick = 0 }, History)
end

function History:add(key, seconds)
  local entry = self.entries[key]
  if not entry then
    if self.count >= self.limit then
      local oldest
      for candidate, value in pairs(self.entries) do
        if not oldest or value.used < self.entries[oldest].used then oldest = candidate end
      end
      self.entries[oldest], self.count = nil, self.count - 1
    end
    entry = {}
    self.entries[key], self.count = entry, self.count + 1
  end
  self.tick = self.tick + 1
  entry.used = self.tick
  entry[#entry + 1] = seconds
  if #entry > Status.sample_limit then table.remove(entry, 1) end
end

-- The median, so one cold or cached run does not move it much.
function History:estimate(key)
  local entry = key and self.entries[key]
  if not entry or #entry < Status.minimum_samples then return nil end
  local sorted = { unpack(entry) }
  table.sort(sorted)
  local middle = math.floor((#sorted + 1) / 2)
  return #sorted % 2 == 1 and sorted[middle] or (sorted[middle] + sorted[middle + 1]) / 2
end

-- "running", "failed", "succeeded" or "unknown"; nil when no command ran, as after an empty line.
function Status.outcome(region)
  if not region or not region.output_start then return nil end
  if region.state == "output" then return "running" end
  if region.exit_status == nil then return "unknown" end
  return region.exit_status == 0 and "succeeded" or "failed"
end

function Status.running(regions)
  return Status.outcome(regions.open) == "running" and regions.open or nil
end

-- The latest finished command, or the latest with this outcome.
function Status.last(regions, outcome)
  for index = #regions.regions, 1, -1 do
    local found = Status.outcome(regions.regions[index])
    if found and found ~= "running" and (not outcome or found == outcome) then return regions.regions[index] end
  end
end

function Status.elapsed(region, now)
  local finish = region.finished_at or now
  return region.started_at and finish and math.max(0, finish - region.started_at) or nil
end

function Status.key(region)
  return region.title and region.title .. "\0" .. (region.directory or "") or nil
end

-- Name new commands while their text is still on screen, and learn how long
-- finished ones took. Does nothing until a marker arrives. `finished(region, state)` hears of each one that ended.
function Status.observe(state, history, finished)
  local regions = state.command_regions
  local running = Status.running(regions)
  if running and state.active_screen ~= state.primary then running.full_screen = true end -- an editor or pager, not work to time
  if regions.observed == regions.revision then return false end
  regions.observed = regions.revision
  for index = #regions.regions, 1, -1 do
    local region = regions.regions[index]
    if region.settled then break end
    local outcome = Status.outcome(region)
    if outcome and region.title == nil then
      local directory = region.cwd_id and state.shell.directories[region.cwd_id]
      region.title, region.directory = state:command_text(region) or false, directory and directory.uri
    end
    if region ~= regions.open then
      region.settled = true
      local key, seconds = Status.key(region), Status.elapsed(region)
      if outcome == "succeeded" and key and seconds and not region.full_screen then history:add(key, seconds) end
      if finished and outcome then finished(region, state) end
    end
  end
  return true
end

-- The running command, or else the last one that finished.
function Status.current(regions, now, history)
  local region = Status.running(regions) or Status.last(regions)
  if not region then return nil end
  return { region = region, outcome = Status.outcome(region), elapsed = Status.elapsed(region, now),
    estimate = history and history:estimate(Status.key(region)), full_screen = region.full_screen }
end

function Status.clock(seconds)
  seconds = math.floor(seconds)
  if seconds >= 3600 then return string.format("%dh %02dm", math.floor(seconds / 3600), math.floor(seconds / 60) % 60) end
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

function Status.duration(seconds)
  if seconds < 10 then return string.format("%.1f s", seconds) end
  return seconds < 60 and math.floor(seconds) .. " s" or Status.clock(seconds)
end

-- An estimate rounded to what it is worth, or nil when too short to show.
function Status.about(estimate)
  if not estimate or estimate < 1 then return nil end
  return Status.clock(estimate < 60 and estimate + 0.5 or math.floor(estimate / 5 + 0.5) * 5)
end

-- The timer's text, and the seconds until it reads differently (nil: never).
function Status.timer(current, threshold)
  local elapsed = current and not current.full_screen and current.elapsed
  if not elapsed then return nil end
  if current.outcome ~= "running" then
    if elapsed < threshold then return nil end
    return (current.outcome == "failed" and "Failed after " or "Took ") .. Status.duration(elapsed)
  end
  if elapsed < threshold then return nil, threshold - elapsed end
  local text, estimate = Status.clock(elapsed), current.estimate
  local about = Status.about(estimate)
  if about then text = text .. (elapsed <= estimate and " of about " or ", usually about ") .. about end
  local unit = elapsed < 3600 and 1 or 60 -- hours show no seconds, so they need no wake each second
  return text, unit - elapsed % unit
end

-- One mark per occupied step of a strip `height` points tall, top first, each
-- { y, kind, region, count }. A failure takes the place of other commands in
-- its step, and the running command moves a failure aside instead of hiding it.
function Status.marks(state, height)
  local steps = math.floor(height / Status.mark_step)
  if state.active_screen ~= state.primary or steps < 1 or #state.command_regions.regions == 0 then return {} end
  local history, on_screen, slots = state.scrollback:size(), {}, {}
  for row = 0, state.rows - 1 do on_screen[state.primary.rows[row].line_id] = history + row + 1 end
  local total = Folds.size(state) + state.rows -- the track the scroll bar shows
  local function row_of(position)
    return position and position.scope == "primary" and (on_screen[position.line_id] or state.scrollback:position(position.line_id))
  end
  local newest = {} -- a later command on the same line was drawn over the earlier one, as a watched command is
  for _, region in ipairs(state.command_regions.regions) do
    local start = region.prompt_start or region.start
    if start and Status.outcome(region) then newest[start.line_id] = region end
  end
  for _, region in ipairs(state.command_regions.regions) do
    local kind = Status.outcome(region)
    local start = region.prompt_start or region.start
    if start and newest[start.line_id] ~= region or Tuning.command_map_show == "failed" and kind ~= "failed" then kind = nil end
    local row = kind and (row_of(region.prompt_start or region.start) or row_of(region.output_start))
    if row then
      local step = math.min(steps - 1, math.floor((Folds.shown(state, row) - 1) / total * height / Status.mark_step))
      local mark, count = slots[step], 1
      if mark then
        count = mark.count + 1
        if kind == "running" and mark.kind == "failed" then
          local aside = step > 0 and step - 1 or steps > 1 and step + 1 or nil
          if aside and not (slots[aside] and slots[aside].kind == "failed") then
            mark.count = mark.count + (slots[aside] and slots[aside].count or 0)
            slots[aside], count = mark, 1
          end
        elseif mark.kind == "failed" and kind ~= "failed" then
          mark.count, kind = count, nil -- the failure stays
        end
      end
      if kind then slots[step] = { kind = kind, region = region, count = count } end
    end
  end
  local marks = {}
  for step = 0, steps - 1 do
    local mark = slots[step]
    if mark then mark.y = step * Status.mark_step; marks[#marks + 1] = mark end
  end
  return marks
end

return Status
