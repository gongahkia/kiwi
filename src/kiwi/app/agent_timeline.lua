-- Fills the Agent Timeline window (native/agents.swift) from kiwi.app.agents, when something
-- changed and only while it is open. The window counts the seconds itself.
local Activity = require("kiwi.app.activity")
local Json = require("kiwi.json")
local WindowTitle = require("kiwi.app.window_title")

local Timeline = { interval = 0.2 }
Timeline.__index = Timeline

-- `api`: timeline_show(json, front), timeline_close(), timeline_take()
function Timeline.new(agents, api) return setmetatable({ agents = agents, api = api, open = false }, Timeline) end

-- Open panes first, each group in the order it began.
function Timeline.listing(agents)
  local tracks, home = {}, os.getenv("HOME")
  for _, track in ipairs(agents.tracks) do
    local spans, directory = {}, track.directory
    for index, span in ipairs(track.spans) do spans[index] = { phase = span.phase, start = span.start, finish = span.finish } end
    tracks[#tracks + 1] = { id = track.id, title = track.app and Activity.app_name(track.app) or "Program", phase = track.phase,
      place = directory and directory.path and WindowTitle.fallback(directory.path, home) or nil, closed = track.closed ~= nil,
      spans = Json.array(spans), worked = track.totals.working, waited = track.totals.blocked + track.totals.error + track.totals.done }
  end
  table.sort(tracks, function(a, b)
    if a.closed ~= b.closed then return b.closed end
    return a.id < b.id
  end)
  return { tracks = Json.array(tracks) }
end

function Timeline:toggle()
  if self.open then self.api.timeline_close(); return true end
  self.open = true
  self:fill(true)
  return true
end

function Timeline:fill(front)
  self.version, self.next_at, self.due = self.agents.version, self.agents.clock() + Timeline.interval, nil
  self.api.timeline_show(Json.encode(Timeline.listing(self.agents)), front)
end

function Timeline:update()
  if not self.open or self.version == self.agents.version then return end
  if self.agents.clock() < self.next_at then self.due = self.next_at; return end
  self:fill(false)
end

function Timeline:timeout(timeout)
  return self.due and math.min(timeout, math.max(0, self.due - self.agents.clock())) or timeout
end

function Timeline:pump()
  while true do
    local choice = self.api.timeline_take()
    if not choice then return end
    if choice == "closed" then self.open, self.due = false, nil
    else
      local shown, reason = self.agents:show_track(tonumber(choice:match("^show (%d+)$")))
      if not shown then io.stderr:write("Kiwi timeline: ", tostring(reason), "\n") end
    end
  end
end

return Timeline
