local Chrome = require("kiwi.app.chrome")
local Grapheme = require("kiwi.unicode.grapheme")
local State = require("kiwi.terminal.state")
local Utf8 = require("kiwi.terminal.utf8")
local Width = require("kiwi.terminal.width")

local FindBar = {}
local navigation = { "previous", "next", "close" }

local function fit(text, limit, policy, tail)
  local parts, widths, points, glyphs = {}, {}, {}, {}
  local function emit()
    if #points == 0 then return end
    parts[#parts + 1], widths[#widths + 1] = table.concat(glyphs), Width.columns(points, policy)
    points, glyphs = {}, {}
  end
  local decoder = Utf8.Decoder.new(function(point, glyph)
    if Grapheme.should_break(points, point) then emit() end
    points[#points + 1], glyphs[#glyphs + 1] = point, glyph
  end)
  text = text:gsub("[%c]", " ")
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  emit()
  local used = 0
  if tail then
    local first = #parts + 1
    while first > 1 and used + widths[first - 1] <= limit do
      first = first - 1
      used = used + widths[first]
    end
    return table.concat(parts, "", first), used
  end
  local last = 0
  while last < #parts and used + widths[last + 1] <= limit do
    last = last + 1
    used = used + widths[last]
  end
  return table.concat(parts, "", 1, last), used
end

function FindBar.visible(view, columns, rows)
  return view.active and view.visible and columns >= 16 and rows >= 4
end

function FindBar.status(view)
  if view.editing and not view.error then return "Enter to find" end
  if view.match_count > 0 then
    return string.format("%d/%d%s", view.current_index, view.match_count, view.truncated and "+" or "")
  end
  if view.status == "searching" then return "Searching…" end
  if view.status == "stale" then return "Output changed" end
  if view.status == "no-match" then return "No matches" end
  return view.error or "Enter to find"
end

function FindBar.action(columns, row, column)
  if row == 1 then return "edit" end
  if row ~= 0 or column < columns - 12 then return "mode" end
  return navigation[math.floor((column - columns + 12) / 4) + 1]
end

function FindBar.model(columns, configuration)
  local model = State.new(columns, 2, { scrollback_limit = 0, ambiguous_width = configuration.ambiguous_width,
    colors = { background = configuration.background, foreground = configuration.foreground, palette = configuration.palette } })
  model.modes.autowrap = false
  return model
end

function FindBar.draw(model, view)
  local columns, policy = model.columns, model.width_policy
  local base, ink = model.colors.background, model.colors.foreground
  local heading = Chrome.tint(base, ink, 0.16)
  local query = Chrome.tint(base, ink, view.editing and 0.09 or 0.05)
  local status, width = fit(FindBar.status(view), math.floor(columns / 2), policy)
  local text, query_width = fit(view.query, columns - width - 3, policy, view.editing)
  local title = columns >= 30 and (" Find · " .. (view.mode == "regex" and "Regex" or "Literal")) or " Find"
  Chrome.write(model, 0, 0, fit(title, columns - 12, policy), heading, true)
  Chrome.write(model, 0, columns - 12, "  ‹   ›   × ", heading, true)
  Chrome.write(model, 1, 0, " " .. text, query)
  Chrome.write(model, 1, columns - width - 1, status, query)
  model.modes.cursor_visible = view.editing
  model:set_cursor(query_width + 1, 1)
end

return FindBar
