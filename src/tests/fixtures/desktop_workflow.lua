-- Drive input through real window callbacks without posting global mouse events.
local Host = require("kiwi.app.glfw_host")
local Manager = require("kiwi.app.window_manager")
local Compositor = require("kiwi.renderer.compositor")
local Utf8 = require("kiwi.terminal.utf8")
local Json = require("kiwi.bench.json")
local Window = require("kiwi.platform.window")
local Pty = require("kiwi.process.pty")
local keys = Host.keymap
local directory = assert(os.getenv("KIWI_DESKTOP_WORKFLOW"))
local windows, handlers, frames, resize_requests = {}, {}, {}, {}
local bars, clipboard, tool_probe, input_bytes = {}, {}, {}, 0
local titles, inks = {}, {}
local lua_heap_kib
local update_bar, hide_bar, enqueue = Window.update_output_bar, Window.hide_output_bar, Pty.enqueue
local set_title = Window.set_title

function Window:set_title(title)
  titles[self] = title
  return set_title(self, title)
end

function Window:update_output_bar(command, query, status, filter)
  bars[self] = { command = command, query = query, status = status, filter = not not filter }
  return update_bar(self, command, query, status, filter)
end

function Window:hide_output_bar()
  bars[self] = nil
  return hide_bar(self)
end

function Window:clipboard_write(text)
  if #text ~= 0 then assert(self:cocoa_private_clipboard_round_trip(text)) end
  clipboard[self] = text
  return true
end

function Window:clipboard_read(maximum)
  local value = clipboard[self]
  if not value then return nil, "unavailable" end
  if maximum and #value > maximum then return nil, "over-limit" end
  return value
end

function Pty:enqueue(bytes)
  input_bytes = input_bytes + #bytes
  return enqueue(self, bytes)
end

local present, handler, wait, render, run = Host.present_window, Host.set_product_action_handler,
  Manager.await_events, Compositor.render, Host.run

-- The soak can start with another window size, to see whether a leak scales
-- with the window, and can leave every window after the first undrawn.
local start_width, start_height = (os.getenv("KIWI_DESKTOP_WORKFLOW_SIZE") or ""):match("^(%d+)x(%d+)$")
local undrawn = os.getenv("KIWI_DESKTOP_WORKFLOW_UNDRAWN") == "1"
local first_drawn
local can_present = Compositor.can_present

function Compositor:can_present(entries)
  if undrawn then
    first_drawn = first_drawn or self.context.window
    if self.context.window ~= first_drawn then return false end
  end
  return can_present(self, entries)
end

function Host.run(options, title, controller)
  options.geometry = options.geometry or { x = 100, y = 100, width = tonumber(start_width) or 900,
    height = tonumber(start_height) or 560 }
  return run(options, title, controller)
end

function Host.present_window(window, options, native_tabs)
  local ok, reason = present(window, options, native_tabs)
  if ok then
    windows[options.controller_id] = window
    if os.getenv("KIWI_DESKTOP_WORKFLOW_PARITY") == "1" then window:cocoa_enable_private_test_pasteboard() end
  end
  return ok, reason
end

function Host.set_product_action_handler(window, callback)
  handlers[window] = callback
  return handler(window, callback)
end

-- wgpu-hal's live Metal objects, with a wgpu-native from script/build-wgpu-counters.
local hal_names = { "buffers", "textures", "texture_views", "bind_groups", "bind_group_layouts", "render_pipelines",
  "compute_pipelines", "pipeline_layouts", "samplers", "command_encoders", "shader_modules", "query_sets", "fences" }
local function hal_counters(context)
  local ffi = require("ffi")
  pcall(ffi.cdef, "void kiwiDeviceHalCounters(void *device, intptr_t *out);")
  if not pcall(function() return context.native.lib.kiwiDeviceHalCounters end) then return nil end
  local out = ffi.new("intptr_t[13]")
  context.native.lib.kiwiDeviceHalCounters(context.device, out)
  local counts = {}
  for index, name in ipairs(hal_names) do counts[name] = tonumber(out[index - 1]) end
  return counts
end

function Compositor:render(entries, now, dirty, boundaries, rectangles)
  local ok, reason = render(self, entries, now, dirty, boundaries, rectangles)
  if ok then
    local window = self.context.window
    local previous = frames[window]
    local context = self.context
    local spares = context.shared_entry and context.shared_entry.spare_surfaces
    frames[window] = { entries = entries, count = previous and previous.count + 1 or 1, time = window:time(),
      geometry = window:geometry(), gpu = { shared = context.shared_entry ~= nil,
        reused_surface = context.reused_surface == true, spare_surfaces = spares and #spares or 0,
        hal = hal_counters(context) } }
  end
  return ok, reason
end

-- Drop a closed window from every table here, so the fixture does not keep a
-- closed tab's last frame (and its terminal) alive. Long soaks depend on this.
local function forget_closed()
  for id, window in pairs(windows) do
    if window.handle == nil then
      windows[id] = nil
      handlers[window], frames[window], resize_requests[window] = nil, nil, nil
      bars[window], clipboard[window], tool_probe[window], titles[window], inks[window] = nil, nil, nil, nil, nil
    end
  end
end

local function status(manager)
  forget_closed()
  local result = { windows = {}, lua_heap_kib = lua_heap_kib }
  for id, window in pairs(windows) do
    if window.handle ~= nil then
      local group, index, count, selected = window:cocoa_tab_membership()
      local controller, frame = manager:controller(id), frames[window]
      if controller and controller.adapter then
        local workspace = controller.adapter.snapshot().workspace
        local labels, details, previews, renderers, history, history_depth, scroll_pixels = {}, {}, {}, {}, {}, {}, {}
        local bracketed, table_rows, hint_ids, cell_heights = {}, {}, {}, {}
        local rich_paste = false
        for entry_index, entry in ipairs(frame and frame.entries or {}) do
          local model, preview = entry.model, {}
          for row = 0, math.min(model.rows, 6) - 1 do
            local glyphs = {}
            for column = 0, math.min(model.columns, 80) - 1 do
              glyphs[#glyphs + 1] = model:get(column, row).glyph
            end
            preview[row + 1] = table.concat(glyphs)
          end
          labels[entry_index], details[entry_index] = preview[1], preview[2] or ""
          previews[entry_index] = preview
          bracketed[entry_index] = not not model.modes.bracketed_paste
          table_rows[entry_index] = model.command_table and #model.command_table.rows or 0
          rich_paste = rich_paste or model.modes.clipboard_paste_events == true
          if model.hints and model.hints.active then
            for _, hint in ipairs(model.hints:labels(model)) do hint_ids[#hint_ids + 1] = hint.index end
          end
          renderers[entry_index] = entry.renderer.resource_registry.generation
          cell_heights[entry_index] = model.cell_height
          history[entry_index] = model.history_offset or 0
          history_depth[entry_index] = model.scrollback and model.scrollback:size() or 0
          local view = entry.present_model
          scroll_pixels[entry_index] = view and view.scroll_row_shift
            and math.floor((1 - view.scroll_row_shift) * model.cell_height + 0.5) or 0
        end
        result.windows[tostring(id)] = { group = group, index = index, count = count, selected = selected,
          tree = workspace.tabs[1].root, frame = frame and frame.count or 0, time = frame and frame.time,
          geometry = frame and frame.geometry, gpu = frame and frame.gpu, resize_requested = resize_requests[window],
          appkit = window:cocoa_desktop_probe(), hint_ids = hint_ids, rich_paste = rich_paste,
          cell_heights = cell_heights, title = titles[window], ink = inks[window],
          labels = labels, details = details, previews = previews, renderers = renderers,
          history = history, history_depth = history_depth, scroll_pixels = scroll_pixels,
          bar = bars[window], clipboard = clipboard[window], input_bytes = input_bytes, bracketed = bracketed, table_rows = table_rows, tool_probe = tool_probe[window], toast = window:cocoa_clipboard_toast_test_kind() }
      end
    end
  end
  return result
end

local function key(window, code, modifiers)
  window.on_key(code, keys.press, modifiers or 0)
  window.on_key(code, keys.release, modifiers or 0)
end

-- A real key press through NSApplication, so AppKit's menus and GLFW's view
-- handle it as they would a typed one. Modifiers are NSEventModifierFlags.
local function appkit_key(window, code, modifiers, characters)
  local ffi = require("ffi")
  pcall(ffi.cdef, [[
    typedef struct { double x, y; } KiwiTestPoint;
    void* objc_getClass(const char* name);
    void* sel_registerName(const char* name);
    void* objc_msgSend(void);
  ]])
  local function class(name) return ffi.C.objc_getClass(name) end
  local function selector(name) return ffi.C.sel_registerName(name) end
  local message = ffi.cast("void* (*)(void*, void*)", ffi.C.objc_msgSend)
  local with_pointer = ffi.cast("void* (*)(void*, void*, const void*)", ffi.C.objc_msgSend)
  local key_event = ffi.cast("void* (*)(void*, void*, unsigned long, KiwiTestPoint, unsigned long, double, long, void*, void*, void*, bool, unsigned short)",
    ffi.C.objc_msgSend)
  local application = message(class("NSApplication"), selector("sharedApplication"))
  local text = with_pointer(class("NSString"), selector("stringWithUTF8String:"), ffi.cast("const char*", characters))
  local number = assert(window:cocoa_desktop_probe().window_number)
  for _, kind in ipairs({ 10, 11 }) do -- NSEventTypeKeyDown, NSEventTypeKeyUp
    local event = key_event(class("NSEvent"),
      selector("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
      kind, ffi.new("KiwiTestPoint"), modifiers, window:time(), number, nil, text, text, false, code)
    assert(event ~= nil, "AppKit rejected the key event")
    with_pointer(application, selector("sendEvent:"), event)
  end
end
jit.off(appkit_key)

-- Count the text pixels macOS shows for a window: those unlike the background in
-- the left half of its first three rows. The renderer's own readback cannot tell
-- when a layer never shows its frames. A process may capture its own windows
-- without the Screen Recording permission.
local function shown_ink(window)
  local ffi = require("ffi")
  pcall(ffi.cdef, [[
    typedef struct { double x, y, width, height; } KiwiTestRect;
    void* CGWindowListCreateImage(KiwiTestRect bounds, uint32_t options, uint32_t window, uint32_t image);
    size_t CGImageGetWidth(void* image);
    size_t CGImageGetHeight(void* image);
    size_t CGImageGetBytesPerRow(void* image);
    size_t CGImageGetBitsPerPixel(void* image);
    void* CGImageGetDataProvider(void* image);
    void* CGDataProviderCopyData(void* provider);
    const uint8_t* CFDataGetBytePtr(void* data);
    void CFRelease(void* value);
    void CGImageRelease(void* image);
  ]])
  local C, probe, frame = ffi.C, assert(window:cocoa_desktop_probe()), assert(frames[window], "no frame rendered")
  -- CGRectNull, kCGWindowListOptionIncludingWindow, then BoundsIgnoreFraming | BestResolution.
  local image = C.CGWindowListCreateImage(ffi.new("KiwiTestRect", math.huge, math.huge, 0, 0), 8, probe.window_number, 9)
  assert(image ~= nil, "macOS returned no image of the window")
  local data = C.CGDataProviderCopyData(C.CGImageGetDataProvider(image))
  local width, height = tonumber(C.CGImageGetWidth(image)), tonumber(C.CGImageGetHeight(image))
  local stride, bits = tonumber(C.CGImageGetBytesPerRow(image)), tonumber(C.CGImageGetBitsPerPixel(image))
  C.CGImageRelease(image)
  assert(data ~= nil and bits == 32, "unsupported window image")
  local entry = frame.entries[1]
  local view, model, scale = entry.viewport, entry.model, width / probe.frame_width
  local left, top = math.floor(view.x), math.floor(view.y + height - probe.height * scale)
  local right = math.min(width, left + math.floor(view.width / 2))
  local bottom = math.min(height, top + 3 * model.cell_height)
  local step = math.max(1, math.floor(scale + 0.5)) -- one sample per point at any display scale
  local bytes, counts, samples = C.CFDataGetBytePtr(data), {}, {}
  for y = top, bottom - 1, step do
    for x = left, right - 1, step do
      local at = y * stride + x * 4
      local colour = bytes[at] * 65536 + bytes[at + 1] * 256 + bytes[at + 2]
      counts[colour] = (counts[colour] or 0) + 1
      samples[#samples + 1] = colour
    end
  end
  C.CFRelease(data)
  assert(#samples > 0, "the pane is outside the window image")
  local background = samples[1]
  for colour, count in pairs(counts) do if count > counts[background] then background = colour end end
  local ink = 0
  for _, colour in ipairs(samples) do
    local difference = 0
    for _, unit in ipairs({ 65536, 256, 1 }) do
      difference = difference + math.abs(math.floor(colour / unit) % 256 - math.floor(background / unit) % 256)
    end
    if difference > 96 then ink = ink + 1 end
  end
  return ink
end
jit.off(shown_ink)

local function enter_text(window, value)
  local points = {}
  local decoder = Utf8.Decoder.new(function(point) points[#points + 1] = point end)
  for index = 1, #value do decoder:feed_byte(value:byte(index)) end
  decoder:finish()
  window.on_text(points)
end

local function point(window, viewport, fx, fy)
  local scale = window:content_scale()
  return (viewport.x + viewport.width * fx) / scale, (viewport.y + viewport.height * fy) / scale
end

local function button(window, action, x, y, modifiers)
  window.on_pointer({ kind = "button", button = 0, action = action, x = x, y = y,
    modifiers = modifiers or 0, time = window:time() })
end

local function drag(window, verb)
  local entries = assert(frames[window]).entries
  local first, second = entries[1].viewport, entries[2].viewport
  local x, y = point(window, first, 0.5, 0.5)
  local target, target_y = point(window, second, 0.5, 0.5)
  if verb ~= "divider" then
    assert(window:cocoa_pane_drag_test(0, x, y))
    assert(window:cocoa_pane_drag_test(1, target, target_y))
    assert(window:cocoa_pane_drag_test(verb == "cancel-drag" and 2 or 3, target, target_y))
    return
  end
  local scale = window:content_scale()
  -- Half a cell before the second pane: a scroll bar gutter can widen the first pane's side.
  x = (second.x - first.width / entries[1].model.columns / 2) / scale
  button(window, "press", x, y)
  window.on_pointer({ kind = "motion", x = x + 84, y = y, modifiers = 0 })
  button(window, "release", x + 84, y)
end

local function dispatch(line)
  local id, verb, value = line:match("^(%d+) (%S+) ?(.*)$")
  if verb == "status" then return end
  if verb == "collect" then
    -- Report the Lua heap after a full collection, to tell retained Lua
    -- objects apart from native and GPU memory.
    forget_closed()
    collectgarbage("collect"); collectgarbage("collect")
    lua_heap_kib = math.floor(collectgarbage("count"))
    return
  end
  local window = assert(windows[tonumber(id)])
  if verb == "shell" then
    key(window, string.byte("U"), keys.mod_control)
    enter_text(window, value)
    key(window, keys.key_enter)
  elseif verb == "clipboard" then assert(window:clipboard_write(value))
  elseif verb == "text" then enter_text(window, value)
  elseif verb == "enter" then key(window, keys.key_enter)
  elseif verb == "ink" then inks[window] = shown_ink(window)
  elseif verb == "zoom-key" then
    local bindings = { increase = string.byte("="), reset = string.byte("0") }
    key(window, assert(bindings[value]), keys.mod_super)
  elseif verb == "zoom-wheel" then
    window.on_pointer({ kind = "wheel", x = 20, y = 20, delta = assert(tonumber(value)),
      modifiers = keys.mod_super, time = window:time() })
  elseif verb == "appkit-key" then
    local code, modifiers, characters = value:match("^(%d+) (%d+) (%S+)$")
    appkit_key(window, tonumber(code), tonumber(modifiers), characters == "escape" and "\27" or characters)
  elseif verb == "escape" then key(window, keys.key_escape)
  elseif verb == "action" then assert(handlers[window](value))
  elseif verb == "menu" then assert(Host.invoke_product_action_smoke(window, value))
  elseif verb == "detach" then assert(window:cocoa_detach_tab())
  elseif verb == "attach" then assert(window:cocoa_present(assert(windows[tonumber(value)]), true))
  elseif verb == "reorder-tab" then assert(window:cocoa_tab_test_reorder(assert(tonumber(value))))
  elseif verb == "palette-entry" or verb == "palette-probe" then
    local ok = window:cocoa_palette_test_select(value, verb == "palette-entry")
    if verb == "palette-probe" then tool_probe[window] = ok else assert(ok, "native palette entry unavailable") end
  elseif verb == "chrome" or verb == "chrome-probe" then
    local kind, control, dx, dy = value:match("^(%d+) (%d+) (-?%d+) (-?%d+)$")
    local ok = window:cocoa_chrome_test_input(tonumber(kind), tonumber(control), verb == "chrome", tonumber(dx), tonumber(dy))
    if verb == "chrome-probe" then tool_probe[window] = ok else assert(ok, "native pane control unavailable") end
  elseif verb == "select" then window:cocoa_select_window_tab(assert(tonumber(value)))
  elseif verb == "drag" or verb == "cancel-drag" or verb == "divider" then drag(window, verb)
  elseif verb == "pane-drag" then
    local phase, entry, fraction = value:match("^(%d) (%d+) ([%d.]+)$")
    local viewport = assert(frames[window].entries[tonumber(entry)]).viewport
    local x, y = point(window, viewport, tonumber(fraction), 0.5)
    assert(window:cocoa_pane_drag_test(tonumber(phase), x, y), "native pane gesture was rejected")
  elseif verb == "precise-scroll" then
    local entry = assert(frames[window]).entries[1]
    local x, y = point(window, entry.viewport, 0.5, 0.5)
    window.on_pointer({ kind = "wheel", delta = 0, x = x, y = y, modifiers = 0,
      precise_points = tonumber(value) * entry.model.cell_height / window:content_scale() })
  elseif verb == "click-clipped-history-row" then
    local entry = assert(frames[window]).entries[1]
    local scale = window:content_scale()
    local x = (entry.viewport.x + entry.model.cell_width) / scale
    local y = (entry.viewport.y + 1) / scale
    button(window, "press", x, y)
    button(window, "release", x, y)
  elseif verb == "native" then
    local operation, payload = value:match("^(%S+) ?(.*)$")
    assert(window:cocoa_output_bar_input_smoke(operation, payload), "AppKit input failed: " .. operation)
  elseif verb == "tools" or verb == "tools-probe" then
    local operation, payload = value:match("^(%S+) ?(.*)$")
    if operation == "paste-file" or operation == "text-file" then
      assert(payload:match("^[a-z0-9-]+$"), "invalid fixture filename")
      local source = assert(io.open(directory .. "/" .. payload, "r"))
      payload = source:read("*a")
      source:close()
      operation = operation:match("^[^-]+")
    end
    local ok = window:cocoa_tools_test_input(operation, payload)
    if verb == "tools-probe" then tool_probe[window] = ok
    else assert(ok, "AppKit command tool input failed: " .. operation) end
  elseif verb == "resize" then
    local width, height = value:match("^(%d+) (%d+)$")
    resize_requests[window] = { time = window:time(), width = tonumber(width), height = tonumber(height) }
    window:set_size(tonumber(width), tonumber(height))
  elseif verb == "quit" then assert(Host.invoke_product_action_smoke(window, "quit-application"))
  elseif verb == "palette-select" then assert(Host.invoke_command_palette_smoke(window))
  else error("unknown workflow command: " .. tostring(verb)) end
end

function Manager:await_events(window, timeout)
  local request = io.open(directory .. "/request", "r")
  if request then
    local line = request:read("*l")
    request:close()
    os.remove(directory .. "/request")
    local ok, problem = pcall(dispatch, line)
    local result = status(self)
    if not ok then result.error = tostring(problem) end
    local reply = assert(io.open(directory .. "/reply.tmp", "w"))
    assert(reply:write(Json.encode(result)))
    assert(reply:close())
    assert(os.rename(directory .. "/reply.tmp", directory .. "/reply"))
  end
  return wait(self, window, math.min(0.016, timeout))
end

arg = { "--no-extensions", "--config", directory .. "/kiwi.conf" }
local template = os.getenv("KIWI_DESKTOP_WORKFLOW_TEMPLATE")
if template then arg[#arg + 1], arg[#arg + 2] = "--workspace-file", template end
local control = os.getenv("KIWI_DESKTOP_WORKFLOW_CONTROL")
if control then arg[#arg + 1], arg[#arg + 2] = "--control", control end
dofile("src/kiwi/app/main.lua")
