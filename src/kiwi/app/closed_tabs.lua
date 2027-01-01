-- Undo close for AppKit tabs. Each tab is its own window, so a closed one is
-- kept by the application: its layout and live shells, without the window. Any
-- window left in its tab group can bring it back until the deadline.
local Tuning = require("kiwi.tuning")
local ClosedTabs = {}
ClosedTabs.__index = ClosedTabs

function ClosedTabs.new(manager)
  return setmetatable({ manager = manager, entries = {} }, ClosedTabs)
end

function ClosedTabs:discard(entry)
  for _, session in ipairs(entry.sessions) do
    if not session.closed and not session.adopted then
      session.closed = true
      self.manager:stop_child(session.pty)
      session.terminal:close()
    end
  end
end

local function group_of(controller)
  local adapter = controller and controller.adapter
  if adapter and adapter.native_tab then return adapter.native_tab() end
end

-- The other tabs in a closing window's group and the two beside it, or nil when
-- no tab stays open.
function ClosedTabs:place(id)
  local group, index = group_of(self.manager:controller(id))
  if not group then return nil end
  local place, found = { siblings = {} }, false
  for _, controller in ipairs(self.manager.controllers) do
    local other, position = group_of(controller)
    if controller.id ~= id and other == group and controller.window and not controller.window:should_close() then
      place.siblings[controller.id], found = true, true
      if position == index - 1 then place.previous = controller.id
      elseif position == index + 1 then place.next = controller.id end
    end
  end
  return found and place or nil
end

function ClosedTabs:keep(id, place, entry)
  entry.place = place
  for _, session in ipairs(entry.sessions) do session.adopted = nil end
  -- Tabs closed earlier from this group stay reachable from those still open.
  for _, kept in ipairs(self.entries) do
    if kept.place.siblings[id] then
      for sibling in pairs(place.siblings) do kept.place.siblings[sibling] = true end
    end
  end
  self.entries[#self.entries + 1] = entry
  while #self.entries > Tuning.undo_close_count do self:discard(table.remove(self.entries, 1)) end
end

local function reachable(self, entry, id)
  if entry.place.siblings[id] then return true end
  local group = group_of(self.manager:controller(id))
  if not group then return false end
  for sibling in pairs(entry.place.siblings) do
    if group_of(self.manager:controller(sibling)) == group then return true end
  end
  return false
end

function ClosedTabs:newest(id)
  for index = #self.entries, 1, -1 do
    if reachable(self, self.entries[index], id) then return self.entries[index], index end
  end
end

function ClosedTabs:take(id)
  local entry, index = self:newest(id)
  if entry then return table.remove(self.entries, index) end
end

-- The open tab to put a reopened one beside, and whether it goes before it.
function ClosedTabs:anchor(entry)
  local next_tab = self.manager:controller(entry.place.next)
  if next_tab and next_tab.adapter then return next_tab, true end
  local previous = self.manager:controller(entry.place.previous)
  if previous and previous.adapter then return previous, false end
end

-- Terminate tabs whose time is up or whose whole group has closed. Returns the
-- seconds until the next deadline.
function ClosedTabs:expire(now)
  local wait = math.huge
  for index = #self.entries, 1, -1 do
    local entry, open = self.entries[index], false
    for sibling in pairs(entry.place.siblings) do
      if self.manager:controller(sibling) then open = true break end
    end
    if not open or entry.deadline <= now then self:discard(table.remove(self.entries, index))
    else wait = math.min(wait, entry.deadline - now) end
  end
  return wait
end

function ClosedTabs:discard_all()
  while self.entries[1] do self:discard(table.remove(self.entries)) end
end

return ClosedTabs
