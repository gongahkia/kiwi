-- Fills the Command Stats window (native/command_stats.swift) from the command log while it is open.
-- The window asks with what the user chose there; nothing is added up before it opens.
local Json = require("kiwi.json")
local Stats = require("kiwi.session.command_stats")
local WindowTitle = require("kiwi.app.window_title")

local View = { interval = 1 }
View.__index = View

-- `api`: stats_show(json, front), stats_take()
function View.new(manager, api, clock)
  return setmetatable({ manager = manager, api = api, clock = clock, open = false, query = { period = "week", sort = "used", by = "command" } }, View)
end

local hints = { hour = "%H:00", day = "%A, %e %B", week = "Week from %e %B", month = "30 days from %e %B" }
local labels = { hour = "%H", day = "%e", week = "%e %b", month = "%b" }

function View:listing(problem)
  local log, query, home = self.manager.command_log, self.query, os.getenv("HOME")
  local found = Stats.compute(log:list(), query, log.now())
  local rows, chart, folders, listed = {}, {}, {}, false
  self.rows = found.rows
  local function text(format, time) return (os.date(format, time):gsub("^ +", ""):gsub("  +", " ")) end
  for index, row in ipairs(found.rows) do
    rows[index] = { name = row.name:gsub("%c+", " "), count = row.count, judged = row.judged, failed = row.failed, seconds = row.seconds, typical = row.typical, last = row.last }
  end
  for index, bar in ipairs(found.chart) do
    chart[index] = { label = query.period == "week" and text("%a", bar.from) or text(labels[found.step], bar.from), hint = text(hints[found.step], bar.from), count = bar.count, failed = bar.failed }
  end
  local function folder(path) folders[#folders + 1] = { path = path, title = WindowTitle.fallback(path, home) }; listed = listed or path == query.folder end
  for _, item in ipairs(found.folders) do folder(item.path) end
  if query.folder and not listed then folder(query.folder) end
  return { period = query.period, sort = query.sort, by = query.by, folder = query.folder, folders = Json.array(folders), rows = Json.array(rows), chart = Json.array(chart),
    totals = found.totals, recorded = #log:list(), mode = log.mode, days = log.days, saved = log:saved(), problem = problem or log.problem }
end

function View:fill(front, problem)
  self.revision, self.due = self.manager.command_log.revision, nil
  self.next_at = self.clock() + View.interval
  self.api.stats_show(Json.encode(self:listing(problem)), front)
end

-- `source`: the window to type into when a command is chosen.
function View:show(source)
  self.open, self.source = true, source
  self:fill(true)
  return true
end

local function one_of(list, value) for _, item in ipairs(list) do if item == value then return value end end end

function View:answer(request)
  local verb, rest = request:match("^(%S+) ?(.*)$")
  if verb == "query" then
    local period, sort, by, folder = rest:match("^(%S+) (%S+) (%S+) ?(.*)$")
    self.query = { period = assert(one_of(Stats.periods, period)), sort = assert(one_of(Stats.sorts, sort)), by = by == "program" and "program" or "command", folder = folder ~= "" and folder or nil }
  elseif verb == "type" then
    local row = self.rows[tonumber(rest)]
    local controller = self.source and self.manager:controller(self.source) or self.manager:pane_overview():front()
    if not row or self.query.by == "program" then return end
    if not controller or not controller.adapter then return "No window is open." end
    local done = controller.adapter.type_command(row.name)
    if not done then return "The shell in front is not at its prompt." end
    controller.adapter.bring_forward()
  elseif verb == "clear" then
    local done, reason = self.manager.command_log:clear()
    if not done then return tostring(reason) end
  elseif verb == "keep" then
    local done, reason = self.manager.settings_window:set("command-history", rest)
    if not done then return tostring(reason) end
  end
end

function View:pump()
  if not self.open then return end
  local request = self.api.stats_take()
  if request == "closed" then self.open = false; return end
  if request then self:fill(false, self:answer(request)); return end
  if self.revision ~= self.manager.command_log.revision then
    local now = self.clock()
    if now >= self.next_at then self:fill(false) else self.due = self.next_at end
  end
end

function View:timeout(timeout) return self.open and self.due and math.min(timeout, math.max(0, self.due - self.clock())) or timeout end

return View
