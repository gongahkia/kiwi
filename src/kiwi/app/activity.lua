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

local symbols = { blocked = "⚠", error = "✕", done = "✓" }
local progress_symbols = { [2] = "✕", [3] = "⋯", [4] = "‖" }

-- The fields of a program-status-changed event: the pane's summary record,
-- or state "none" once nothing is left. The record's kind is `blocked_kind`
-- here: every event already has a `kind`, its own name.
function Activity.event_fields(state)
  local summary = state.program_status:summary()
  if not summary then return { state = "none" } end
  return { state = summary.state, id = summary.id, blocked_kind = summary.kind, progress = summary.progress,
    app = summary.app, title = summary.title, message = summary.message, seen = summary.seen }
end

-- A short prefix for a tab or window title, from the panes' terminal states:
-- what needs the user first, then failures, running work and unseen results,
-- then OSC 9;4 progress. Empty when nothing is worth showing.
function Activity.badge(states)
  local best, best_progress
  for _, state in ipairs(states) do
    local summary = state.program_status:summary(true)
    if summary and (not best or Status.priority[summary.state] > Status.priority[best.state]) then best = summary end
    local report = state.progress_report
    if report and (not best_progress or report.state == 2) then best_progress = report end
  end
  if best then
    if best.state == "working" then return (best.progress and best.progress .. "%" or "⋯") .. " " end
    local symbol = symbols[best.state]
    if best.progress then symbol = symbol .. " " .. best.progress .. "%" end
    return symbol .. " "
  end
  if best_progress then
    local symbol = progress_symbols[best_progress.state]
    local value = best_progress.progress and best_progress.progress .. "%"
    if symbol and value then return symbol .. " " .. value .. " " end
    return (symbol or value or "⋯") .. " "
  end
  return ""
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

local blocked_text = { permission = "needs your permission", question = "has a question", auth = "needs you to sign in" }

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
