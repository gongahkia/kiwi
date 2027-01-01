-- Program Status Protocol (OSC 7501), revision 0.4:
-- https://www.superlogical.com/rex/docs/build/program-status
--
-- A program reports what it is doing: idle, working, done, blocked (with a
-- kind: permission, question or auth) or error, optionally per sub-task
-- (`id`, a `/` path), with progress, an app name, a title and a message.
-- Each terminal keeps a bounded set of records. Everything in a report is
-- untrusted; nothing from it is ever written back to the program.
--
-- Choices where the revision leaves room, kept deliberately small:
--   * Keys, states and kinds match lowercase only, as the grammar implies.
--   * Base64 is the standard alphabet; padding is optional; `-` and `_`
--     make the report undecodable and so discard it.
--   * A pair splits at its first `=`, so base64 padding stays in the value.
--   * `working` and `blocked` records are dropped on a new shell prompt and
--     when the program exits; `idle`, `done` and `error` stay, as the
--     state table says, until replaced or cleared.
--   * Dropping or clearing a record also drops the records beneath it.
--   * At most 64 records, the protocol's minimum; past that the record
--     updated least recently is evicted. A `clear` is not an update.
local Base64 = require("kiwi.terminal.base64")

local Status = {}
Status.__index = Status

Status.maximum_records = 64
Status.maximum_report_bytes = 4096 - 8 -- the limit covers "ESC ] 7501 ;" and ST
Status.reply = "\27]7501;?\27\\"

local states = { idle = true, working = true, done = true, blocked = true, error = true, clear = true }
local kinds = { permission = true, question = true, auth = true }
-- Which record a summary shows first: what needs the user, then what failed,
-- then what is running, then what finished.
Status.priority = { blocked = 5, error = 4, working = 3, done = 2, idle = 1 }
local alerting = { blocked = true, error = true, done = true }

local limits = { msg = 2732, title = 256, app = 32, id = 128 }
local decoded_limits = { msg = 2048, title = 192 }

local function valid_utf8(text)
  local index, length = 1, #text
  while index <= length do
    local byte = text:byte(index)
    local width = byte < 0x80 and 1 or (byte >= 0xc2 and byte <= 0xdf) and 2 or (byte >= 0xe0 and byte <= 0xef) and 3
      or (byte >= 0xf0 and byte <= 0xf4) and 4 or 0
    if width == 0 or index + width - 1 > length then return false end
    for offset = 1, width - 1 do
      local next_byte = text:byte(index + offset)
      if next_byte < 0x80 or next_byte > 0xbf then return false end
    end
    local second = text:byte(index + 1)
    if (byte == 0xe0 and second < 0xa0) or (byte == 0xed and second > 0x9f)
      or (byte == 0xf0 and second < 0x90) or (byte == 0xf4 and second > 0x8f) then return false end
    index = index + width
  end
  return true
end

-- Text direction overrides and invisible formatting characters, removed
-- before anything is shown outside the terminal grid.
local invisible = {
  "\226\128[\139-\143]", -- U+200B..U+200F
  "\226\128[\170-\174]", -- U+202A..U+202E
  "\226\129[\166-\169]", -- U+2066..U+2069
  "\226\129\160",        -- U+2060
  "\239\187\191",        -- U+FEFF
  "\216\156",            -- U+061C
}

local function decode_text(encoded, maximum)
  if encoded:find("[^A-Za-z0-9+/=]") then return nil end
  local padded = encoded:gsub("=+$", "")
  if padded:find("=", 1, true) then return nil end
  local remainder = #padded % 4
  if remainder == 1 then return nil end
  if remainder > 0 then padded = padded .. string.rep("=", 4 - remainder) end
  local ok, decoded = pcall(Base64.decode, padded)
  if not ok or #decoded > maximum or not valid_utf8(decoded) then return nil end
  -- C0, DEL and C1 controls make the whole report invalid.
  if decoded:find("[%z\1-\31\127]") or decoded:find("\194[\128-\159]") then return nil end
  for _, pattern in ipairs(invisible) do decoded = decoded:gsub(pattern, "") end
  return decoded
end

local function valid_id(id)
  if #id == 0 or #id > limits.id then return false end
  local depth = 0
  for segment in (id .. "/"):gmatch("([^/]*)/") do
    depth = depth + 1
    if depth > 8 or #segment == 0 or #segment > 32 or not segment:match("^[A-Za-z0-9_.+%-]+$") then return false end
  end
  return true
end

-- Parse a payload (the bytes after "7501;"). Returns a report table, or
-- `{ query = true }`, or nil and a reason ("ignored" or "discarded").
function Status.parse(payload)
  if type(payload) ~= "string" then return nil, "discarded" end
  if payload:match("^%s*%?%s*$") then return { query = true } end
  if #payload > Status.maximum_report_bytes then return nil, "discarded" end
  local fields = {}
  for pair in (payload .. ":"):gmatch("([^:]*):") do
    pair = pair:match("^%s*(.-)%s*$")
    local key, value = pair:match("^([^=]*)=(.*)$")
    if key then key, value = key:match("^%s*(.-)%s*$"), value:match("^%s*(.-)%s*$") end
    if key and #key > 0 and #key <= 16 and key:match("^[a-z]+$") and value:match("^[A-Za-z0-9_.,+/=%-]*$") then
      fields[key] = value
    end
  end
  -- Check every limit before anything is decoded or stored.
  for key, maximum in pairs(limits) do
    if fields[key] and #fields[key] > maximum then return nil, "discarded" end
  end
  local report = { state = fields.state, id = fields.id }
  for _, key in ipairs({ "msg", "title" }) do
    if fields[key] then
      local text = decode_text(fields[key], decoded_limits[key])
      if text == nil then return nil, "discarded" end
      report[key == "msg" and "message" or "title"] = text
    end
  end
  if not states[report.state or ""] then return nil, "ignored" end
  if report.id ~= nil and not valid_id(report.id) then return nil, "ignored" end
  report.id = report.id or ""
  if report.state == "clear" then return { state = "clear", id = report.id } end
  local app = fields.app
  if app and #app >= 1 and app:match("^[A-Za-z0-9_.+%-]+$") then report.app = app end
  if report.state == "blocked" and kinds[fields.kind or ""] then report.kind = fields.kind end
  if (report.state == "working" or report.state == "blocked") and fields.progress and fields.progress:match("^%d%d?%d?$") then
    local progress = tonumber(fields.progress)
    if progress <= 100 then report.progress = progress end
  end
  return report
end

function Status.new(maximum)
  return setmetatable({ records = {}, count = 0, clock = 0, maximum = maximum or Status.maximum_records }, Status)
end

local function beneath(id, parent)
  return parent == "" or id == parent or id:sub(1, #parent + 1) == parent .. "/"
end

-- Remove records matching `predicate` and every record beneath them.
-- Returns true when anything was removed.
function Status:remove(predicate)
  local roots = {}
  for id, record in pairs(self.records) do
    if predicate(record) then roots[#roots + 1] = id end
  end
  if #roots == 0 then return false end
  for id in pairs(self.records) do
    for _, root in ipairs(roots) do
      if beneath(id, root) then
        self.records[id] = nil
        self.count = self.count - 1
        break
      end
    end
  end
  return true
end

-- Apply a parsed report. Returns true when the stored records changed.
function Status:apply(report)
  if report.state == "clear" then
    return self:remove(function(record) return beneath(record.id, report.id) end)
  end
  local existing = self.records[report.id]
  if not existing and self.count >= self.maximum then
    local oldest
    for _, record in pairs(self.records) do
      if not oldest or record.updated < oldest.updated then oldest = record end
    end
    self.records[oldest.id] = nil
    self.count = self.count - 1
  end
  self.clock = self.clock + 1
  local record = { id = report.id, state = report.state, kind = report.kind, progress = report.progress,
    app = report.app, title = report.title, message = report.message, updated = self.clock }
  if not existing then self.count = self.count + 1 end
  self.records[report.id] = record
  local changed = not existing or existing.seen or existing.state ~= record.state or existing.kind ~= record.kind
  local pending = self.news and self.records[self.news.id] == self.news and self.news
  if alerting[record.state] and changed and (not pending or Status.priority[record.state] >= Status.priority[pending.state]) then
    self.news = record
  end
  return true
end

-- A new shell prompt or the program exiting ends any running or blocked work.
function Status:drop_transient()
  return self:remove(function(record) return record.state == "working" or record.state == "blocked" end)
end

function Status:clear()
  if self.count == 0 then return false end
  self.records, self.count = {}, 0
  return true
end

-- The app a record shows: its own, else its nearest ancestor's.
function Status:app(record)
  if record.app then return record.app end
  local id = record.id
  while id ~= "" do
    id = id:match("^(.*)/[^/]*$") or ""
    local parent = self.records[id]
    if parent and parent.app then return parent.app end
  end
end

local function view(self, record)
  return { id = record.id ~= "" and record.id or nil, state = record.state, kind = record.kind,
    progress = record.progress, app = self:app(record), title = record.title, message = record.message,
    seen = record.seen or nil }
end

-- The one record to show for this terminal: highest priority, then the most
-- recently updated. `attention_only` is for indicators: it skips idle
-- records and done or error records the user has already seen.
function Status:top(attention_only)
  local best
  for _, record in pairs(self.records) do
    local quiet = record.state == "idle" or (record.seen and (record.state == "done" or record.state == "error"))
    if not (attention_only and quiet) then
      local rank = Status.priority[record.state]
      if not best or rank > Status.priority[best.state] or (rank == Status.priority[best.state] and record.updated > best.updated) then
        best = record
      end
    end
  end
  return best
end

function Status:summary(attention_only)
  local best = self:top(attention_only)
  return best and view(self, best) or nil
end

-- The record that newly needs the user since the last call, or nil. Repeating
-- a report is not news, and neither is a finished task while others run.
function Status:take_news()
  local news = self.news
  self.news = nil
  if not news or self.records[news.id] ~= news then return nil end
  if news.state == "done" then
    for _, record in pairs(self.records) do
      if record.state == "working" or record.state == "blocked" then return nil end
    end
  end
  return view(self, news)
end

-- Every record, sorted by id (the root first).
function Status:list()
  local ids = {}
  for id in pairs(self.records) do ids[#ids + 1] = id end
  table.sort(ids)
  local result = {}
  for index, id in ipairs(ids) do result[index] = view(self, self.records[id]) end
  return result
end

-- The user has looked at this terminal: finished and failed work is no
-- longer news. Returns true when anything changed.
function Status:mark_seen()
  local changed = false
  for _, record in pairs(self.records) do
    if not record.seen and (record.state == "done" or record.state == "error") then
      record.seen, changed = true, true
    end
  end
  return changed
end

return Status
