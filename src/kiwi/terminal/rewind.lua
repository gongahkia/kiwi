-- A pane's recent past, in memory only: its output with times, and a snapshot of
-- the screen before each stretch of it. Any moment is rebuilt by replaying from the
-- snapshot before it into a State of its own. See docs/evidence/2026-12-31-rewind.md.
--
-- Long pauses count as `idle_seconds` (the setting rewind-pause) in "activity" time, which the timeline shows,
-- so an hour of nothing does not squeeze the rest into a corner.
local ffi = require("ffi")
local Tuning = require("kiwi.tuning")
local Parser = require("kiwi.terminal.parser")
local Slabs = require("kiwi.terminal.slabs")
local Snapshot = require("kiwi.terminal.screen_snapshot")
local Status = require("kiwi.terminal.command_status")

local Rewind = {
  default_memory = 8 * 1024 * 1024, segment_bytes = 64 * 1024, segment_events = 4096, segment_seconds = 600,
  flood_seconds = 0.1, frame_seconds = 0.05, maximum_marks = 512, label_bytes = 160,
  step_seconds = 0.05, quiet_seconds = 0.02, settle_seconds = 0.25, resize_seconds = 0.25, overhead = 6500, -- Lua tables of one segment
}
Rewind.__index = Rewind
ffi.cdef[[ uint64_t clock_gettime_nsec_np(int); ]]
local event_array = ffi.typeof("struct { float time; uint32_t finish; }[?]")

-- Counts time asleep, unlike GLFW's clock, so "2 hours ago" is right after opening the lid.
function Rewind.now() return tonumber(ffi.C.clock_gettime_nsec_np(4)) / 1e9 end -- CLOCK_MONOTONIC_RAW

function Rewind.new(options)
  local self = setmetatable({ memory = options.memory or Rewind.default_memory, clock = options.clock or Rewind.now, line_id = 0, spans = {}, slabs = Slabs.new() }, Rewind)
  self:clear()
  return self
end

local function dispose(self, segment)
  self.used = self.used - segment.size - Snapshot.dispose(segment.snapshot)
  if segment.data then Snapshot.release(segment.data) end
  segment.data, segment.snapshot, segment.pieces, segment.gone = nil, nil, nil, true
end

local function idle_seconds() return Tuning.rewind_pause > 0 and Tuning.rewind_pause or math.huge end

function Rewind:clear()
  for index = self.first or 1, self.last or 0 do dispose(self, self.segments[index]) end
  self.segments, self.first, self.last, self.used = {}, 1, 0, 0
  self.marks, self.open_marks, self.settled, self.next_region = {}, {}, 0, 0
  self.activity, self.at, self.revision, self.replay = 0, nil, nil, nil
  self.idle_seconds = idle_seconds()
  self.flooding, self.pending = nil, nil
end

function Rewind:bytes()
  local open = self.segments[self.last]
  return self.used + (open and open.bytes or 0)
end

local function ready(parser) return parser.mode == "ground" and parser.utf8.remaining == 0 end

local function advance(self, now)
  local at = self.at or now
  self.activity, self.at = self.activity + math.min(math.max(0, now - at), self.idle_seconds), math.max(at, now)
end

local function seal(self, segment)
  if not segment or segment.data or segment.events then return end
  local count = segment.count
  if count > 0 then
    local text, events = table.concat(segment.pieces), event_array(count)
    for index = 1, count do events[index - 1].time, events[index - 1].finish = segment.times[index] - segment.time, segment.finishes[index] end
    segment.data, segment.events = Snapshot.pack(text, #text, self.slabs), events
    self.used, segment.size = self.used + segment.data.stored + 8 * count, segment.size + segment.data.stored + 8 * count
  end
  segment.pieces, segment.times, segment.finishes, segment.activities, segment.bytes, segment.text = nil, nil, nil, nil, 0, nil
end

local function trim(self)
  while self.used > self.memory and self.first < self.last do
    dispose(self, self.segments[self.first])
    self.segments[self.first], self.first = nil, self.first + 1
  end
  local oldest = self.segments[self.first]
  while self.marks[1] and (self.marks[1].activity < oldest.activity or #self.marks > Rewind.maximum_marks) do table.remove(self.marks, 1).listed = false end
end

-- Begin a stretch of output at the present screen.
local function begin(self, state, time, replace)
  local previous = self.segments[self.last]
  local snapshot = Snapshot.capture(state, previous and previous.snapshot, self.slabs)
  if not snapshot then self:clear(); self.pending = true; return end
  if previous and previous.count == 0 and (replace and time - previous.time < Rewind.resize_seconds or time <= previous.time) then
    dispose(self, previous) -- a window being resized, or nobody could have seen it
    self.segments[self.last], self.last = nil, self.last - 1
  else seal(self, previous) end
  advance(self, time)
  self.idle_seconds = idle_seconds()
  local size, overhead = Snapshot.size(snapshot), Rewind.overhead + (snapshot.widget_bytes or 0)
  self.used = self.used + size + overhead
  self.last = self.last + 1
  self.segments[self.last] = { number = self.last, idle_seconds = self.idle_seconds, time = self.at, activity = self.activity, snapshot = snapshot, count = 0, bytes = 0,
    pieces = {}, times = {}, finishes = {}, activities = {}, size = overhead, images = { count = 0 } }
  self.primary, self.alternate, self.palette, self.pending = state.primary, state.alternate, state.palette_generation, nil
  trim(self)
end

local function changed_outside(self, state)
  return state.primary ~= self.primary or state.alternate ~= self.alternate or state.palette_generation ~= self.palette
end

-- Record what is on screen now, if it is not already.
function Rewind:settle(state, parser)
  local now = self.clock()
  if self.last < self.first or self.pending or self.idle_seconds ~= idle_seconds() or changed_outside(self, state) then
    -- Mid-sequence there is nothing to replay from; wait for the sequence to end.
    if ready(parser) then begin(self, state, now, true) else self.pending = true end
  elseif self.flooding and now - self.at > Rewind.quiet_seconds and ready(parser) then
    self.flooding = nil
    begin(self, state, self.at)
  end
  return now
end

-- Around every write of output.
function Rewind:before(state, parser)
  self.now = self:settle(state, parser)
  local segment = self.segments[self.last]
  parser.image_spans, state.image_log = self.spans, segment and segment.images
end

local function without(bytes, spans)
  local kept, from = {}, 1
  for index = 1, #spans, 2 do
    kept[#kept + 1] = bytes:sub(from, spans[index] - 1)
    from = spans[index + 1] + 1
  end
  kept[#kept + 1] = bytes:sub(from)
  return table.concat(kept)
end

local function observe_commands(self, state)
  local regions = state.command_regions
  if regions.revision == self.revision and regions == self.regions then return end
  if regions.next_id < self.next_region then self.settled, self.open_marks = 0, {} end -- a reset numbers them again
  self.revision, self.regions, self.next_region = regions.revision, regions, regions.next_id
  local settled = self.settled
  for index = #regions.regions, 1, -1 do
    local region = regions.regions[index]
    if region.id <= self.settled then break end
    local kind, mark = Status.outcome(region), self.open_marks[region.id]
    if kind and not mark then
      local label = region.title or state:command_text(region) or "Command"
      if #label > Rewind.label_bytes then label = label:sub(1, Rewind.label_bytes):gsub("[\192-\255][\128-\191]*$", "") .. "…" end
      mark = { started = self.activity, label = label }
      self.open_marks[region.id] = mark
    end
    if mark and not mark.listed then mark.listed, self.marks[#self.marks + 1] = true, mark end
    if mark then mark.kind, mark.activity, mark.exit_status, mark.at = kind, self.activity, region.exit_status, self.at end
    if region ~= regions.open then self.open_marks[region.id], settled = nil, math.max(settled, region.id) end
  end
  self.settled = settled
  table.sort(self.marks, function(a, b) return a.activity < b.activity end)
end

function Rewind:after(state, parser, bytes)
  local now, segment, spans = self.now, self.segments[self.last], self.spans
  if spans[1] then self.spans = {} end
  parser.image_spans, state.image_log = nil, nil
  if self.pending then -- resized mid-sequence: start again as soon as it ends
    if ready(parser) then begin(self, state, now) end
    return
  end
  -- A reset replaces the screens, and a program may change the palette: replaying does the same.
  self.primary, self.alternate, self.palette = state.primary, state.alternate, state.palette_generation
  advance(self, now)
  now = self.at
  local flood, unseen = self.flooding, state.widget_unseen
  if unseen then
    -- A widget above the screen changed, which a replay cannot follow: start again after it.
    state.widget_unseen = nil
    flood = flood or { since = now, bytes = 0 }
    self.flooding = flood
  end
  if flood then
    flood.bytes = flood.bytes + #bytes
    observe_commands(self, state)
    local elapsed = now - segment.time
    if elapsed >= math.min(1, Rewind.frame_seconds + (now - flood.since) * 0.02) and ready(parser) then
      if flood.bytes / elapsed < Rewind.segment_bytes / Rewind.flood_seconds then self.flooding = nil end
      flood.bytes = 0
      begin(self, state, now)
    end
    return
  end
  if spans[1] then bytes = without(bytes, spans) end
  local count = segment.count
  segment.bytes, segment.pieces[#segment.pieces + 1] = segment.bytes + #bytes, bytes
  if count == 0 or segment.times[count] < now then count = count + 1 end
  segment.count, segment.times[count], segment.finishes[count], segment.activities[count] = count, now, segment.bytes, self.activity
  observe_commands(self, state)
  if (segment.bytes >= Rewind.segment_bytes or count >= Rewind.segment_events or now - segment.time > Rewind.segment_seconds) and ready(parser) then
    if segment.bytes >= Rewind.segment_bytes and now - segment.time < Rewind.flood_seconds then
      -- Faster than anyone can watch: keep the frames in between, not every byte.
      segment.count, segment.bytes, segment.pieces = 0, 0, {}
      self.flooding = { since = now, bytes = 0 }
    end
    begin(self, state, now)
  end
end

-- Positions are { segment, event }: the screen after that many of the segment's events.

-- Times and activity of a segment's events, as Lua arrays.
local function events_of(self, segment)
  if segment.times then return segment.times, segment.activities, segment.finishes end
  local cached = self.cached
  if not cached or cached.segment ~= segment then
    cached = { segment = segment, times = {}, activities = {}, finishes = {} }
    local at, activity = segment.time, segment.activity
    for index = 1, segment.count do
      local event = segment.events[index - 1]
      local time = segment.time + event.time
      activity, at = activity + math.min(math.max(0, time - at), segment.idle_seconds), time
      cached.times[index], cached.activities[index], cached.finishes[index] = time, activity, event.finish
    end
    self.cached = cached
  end
  return cached.times, cached.activities, cached.finishes
end

function Rewind:describe(position)
  local segment = position.segment
  local times, activities = events_of(self, segment)
  if position.event == 0 then return segment.time, segment.activity end
  return times[position.event], activities[position.event]
end

local function clamp_position(self, position)
  if position.segment.gone then return { segment = self.segments[self.first], event = 0 } end
  return position
end

function Rewind:newest()
  local segment = self.segments[self.last]
  return segment and { segment = segment, event = segment.count }
end

function Rewind:oldest() return self.segments[self.first] and { segment = self.segments[self.first], event = 0 } end

-- The oldest and newest activity time held.
function Rewind:range()
  local oldest = self.segments[self.first]
  return oldest and oldest.activity or 0, self.activity
end

-- The last position at or before an activity time ("activity") or clock time ("time").
function Rewind:locate(value, field)
  field = field or "activity"
  if self.last < self.first then return nil end
  local low, high = self.first, self.last
  while low < high do
    local middle = math.floor((low + high + 1) / 2)
    if self.segments[middle][field] <= value then low = middle else high = middle - 1 end
  end
  local segment = self.segments[low]
  local times, activities = events_of(self, segment)
  local values = field == "time" and times or activities
  local from, to = 0, segment.count
  while from < to do
    local middle = math.floor((from + to + 1) / 2)
    if values[middle] <= value then from = middle else to = middle - 1 end
  end
  return { segment = segment, event = from }
end

-- The position after or before one, or nil.
function Rewind:beside(position, direction)
  position = clamp_position(self, position)
  local segment, event = position.segment, position.event + direction
  if event >= 0 and event <= segment.count then return { segment = segment, event = event } end
  segment = self.segments[segment.number + direction]
  return segment and { segment = segment, event = direction > 0 and 0 or segment.count }
end

-- The clock time at an activity time from `position` on, stretching a shortened pause back out.
function Rewind:time_at(position, activity)
  local time, from = self:describe(position)
  local after = self:beside(position, 1)
  local later, to = time, from
  if after then later, to = self:describe(after) end
  if activity <= from or to <= from then return time end
  return time + (later - time) * math.min(1, (activity - from) / (to - from))
end

-- The next screen that stayed up long enough to see, or nil at either end.
-- Output that arrived in one go is one step.
function Rewind:step(position, direction)
  position = clamp_position(self, position)
  local start = self:describe(position)
  if direction < 0 then
    -- back to the start of this burst, then to the screen before it
    local candidate, time = position, start
    while true do
      local before = self:beside(candidate, -1)
      if not before then return candidate ~= position and candidate or nil end
      local previous = self:describe(before)
      if time - previous > Rewind.quiet_seconds and start - previous >= Rewind.step_seconds or start - previous > Rewind.settle_seconds then return before end
      candidate, time = before, previous
    end
  end
  local candidate = self:beside(position, 1)
  if not candidate then return nil end
  local first = self:describe(candidate)
  local time = first
  while true do
    local after = self:beside(candidate, 1)
    if not after then return candidate end
    local following = self:describe(after)
    if following - time > Rewind.quiet_seconds and time - start >= Rewind.step_seconds or following - first > Rewind.settle_seconds then return candidate end
    candidate, time = after, following
  end
end

-- The command beside an activity time: the one that finished last before it, or first after it.
function Rewind:command(activity, direction)
  if direction < 0 then
    for index = #self.marks, 1, -1 do if self.marks[index].activity < activity - 1e-6 then return self.marks[index] end end
  else
    for _, mark in ipairs(self.marks) do if mark.activity > activity + 1e-6 then return mark end end
  end
end

-- What ran at an activity time, or had last finished.
function Rewind:command_at(activity)
  local found
  for _, mark in ipairs(self.marks) do
    if mark.started <= activity + 1e-6 and (not found or mark.started >= found.started) then found = mark end
  end
  return found, found ~= nil and (found.kind == "running" or activity < found.activity - 1e-6)
end

local function text_of(segment)
  if segment.data then
    local block = Snapshot.unpack(segment.data)
    local text = ffi.string(block, segment.data.size)
    ffi.C.free(ffi.gc(block, nil))
    return text
  end
  if not segment.pieces then return "" end
  local text = table.concat(segment.pieces)
  segment.pieces = { text }
  return text
end

-- The screen at a position, as a State nothing else uses. Going forward within a
-- segment continues the last one; anything else starts from the segment's snapshot.
function Rewind:seek(position, palette)
  position = clamp_position(self, position)
  local segment, replay = position.segment, self.replay
  if not replay or replay.segment ~= segment or replay.event > position.event then
    local state = Snapshot.restore(segment.snapshot, palette, self.line_id)
    replay = { segment = segment, event = 0, state = state, parser = Parser.new(state), text = "" }
    state.image_log = setmetatable({ count = 0 }, { __index = segment.images })
    self.replay = replay
  end
  if position.event > replay.event then
    local _, _, finishes = events_of(self, segment)
    local from, to = replay.event > 0 and finishes[replay.event] or 0, finishes[position.event]
    if #replay.text < to then replay.text = text_of(segment) end
    replay.parser:feed(replay.text:sub(from + 1, to))
    replay.event = position.event
  end
  self.line_id = math.max(self.line_id, replay.state.next_line_id)
  if self.line_id > 0x7fffffff then self.line_id = 0 end
  return replay.state, position
end

-- Forget the rebuilt screen when nobody is looking at it.
function Rewind:rest() self.replay, self.cached = nil, nil end

return Rewind
