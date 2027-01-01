-- Joining two windows by dragging one over the other (native/window_merge.swift).
-- Says what a drop at a point would do, and moves the program for a split.
-- A tab needs nothing from here: each native tab is a window, and macOS moves it.
local Merge = { edge = 0.28 } -- the part of a pane, from each side, that splits it
Merge.landings = { tab = 1, left = 2, right = 3, up = 4, down = 5 }
Merge.__index = Merge

function Merge.new(manager)
  return setmetatable({ manager = manager }, Merge)
end

-- The only pane of a window that holds just one, which can move whole.
local function only_pane(adapter)
  local workspace = adapter.workspace and adapter.workspace()
  if not workspace or workspace:tab_count() ~= 1 or workspace:pane_count() ~= 1 then return nil end
  return (next(workspace.panes))
end

-- The landing for a drop at a point of the target's content, in points from its
-- top left, with the place it would take and, for a split, how to make it.
function Merge:offer(source_id, target_id, x, y, alone, tabs)
  local source, target = self.manager:controller(source_id), self.manager:controller(target_id)
  if not source or not target or source == target or not source.adapter or not target.adapter then return nil end
  if not target.adapter.accept_transfer or not source.adapter.accept_transfer then return nil end -- the quick terminal
  local pane_id = alone and target.adapter.can_accept_split and target.adapter.overview and only_pane(source.adapter)
  local view = pane_id and target.adapter.overview.view()
  if view and view.layouts then
    local scale = view.font.content_scale or 1
    for id, layout in pairs(view.layouts) do
      local rect = layout.bounds
      local across, down = (x * scale - rect.x) / rect.width, (y * scale - rect.y) / rect.height
      if across >= 0 and across < 1 and down >= 0 and down < 1 then
        local name, distance = "left", across
        for side, away in pairs({ right = 1 - across, up = down, down = 1 - down }) do
          if away < distance then name, distance = side, away end
        end
        local sideways, before = name == "left" or name == "right", name == "left" or name == "up"
        local placement = { source_pane_id = pane_id, target_pane_id = id, direction = sideways and "vertical" or "horizontal", before = before }
        if distance < Merge.edge and target.adapter.can_accept_split(placement) then
          local width, height = sideways and rect.width / 2 or rect.width, sideways and rect.height or rect.height / 2
          return name, { x = (rect.x + (name == "right" and width or 0)) / scale, y = (rect.y + (name == "down" and height or 0)) / scale,
            width = width / scale, height = height / scale }, placement
        end
        break
      end
    end
  end
  if tabs then return "tab" end
end

-- Called while macOS handles an event, so a failure leaves both windows as they were.
function Merge:handle(phase, source_id, target_id, x, y, flags, rect)
  if phase == "joined" then self.manager:mark_layout_dirty(); return 1 end
  local name, place, placement = self:offer(source_id, target_id, x, y, flags % 2 == 1, flags >= 2)
  if phase == "drop" then
    if not placement or Merge.landings[name] ~= rect[0] then return 0 end -- it no longer fits
    return self.manager:move_active_to_window(source_id, target_id, placement) and 1 or 0
  end
  if not name then return 0 end
  if place then rect[0], rect[1], rect[2], rect[3] = place.x, place.y, place.width, place.height end
  return Merge.landings[name]
end

return Merge
