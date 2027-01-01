-- Undo close. A pane or tab closed with nothing running in it is kept, hidden
-- and unread, for `undo-close-seconds`; `undo` brings back the newest. A pane
-- whose job is running is still terminated on close, as the close
-- confirmation says, and so is one whose program already exited.
--
-- The host supplies a context:
--   workspace()            the window's workspace
--   seconds()              how long to keep closes; 0 turns undo off
--   now()                  a monotonic clock in seconds
--   size()                 the workspace's columns and rows
--   busy(pane)             true when the pane cannot be kept
--   park(session)          the pane left view: publish pane-closed, drop its renderer
--   destroy(session)       terminate a session for good
--   restore(session)       rebind a returning session to the window
--   restored(pane_id)      refresh the layout and focus the pane
local Tuning = require("kiwi.tuning")
local ClosedPanes = {}
ClosedPanes.__index = ClosedPanes

function ClosedPanes.new(context)
  return setmetatable({ context = context, entries = {} }, ClosedPanes)
end

function ClosedPanes:count()
  return #self.entries
end

local function discard(self, entry)
  for _, session in ipairs(entry.sessions) do self.context.destroy(session) end
end

local function keepable(self, panes)
  if self.context.seconds() <= 0 then return false end
  for _, pane in ipairs(panes) do
    if self.context.busy(pane) then return false end
  end
  return true
end

local function keep(self, entry)
  for _, session in ipairs(entry.sessions) do self.context.park(session) end
  entry.closed_at = self.context.now()
  entry.deadline = entry.closed_at + self.context.seconds()
  self.entries[#self.entries + 1] = entry
  while #self.entries > Tuning.undo_close_count do discard(self, table.remove(self.entries, 1)) end
  return true
end

local function find_leaf(node, id)
  if node.kind == "leaf" then return node.pane_id == id and node or nil end
  return find_leaf(node.first, id) or find_leaf(node.second, id)
end

-- Where a pane sits, so undo can split the same neighbour the same way. When
-- the neighbour was itself split, the pane returns beside its nearest leaf.
local function placement(workspace, pane)
  local tab = workspace:tab(pane.tab_id)
  local node = tab and find_leaf(tab.root, pane.id)
  local parent = node and node.parent
  if not parent then return nil end
  local first = parent.first == node
  local neighbour = first and parent.second or parent.first
  while neighbour.kind ~= "leaf" do neighbour = first and neighbour.first or neighbour.second end
  return { tab_id = tab.id, direction = parent.direction, before = first, target_pane_id = neighbour.pane_id,
    ratio = math.max(0.1, math.min(0.9, parent.ratio or 0.5)) }
end

local function tab_panes(workspace, id)
  local panes = {}
  for _, pane in pairs(workspace.panes) do
    if pane.tab_id == id then panes[#panes + 1] = pane end
  end
  table.sort(panes, function(left, right) return left.id < right.id end)
  return panes
end

-- Close a tab and keep it, when it is not the last tab and nothing runs in
-- it. Returns true when kept; otherwise the caller closes it for good.
function ClosedPanes:close_tab(id)
  local workspace = self.context.workspace()
  local panes = tab_panes(workspace, id)
  if #panes == 0 or workspace:tab_count() < 2 or not keepable(self, panes) then return false end
  local index
  for position, tab in ipairs(workspace.tabs) do
    if tab.id == id then index = position break end
  end
  local live = assert(workspace:live_tab(id))
  local sessions = {}
  for _, pane in ipairs(panes) do sessions[#sessions + 1] = pane.session end
  assert(workspace:close_tab(id, true))
  return keep(self, { kind = "tab", live = live, index = index, sessions = sessions })
end

-- Close a pane and keep it. A tab's only pane closes its tab. Returns true
-- when kept; otherwise the caller closes it for good.
function ClosedPanes:close_pane(pane)
  local workspace = self.context.workspace()
  local siblings = tab_panes(workspace, pane.tab_id)
  if #siblings == 1 then return self:close_tab(pane.tab_id) end
  if not keepable(self, { pane }) then return false end
  local where = placement(workspace, pane)
  if not workspace:close_pane(pane.id) then return false end
  return keep(self, { kind = "pane", sessions = { pane.session }, placement = where })
end

-- Take every tab out of a window that is closing, for the application to keep.
-- Returns nil, leaving the workspace alone, when something in it cannot be kept.
function ClosedPanes:take_window()
  local workspace = self.context.workspace()
  local panes, entry = {}, { tabs = {}, sessions = {} }
  for _, pane in pairs(workspace.panes) do panes[#panes + 1] = pane end
  if #panes == 0 or not keepable(self, panes) then return nil end
  entry.active = workspace.active_tab_id
  while workspace.tabs[1] do
    local id = workspace.tabs[1].id
    if id == entry.active then entry.active = #entry.tabs + 1 end
    entry.tabs[#entry.tabs + 1] = assert(workspace:live_tab(id))
    assert(workspace:close_tab(id, true))
  end
  for _, pane in ipairs(panes) do
    entry.sessions[#entry.sessions + 1] = pane.session
    self.context.park(pane.session)
  end
  entry.closed_at = self.context.now()
  entry.deadline = entry.closed_at + self.context.seconds()
  return entry
end

function ClosedPanes:newest()
  return self.entries[#self.entries]
end

-- Terminate kept closes whose time is up.
function ClosedPanes:expire()
  local now = self.context.now()
  while self.entries[1] and self.entries[1].deadline <= now do discard(self, table.remove(self.entries, 1)) end
end

function ClosedPanes:discard_all()
  local entries = self.entries
  self.entries = {}
  for _, entry in ipairs(entries) do discard(self, entry) end
end

-- Bring back the most recent close: a pane beside the neighbour it left when
-- that still fits, otherwise in a new tab; a tab where it was. Returns the
-- restored pane's ID.
function ClosedPanes:undo()
  local entry = table.remove(self.entries)
  if not entry then return nil, "nothing-to-undo" end
  local function refuse(reason)
    self.entries[#self.entries + 1] = entry
    return nil, reason
  end
  local workspace = self.context.workspace()
  local columns, rows = self.context.size()
  local pane_id, reason
  if entry.kind == "tab" then
    local anchor = workspace.tabs[entry.index]
    local tab
    tab, reason = workspace:adopt_live_tab(entry.live, anchor and anchor.id, anchor ~= nil, columns, rows)
    if not tab then return refuse(reason) end
    pane_id = tab.active_pane_id
  else
    local session, where = entry.sessions[1], entry.placement
    local pane
    local target = where and workspace.panes[where.target_pane_id]
    if target and target.tab_id == where.tab_id
      and workspace:can_split(where.direction, columns, rows, where.target_pane_id) then
      pane = workspace:adopt_split(where.tab_id, where.direction, session, {
        target_pane_id = where.target_pane_id, before = where.before, ratio = where.ratio,
      })
    end
    if not pane then pane, reason = workspace:adopt_tab(session) end
    if not pane then return refuse(reason) end
    pane_id = pane.id
  end
  for _, session in ipairs(entry.sessions) do self.context.restore(session) end
  self.context.restored(pane_id)
  return pane_id
end

return ClosedPanes
