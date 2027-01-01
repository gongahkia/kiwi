-- Looking at a pane's past: which moment, what the timeline says about it, and the
-- State and Renderer that stand in for the live ones meanwhile. The live terminal
-- keeps running and recording underneath (src/kiwi/terminal/rewind.lua).
local Rewind = {
  speeds = { 1, 4, 16 }, scroll_points = 14, frame = 1 / 30, bar_seconds = 1, hint_seconds = 1.6,
  synchronized_seconds = 0.1, minimum_font = 5, now_fraction = 0.9995,
  ages = { 5, 10, 30, 60, 120, 300, 600, 1200, 1800, 3600, 7200, 14400, 28800, 57600, 86400, 172800 },
}
Rewind.__index = Rewind

local function plural(count, unit) return count .. " " .. unit .. (count == 1 and "" or "s") end

-- "12 seconds", "2 minutes", "1 hour 5 minutes"
function Rewind.age(seconds)
  seconds = math.max(0, math.floor(seconds + 0.5))
  if seconds < 60 then return plural(math.max(1, seconds), "second") end
  local minutes = math.floor(seconds / 60)
  if minutes < 60 then return plural(minutes, "minute") end
  local hours, rest = math.floor(minutes / 60), minutes % 60
  if hours >= 24 then return plural(math.floor(hours / 24), "day") end
  return plural(hours, "hour") .. (rest > 0 and hours < 6 and " " .. plural(rest, "minute") or "")
end

local function short_age(seconds)
  if seconds < 60 then return seconds .. " s" end
  if seconds < 3600 then return seconds / 60 .. " min" end
  return seconds / 3600 .. " h"
end

-- `options`: window, recording, terminal (state, parser), new_font(pixels), new_renderer(font, state).
function Rewind.open(options)
  local recording = options.recording
  if not recording then return nil, "rewind is off; set rewind-memory to turn it on" end
  recording:settle(options.state, options.parser)
  local newest = recording:newest()
  if not newest or not recording:beside(newest, -1) then return nil, "nothing to rewind to yet" end
  local self = setmetatable({ window = options.window, recording = recording, live = options.state, parser = options.parser, clock = recording.clock,
    new_font = options.new_font, new_renderer = options.new_renderer, target = newest, follow = true, speed = 1, playing = false, scrolled = 0 }, Rewind)
  self.activity = select(2, recording:range())
  self:seek()
  return self
end

local function display_modes(modes)
  local shown = {}
  for name, value in pairs(modes) do shown[name] = value end
  -- The past takes no mouse, keys or focus, and is never half drawn.
  shown.mouse_tracking, shown.keyboard_flags, shown.modify_other_keys = "none", 0, 0
  for _, name in ipairs({ "synchronized_output", "focus_reporting", "clipboard_paste_events", "alternate_scroll", "color_scheme_reporting",
    "mouse_x10", "mouse_normal", "mouse_button", "mouse_any", "visibility_reporting" }) do shown[name] = false end
  return shown
end

local function carry_search(from, to)
  local search = from and from:search_view(true)
  if not search or not search.visible then return end
  if from == to then if #search.query > 0 and not search.editing then to:search_submit() end; return end
  to:search_begin("forward", search.mode)
  if #search.query > 0 then to:search_append(search.query); to:search_submit() end
  to.search.editing = search.editing
end

function Rewind:seek()
  local recording, previous = self.recording, self.state
  if previous then previous.modes = self.raw_modes end
  local state, position = recording:seek(self.target, self.live.colors)
  -- A program that draws in one go showed nothing in between.
  local started = recording:describe(position)
  while state.modes.synchronized_output do
    local after = recording:beside(position, 1)
    if not after or recording:describe(after) - started > Rewind.synchronized_seconds then break end
    state, position = recording:seek(after, self.live.colors)
  end
  self.raw_modes, state.modes = state.modes, display_modes(state.modes)
  state.title, state.minimum_contrast = self.live.title, self.live.minimum_contrast
  state:clear_selection()
  state:mark_all_dirty()
  carry_search(previous, state)
  self.state, self.target, self.shown = state, position, position
  if self.renderer then self.renderer:invalidate("terminal") end
end

-- The largest text that shows the whole past screen above the timeline.
local function fit(self, state)
  local area = self.area
  local pixels = area.pixels
  local function try()
    local font = self.new_font(pixels)
    if state.columns * font.cell_width <= area.width and state.rows * font.cell_height <= area.height then return font end
    local ratio = math.min(area.width / (state.columns * font.cell_width), area.height / (state.rows * font.cell_height))
    font:destroy()
    return nil, math.max(Rewind.minimum_font, math.min(pixels - 1, math.floor(pixels * ratio + 1)))
  end
  while true do
    local font, smaller = try()
    if font then return font end
    if pixels <= Rewind.minimum_font then return nil end
    pixels = smaller
  end
end

-- `pane` is the pane's rectangle for the timeline and `text` the one for its text, in pixels.
function Rewind:place(pane, text, scale, pixels, handler)
  local signature = table.concat({ pane.x, pane.y, pane.width, pane.height, text.x, text.y, text.width, scale, pixels }, ":")
  if signature == self.signature then return true end
  local tall = self.window.rewind_height(pane.width / scale)
  local height = pane.y + pane.height - math.ceil(tall * scale) - text.y
  if tall == 0 or height < 5 * (self.live.cell_height or 16) then return nil, "this pane is too small to rewind" end
  self.signature = signature
  self.area = { x = text.x, y = text.y, width = text.width, height = height, pixels = pixels, scale = scale }
  self:release()
  self.window:place_rewind(pane.x / scale, pane.y / scale, pane.width / scale, pane.height / scale, handler or self.handler)
  self.handler, self.bar_due = handler or self.handler, nil
  return true
end

-- What the compositor draws instead of the live pane.
function Rewind:entry()
  local state = self.state
  local area = self.area
  if self.renderer and (self.columns ~= state.columns or self.rows ~= state.rows) then self:release() end
  if not self.renderer then
    self.font = fit(self, state)
    if not self.font then return nil end -- far more columns than this pane could ever show
    self.font.content_scale = area.scale
    self.columns, self.rows = state.columns, state.rows
    self.renderer = self.new_renderer(self.font, state)
    self.renderer:invalidate("terminal")
    local width, height = state.columns * self.font.cell_width, state.rows * self.font.cell_height
    self.viewport = { x = area.x + math.floor((area.width - width) / 2), y = area.y, width = width, height = height }
  end
  state.cell_width, state.cell_height = self.font.cell_width, self.font.cell_height -- widgets are drawn to fit
  return { model = state, renderer = self.renderer, viewport = self.viewport }
end

function Rewind:release()
  if self.renderer then self.renderer:destroy(); self.renderer = nil end
  if self.font then self.font:destroy(); self.font = nil end
end

function Rewind:close(animated)
  if self.closed then return end
  self.closed = true
  self:release()
  self.window:hide_rewind(animated ~= false)
  self.recording:rest()
end

local function range(self)
  if self.dragging then return self.dragging.low, self.dragging.high end
  return self.recording:range()
end

local function go(self, position, activity, following)
  self.target, self.follow, self.playing = position, following == true, false
  self.activity = activity or select(2, self.recording:describe(position))
  self.bar_due, self.hint_until = nil, nil
end

function Rewind:to_newest() go(self, self.recording:newest(), select(2, self.recording:range()), true) end

function Rewind:scrub(fraction)
  if not self.dragging then
    local low, high = self.recording:range()
    self.dragging = { low = low, high = high }
  end
  if fraction >= Rewind.now_fraction then return self:to_newest() end
  local activity = self.dragging.low + (self.dragging.high - self.dragging.low) * math.max(0, fraction)
  go(self, self.recording:locate(activity), activity)
end

function Rewind:step(direction, count)
  local position = self.target
  if direction > 0 and self.follow then return end
  for _ = 1, count or 1 do
    local after = self.recording:step(position, direction)
    if not after then break end
    position = after
  end
  if direction > 0 and not self.recording:beside(position, 1) then return self:to_newest() end
  go(self, position)
end

function Rewind:step_command(direction)
  local mark = self.recording:command(self.activity, direction)
  if mark then return go(self, self.recording:locate(mark.activity), mark.activity) end
  if direction > 0 then self:to_newest() else go(self, self.recording:oldest()) end
end

-- Positive is towards the past, as when scrolling up.
function Rewind:scroll(points)
  if self.scrolled * points < 0 then self.scrolled = 0 end
  self.scrolled = self.scrolled + points
  local steps = math.floor(math.abs(self.scrolled) / Rewind.scroll_points)
  if steps == 0 then return end
  local direction = self.scrolled > 0 and -1 or 1
  self.scrolled = self.scrolled + direction * steps * Rewind.scroll_points
  self:step(direction, math.min(steps, 24))
end

function Rewind:toggle_play()
  if self.playing then self.playing, self.bar_due = false, nil; return end
  if self.follow then go(self, self.recording:oldest()) end
  self.playing, self.follow, self.anchor, self.bar_due, self.hint_until = true, false, { time = self.clock(), activity = self.activity }, nil, nil
end

function Rewind:next_speed()
  for index, speed in ipairs(Rewind.speeds) do
    if speed == self.speed then self.speed = Rewind.speeds[index % #Rewind.speeds + 1]; break end
  end
  self.anchor, self.bar_due = { time = self.clock(), activity = self.activity }, nil
end

-- Someone typed as if this were the present.
function Rewind:hint() self.hint_until, self.bar_due = self.clock() + Rewind.hint_seconds, nil end

-- What the timeline's own controls report. "close" means return to now.
function Rewind:act(action, value)
  if action == "scrub" then self:scrub(value)
  elseif action == "release" then self.dragging, self.bar_due = nil, nil
  elseif action == "play" then self:toggle_play()
  elseif action == "speed" then self:next_speed()
  elseif action == "step" then self:step(value < 0 and -1 or 1)
  elseif action == "command" then self:step_command(value < 0 and -1 or 1)
  elseif action == "scroll" then self:scroll(value)
  elseif action == "now" then return "close" end
end

function Rewind:key(key, action, modifiers, keys)
  if action == keys.release then return end
  local band = require("bit").band
  self.repeats = action == keys.repeat_action and (self.repeats or 0) + 1 or 0
  if key == keys.key_escape then return "close" end
  if key == keys.key_left or key == keys.key_right then
    local direction = key == keys.key_left and -1 or 1
    if band(modifiers, keys.mod_alt) ~= 0 then self:step_command(direction)
    else self:step(direction, 1 + math.min(15, math.floor(self.repeats / 6))) end -- held, it speeds up
  elseif key == keys.key_home then go(self, self.recording:oldest())
  elseif key == keys.key_end then self:to_newest()
  elseif key >= 256 then return
  elseif band(modifiers, keys.mod_super) == 0 and key ~= 32 then self:hint() end
end

-- Letters and the space bar arrive as text on macOS.
function Rewind:text(text)
  if text == " " then self:toggle_play() elseif text == "s" or text == "S" then self:next_speed() elseif text and #text > 0 then self:hint() end
end

-- Move along with playback and new output, rebuild the screen at most once, and refresh the timeline.
function Rewind:update()
  local recording, now = self.recording, self.clock()
  if self.target.segment.gone then go(self, recording:oldest()) end
  if self.follow then
    recording:settle(self.live, self.parser)
    self.target, self.activity = recording:newest(), select(2, recording:range())
  elseif self.playing then
    local activity = self.anchor.activity + (now - self.anchor.time) * self.speed
    if activity >= select(2, recording:range()) then self:to_newest()
    else self.activity, self.target = activity, recording:locate(activity) end
  end
  local changed = self.target.segment ~= self.shown.segment or self.target.event ~= self.shown.event
  -- After synchronized output the shown screen may be a little later than the one asked for.
  if changed and not (self.asked and self.asked.segment == self.target.segment and self.asked.event == self.target.event) then
    self.asked = self.target
    self:seek()
  end
  self.state.title = self.live.title
  if self.state:navigation_pending() then
    self.state:navigation_step()
    if self.renderer then self.renderer:invalidate("search") end
  end
  if not self.bar_due or now >= self.bar_due or self.playing then self:update_bar(now) end
end

function Rewind:wait()
  if self.state:navigation_pending() then return 0 end
  if self.playing then return Rewind.frame end
  if not self.bar_due then return 0 end
  return math.max(0, self.bar_due - self.clock())
end

function Rewind:labels(now)
  local recording = self.recording
  local time = recording:time_at(self.target, self.activity)
  local ago = now - time
  local headline = self.hint_until and now < self.hint_until and "Press Esc to go back to now"
    or self.follow and "Now" or "Viewing " .. Rewind.age(ago) .. " ago"
  if self.follow then return headline, "Drag, scroll or press ← to go back", ago end
  local mark, running = recording:command_at(self.activity)
  local detail = os.date("%H:%M:%S", math.floor(os.time() - ago + 0.5))
  if mark then
    if not running and mark.kind == "failed" then detail = detail .. " · exit " .. tostring(mark.exit_status) end -- first, as a long command is cut off
    detail = detail .. " · " .. (running and "" or "after ") .. mark.label:gsub("%s+", " ")
  end
  return headline, detail, ago
end

function Rewind:update_bar(now)
  local recording, window = self.recording, self.window
  local low, high = range(self)
  local width = math.max(1e-6, high - low)
  local function fraction(activity) return math.max(0, math.min(1, (activity - low) / width)) end
  local headline, detail, ago = self:labels(now)
  window:update_rewind(self.follow and 1 or fraction(self.activity), self.playing, self.speed, headline, detail)
  self.bar_due = now + ((ago < 60 or self.follow) and Rewind.bar_seconds or 5)
  if self.hint_until then
    if now >= self.hint_until then self.hint_until = nil else self.bar_due = math.min(self.bar_due, self.hint_until) end
  end
  if self.scale_due and now < self.scale_due and self.scale_low == low then return end
  self.scale_due, self.scale_low = now + Rewind.bar_seconds, low
  local marks, ticks, signature = {}, {}, { low, high }
  for _, mark in ipairs(recording.marks) do
    if mark.activity >= low and mark.activity <= high then
      local result = mark.kind == "running" and "Running" or mark.kind == "failed" and "Exit " .. tostring(mark.exit_status) or "Finished"
      marks[#marks + 1] = { position = fraction(mark.activity), kind = mark.kind,
        label = mark.label .. "\n" .. result .. " at " .. os.date("%H:%M:%S", math.floor(os.time() - (now - mark.at) + 0.5)) }
      signature[#signature + 1] = mark.kind .. mark.activity
    end
  end
  signature = table.concat(signature, ":")
  if signature ~= self.marks_signature then self.marks_signature = signature; window:mark_rewind(marks) end
  ticks[1] = { position = 1, label = "now" }
  local oldest = recording:describe(recording:oldest())
  for _, age in ipairs(Rewind.ages) do
    if now - age <= oldest then break end
    local position = recording:locate(now - age, "time")
    local time, activity = recording:describe(position)
    local place = fraction(math.min(high, activity + math.min(recording.idle_seconds, now - age - time)))
    if ticks[#ticks].position - place >= 0.015 then ticks[#ticks + 1] = { position = place, label = short_age(age) } end
  end
  window:tick_rewind(ticks)
end

-- Where a pointer over the pane falls on the live grid's cells, for code that measures with the live font.
function Rewind:map_pointer(event, placement, font)
  local scale, viewport = font.content_scale or 1, self.viewport
  if not viewport then return end
  event.x = (event.x * scale + placement.x - viewport.x) * font.cell_width / self.font.cell_width / scale
  event.y = (event.y * scale + placement.y - viewport.y) * font.cell_height / self.font.cell_height / scale
end

return Rewind
