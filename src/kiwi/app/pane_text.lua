-- Text in and out of a pane for the control socket (`send-text`, `get-text`).
local PaneText = {}

-- Like a paste: bracketed when the program asked for it, with paste
-- terminators removed so the text cannot end the paste early.
function PaneText.input(state, text, paste)
  if paste and state.modes.bracketed_paste then
    return "\27[200~" .. text:gsub("\27%[201~", "") .. "\27[201~"
  end
  return text
end

-- Lines count like `wezterm cli get-text`: 0 is the top of the screen,
-- negative lines reach into scrollback, and the default is the screen.
function PaneText.read(state, start_line, end_line, maximum_bytes)
  local scope = state.active_screen == state.primary and "primary" or "alternate"
  local document = state:document(scope)
  local count = document:count()
  local history = count - state.rows
  local first = math.max(1, history + (start_line or 0) + 1)
  local last = math.min(count, history + (end_line or state.rows - 1) + 1)
  if last < first then
    return { text = "", screen = scope, start_line = first - history - 1, end_line = first - history - 2 }
  end
  local text, reason = state:range_text({ scope = scope, start = { row_index = first, column = 0 },
    finish = { row_index = last, column = state.columns } }, maximum_bytes)
  if not text then
    return nil, reason == "over-limit" and "text exceeds " .. maximum_bytes .. " bytes; request fewer lines" or reason
  end
  return { text = text, screen = scope, start_line = first - history - 1, end_line = last - history - 1 }
end

return PaneText
