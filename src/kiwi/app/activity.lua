-- What programs in panes report about their work, for indicators and the
-- control API: OSC 7501 program status and OSC 9;4 progress.
local Status = require("kiwi.terminal.program_status")

local Activity = {}

Activity.progress_states = { "normal", "error", "indeterminate", "paused" }

-- A pane's OSC 9;4 progress as `{ state = NAME, progress = N }`, or nil.
function Activity.progress(state)
  local report = state.progress_report
  if not report then return nil end
  return { state = Activity.progress_states[report.state], progress = report.progress }
end

-- A pane's most important program status record (idle included), or nil.
function Activity.status(state)
  return state.program_status:summary()
end

local symbols = { blocked = "⚠", error = "✕", done = "✓", paused = "‖" }
local progress_kinds = { [2] = "error", [4] = "paused" }
local blocked_text = { permission = "needs your permission", question = "has a question", auth = "needs you to sign in" }

-- The fields of a program-status-changed event: the pane's summary record,
-- or state "none" once nothing is left. The record's kind is `blocked_kind`
-- here: every event already has a `kind`, its own name.
function Activity.event_fields(state)
  local summary = state.program_status:summary()
  if not summary then return { state = "none" } end
  return { state = summary.state, id = summary.id, blocked_kind = summary.kind, progress = summary.progress,
    app = summary.app, title = summary.title, message = summary.message, seen = summary.seen }
end

-- What a tab's panes are doing, from their terminal states: what needs the user
-- first, then failures, running work and unseen results, then OSC 9;4 progress.
-- Returns a kind (`blocked`, `error`, `working`, `done` or `paused`) with its
-- progress and, for OSC 7501, the record behind it; nil when nothing is worth showing.
function Activity.mark(states)
  local best, best_progress
  for _, state in ipairs(states) do
    local summary = state.program_status:summary(true)
    if summary and (not best or Status.priority[summary.state] > Status.priority[best.state]) then best = summary end
    local report = state.progress_report
    if report and (not best_progress or report.state == 2) then best_progress = report end
  end
  if best then return best.state, best.progress, best end
  if best_progress then return progress_kinds[best_progress.state] or "working", best_progress.progress end
end

-- What the line along the top of a pane shows: 1 (working), 2 (failed) or 3 (paused or waiting for the
-- user), and a percentage when one is known. nil hides it.
local bar_states = { 1, 2, 1, 3 }
function Activity.bar(state)
  local report = state.progress_report
  if report then return bar_states[report.state], report.state ~= 3 and report.progress or nil end
  local top = state.program_status:summary()
  if top and (top.state == "working" or top.state == "blocked") then return top.state == "working" and 1 or 3, top.progress end
end

-- The same as a short prefix for a title. `marked` leaves out what the tab itself shows,
-- `barred` what the line along the top of a pane does.
function Activity.badge(states, marked, barred)
  local kind, progress, record = Activity.mark(states)
  if not kind or marked then return "" end
  if barred and (kind == "working" or not record) then return "" end
  if progress then return (symbols[kind] and symbols[kind] .. " " or "") .. progress .. "% " end
  return (symbols[kind] or "⋯") .. " "
end

local mark_text = { blocked = "needs you", error = "failed", working = "is working", done = "finished", paused = "is paused" }

-- One line for the pointer resting on a tab's mark and for VoiceOver.
function Activity.mark_text(kind, progress, record, since)
  local text = (record and record.app and Activity.app_name(record.app) or "A program") .. " "
    .. (kind == "blocked" and record and blocked_text[record.kind] or mark_text[kind])
  if progress then text = text .. ", " .. progress .. "%" end
  if since then text = text .. ", since " .. since end
  local detail = record and (record.message ~= "" and record.message or record.title)
  if detail and detail ~= "" then text = text .. "\n" .. detail end
  return text
end

-- `claude-code` as `Claude Code`.
function Activity.app_name(app)
  return (app:gsub("[-_]+", " "):gsub("^%l", string.upper):gsub(" %l", string.upper))
end

-- How many of these terminals wait for the user: blocked, or with a failure or
-- result not yet looked at.
function Activity.attention(states)
  local count = 0
  for _, state in ipairs(states) do
    local summary = state.program_status:summary(true)
    if summary and symbols[summary.state] then count = count + 1 end
  end
  return count
end

-- One line describing a program status record, for a notification.
function Activity.alert_text(record, maximum)
  local text = (record.app or "A program") .. " " .. (record.state == "blocked" and (blocked_text[record.kind] or "needs you")
    or record.state == "error" and "failed" or "finished")
  local detail = record.message ~= "" and record.message or record.title
  if detail and detail ~= "" then text = text .. ": " .. detail end
  if #text <= maximum then return text end
  local cut = maximum - #"…"
  while cut > 0 and text:byte(cut + 1) >= 0x80 and text:byte(cut + 1) < 0xc0 do cut = cut - 1 end
  return text:sub(1, cut) .. "…"
end

return Activity
