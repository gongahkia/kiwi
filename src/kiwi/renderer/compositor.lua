local Compositor = {}
Compositor.__index = Compositor

local function assert_viewport(viewport, width, height)
  assert(type(viewport) == "table", "compositor viewport must be a table")
  for _, name in ipairs({ "x", "y", "width", "height" }) do
    assert(type(viewport[name]) == "number" and viewport[name] % 1 == 0 and viewport[name] >= 0, "compositor viewport " .. name .. " must be a non-negative integer")
  end
  assert(viewport.width >= 1 and viewport.height >= 1, "compositor viewport dimensions must be positive")
  if viewport.x + viewport.width > width or viewport.y + viewport.height > height then
    error(string.format("compositor viewport must fit inside the surface (viewport %dx%d at %d,%d; surface %dx%d)",
      viewport.width, viewport.height, viewport.x, viewport.y, width, height), 3)
  end
end

function Compositor.viewport(layout, cell_width, cell_height)
  assert(type(layout) == "table", "compositor layout must be a table")
  for _, name in ipairs({ "x", "y", "width", "height" }) do
    assert(type(layout[name]) == "number" and layout[name] % 1 == 0 and layout[name] >= 0, "compositor layout " .. name .. " must be a non-negative integer")
  end
  assert(type(cell_width) == "number" and cell_width >= 1 and cell_width % 1 == 0, "compositor cell width must be a positive integer")
  assert(type(cell_height) == "number" and cell_height >= 1 and cell_height % 1 == 0, "compositor cell height must be a positive integer")
  assert(layout.width >= 1 and layout.height >= 1, "compositor pane dimensions must be positive")
  return {
    x = layout.x * cell_width,
    y = layout.y * cell_height,
    width = layout.width * cell_width,
    height = layout.height * cell_height,
  }
end

function Compositor.new(context)
  assert(type(context) == "table" and context.window, "compositor needs a presentation context")
  assert(type(context.begin_presentation_frame) == "function" and type(context.present_presentation_frame) == "function" and type(context.abort_presentation_frame) == "function", "compositor needs a presentation-frame lifecycle")
  return setmetatable({ context = context, frame = 0 }, Compositor)
end

function Compositor:validate(entries)
  assert(type(entries) == "table" and #entries > 0, "compositor needs at least one pane entry")
  assert(type(self.context.width) == "number" and type(self.context.height) == "number", "compositor context needs a configured surface")
  for index, entry in ipairs(entries) do
    assert(type(entry) == "table" and entry.renderer and entry.model, "compositor entry " .. index .. " needs a renderer and model")
    assert(type(entry.renderer.encode_into) == "function" and type(entry.renderer.finish_frame) == "function", "compositor entry renderer has no frame interface")
    assert_viewport(entry.viewport, self.context.width, self.context.height)
  end
end

function Compositor:can_present(entries)
  if self.context.window.minimized then return false end
  local width, height = self.context.width, self.context.height
  for _, entry in ipairs(entries) do
    if entry.model.modes and entry.model.modes.synchronized_output == true then return false end
    -- A window shorter or narrower than one cell has nothing to draw until
    -- it grows again.
    local viewport = entry.viewport
    if viewport and type(width) == "number" and type(height) == "number"
      and (viewport.x + viewport.width > width or viewport.y + viewport.height > height) then
      return false
    end
  end
  return true
end

function Compositor:needs_render(entries, time)
  if self.retry_at and time < self.retry_at and not self.context.window.resized then return false end
  local effect = self.context.effect
  if effect and effect.animated and time >= (effect.next_frame or 0) then return true end
  if effect and effect.uses_focus and effect.globals.focus ~= (self.focused ~= false and 1 or 0) then return true end
  for _, entry in ipairs(entries) do
    if entry.renderer:needs_render(time) then return true end
  end
  return false
end

function Compositor:next_render_deadline(entries)
  if not self:can_present(entries) then return nil end
  local effect = self.context.effect
  local deadline = effect and effect.animated and (effect.next_frame or 0) or nil
  for _, entry in ipairs(entries) do
    local candidate = entry.renderer:next_render_deadline()
    if candidate and (deadline == nil or candidate < deadline) then deadline = candidate end
  end
  if self.retry_at and not self.context.window.resized then deadline = math.max(deadline or self.retry_at, self.retry_at) end
  return deadline
end

function Compositor:update_models(entries)
  for _, entry in ipairs(entries) do
    entry.present_model = entry.renderer.present_model and entry.renderer:present_model(entry.model) or entry.model
    entry.renderer:update_model(entry.present_model)
    if entry.present_model ~= entry.model then
      entry.model.damage:clear()
      entry.model.text_damage:clear()
    end
  end
end

-- Tells shaders about the focused pane: `active` is its renderer and `focused` whether the window has the keyboard.
function Compositor:observe(effect, entries)
  local chosen = entries[1]
  for _, entry in ipairs(entries) do if entry.renderer == self.active then chosen = entry end end
  local model, prepared = chosen.present_model or chosen.model, chosen.renderer.prepared_frame
  if prepared and model.colors then effect:observe(prepared.frame[0], chosen.viewport, model.colors, self.focused ~= false) end
end

function Compositor:render(entries, time, debug_dirty, debug_boundaries, rectangles)
  if self.context.window.minimized then return false, "zero-sized drawable" end
  self:validate(entries)
  local width, height = self.context.width, self.context.height
  local presentation, presentation_reason = self.context:begin_presentation_frame()
  if presentation == nil then
    if presentation_reason == "surface acquire timeout" then
      self.retry_at = self.context.window:time() + 1 / 60
    elseif presentation_reason == "surface occluded" or presentation_reason == "zero-sized drawable" then
      self.retry_at = time + 0.25
    end
    return false, presentation_reason
  end
  -- acquisition can reconfigure the drawable after pane layout was calculated.
  if self.context.width ~= width or self.context.height ~= height then
    self.context:abort_presentation_frame(presentation)
    return false, "surface resized"
  end
  self.retry_at = nil
  local capture_started = false
  local ok, result = xpcall(function()
    for index, entry in ipairs(entries) do
      entry.renderer:encode_into(presentation, entry.present_model or entry.model, time, debug_dirty, debug_boundaries, {
        clear = index == 1,
        viewport = entry.viewport,
      })
    end
    if rectangles and #rectangles > 0 then
      self.rectangles = self.rectangles or require("kiwi.renderer.rectangles").new(self.context)
      self.rectangles:draw(presentation, rectangles)
    end
    if presentation.effect and presentation.effect.observe then self:observe(presentation.effect, entries) end
    if self.context.finish_presentation_effects then self.context:finish_presentation_effects(presentation) end
    self.frame = self.frame + 1
    if self.context.begin_framebuffer_capture then capture_started = self.context:begin_framebuffer_capture(self.frame) == true end
    if capture_started and self.context.encode_framebuffer_capture then self.context:encode_framebuffer_capture(presentation.encoder, presentation.texture) end
  end, debug.traceback)
  if not ok then
    if capture_started and self.context.abort_framebuffer_capture then self.context:abort_framebuffer_capture() end
    self.context:abort_presentation_frame(presentation)
    error(result, 0)
  end
  local presented, present_reason = self.context:present_presentation_frame(presentation)
  if capture_started and self.context.submit_framebuffer_capture then self.context:submit_framebuffer_capture() end
  if not presented then return false, present_reason end
  for _, entry in ipairs(entries) do entry.renderer:finish_frame(entry.present_model or entry.model, time) end
  if self.context.poll_framebuffer_capture then self.context:poll_framebuffer_capture() end
  return true
end

function Compositor:destroy()
  if self.rectangles then self.rectangles:destroy(); self.rectangles = nil end
end

return Compositor
