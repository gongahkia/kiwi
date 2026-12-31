-- The quick terminal: one window that drops over whatever is in front. The
-- window manager calls `pump` right after each event wait, before any other
-- window runs, so a key press waits for nothing.
--
-- While hidden the window counts as minimized: its programs' output is read,
-- but nothing is drawn or polled. macOS refuses drawing to a hidden window, and
-- drawing too much there would use up its three drawables and block. So the
-- window is ordered in with its last frame, redrawn first only if that frame is
-- out of date and a drawable is known to be free.
local Quick = {}
Quick.__index = Quick

Quick.prewarm_delay = 1 -- after launch, or after a quick terminal ended
Quick.idle_seconds = 0.3 -- since the user last typed or clicked
Quick.prewarm_latest = 10
Quick.first_frame_delay = 0.7 -- lets the shell print its prompt
Quick.maximum_hidden_frames = 1 -- one drawable is on screen, one drawn, one free
Quick.maximum_failures = 3
Quick.edges = { center = 0, top = 1, bottom = 2, left = 3, right = 4 }

local minimum_width, minimum_height = 240, 120

local function length(size, available, minimum)
  local value = size.unit == "%" and available * size.value / 100 or size.value
  return math.floor(math.max(math.min(minimum, available), math.min(available, value)) + 0.5)
end

-- The window's frame on a screen, both in points with y going up. The first size
-- is how far the window comes out from its edge, or its height in the center.
function Quick.frame(screen, position, size)
  local first, second = size[1], size[2] or (position == "center" and size[1]) or { value = 100, unit = "%" }
  local sideways = position == "left" or position == "right"
  local width = length(sideways and first or second, screen.width, minimum_width)
  local height = length(sideways and second or first, screen.height, minimum_height)
  local x, y = screen.x + math.floor((screen.width - width) / 2), screen.y + math.floor((screen.height - height) / 2)
  if position == "top" then y = screen.y + screen.height - height
  elseif position == "bottom" then y = screen.y
  elseif position == "left" then x = screen.x
  elseif position == "right" then x = screen.x + screen.width - width end
  return { x = x, y = y, width = width, height = height }
end

function Quick.new(manager, api, clock)
  return setmetatable({ manager = manager, api = api, clock = clock, visible = false, failures = 0 }, Quick)
end

function Quick:controller()
  return self.id and self.manager:controller(self.id)
end

-- Returns nil and a reason when macOS does not give Kiwi the key.
function Quick:configure(settings)
  self.settings = settings
  if not self.started then return true end -- taken once the first window is up
  return self:sync_key()
end

function Quick:sync_key()
  local key = not self.manager.quit_layout and self.settings.quick_terminal_key or nil
  if key and self.registered == key.text then return true end
  if not key and not self.registered then return true end
  local status = self.api.quick_set_key(key)
  self.registered = key and status == 0 and key.text or nil
  if not key or status == 0 then return true end
  if status == 1 then return nil, "quick-terminal-key " .. key.text .. " is a macOS keyboard shortcut; choose another key or turn that shortcut off" end
  if status == -9878 then return nil, "quick-terminal-key " .. key.text .. " is already used by another app" end
  return nil, "quick-terminal-key " .. key.text .. " could not be registered (error " .. status .. ")"
end

function Quick:report(reason)
  io.stderr:write("Kiwi: ", reason, "\n")
  for _, controller in ipairs(self.manager.controllers) do
    if controller.adapter and controller.adapter.configuration_error then controller.adapter.configuration_error(reason) end
  end
end

-- `wanted` is "toggle" or "show".
function Quick:request(wanted, at)
  self.wanted, self.requested_at = wanted, at or self.clock()
end

function Quick:keeps_running()
  return self.registered ~= nil and not self.manager.quit_layout and self.failures < Quick.maximum_failures
end

-- Seconds until the next thing to do, at most `timeout`.
function Quick:timeout(timeout)
  if self.wanted or not self.started or self.wake_at == true then return 0 end
  return self.wake_at and math.min(timeout, math.max(0, self.wake_at - self.clock())) or timeout
end

function Quick:place()
  local settings = self.settings
  local screen = self.api.quick_screen() or { x = 0, y = 0, width = 1280, height = 800 } -- no display is connected
  return Quick.frame(screen, settings.quick_terminal_position, settings.quick_terminal_size)
end

function Quick:start()
  local controller, reason = self.manager:start_quick_terminal(self:place())
  if not controller then return nil, reason end
  self.id, self.window, self.started_at = controller.id, nil, self.clock()
  self.visible, self.shown, self.hidden_frames, self.warmed = false, false, 0, false
  return true
end

-- One turn for the hidden window with drawing allowed, if its last frame is out of date.
function Quick:draw_hidden(controller)
  local quick = controller.adapter and controller.adapter.quick
  -- Never shown, the first frame is not on screen and holds no drawable.
  if not quick or self.hidden_frames > (self.shown and Quick.maximum_hidden_frames - 1 or Quick.maximum_hidden_frames) then return false end
  if not quick.stale() then return false end
  self.window:quick_allow_drawing(0.5)
  self.window.minimized, self.drew = false, false
  local resumed, reason = self.manager:resume_controller(controller)
  if not resumed then error(reason, 0) end
  if self.window.handle and not self.visible then self.window.minimized = true end
  if self.drew then self.hidden_frames = self.hidden_frames + 1 end
  return self.drew
end

-- The window drew a frame.
function Quick:presented()
  self.drew = true
  if self.visible and self.awaiting_frame then
    local trace = self.manager.options.performance_trace
    if trace then trace:record("quick-terminal-frame", self.id, self.shown_for) end
    self.awaiting_frame = nil
  end
end

function Quick:show(at)
  local controller = self:controller()
  local prewarmed, drew = self.warmed, false
  if not self.visible then
    self.window:quick_place(self:place())
    drew = self:draw_hidden(controller)
    if self:controller() ~= controller or not self.window.handle then self:request("show", at); return end -- its shell ended
    self.window.ordered_out, self.window.minimized = false, false
    self.window:quick_allow_drawing(0.5)
  end
  local settings, arriving = self.settings, not self.visible
  self.visible, self.shown = true, true
  self.hidden_frames, self.warmed, self.failures = 0, true, 0
  self.window:quick_show(Quick.edges[settings.quick_terminal_position], settings.quick_terminal_animation_duration)
  self.had_keyboard = select(2, self.window:quick_state())
  if not arriving then return end
  local trace = self.manager.options.performance_trace
  if trace then trace:record("quick-terminal-show", self.id, at, prewarmed, drew) end
  self.shown_for, self.awaiting_frame, self.awaiting_sight = at, true, trace ~= nil
  controller.adapter.quick.refresh() -- and a fresh frame this turn, whatever the last one held
end

function Quick:hide(restore)
  self.visible, self.awaiting_frame, self.awaiting_sight = false, nil, nil
  self.wake_at = true -- it may have been all that kept Kiwi open
  self.window.ordered_out, self.window.minimized = true, true
  self.window:quick_hide(Quick.edges[self.settings.quick_terminal_position], self.settings.quick_terminal_animation_duration, restore)
end

function Quick:forget()
  -- A shell that ends at once would otherwise be started again for ever.
  if not self.shown and self.clock() - self.started_at < 5 then self.failures = self.failures + 1 end
  if not self.window then self.wanted = nil end -- it could not open; do not try for ever
  self.id, self.window, self.visible = nil, nil, false
  self.idle_from = self.clock()
end

-- Create the hidden window, once launch is over and the user is not busy.
function Quick:prewarm(now)
  if not self.registered or self.failures >= Quick.maximum_failures or self.manager.quit_layout then return end
  local earliest = self.idle_from + Quick.prewarm_delay
  if now < earliest then self.wake_at = earliest; return end
  local idle = self.api.quick_idle_seconds()
  if idle < Quick.idle_seconds and now < self.idle_from + Quick.prewarm_latest then self.wake_at = now + Quick.idle_seconds - idle; return end
  local started, reason = self:start()
  if not started then self.failures = Quick.maximum_failures; self:report("quick terminal: " .. tostring(reason)) end
  self.wake_at = true
end

function Quick:pump()
  local now = self.clock()
  self.wake_at = nil
  if not self.started then
    self.started, self.idle_from = true, now
    local taken, reason = self:sync_key()
    if not taken then self:report(reason) end
  end
  if self.api.quick_take_quit() then self.manager:quit() end
  if self.registered then
    if self.manager.quit_layout then self:sync_key()
    else
      local pressed = self.api.quick_take_press()
      if pressed > 0 then self:request("toggle", pressed) end
    end
  end
  local controller = self:controller()
  if self.id and not controller then self:forget() end
  if self.manager.quit_layout then self.wanted = nil; return end
  if not controller then
    if not self.wanted then return self:prewarm(now) end
    local started, reason = self:start() -- the request waits for its first turn
    if not started then self.wanted = nil; self:report("quick terminal: " .. tostring(reason)) end
    return
  end
  if not controller.window or not controller.adapter or not controller.adapter.quick then return end
  self.window = controller.window
  if not self.window.handle or self.window:should_close() then return end
  local ordered_in, keyboard = self.window:quick_state()
  local wanted, at = self.wanted, self.requested_at
  self.wanted = nil
  if ordered_in ~= self.visible then -- AppKit moved it, such as for a clicked notification
    if ordered_in then return self:show(now) end
    self:hide(false)
  end
  if wanted == "show" or (wanted and not (self.visible and keyboard)) then return self:show(at) end
  if wanted then return self:hide(true) end
  if self.visible then
    if keyboard then self.had_keyboard = true
    elseif self.had_keyboard and self.settings.quick_terminal_autohide and not (self.manager.overview and self.manager.overview.active) then return self:hide(false) end
    if self.awaiting_sight then
      local seen = self.api.quick_seen_at()
      if seen > 0 then
        self.awaiting_sight = nil
        self.manager.options.performance_trace:record("quick-terminal-visible", self.id, self.shown_for, (seen - self.shown_for) * 1000)
      end
    end
  elseif not self.warmed then
    -- Upload glyphs and compile what the first frame needs before it is wanted.
    local earliest = self.started_at + Quick.first_frame_delay
    if now < earliest then self.wake_at = earliest; return end
    self.warmed = true
    self:draw_hidden(controller)
  elseif not self.registered and self.manager:window_count() == 0 and controller.adapter.running_jobs() == 0 then
    self.window:request_close() -- nothing could bring it back
    self.wake_at = true
  end
end

return Quick
