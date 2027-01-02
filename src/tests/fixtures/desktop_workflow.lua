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
-- LuaJIT keeps every C type it parses, even one it then rejects as a duplicate.
local declared = {}
local function declare(text)
  if not declared[text] then declared[text] = true; pcall(require("ffi").cdef, text) end
end
local windows, handlers, frames, resize_requests = {}, {}, {}, {}
local bars, clipboard, rich, tool_probe, input_bytes = {}, {}, {}, {}, 0
local titles, subtitles, inks, cursors, carets, alerts, shades = {}, {}, {}, {}, {}, {}, {}
local lua_heap_kib
local update_bar, hide_bar, enqueue = Window.update_output_bar, Window.hide_output_bar, Pty.enqueue
local set_title = Window.set_title

function Window:set_title(title)
  titles[self] = title
  return set_title(self, title)
end

local set_subtitle = Window.set_subtitle
function Window:set_subtitle(text)
  subtitles[self] = text
  return set_subtitle(self, text)
end

function Window:update_output_bar(command, query, status, filter)
  bars[self] = { command = command, query = query, status = status, filter = not not filter }
  return update_bar(self, command, query, status, filter)
end

function Window:hide_output_bar()
  bars[self] = nil
  return hide_bar(self)
end

-- What rewind's timeline shows, and where it is.
local rewinds, place_rewind, update_rewind, mark_rewind, hide_rewind = {}, Window.place_rewind, Window.update_rewind, Window.mark_rewind, Window.hide_rewind
function Window:place_rewind(x, y, width, height, handler)
  local tall = Window.rewind_height(width)
  rewinds[self] = { x = x, y = y + height - tall, width = width, height = tall, marks = {} }
  return place_rewind(self, x, y, width, height, handler)
end
function Window:update_rewind(position, playing, speed, headline, detail)
  local shown = rewinds[self]
  shown.position, shown.playing, shown.speed, shown.headline, shown.detail = position, playing, speed, headline, detail
  return update_rewind(self, position, playing, speed, headline, detail)
end
function Window:mark_rewind(marks)
  rewinds[self].marks = marks
  return mark_rewind(self, marks)
end
function Window:hide_rewind(animated)
  rewinds[self] = nil
  return hide_rewind(self, animated)
end

function Window:clipboard_write(text)
  if #text ~= 0 then assert(self:cocoa_private_clipboard_round_trip(text)) end
  clipboard[self] = text
  return true
end

function Window:clipboard_write_rich(text, html)
  rich[self] = html
  return self:clipboard_write(text)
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

-- GLFW reads the real mouse for a button press or wheel turn; answer with the
-- place of the last event sent here instead.
local cursor_position = Window.cursor_position
-- Record alerts instead of sending them: no permission prompt and no sound.
local function record_alert(window, text)
  alerts[window] = alerts[window] or {}
  table.insert(alerts[window], text)
  return true
end
function Window:cocoa_prepare_notifications() return true end
function Window:cocoa_notify(_, body) return record_alert(self, body) end
function Window:ring_cocoa_bell(audible, seen) return record_alert(self, "bell " .. tostring(audible) .. " " .. tostring(seen)) end

function Window:cursor_position()
  local at = cursors[self]
  if at then return at.x, at.y end
  return cursor_position(self)
end

-- The right-click menu as Kiwi would show it, with a choice made in advance and nothing opened.
local menu_choice, menu_titles
function Window:show_cocoa_context_menu(items)
  menu_titles = {}
  local chosen
  for index, item in ipairs(items) do
    menu_titles[index] = item == "separator" and "-" or item.title .. (item.enabled and "" or " (off)")
    if item ~= "separator" and item.enabled and item.title == menu_choice then chosen = item.action end
  end
  menu_choice = nil
  return chosen
end

-- What the clock on the wall says, for ambient mode: seconds ahead of the real one.
local clock_offset, real_time = 0, os.time
function os.time(...) return select("#", ...) == 0 and real_time() + clock_offset or real_time(...) end

local set_caret = Host.set_text_input_caret
function Host.set_text_input_caret(window, x, y, width, height)
  carets[window] = { x = x, y = y, width = width, height = height }
  return set_caret(window, x, y, width, height)
end

-- script/quick-terminal-check: count as the quick terminal's key without taking
-- one from macOS, and keep the trace for its phases alone.
local quick_mode, quick_press = os.getenv("KIWI_DESKTOP_WORKFLOW_QUICK"), false
if quick_mode then
  local Trace = require("kiwi.diagnostics.performance_trace")
  local record, take_press = Trace.record, Window.quick_take_press
  function Trace:record(phase, ...) if phase:find("^quick%-terminal") then return record(self, phase, ...) end end
  if quick_mode ~= "real-key" then function Window.quick_set_key() return 0 end end
  function Window.quick_take_press()
    if not quick_press then return take_press() end
    quick_press = false
    return require("kiwi.bench.process_metrics").monotonic_seconds()
  end
end

-- The overview's cards as Swift got them, and peeks wherever the real pointer is.
local overview_cards
local update_overview = Window.overview_update
function Window.overview_update(json)
  overview_cards = require("kiwi.json").decode(json).panes
  return update_overview(json)
end
if os.getenv("KIWI_DESKTOP_WORKFLOW_PEEK") == "1" then function Window.peek_ready() return true end end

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
  declare("void kiwiDeviceHalCounters(void *device, intptr_t *out);")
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
        hal = hal_counters(context) }, shaders = context.effect and #context.effect.stages or 0 }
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
      bars[window], clipboard[window], rich[window], tool_probe[window], titles[window], inks[window] = nil, nil, nil, nil, nil, nil
      shades[window] = nil
      cursors[window], carets[window], subtitles[window] = nil, nil, nil
    end
  end
end

local responder_class, dock_badge, native_text

-- Each agent's state and the number that lets an answer reach it, by its name.
local function agent_state(manager)
  local result = { awake = manager.agents and manager.agents.is_awake or false }
  for _, track in ipairs(manager.agents and manager.agents.tracks or {}) do
    if track.app then result[track.app] = { phase = track.phase, token = track.token, root = track.baseline and track.baseline.root } end
  end
  return result
end
local function status(manager)
  forget_closed()
  local result = { windows = {}, lua_heap_kib = lua_heap_kib, native_text = native_text, agents = agent_state(manager) }
  local quick = manager.quick
  if quick then
    local live = quick.window and quick.window.handle and quick:controller()
    local ordered_in, keyboard = false, false
    if live then ordered_in, keyboard = quick.window:quick_state() end
    result.quick = { id = live and quick.id or nil, warmed = quick.warmed == true, visible = quick.visible, ordered_in = ordered_in, keyboard = keyboard }
  end
  local open, keyboard, selection, number = Window.overview_state()
  local _, peek = Window.peek_visible()
  result.overview = { active = manager.overview ~= nil and manager.overview.active == true, open = open, keyboard = keyboard, selection = selection,
    number = number, cards = overview_cards, peek = peek }
  for id, window in pairs(windows) do
    if window.handle ~= nil then
      local group, index, count, selected = window:cocoa_tab_membership()
      local controller, frame = manager:controller(id), frames[window]
      if controller and controller.adapter then
        local workspace = controller.adapter.snapshot().workspace
        local labels, details, previews, renderers, history, history_depth, scroll_pixels, views = {}, {}, {}, {}, {}, {}, {}, {}
        local bracketed, table_rows, hint_ids, cell_heights, panes = {}, {}, {}, {}, {}
        local scale = window:content_scale()
        local rich_paste = false
        for entry_index, entry in ipairs(frame and frame.entries or {}) do
          local model, preview = entry.model, {}
          for row = 0, model.rows - 1 do
            local glyphs = {}
            for column = 0, math.min(model.columns, 80) - 1 do
              glyphs[#glyphs + 1] = model:get(column, row).glyph
            end
            preview[row + 1] = table.concat(glyphs)
          end
          if model.visible_row and model.shell then -- what the pane shows while scrolled up, folded lines included
            local shown = {}
            for row = 0, model.rows - 1 do
              local source, glyphs = model:visible_row(row), {}
              for column = 0, model.columns - 1 do local cell = source and source.cells[column]; glyphs[#glyphs + 1] = cell and cell.glyph or " " end
              shown[row + 1] = table.concat(glyphs)
            end
            views[#views + 1] = shown
          end
          local view_at = entry.viewport
          if model.selection_text and model.cell_width then panes[#panes + 1] = { x = view_at.x / scale, y = view_at.y / scale, width = view_at.width / scale,
            height = view_at.height / scale, cell_width = model.cell_width / scale, cell_height = model.cell_height / scale,
            columns = model.columns, typing_elsewhere = model.typing_elsewhere == true, rows = model.rows, selection = model:selection_text(65536) or "",
            preedit = model.ime_preedit and model.ime_preedit.text or "", cursor = { model.cursor.column, model.cursor.row } } end -- tool panels have no cell size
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
          geometry = frame and frame.geometry, gpu = frame and frame.gpu, shaders = frame and frame.shaders, resize_requested = resize_requests[window],
          appkit = window:cocoa_desktop_probe(), hint_ids = hint_ids, rich_paste = rich_paste,
          cell_heights = cell_heights, title = titles[window], tab_status = window:tab_status(), subtitle = subtitles[window], ink = inks[window], panes = panes, caret = carets[window], alerts = alerts[window], dock_badge = dock_badge(), secure = window:cocoa_secure_input_smoke(), responder = responder_class(window), menu = menu_titles, colors = { background = frame and frame.entries[1].model.colors and frame.entries[1].model.colors.background, foreground = frame and frame.entries[1].model.colors and frame.entries[1].model.colors.foreground }, shade = shades[window], bars_stay = window:scrollers_stay_visible(),
          labels = labels, details = details, previews = previews, views = views, renderers = renderers,
          history = history, history_depth = history_depth, scroll_pixels = scroll_pixels,
          bar = bars[window], rewind = rewinds[window], clipboard = clipboard[window], clipboard_html = rich[window], input_bytes = input_bytes, bracketed = bracketed, table_rows = table_rows, tool_probe = tool_probe[window], toast = window:cocoa_clipboard_toast_test_kind() }
      end
    end
  end
  return result
end

local function key(window, code, modifiers)
  window.on_key(code, keys.press, modifiers or 0)
  window.on_key(code, keys.release, modifiers or 0)
end

-- LuaJIT keeps every C type it parses, and runs out if each poll parses its own.
local sends = {}
local function send_as(signature)
  local ffi = require("ffi")
  sends[signature] = sends[signature] or ffi.cast(signature, ffi.C.objc_msgSend)
  return sends[signature]
end

local function objc()
  local ffi = require("ffi")
  declare([[
    typedef struct { double x, y; } KiwiTestPoint;
    typedef struct { unsigned long location, length; } KiwiTestRange;
    void* CGEventCreateScrollWheelEvent2(void* source, uint32_t units, uint32_t wheels, int32_t first, int32_t second, int32_t third);
    void CGEventSetFlags(void* event, uint64_t flags);
    void* CGEventCreateKeyboardEvent(void* source, uint16_t code, bool down);
    void* objc_getClass(const char* name);
    void* sel_registerName(const char* name);
    void* objc_msgSend(void);
  ]])
  local function class(name) return ffi.C.objc_getClass(name) end
  local function selector(name) return ffi.C.sel_registerName(name) end
  local message = send_as("void* (*)(void*, void*)")
  local with_pointer = send_as("void* (*)(void*, void*, const void*)")
  return ffi, class, selector, message, with_pointer
end
jit.off(objc)

-- A real key press through NSApplication, so AppKit's menus and GLFW's view
-- handle it as they would a typed one. Modifiers are NSEventModifierFlags.
-- Kinds are NSEventType; 12 is a modifier key on its own.
local function appkit_key(window, code, modifiers, characters, kinds, repeats, number)
  local ffi, class, selector, message, with_pointer = objc()
  local key_event = send_as("void* (*)(void*, void*, unsigned long, KiwiTestPoint, unsigned long, double, long, void*, void*, void*, bool, unsigned short)")
  local application = message(class("NSApplication"), selector("sharedApplication"))
  local text = with_pointer(class("NSString"), selector("stringWithUTF8String:"), ffi.cast("const char*", characters))
  number = number or assert(window:cocoa_desktop_probe().window_number)
  for _, kind in ipairs(kinds or { 10, 11 }) do -- NSEventTypeKeyDown, NSEventTypeKeyUp
    local event = key_event(class("NSEvent"),
      selector("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
      kind, ffi.new("KiwiTestPoint"), modifiers, window:time(), number, nil, text, text, repeats == true, code)
    assert(event ~= nil, "AppKit rejected the key event")
    with_pointer(application, selector("sendEvent:"), event)
  end
end
jit.off(appkit_key)

-- A mouse event through NSApplication at a point in the content, in points from
-- its top left: AppKit picks the view, as for a physical click.
local mouse_kinds = { down = 1, up = 2, move = 5, drag = 6 }
local function appkit_mouse(window, phase, x, y, modifiers, clicks)
  local ffi, class, selector, message, with_pointer = objc()
  local mouse_event = send_as("void* (*)(void*, void*, unsigned long, KiwiTestPoint, unsigned long, double, long, void*, long, long, float)")
  local probe = assert(window:cocoa_desktop_probe())
  cursors[window] = { x = x, y = y }
  local event = mouse_event(class("NSEvent"),
    selector("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"),
    assert(mouse_kinds[phase]), ffi.new("KiwiTestPoint", x, probe.height - y), modifiers, window:time(), probe.window_number, nil, 0, clicks, 1)
  assert(event ~= nil, "AppKit rejected the mouse event")
  with_pointer(message(class("NSApplication"), selector("sharedApplication")), selector("sendEvent:"), event)
end
jit.off(appkit_mouse)

local function native_window(window)
  local ffi, class, selector, message = objc()
  local by_number = send_as("void* (*)(void*, void*, long)")
  return assert(by_number(message(class("NSApplication"), selector("sharedApplication")), selector("windowWithWindowNumber:"),
    assert(window:cocoa_desktop_probe()).window_number))
end
jit.off(native_window)

-- A key as the keyboard driver reports it, so macOS works out the character from
-- the current layout, accents included. Handed to the focused view.
local function layout_key(window, code, modifiers)
  local ffi, class, selector, message, with_pointer = objc()
  local responder = message(native_window(window), selector("firstResponder"))
  for _, phase in ipairs({ "keyDown:", "keyUp:" }) do
    local key_event = ffi.C.CGEventCreateKeyboardEvent(nil, code, phase == "keyDown:")
    assert(key_event ~= nil, "macOS returned no key event")
    ffi.C.CGEventSetFlags(key_event, modifiers)
    with_pointer(responder, selector(phase), with_pointer(class("NSEvent"), selector("eventWithCGEvent:"), key_event))
  end
end
jit.off(layout_key)

-- What the Dock icon's badge says, or "".
function dock_badge()
  local ffi, class, selector, message = objc()
  local label = message(message(message(class("NSApplication"), selector("sharedApplication")), selector("dockTile")), selector("badgeLabel"))
  return label ~= nil and ffi.string(ffi.cast("const char*", message(label, selector("UTF8String")))) or ""
end
jit.off(dock_badge)

-- The class of the view that receives typing.
function responder_class(window)
  local ffi, _, selector, message = objc()
  local view = message(native_window(window), selector("firstResponder"))
  return view ~= nil and ffi.string(ffi.cast("const char*", message(message(view, selector("className")), selector("UTF8String")))) or ""
end
jit.off(responder_class)

-- A wheel turn delivered to the terminal view, with its modifier key pressed
-- and released around it.
local function appkit_wheel(window, x, y, lines, modifiers)
  local ffi, class, selector, message, with_pointer = objc()
  cursors[window] = { x = x, y = y }
  if modifiers ~= 0 then appkit_key(window, 55, modifiers, "", { 12 }) end
  local wheel = ffi.C.CGEventCreateScrollWheelEvent2(nil, 1, 1, lines, 0, 0)
  assert(wheel ~= nil, "macOS returned no wheel event")
  ffi.C.CGEventSetFlags(wheel, modifiers)
  local event = with_pointer(class("NSEvent"), selector("eventWithCGEvent:"), wheel)
  with_pointer(message(native_window(window), selector("contentView")), selector("scrollWheel:"), event)
  if modifiers ~= 0 then appkit_key(window, 55, 0, "", { 12 }) end
end
jit.off(appkit_wheel)

-- What an input method sends the focused view: marked text, then the result.
local function input_method(window, operation, value)
  local ffi, class, selector, message, with_pointer = objc()
  local responder = message(native_window(window), selector("firstResponder"))
  local text = with_pointer(class("NSString"), selector("stringWithUTF8String:"), ffi.cast("const char*", value))
  local none = ffi.new("KiwiTestRange", 0x7fffffffffffffffULL, 0)
  if operation == "mark" then
    local length = tonumber(send_as("unsigned long (*)(void*, void*)")(text, selector("length")))
    send_as("void (*)(void*, void*, void*, KiwiTestRange, KiwiTestRange)")(responder,
      selector("setMarkedText:selectedRange:replacementRange:"), text, ffi.new("KiwiTestRange", length, 0), none)
  else
    send_as("void (*)(void*, void*, void*, KiwiTestRange)")(responder,
      selector("insertText:replacementRange:"), text, none)
  end
end
jit.off(input_method)

-- The other apps whose windows lie over a point of the content, such as a permission question from macOS.
-- A drag that AppKit routes by what is under the pointer never reaches Kiwi there.
local function covers(window, x, y)
  if os.getenv("KIWI_UNSEEN") == "1" then return "" end
  local at = window:geometry()
  return require("tests.fixtures.window_covers")(assert(window:cocoa_desktop_probe()).window_number, at.x + x, at.y + y)
end
local function require_uncovered(window, x, y)
  local over = covers(window, x, y)
  assert(over == "", "another app's window covers Kiwi's where the drag ends: " .. over .. ". Close it, then run this check again")
end

-- Count the text pixels macOS shows for a window: those unlike the background in
-- the left half of its first three rows. The renderer's own readback cannot tell
-- when a layer never shows its frames. A process may capture its own windows
-- without the Screen Recording permission.
local function shown_ink(window)
  local ffi = require("ffi")
  declare([[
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
      local colour = bytes[at + 2] * 65536 + bytes[at + 1] * 256 + bytes[at] -- macOS gives blue first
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
  return ink, ("%06x"):format(background) -- as macOS shows it, so near the color asked for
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
    require_uncovered(window, x, y); require_uncovered(window, target, target_y)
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

local function dispatch(line, manager)
  local id, verb, value = line:match("^(%d+) (%S+) ?(.*)$")
  if verb == "status" then return end
  if verb == "quick-press" then quick_press = true; return end -- taken on the next turn, as a key press is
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
  elseif verb == "clipboard-lines" then assert(window:clipboard_write((value:gsub("|", "\n"))))
  elseif verb == "clipboard" then assert(window:clipboard_write(value))
  elseif verb == "text" then enter_text(window, value)
  elseif verb == "enter" then key(window, keys.key_enter)
  elseif verb == "ink" then inks[window], shades[window] = shown_ink(window)
  elseif verb == "interrupt" then key(window, string.byte("C"), keys.mod_control)
  elseif verb == "clock" then clock_offset = assert(tonumber(value)); native_text = os.date("%H:%M", os.time())
  elseif verb == "menu-choice" then menu_choice = value ~= "" and value or nil
  elseif verb == "right-click" then
    local x, y = value:match("^([%d.]+) ([%d.]+)$")
    window.on_pointer({ kind = "button", button = 1, action = "press", x = tonumber(x), y = tonumber(y), modifiers = 0, time = window:time() })
    window.on_pointer({ kind = "button", button = 1, action = "release", x = tonumber(x), y = tonumber(y), modifiers = 0, time = window:time() })
  elseif verb == "paste-sheet" then native_text = Window.paste_review_test(value) or ""
  elseif verb == "clipboard-file" then
    local source = assert(io.open(directory .. "/" .. value, "rb"))
    assert(window:clipboard_write(source:read("*a"))); source:close()
  elseif verb == "zoom-key" then
    local bindings = { increase = string.byte("="), reset = string.byte("0") }
    key(window, assert(bindings[value]), keys.mod_super)
  elseif verb == "zoom-wheel" then
    window.on_pointer({ kind = "wheel", x = 20, y = 20, delta = assert(tonumber(value)),
      modifiers = keys.mod_super, time = window:time() })
  elseif verb == "answer-sheet" then
    local answer, delay = value:match("^(%a+) ([%d.]+)$")
    window:cocoa_confirm_answer_smoke(answer == "accept", tonumber(delay))
  elseif verb == "appkit-key" then
    local code, modifiers, characters = value:match("^(%d+) (%d+) (%S+)$")
    appkit_key(window, tonumber(code), tonumber(modifiers), characters == "escape" and "\27" or characters == "dead" and "" or characters == "return" and "\r" or characters)
  elseif verb == "overview-key" then
    local code, modifiers, characters = value:match("^(%d+) (%d+) (%S+)$")
    local named = { escape = "\27", ["return"] = "\r", tab = "\t" }
    appkit_key(window, tonumber(code), tonumber(modifiers), named[characters] or characters, nil, false, select(4, Window.overview_state()))
  elseif verb == "pinch" then
    local amount, part = value:match("^(-?[%d.]+) (%d)$")
    Window.overview_test_pinch(tonumber(amount), tonumber(part))
  elseif verb == "front" then
    local _, _, selector, _, with_pointer = objc()
    with_pointer(native_window(window), selector("makeKeyAndOrderFront:"), nil)
  elseif verb == "modifier" then appkit_key(window, 55, tonumber(value), "", { 12 }) -- the Command key on its own
  elseif verb == "layout-key" then
    local code, modifiers = value:match("^(%d+) (%d+)$")
    layout_key(window, tonumber(code), tonumber(modifiers))
  elseif verb == "hold-key" then
    local code, times, characters = value:match("^(%d+) (%d+) (%S+)$")
    appkit_key(window, tonumber(code), 0, characters, { 10 })
    for _ = 1, tonumber(times) do appkit_key(window, tonumber(code), 0, characters, { 10 }, true) end
    appkit_key(window, tonumber(code), 0, characters, { 11 })
  elseif verb == "mouse" then
    local phase, x, y, modifiers = value:match("^(%a+) (-?[%d.]+) (-?[%d.]+) (%d+)$")
    appkit_mouse(window, phase, tonumber(x), tonumber(y), tonumber(modifiers), 1)
  elseif verb == "click" then
    local count, x, y, modifiers = value:match("^(%d) ([%d.]+) ([%d.]+) (%d+)$")
    for click = 1, tonumber(count) do
      appkit_mouse(window, "down", tonumber(x), tonumber(y), tonumber(modifiers), click)
      appkit_mouse(window, "up", tonumber(x), tonumber(y), tonumber(modifiers), click)
    end
  elseif verb == "wheel" then
    local lines, x, y, modifiers = value:match("^(-?%d+) ([%d.]+) ([%d.]+) (%d+)$")
    appkit_wheel(window, tonumber(x), tonumber(y), tonumber(lines), tonumber(modifiers))
  elseif verb == "input-method" then
    local operation, text = value:match("^(%a+) ?(.*)$")
    input_method(window, operation, text)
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
  elseif verb == "merge" then -- a window dragged over another: "merge OTHER drag X Y", "merge OTHER release"
    local other, request = value:match("^(%d+) (.+)$")
    local target = assert(windows[tonumber(other)])
    tool_probe[window] = require("kiwi.platform.window").merge_test(request, window, target)
  elseif verb == "pane-drag" then
    local phase, entry, fraction = value:match("^(%d) (%d+) ([%d.]+)$")
    local viewport = assert(frames[window].entries[tonumber(entry)]).viewport
    local x, y = point(window, viewport, tonumber(fraction), 0.5)
    require_uncovered(window, x, y)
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
  elseif verb == "covers" then
    local x, y = value:match("^(-?[%d.]+) (-?[%d.]+)$")
    local probe = assert(window:cocoa_desktop_probe())
    native_text = covers(window, tonumber(x) or probe.width / 2, tonumber(y) or probe.height / 2)
  elseif verb == "palette" then native_text = Window.palette_test(value) or ""
  elseif verb == "stats" then native_text = Window.stats_test(value) or ""
  elseif verb == "mascot" then native_text = window:mascot_state(value == "click") or ""
  elseif verb == "menu-bar" then native_text = Window.menu_bar_test(value) or ""
  elseif verb == "notch" then native_text = Window.notch_test(value) or ""
  elseif verb == "settings" then native_text = Window.settings_test(value) or ""
  elseif verb == "inbox" then native_text = window:inbox_test(value) or ""
  elseif verb == "notes" then native_text = window:notes_test((value:gsub("\\n", "\n"))) or ""
  elseif verb == "browser" then native_text = manager:preview():native().test(window, value) or ""
  elseif verb == "compare" then native_text = Window.compare_test(value) or ""
  elseif verb == "timeline" then native_text = Window.timeline_test(value) or ""
  elseif verb == "notification-answer" then
    local token, answer = value:match("^(%d+) (.*)$")
    Window.notification_answer_smoke(tonumber(token), answer)
  elseif verb == "project-sheet" then native_text = Window.project_test(value) or ""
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
    local ok, problem = pcall(dispatch, line, self)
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
if os.getenv("KIWI_DESKTOP_WORKFLOW_DEFAULT_CONFIG") then arg = { "--no-extensions" } end -- $XDG_CONFIG_HOME/kiwi/config
local template = os.getenv("KIWI_DESKTOP_WORKFLOW_TEMPLATE")
local project = os.getenv("KIWI_DESKTOP_WORKFLOW_PROJECT")
if project then arg[#arg + 1], arg[#arg + 2] = "--project", project end
if template then arg[#arg + 1], arg[#arg + 2] = "--workspace-file", template end
local control = os.getenv("KIWI_DESKTOP_WORKFLOW_CONTROL")
if control then arg[#arg + 1], arg[#arg + 2] = "--control", control end
dofile("src/kiwi/app/main.lua")
