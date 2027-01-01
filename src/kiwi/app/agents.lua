-- What every program that reports its status (OSC 7501) did, and when: coding agents above
-- all. Feeds the key to the next waiting pane, the timeline, answers from outside the
-- terminal, the files changed since a prompt, and keeping the Mac awake.
--
-- The window manager calls `update` after its windows ran. It looks at every pane, so work
-- that starts and ends within one turn is not seen; nothing here depends on that.
local Reply = require("kiwi.app.agent_reply")
local Tuning = require("kiwi.tuning")
local Terminal = require("kiwi.session.terminal")

local Agents = { maximum_tracks = 64, maximum_spans = 400 }
Agents.__index = Agents

local ranks = { blocked = 1, error = 2, done = 3 } -- what waits for the user, most pressing first

-- `options`: clock (monotonic seconds), wall (seconds since 1970), awake(on), prompted(track)
function Agents.new(manager, options)
  return setmetatable({ manager = manager, clock = options.clock, wall = options.wall or os.time, awake = options.awake,
    prompted = options.prompted, tracks = {}, asked = {}, by_session = setmetatable({}, { __mode = "k" }), next_id = 1, version = 0 }, Agents)
end

-- A finished or failed task the user has looked at is over.
local function phase_of(record)
  if not record then return nil end
  return record.seen and ranks[record.state] and record.state ~= "blocked" and "idle" or record.state
end

function Agents:track(session, now)
  local track = self.by_session[session]
  if track then return track end
  if #self.tracks >= Agents.maximum_tracks then
    local oldest
    for index, candidate in ipairs(self.tracks) do
      if candidate.closed and (not oldest or candidate.closed < self.tracks[oldest].closed) then oldest = index end
    end
    if not oldest then return nil end
    table.remove(self.tracks, oldest)
  end
  track = { id = self.next_id, spans = {}, totals = { working = 0, blocked = 0, error = 0, done = 0, idle = 0 }, started = now }
  self.next_id = self.next_id + 1
  self.by_session[session], self.tracks[#self.tracks + 1] = track, track
  return track
end

function Agents:enter(track, phase, now)
  local span = track.spans[#track.spans]
  if span and not span.finish then
    span.finish = math.max(span.start, now)
    track.totals[span.phase] = track.totals[span.phase] + span.finish - span.start
  end
  if phase then
    if #track.spans >= Agents.maximum_spans then table.remove(track.spans, 1) end -- the totals keep it
    track.spans[#track.spans + 1] = { phase = phase, start = now }
  end
  track.phase, track.since = phase, now
  self.version = self.version + 1
end

function Agents:panes(visit)
  for _, controller in ipairs(self.manager.controllers) do
    local adapter = controller.adapter
    if adapter and adapter.workspace then
      for id, pane in pairs(adapter.workspace().panes) do visit(pane.session, adapter, id) end
    end
  end
end

function Agents:update()
  local now, wall, open, working = self.clock(), self.wall(), {}, nil
  self.due = nil
  self:panes(function(session, adapter)
    local state = Terminal.state(session.terminal)
    local record = state.program_status:top(true) or state.program_status:top() -- what is new, else the rest
    local track = self.by_session[session]
    if not record and not track then return end
    track = track or self:track(session, wall)
    if not track then return end
    open[track] = true
    if track.closed then track.closed = nil; self.version = self.version + 1 end
    local app, directory = record and state.program_status:app(record), state.shell.current_directory
    if app and app ~= track.app then track.app, self.version = app, self.version + 1 end
    if directory and directory ~= track.directory then track.directory, self.version = directory, self.version + 1 end
    local phase, before = phase_of(record), track.phase
    if phase ~= before then
      self:enter(track, phase, wall)
      if phase == "working" and before ~= "blocked" and self.prompted then self.prompted(track, session) end
    end
    -- An answer belongs to the report it was written for, and to no later one.
    local revision = ranks[phase or ""] and record.updated or nil
    if revision ~= track.revision then
      track.revision, track.token = revision, revision and self:new_token() or nil
      track.kind = record and record.kind
      if track.token then self.asked[track.token], self.asked[track.token - 64] = track, nil end
    end
    if phase == "working" then
      local heard = (session.pty and session.pty.bytes_read or 0) .. ":" .. record.updated
      if heard ~= track.heard then track.heard, track.heard_at = heard, now end
      local left = track.heard_at + Tuning.keep_awake_quiet_minutes * 60 - now
      if left > 0 then working = math.max(working or 0, left) end
    else track.heard = nil end
  end)
  for _, track in ipairs(self.tracks) do
    if not open[track] and not track.closed then
      self:enter(track, nil, wall)
      track.closed, track.revision, track.token = wall, nil, nil
    end
  end
  -- A program that stops printing while it says it works has probably hung.
  local awake = self.keep_awake == true and working ~= nil
  if awake then self.due = now + working end
  if awake ~= (self.is_awake or false) then self.is_awake = awake; if self.awake then self.awake(awake) end end
end

function Agents:timeout(timeout)
  return self.due and math.min(timeout, math.max(0, self.due - self.clock())) or timeout
end

function Agents:new_token()
  self.last_token = (self.last_token or 0) + 1
  return self.last_token
end

-- The token of what `session` asks now and its kind, when an answer could reach the program.
function Agents:question(session)
  self:update()
  local track, pty = self.by_session[session], session.pty
  if not track or not track.token or track.phase == "error" or track.kind == "auth" or not pty or pty:is_foreground() then return nil end
  return track.token, track.kind
end

function Agents:find(matches)
  local found
  self:panes(function(session, adapter, id)
    local track = self.by_session[session]
    if track and not found and matches(track) then found = { track = track, session = session, adapter = adapter, id = id } end
  end)
  return found
end

local function show(place)
  local focused, reason = place.adapter.focus_pane(place.id)
  if focused then place.adapter.bring_forward() end
  return focused, reason
end

-- Shows the pane that has waited longest: first those that cannot go on without an answer,
-- then failures, then finished work. The pane being looked at is passed over, so pressing
-- the key again goes on to the next.
function Agents:show_waiting()
  local best
  self:panes(function(session, adapter, id)
    local track = self.by_session[session]
    local rank = track and ranks[track.phase or ""]
    if not rank or session == adapter.looked_at() then return end
    if not best or rank < best.rank or rank == best.rank and (track.since < best.track.since or track.since == best.track.since and track.id < best.track.id) then
      best = { rank = rank, track = track, adapter = adapter, id = id }
    end
  end)
  if not best then return nil, "no pane is waiting for you" end
  return show(best)
end

function Agents:show_track(id)
  local place = self:find(function(track) return track.id == id end)
  if not place then return nil, "the pane has closed" end
  return show(place)
end

-- The number that lets an answer reach this pane's present question, or nil.
function Agents:token(session)
  local track = self.by_session[session]
  return track and track.token
end

-- Gives `text` to the question `token` stands for. When that question is closed by now or the
-- answer cannot be given safely, sends nothing, shows the pane and returns nil and why.
function Agents:answer(token, text)
  self:update() -- what it says now, not at the last turn
  local place = self:find(function(track) return track.token == token end)
  if not place then
    local asked = self.asked[token]
    if asked then self:show_track(asked.id) end -- so the user sees what became of it
    return nil, "that question is no longer open"
  end
  local session, reason, bytes = place.session, nil, nil
  local state = Terminal.state(session.terminal)
  if not session.pty or session.pty.eof or session.pty.exited then reason = "the program has ended"
  elseif session.pty:is_foreground() then reason = "a shell would run the answer as a command"
  else bytes, reason = Reply.bytes(state, state.program_status:top(true), text) end
  if bytes and not session.pty:enqueue(bytes) then bytes, reason = nil, "the program is not reading input" end
  if not bytes then show(place); return nil, reason end
  return true
end

return Agents
