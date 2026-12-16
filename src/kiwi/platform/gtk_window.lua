local ffi = require("ffi")
local PtyWatch = require("kiwi.process.pty_watch")
require("kiwi.renderer.render_model")

ffi.cdef[[
typedef struct KiwiGtkHost KiwiGtkHost;
typedef struct KiwiGtkTerminalPresentation KiwiGtkTerminalPresentation;
typedef struct KiwiGtkKeyEvent {
  uint32_t struct_size;
  uint32_t keyval;
  uint32_t unicode_key;
  uint32_t keycode;
  uint32_t modifiers;
  uint32_t layout_key;
  uint32_t shifted_key;
  uint32_t base_key;
  int action;
} KiwiGtkKeyEvent;
typedef uint32_t (*KiwiGtkKeyCallback)(void* userdata, const KiwiGtkKeyEvent* event);
typedef void (*KiwiGtkTextCallback)(void* userdata, const char* text, size_t text_bytes);
typedef void (*KiwiGtkPreeditCallback)(void* userdata, const char* text, size_t text_bytes, uint32_t cursor_begin, uint32_t cursor_end);
typedef void (*KiwiGtkPointerCallback)(void* userdata, int kind, double x, double y, double dx, double dy, uint32_t button, int action, uint32_t modifiers);
typedef void (*KiwiGtkFocusCallback)(void* userdata, int focused);
typedef void (*KiwiGtkResizeCallback)(void* userdata, int width, int height, double scale);
typedef void (*KiwiGtkProductActionCallback)(void* userdata, uint32_t action);
typedef void (*KiwiGtkOutputActionCallback)(uint32_t action, const char* query);
typedef void (*KiwiGtkToolsAction)(uint32_t action, uint32_t row, uint32_t column, const char* text);
typedef int (*KiwiGtkNativeTabCloseCallback)(void* userdata, KiwiGtkTerminalPresentation* presentation);
typedef struct KiwiGtkCommandPaletteEntry { uint32_t action; const char* title; const char* description; const char* shortcut; } KiwiGtkCommandPaletteEntry;
typedef struct KiwiGtkGlCellUpdate {
  const KiwiGlyphInstance* cells;
  uint32_t first_cell;
  uint32_t cell_count;
} KiwiGtkGlCellUpdate;
typedef struct KiwiGtkGlFrame {
  uint32_t render_model_version;
  uint64_t revision;
  const KiwiGtkGlCellUpdate* cell_updates;
  uint32_t cell_update_count;
  uint32_t cell_count;
  const KiwiTextGlyphInstance* glyphs;
  uint32_t glyph_count;
  const uint8_t* atlas_pixels;
  uint32_t atlas_bytes;
  uint32_t atlas_width;
  uint32_t atlas_height;
  uint64_t atlas_generation;
  const KiwiFrameUniform* frame;
  uint32_t resource_flags;
} KiwiGtkGlFrame;
typedef struct KiwiGtkCallbacks {
  KiwiGtkFocusCallback focus;
  KiwiGtkKeyCallback key;
  KiwiGtkPointerCallback pointer;
  KiwiGtkResizeCallback resize;
  KiwiGtkTextCallback text;
  KiwiGtkPreeditCallback preedit;
  void* userdata;
} KiwiGtkCallbacks;
KiwiGtkHost* kiwi_gtk_host_new(const char* application_id, int width, int height, const char* title, const KiwiGtkCallbacks* callbacks);
uint32_t kiwi_gtk_host_abi_version(void);
uint32_t kiwi_gtk_host_pc101_base_key(uint32_t keycode);
uint32_t kiwi_gtk_host_keyboard_supported_flags(const KiwiGtkHost* host);
void kiwi_gtk_host_destroy(KiwiGtkHost* host);
int kiwi_gtk_host_set_product_action_handler(KiwiGtkHost* host, KiwiGtkProductActionCallback callback, void* userdata);
void kiwi_gtk_host_set_pane_drag(KiwiGtkHost* host, uint32_t id,
  uint32_t (*callback)(int, uint32_t, uint32_t, double, double));
int kiwi_gtk_host_product_action_invoke_smoke(KiwiGtkHost* host, uint32_t action);
int kiwi_gtk_host_command_palette_show(KiwiGtkHost* host, const KiwiGtkCommandPaletteEntry* entries, size_t count, const char* heading, KiwiGtkProductActionCallback callback, void* userdata);
void kiwi_gtk_host_command_palette_remove(KiwiGtkHost* host);
int kiwi_gtk_host_tools_show(KiwiGtkHost* host, int kind, const char* const* columns, uint32_t count, KiwiGtkToolsAction action);
void kiwi_gtk_host_tools_close(KiwiGtkHost* host);
void kiwi_gtk_host_tools_rows(KiwiGtkHost* host, const char* const* cells, uint32_t count, int finished, int partial);
void kiwi_gtk_host_tools_status(KiwiGtkHost* host, const char* message);
int kiwi_gtk_host_command_palette_invoke_smoke(KiwiGtkHost* host);
void kiwi_gtk_host_pump(KiwiGtkHost* host, uint32_t timeout_milliseconds);
int kiwi_gtk_host_should_close(const KiwiGtkHost* host);
double kiwi_gtk_host_time(void);
void kiwi_gtk_host_request_close(KiwiGtkHost* host);
void kiwi_gtk_host_request_focus(KiwiGtkHost* host);
int kiwi_gtk_terminal_has_focus(KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_host_uses_wayland_subsurface(const KiwiGtkHost* host);
void kiwi_gtk_host_set_title(KiwiGtkHost* host, const char* title);
void kiwi_gtk_host_drawable_size(const KiwiGtkHost* host, int* width, int* height);
double kiwi_gtk_host_content_scale(const KiwiGtkHost* host);
void kiwi_gtk_host_set_size(KiwiGtkHost* host, int width, int height);
int kiwi_gtk_host_clipboard_write(KiwiGtkHost* host, const char* text);
const char* kiwi_gtk_host_primary_display(KiwiGtkHost* host);
int kiwi_gtk_host_primary_supported(KiwiGtkHost* host);
int kiwi_gtk_host_primary_write(KiwiGtkHost* host, const char* text);
int kiwi_gtk_host_clipboard_read(KiwiGtkHost* host, char* destination, size_t capacity, size_t* text_bytes);
typedef struct KiwiGtkClipboardItem { const char *mime; const char *bytes; size_t length; } KiwiGtkClipboardItem;
int kiwi_gtk_host_clipboard_mime_write(KiwiGtkHost *host, int primary, const KiwiGtkClipboardItem *items, size_t count);
const char *const *kiwi_gtk_host_clipboard_formats(KiwiGtkHost *host, int primary, size_t *count);
uint32_t kiwi_gtk_host_clipboard_revision(KiwiGtkHost *host, int primary);
int kiwi_gtk_host_notify(KiwiGtkHost* host, const char* title, const char* body);
int kiwi_gtk_host_open_uri(KiwiGtkHost* host, const char* uri);
int kiwi_gtk_host_open_text_file(KiwiGtkHost* host, const char* path);
void* kiwi_gtk_host_create_surface(void* instance, KiwiGtkHost* host);
int kiwi_gtk_host_set_drawable_size(KiwiGtkHost* host, uint32_t width, uint32_t height);
int kiwi_gtk_host_set_text_input_caret(KiwiGtkHost* host, int x, int y, int width, int height);
int kiwi_gtk_host_system_appearance(const KiwiGtkHost* host);
uint32_t kiwi_gtk_gl_renderer_abi_version(void);
int kiwi_gtk_terminal_presentation_gl_area_count_rgb(KiwiGtkTerminalPresentation* presentation, uint8_t red, uint8_t green, uint8_t blue, uint8_t tolerance, uint64_t* matching);
int kiwi_gtk_host_enable_gl_area_probe(KiwiGtkHost* host);
int kiwi_gtk_host_native_tab_probe(KiwiGtkHost* host);
uint32_t kiwi_gtk_host_native_tab_count(const KiwiGtkHost* host);
int kiwi_gtk_host_enable_native_tabs(KiwiGtkHost* host, const char* title);
KiwiGtkTerminalPresentation* kiwi_gtk_host_primary_presentation(KiwiGtkHost* host);
KiwiGtkTerminalPresentation* kiwi_gtk_host_native_tab_new(KiwiGtkHost* host, const char* title, const KiwiGtkCallbacks* callbacks);
int kiwi_gtk_host_native_tab_select(KiwiGtkHost* host, KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_host_native_tab_select_next(KiwiGtkHost* host);
KiwiGtkTerminalPresentation* kiwi_gtk_host_native_tab_selected(KiwiGtkHost* host);
int kiwi_gtk_host_native_tab_close(KiwiGtkHost* host, KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_host_set_native_tab_close_handler(KiwiGtkHost* host, KiwiGtkNativeTabCloseCallback callback, void* userdata);
int kiwi_gtk_terminal_presentation_enable_gl(KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_terminal_presentation_request_gl_area_render(KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_terminal_presentation_gl_area_state(const KiwiGtkTerminalPresentation* presentation, uint64_t* context_generation, uint64_t* rendered_frames, int* realized);
uint64_t kiwi_gtk_terminal_presentation_gl_area_rendered_revision(const KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_terminal_presentation_gl_area_upload_metrics(const KiwiGtkTerminalPresentation* presentation, uint64_t* cell_full_uploads, uint64_t* cell_subrange_uploads, uint64_t* cell_subrange_bytes, uint64_t* glyph_uploads, uint64_t* glyph_upload_bytes);
int kiwi_gtk_terminal_presentation_gl_area_submit_snapshot(KiwiGtkTerminalPresentation* presentation, const KiwiGtkGlFrame* snapshot);
void kiwi_gtk_terminal_presentation_drawable_size(const KiwiGtkTerminalPresentation* presentation, int* width, int* height);
double kiwi_gtk_terminal_presentation_content_scale(const KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_terminal_presentation_set_text_input_caret(KiwiGtkTerminalPresentation* presentation, int x, int y, int width, int height);
int kiwi_gtk_terminal_presentation_set_pointer_shape(KiwiGtkTerminalPresentation* presentation, const char* shape);
int kiwi_gtk_terminal_presentation_set_progress(KiwiGtkTerminalPresentation* presentation, uint32_t progress, uint32_t state);
int kiwi_gtk_terminal_presentation_progress_round_trip(KiwiGtkTerminalPresentation* presentation);
int kiwi_gtk_terminal_output_bar_place(KiwiGtkTerminalPresentation* presentation, int x, int y, int width, int height, int scrollback, KiwiGtkOutputActionCallback callback);
int kiwi_gtk_terminal_output_bar_height(KiwiGtkTerminalPresentation* presentation);
void kiwi_gtk_terminal_output_bar_update(KiwiGtkTerminalPresentation* presentation, const char* command, const char* query, const char* status, int filter);
void kiwi_gtk_terminal_output_bar_focus(KiwiGtkTerminalPresentation* presentation, int entry);
void kiwi_gtk_terminal_output_bar_hide(KiwiGtkTerminalPresentation* presentation);
void kiwi_gtk_terminal_clipboard_toast(KiwiGtkTerminalPresentation* presentation, int action);
typedef struct { uint32_t id; const char* title; int marked; } KiwiGtkWorkspaceTab;
typedef int (*KiwiGtkTabAction)(int action, uint32_t tab, uint32_t target, int before, uint32_t source);
void kiwi_gtk_terminal_workspace_tabs(KiwiGtkTerminalPresentation* presentation,
    const KiwiGtkWorkspaceTab* tabs, uint32_t count, uint32_t selected, int thickness, uint32_t window, KiwiGtkTabAction action);
typedef struct KiwiGtkChromeItem {
  int kind, id, x, y, width, height;
  double value, upper, page;
  const char* label;
} KiwiGtkChromeItem;
typedef int (*KiwiGtkChromeAction)(int kind, int id, int action, double x, double y);
void kiwi_gtk_terminal_workspace_chrome(KiwiGtkTerminalPresentation* presentation,
    const KiwiGtkChromeItem* items, int count, KiwiGtkChromeAction callback);
int kiwi_gtk_terminal_presentation_accessibility_update(KiwiGtkTerminalPresentation* presentation, const char* text, size_t text_bytes, uint32_t character_count, int32_t caret_offset, int32_t selection_start, int32_t selection_end, int focused, const char* title);
void kiwi_gtk_terminal_presentation_set_title(KiwiGtkTerminalPresentation* presentation, const char* title);
int kiwi_gtk_host_request_gl_area_render(KiwiGtkHost* host);
int kiwi_gtk_host_gl_area_state(const KiwiGtkHost* host, uint64_t* context_generation, uint64_t* rendered_frames, int* realized);
uint64_t kiwi_gtk_host_gl_area_rendered_revision(const KiwiGtkHost* host);
int kiwi_gtk_host_gl_area_upload_metrics(const KiwiGtkHost* host, uint64_t* cell_full_uploads, uint64_t* cell_subrange_uploads, uint64_t* cell_subrange_bytes, uint64_t* glyph_uploads, uint64_t* glyph_upload_bytes);
int kiwi_gtk_host_gl_area_submit_snapshot(KiwiGtkHost* host, const KiwiGtkGlFrame* snapshot);
int kiwi_gtk_host_text_input_inject_smoke(KiwiGtkHost* host);
int kiwi_gtk_host_key_text_inject_smoke(KiwiGtkHost* host);
int kiwi_gtk_host_key_variants_inject_smoke(KiwiGtkHost* host);
int kiwi_gtk_host_accessibility_update(KiwiGtkHost* host, const char* text, size_t text_bytes, uint32_t character_count, int32_t caret_offset, int32_t selection_start, int32_t selection_end, int focused, const char* title);
const char* kiwi_gtk_host_last_error(void);
]]

local root = os.getenv("KIWI_ROOT") or "."
local loaded, native = pcall(ffi.load, os.getenv("KIWI_GTK_HOST_LIB") or root .. "/.build/native/libkiwi_gtk_host.so")
if not loaded then error("Unable to load the Kiwi GTK host bridge; run make gtk-host: " .. tostring(native)) end
if tonumber(native.kiwi_gtk_host_abi_version()) ~= 16 then
  error("Kiwi GTK host bridge has an incompatible ABI; run make gtk-host")
end
if tonumber(native.kiwi_gtk_gl_renderer_abi_version()) ~= 4 then
  error("Kiwi GTK host bridge has an incompatible GL snapshot ABI; run make gtk-host")
end

local glfw = require("kiwi.ffi.glfw").constants
local Correlation = require("kiwi.input.correlation")
local Utf8 = require("kiwi.terminal.utf8")
local Window = {}
Window.__index = Window
Window.bridge = native
local live_windows = 0

local product_actions = {
  [1] = "new-tab",
  [2] = "new-window",
  [3] = "next-tab",
  [4] = "close-pane",
  [5] = "split-right",
  [6] = "split-down",
  [7] = "reload-config",
  [8] = "move-session-new-window",
  [9] = "move-session-select-window",
  [10] = "duplicate-session-new-window",
  [11] = "duplicate-session-select-window",
  [12] = "command-palette",
  [13] = "open-configuration",
}
for index = 1, 15 do product_actions[13 + index] = "session-target-" .. index end
for _, entry in ipairs(require("kiwi.app.interaction_actions").entries) do product_actions[entry.id] = entry.action end
local product_action_ids = {}
for identifier, name in pairs(product_actions) do product_action_ids[name] = identifier end

local special_keys = {
  [0xff08] = glfw.key_backspace,
  [0xff09] = glfw.key_tab,
  [0xff0d] = glfw.key_enter,
  [0xff1b] = glfw.key_escape,
  [0xff50] = glfw.key_home,
  [0xff51] = glfw.key_left,
  [0xff52] = glfw.key_up,
  [0xff53] = glfw.key_right,
  [0xff54] = glfw.key_down,
  [0xff55] = glfw.key_page_up,
  [0xff56] = glfw.key_page_down,
  [0xff57] = glfw.key_end,
  [0xff63] = glfw.key_insert,
  [0xffff] = glfw.key_delete,
  [0xfe20] = glfw.key_tab,
  [0xff8d] = glfw.key_kp_enter,
  [0xffaa] = glfw.key_kp_multiply,
  [0xffab] = glfw.key_kp_add,
  [0xffad] = glfw.key_kp_subtract,
  [0xffae] = glfw.key_kp_decimal,
  [0xffaf] = glfw.key_kp_divide,
  [0xffbd] = glfw.key_kp_equal,
}
for offset = 0, 11 do special_keys[0xffbe + offset] = glfw.key_f1 + offset end
for offset = 0, 9 do special_keys[0xffb0 + offset] = glfw.key_kp_0 + offset end

local function key_from_gdk(keyval, unicode_key)
  -- Shared shortcuts use GLFW's uppercase ASCII key identities. Preserve the
  -- actual layout/text scalars separately in the Kitty variant tuple.
  if unicode_key >= 0x61 and unicode_key <= 0x7a then return unicode_key - 0x20 end
  return special_keys[keyval] or (unicode_key ~= 0 and unicode_key or keyval)
end

local function callback_flags(result)
  if type(result) ~= "table" then return 0 end
  local flags = result.handled and not result.defer_text and 1 or 0
  if result.suppress_text then flags = flags + 2 end
  if result.defer_text then flags = flags + 4 end
  return flags
end

local function codepoints_from_utf8(text)
  local codepoints = {}
  local invalid = false
  local decoder = Utf8.Decoder.new(function(codepoint, _, replaced)
    if replaced then invalid = true else codepoints[#codepoints + 1] = codepoint end
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  return invalid and nil or codepoints
end

local function callback_text(pointer, bytes)
  if pointer == nil then return "" end
  return ffi.string(pointer, tonumber(bytes))
end

function Window:_new_input_callbacks()
  self.input_correlation = Correlation.new(function(codepoints, event)
    if self.on_text then self.on_text(codepoints, event) end
  end)
  self.callbacks.key = ffi.cast("KiwiGtkKeyCallback", function(_, event)
    self.input_correlation:flush()
    if self.on_key == nil then return 0 end
    local keyval = tonumber(event.keyval)
    local key = key_from_gdk(keyval, tonumber(event.unicode_key))
    if event.action == 2 then
      return self.on_pre_key and callback_flags(self.on_pre_key(key, tonumber(event.modifiers))) or 0
    end
    local key_action = tonumber(event.action) == 1 and glfw.press or glfw.release
    local variants = {
      unicode_key = tonumber(event.unicode_key),
      layout_key = tonumber(event.layout_key),
      shifted_key = tonumber(event.shifted_key),
      base_key = tonumber(event.base_key),
    }
    local input = self.on_key(key, key_action, tonumber(event.modifiers), variants)
    if input and input.defer_text then
      self.input_correlation:defer({ key = key, action = key_action, modifiers = tonumber(event.modifiers), variants = variants })
    end
    return callback_flags(input)
  end)
  self.callbacks.text = ffi.cast("KiwiGtkTextCallback", function(_, text, text_bytes)
    local committed = callback_text(text, text_bytes)
    local codepoints = codepoints_from_utf8(committed)
    local correlated = codepoints ~= nil and #codepoints > 0
    if correlated then
      for _, codepoint in ipairs(codepoints) do
        if not self.input_correlation:text(codepoint) then
          correlated = false
          break
        end
      end
    end
    if correlated then return end
    if self.on_commit then
      self.on_commit(committed)
    elseif self.on_text then
      if codepoints then self.on_text(codepoints, nil) end
    end
  end)
  self.callbacks.preedit = ffi.cast("KiwiGtkPreeditCallback", function(_, text, text_bytes, cursor_begin, cursor_end)
    if self.on_preedit then
      self.on_preedit(callback_text(text, text_bytes), tonumber(cursor_begin), tonumber(cursor_end))
    end
  end)
  self.callbacks.pointer = ffi.cast("KiwiGtkPointerCallback", function(_, kind, x, y, dx, dy, button, action, modifiers)
    if self.on_pointer == nil then return end
    kind = tonumber(kind)
    if kind == 1 then
      self.on_pointer({ kind = "motion", x = x, y = y, modifiers = tonumber(modifiers) })
    elseif kind == 2 then
      local number = tonumber(button)
      -- GDK left/middle/right = 1/2/3; the shared input contract uses 0/2/1.
      local mapped = number == 2 and 2 or number == 3 and 1 or number - 1
      self.on_pointer({ kind = "button", x = x, y = y, button = mapped,
        action = tonumber(action) == 1 and "press" or "release",
        modifiers = tonumber(modifiers), time = native.kiwi_gtk_host_time() })
    elseif kind == 3 or kind == 4 then
      self.on_pointer({ kind = "wheel", x = x, y = y, horizontal_delta = dx, delta = dy,
        precise_points = kind == 4 and dy or nil, modifiers = tonumber(modifiers) })
    end
  end)
  self.callbacks.focus = ffi.cast("KiwiGtkFocusCallback", function(_, focused)
    if self.on_focus then
      local ok, message = pcall(self.on_focus, focused ~= 0)
      if not ok then io.stderr:write("Kiwi GTK focus callback failed: ", tostring(message), "\n") end
    end
  end)
  self.callbacks.resize = ffi.cast("KiwiGtkResizeCallback", function(_, resized_width, resized_height, scale)
    self.width, self.height = tonumber(resized_width), tonumber(resized_height)
    self.scale = tonumber(scale)
    self.resized = true
  end)
  local callbacks = ffi.new("KiwiGtkCallbacks")
  callbacks.focus = self.callbacks.focus
  callbacks.key = self.callbacks.key
  callbacks.pointer = self.callbacks.pointer
  callbacks.resize = self.callbacks.resize
  callbacks.text = self.callbacks.text
  callbacks.preedit = self.callbacks.preedit
  return callbacks
end

function Window.new(width, height, title)
  assert(type(width) == "number" and width >= 1 and width % 1 == 0, "GTK window width must be a positive integer")
  assert(type(height) == "number" and height >= 1 and height % 1 == 0, "GTK window height must be a positive integer")
  local self = setmetatable({ callbacks = {}, height = height, minimized = false, resized = true, title = title, width = width }, Window)
  local callbacks = self:_new_input_callbacks()
  self.handle = native.kiwi_gtk_host_new("org.gongahkia.kiwi", width, height, title, callbacks)
  if self.handle == nil then
    self:destroy()
    error("Unable to create GTK window: " .. ffi.string(native.kiwi_gtk_host_last_error()))
  end
  self.keyboard_supported_flags = tonumber(native.kiwi_gtk_host_keyboard_supported_flags(self.handle))
  live_windows = live_windows + 1
  return self
end

local function root_window(window)
  return window.root or window
end

local function native_presentation(window)
  if window.presentation ~= nil then return window.presentation end
  local root = root_window(window)
  if root.primary_closed then return nil end
  if root.handle == nil then return nil end
  return native.kiwi_gtk_host_primary_presentation(root.handle)
end

function Window:enable_native_tabs()
  local root = root_window(self)
  if root.native_tabs_enabled then return true end
  if native.kiwi_gtk_host_enable_native_tabs(root.handle, root.title or "Kiwi terminal") == 0 then
    return false, ffi.string(native.kiwi_gtk_host_last_error())
  end
  root.presentation = native.kiwi_gtk_host_primary_presentation(root.handle)
  if root.presentation == nil then return false, "GTK native tabs did not expose the primary presentation" end
  root.native_tabs_enabled = true
  root.tabs = { root }
  return true
end

function Window:new_native_tab(title)
  local root = root_window(self)
  assert(type(title) == "string" and #title > 0 and not title:find("\0", 1, true), "GTK native tab title must be non-empty UTF-8")
  assert(root.native_tabs_enabled, "GTK native tabs must be enabled before creating a page")
  local tab = setmetatable({ callbacks = {}, handle = root.handle, height = root.height,
    minimized = false, resized = true, root = root, title = title, width = root.width }, Window)
  local callbacks = tab:_new_input_callbacks()
  tab.presentation = native.kiwi_gtk_host_native_tab_new(root.handle, title, callbacks)
  if tab.presentation == nil then
    for _, callback in pairs(tab.callbacks) do callback:free() end
    error("Unable to create GTK native tab: " .. ffi.string(native.kiwi_gtk_host_last_error()))
  end
  tab.keyboard_supported_flags = root.keyboard_supported_flags
  root.tabs[#root.tabs + 1] = tab
  return tab
end

function Window:select_native_tab()
  local root = root_window(self)
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_host_native_tab_select(root.handle, presentation) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:select_next_native_tab()
  local root = root_window(self)
  if native.kiwi_gtk_host_native_tab_select_next(root.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:selected_native_tab()
  local root = root_window(self)
  local presentation = native.kiwi_gtk_host_native_tab_selected(root.handle)
  if presentation == nil then return nil end
  for _, tab in ipairs(root.tabs or {}) do
    if tab.presentation == presentation then return tab end
  end
end

function Window:set_native_tab_close_handler(handler)
  local root = root_window(self)
  assert(root.presentation ~= nil, "GTK native tabs must be enabled before setting a close handler")
  assert(type(handler) == "function", "GTK native tab close handler must be a function")
  if root.callbacks.native_tab_close ~= nil then return true end
  local callback = ffi.cast("KiwiGtkNativeTabCloseCallback", function(_, presentation)
    local target
    for _, tab in ipairs(root.tabs or {}) do
      if tab.presentation == presentation then target = tab; break end
    end
    if target == nil then return 0 end
    local ok, accepted = pcall(handler, target)
    if not ok then
      io.stderr:write("Kiwi GTK native tab close failed: ", tostring(accepted), "\n")
      return 0
    end
    return accepted == true and 1 or 0
  end)
  if native.kiwi_gtk_host_set_native_tab_close_handler(root.handle, callback, nil) ~= 0 then
    root.callbacks.native_tab_close = callback
    return true
  end
  callback:free()
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:close_native_tab()
  local root = root_window(self)
  if self.presentation == nil then return false, "GTK native tab has already been closed" end
  if native.kiwi_gtk_host_native_tab_close(root.handle, self.presentation) == 0 then
    return false, ffi.string(native.kiwi_gtk_host_last_error())
  end
  self.presentation = nil
  for index, tab in ipairs(root.tabs) do
    if tab == self then table.remove(root.tabs, index); break end
  end
  if self == root then
    root.primary_closed = true
  else
    root.retired_tabs = root.retired_tabs or {}
    root.retired_tabs[#root.retired_tabs + 1] = self
  end
  return true
end

function Window:set_input_handlers(on_text, on_key, on_pointer, on_focus)
  self.on_text, self.on_key, self.on_pointer, self.on_focus = on_text, on_key, on_pointer, on_focus
end

function Window:clear_input_handlers()
  self.on_text, self.on_key, self.on_pointer, self.on_focus = nil, nil, nil, nil
  self.on_pre_key = nil
  self.on_preedit, self.on_commit = nil, nil
  if self.callbacks.pane_drag then native.kiwi_gtk_host_set_pane_drag(self.handle, 0, nil) end
end

local pane_drag_phases = { [0] = "prepare", "motion", "leave", "drop" }

function Window:enable_pane_drag(id, handler)
  local callback = ffi.cast("uint32_t (*)(int, uint32_t, uint32_t, double, double)", function(phase, source, pane, x, y)
    local ok, result = pcall(handler, pane_drag_phases[phase], source, pane, x, y)
    if not ok then
      io.stderr:write("Kiwi GTK pane drag failed: ", tostring(result), "\n")
      return 0
    end
    return result or 0
  end)
  native.kiwi_gtk_host_set_pane_drag(self.handle, id, callback)
  self.callbacks.pane_drag = callback
end

function Window:enable_text_input(on_preedit, on_commit)
  assert(type(on_preedit) == "function" and type(on_commit) == "function", "GTK text input needs preedit and commit callbacks")
  self.on_preedit, self.on_commit = on_preedit, on_commit
  return true
end

function Window:enable_product_action_handler(handler)
  assert(type(handler) == "function", "GTK product actions need an action handler")
  if self.callbacks.product_action ~= nil then return true end
  self.callbacks.product_action = ffi.cast("KiwiGtkProductActionCallback", function(_, action)
    local name = product_actions[tonumber(action)]
    if name == nil then return end
    local ok, message = pcall(handler, name)
    if not ok then io.stderr:write("Kiwi GTK product action failed: ", tostring(message), "\n") end
  end)
  if native.kiwi_gtk_host_set_product_action_handler(self.handle, self.callbacks.product_action, nil) ~= 0 then return true end
  self.callbacks.product_action:free()
  self.callbacks.product_action = nil
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:product_action_invoke_smoke(action)
  local identifier = product_action_ids[action]
  if identifier == nil then return nil, "GTK product-menu smoke names an unknown action" end
  if native.kiwi_gtk_host_product_action_invoke_smoke(self.handle, identifier) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

local function command_palette_entries(entries)
  assert(type(entries) == "table" and #entries > 0 and #entries <= 64, "GTK command palette needs one through 64 entries")
  local values = ffi.new("KiwiGtkCommandPaletteEntry[?]", #entries)
  for index, entry in ipairs(entries) do
    assert(type(entry) == "table", "GTK command palette entry must be a table")
    assert(type(entry.action) == "string" and entry.action ~= "command-palette", "GTK command palette entry needs an action")
    assert(type(entry.title) == "string" and #entry.title > 0 and #entry.title <= 128 and not entry.title:find("\0", 1, true), "GTK command palette title is invalid")
    assert(type(entry.description) == "string" and #entry.description <= 256 and not entry.description:find("\0", 1, true), "GTK command palette description is invalid")
    values[index - 1].action = index
    values[index - 1].title = entry.title
    values[index - 1].description = entry.description
    values[index - 1].shortcut = entry.shortcut or ""
  end
  return values
end

function Window:show_command_palette(entries, handler, heading)
  assert(type(handler) == "function", "GTK command palette needs an action handler")
  local values = command_palette_entries(entries)
  if self.callbacks.command_palette ~= nil then
    native.kiwi_gtk_host_command_palette_remove(self.handle)
    self.callbacks.command_palette:free()
    self.callbacks.command_palette = nil
  end
  local callback = ffi.cast("KiwiGtkProductActionCallback", function(_, row)
    local entry = entries[tonumber(row)]
    if entry == nil then return end
    local ok, message = pcall(handler, entry.action)
    if not ok then io.stderr:write("Kiwi GTK command palette action failed: ", tostring(message), "\n") end
  end)
  if native.kiwi_gtk_host_command_palette_show(self.handle, values, #entries, heading, callback, nil) ~= 0 then
    self.callbacks.command_palette = callback
    return true
  end
  callback:free()
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:command_palette_invoke_smoke()
  if native.kiwi_gtk_host_command_palette_invoke_smoke(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

local tool_actions = { "close", "insert", "run", "open-block", "copy-field", "copy-row", "save-template" }

function Window:show_command_tools(view, handler)
  self.tools_handler = handler
  if not self.callbacks.command_tools then
    self.callbacks.command_tools = ffi.cast("KiwiGtkToolsAction", function(action, row, column, value)
      local ok, message = pcall(self.tools_handler, tool_actions[tonumber(action)], tonumber(row), tonumber(column),
        value ~= nil and ffi.string(value) or nil)
      if not ok then io.stderr:write("Kiwi GTK command tools action failed: ", tostring(message), "\n") end
    end)
  end
  if view.template then
    local fields = ffi.new("const char *[2]", { view.template.preview, view.template.path })
    return native.kiwi_gtk_host_tools_show(root_window(self).handle, 4, fields, 2, self.callbacks.command_tools) ~= 0
  end
  local result = view.result
  local count = result and #result.columns or 0
  local columns = result and ffi.new("const char *[?]", count + 1) or nil
  if columns then
    for index, title in ipairs(result.columns) do columns[index - 1] = title end
  end
  local kind = not result and 1 or result.region_ids and 2 or 3
  return native.kiwi_gtk_host_tools_show(root_window(self).handle, kind, columns, count, self.callbacks.command_tools) ~= 0
end

function Window:update_command_tools(result, offset)
  local total = #result.rows
  local width = #result.columns
  local cells = total > offset and ffi.new("const char *[?]", (total - offset) * width) or nil
  for row = offset + 1, total do
    for column = 1, width do
      cells[(row - offset - 1) * width + column - 1] = result.rows[row][column]
    end
  end
  native.kiwi_gtk_host_tools_rows(root_window(self).handle, cells, total - offset,
    result.finished and 1 or 0, result.truncated and 1 or 0)
end

function Window:command_tools_status(message)
  native.kiwi_gtk_host_tools_status(root_window(self).handle, message)
end

function Window:close_command_tools()
  native.kiwi_gtk_host_tools_close(root_window(self).handle)
end

function Window:set_text_input_caret(x, y, width, height)
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  local result = native.kiwi_gtk_terminal_presentation_set_text_input_caret(presentation,
    math.floor(x), math.floor(y), math.max(1, math.floor(width)), math.max(1, math.floor(height)))
  if result ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

local output_actions = { "query", "previous", "next", "filter", "copy", "escape", "close", "page-up", "page-down", "edit" }

function Window:place_output_bar(x, y, width, height, handler, scrollback)
  self.output_bar_handler = handler
  if not self.callbacks.output_bar then
    self.callbacks.output_bar = ffi.cast("KiwiGtkOutputActionCallback", function(action, query)
      self.output_bar_handler(output_actions[tonumber(action)], query ~= nil and ffi.string(query) or nil)
    end)
  end
  return native.kiwi_gtk_terminal_output_bar_place(native_presentation(self), x, y, width, height,
    scrollback and 1 or 0, self.callbacks.output_bar)
end

function Window:update_output_bar(command, query, status, filter)
  native.kiwi_gtk_terminal_output_bar_update(native_presentation(self), command, query, status, filter and 1 or 0)
end

function Window:output_bar_height()
  return native.kiwi_gtk_terminal_output_bar_height(native_presentation(self))
end

function Window:focus_output_bar(entry)
  native.kiwi_gtk_terminal_output_bar_focus(native_presentation(self), entry and 1 or 0)
end

function Window:hide_output_bar()
  native.kiwi_gtk_terminal_output_bar_hide(native_presentation(self))
end

function Window:clipboard_toast(kind)
  native.kiwi_gtk_terminal_clipboard_toast(native_presentation(self), kind == "copy" and 1 or kind == "paste" and 2 or 0)
end

local tab_actions = { "select", "close", "new", "reorder", "transfer", "detach" }

function Window:sync_workspace_tabs(entries, selected, thickness, window_id, handler)
  if not self.callbacks.workspace_tabs then
    self.callbacks.workspace_tabs = ffi.cast("KiwiGtkTabAction", function(action, id, target, before, source)
      local ok, result = pcall(handler, tab_actions[tonumber(action)], tonumber(id), tonumber(target), before ~= 0, tonumber(source))
      if not ok then io.stderr:write("Kiwi GTK tab action failed: ", tostring(result), "\n") end
      return ok and result and 1 or 0
    end)
  end
  local values = ffi.new("KiwiGtkWorkspaceTab[?]", #entries)
  for index, entry in ipairs(entries) do
    values[index - 1].id, values[index - 1].title = entry.id, entry.title
    values[index - 1].marked = entry.marked and 1 or 0
  end
  native.kiwi_gtk_terminal_workspace_tabs(native_presentation(self), values, #entries, selected,
    thickness, window_id, self.callbacks.workspace_tabs)
end

function Window:sync_workspace_chrome(items, handler)
  if not self.callbacks.chrome then
    self.callbacks.chrome = ffi.cast("KiwiGtkChromeAction", function(kind, id, action, x, y)
      return self.chrome_handler(kind, id, action, x, y) and 1 or 0
    end)
  end
  self.chrome_handler = handler
  local entries = #items > 0 and ffi.new("KiwiGtkChromeItem[?]", #items) or nil
  for index, item in ipairs(items) do
    local entry = entries[index - 1]
    entry.kind, entry.id = item.kind, item.id
    entry.x, entry.y, entry.width, entry.height = item.x, item.y, item.width, item.height
    entry.value, entry.upper, entry.page, entry.label = item.value or 0, item.upper or 0, item.page or 0, item.label
  end
  -- The native widgets copy the labels during the call.
  native.kiwi_gtk_terminal_workspace_chrome(native_presentation(self), entries, #items, self.callbacks.chrome)
end

function Window:set_pointer_shape(shape)
  assert(type(shape) == "string" and #shape > 0 and #shape <= 32 and not shape:find("\0", 1, true),
    "GTK pointer shape must be a bounded NUL-free name")
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_set_pointer_shape(presentation, shape) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:system_appearance()
  local value = native.kiwi_gtk_host_system_appearance(self.handle)
  if value == 1 then return "dark" end
  if value == 0 then return "light" end
  return nil
end

function Window:enable_gl_area_probe()
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_enable_gl(presentation) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:native_tab_probe()
  if native.kiwi_gtk_host_native_tab_probe(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:native_tab_count()
  return tonumber(native.kiwi_gtk_host_native_tab_count(self.handle))
end

function Window:request_gl_area_render()
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_request_gl_area_render(presentation) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:gl_area_state()
  local presentation = native_presentation(self)
  if presentation == nil then return nil, "GTK terminal presentation is unavailable" end
  local context_generation = ffi.new("uint64_t[1]")
  local rendered_frames = ffi.new("uint64_t[1]")
  local realized = ffi.new("int[1]")
  if native.kiwi_gtk_terminal_presentation_gl_area_state(presentation, context_generation, rendered_frames, realized) == 0 then
    return nil, ffi.string(native.kiwi_gtk_host_last_error())
  end
  local cell_full_uploads = ffi.new("uint64_t[1]")
  local cell_subrange_uploads = ffi.new("uint64_t[1]")
  local cell_subrange_bytes = ffi.new("uint64_t[1]")
  local glyph_uploads = ffi.new("uint64_t[1]")
  local glyph_upload_bytes = ffi.new("uint64_t[1]")
  if native.kiwi_gtk_terminal_presentation_gl_area_upload_metrics(presentation, cell_full_uploads,
      cell_subrange_uploads, cell_subrange_bytes, glyph_uploads, glyph_upload_bytes) == 0 then
    return nil, ffi.string(native.kiwi_gtk_host_last_error())
  end
  return {
    cell_full_uploads = tonumber(cell_full_uploads[0]),
    cell_subrange_uploads = tonumber(cell_subrange_uploads[0]),
    cell_subrange_bytes = tonumber(cell_subrange_bytes[0]),
    context_generation = tonumber(context_generation[0]),
    glyph_uploads = tonumber(glyph_uploads[0]),
    glyph_upload_bytes = tonumber(glyph_upload_bytes[0]),
    realized = realized[0] ~= 0,
    rendered_revision = tonumber(native.kiwi_gtk_terminal_presentation_gl_area_rendered_revision(presentation)),
    rendered_frames = tonumber(rendered_frames[0]),
  }
end

function Window:gl_area_count_rgb(red, green, blue, tolerance)
  for _, value in ipairs({ red, green, blue, tolerance }) do
    assert(type(value) == "number" and value >= 0 and value <= 255 and value % 1 == 0, "RGB readback needs byte channels")
  end
  local count = ffi.new("uint64_t[1]")
  local status = native.kiwi_gtk_terminal_presentation_gl_area_count_rgb(native_presentation(self), red, green, blue, tolerance, count)
  if status < 0 then return nil, "pending" end
  if status == 0 then
    return nil, "GTK GL framebuffer readback failed"
  end
  return tonumber(count[0])
end

function Window:submit_gl_area_snapshot(snapshot)
  assert(type(snapshot) == "table", "GTK GL snapshot needs a table")
  assert(type(snapshot.revision) == "number" and snapshot.revision >= 1 and snapshot.revision % 1 == 0,
    "GTK GL snapshot revision must be a positive integer")
  assert(type(snapshot.cell_count) == "number" and snapshot.cell_count >= 1 and snapshot.cell_count % 1 == 0,
    "GTK GL snapshot cell count must be a positive integer")
  assert(type(snapshot.cell_updates) == "table" and snapshot.frame ~= nil,
    "GTK GL snapshot needs cell updates and a frame uniform")
  assert(#snapshot.cell_updates <= 4096, "GTK GL snapshot exceeds the fixed cell-update bound")
  local frame = ffi.new("KiwiGtkGlFrame")
  local updates = ffi.new("KiwiGtkGlCellUpdate[?]", #snapshot.cell_updates)
  for index, update in ipairs(snapshot.cell_updates) do
    assert(type(update) == "table" and update.data ~= nil, "GTK GL cell update needs data")
    assert(type(update.first) == "number" and update.first >= 0 and update.first % 1 == 0,
      "GTK GL cell update first index must be a non-negative integer")
    assert(type(update.cell_count) == "number" and update.cell_count >= 1 and update.cell_count % 1 == 0,
      "GTK GL cell update count must be a positive integer")
    updates[index - 1].cells = update.data
    updates[index - 1].first_cell = update.first
    updates[index - 1].cell_count = update.cell_count
  end
  frame.render_model_version = 3
  frame.revision = snapshot.revision
  frame.cell_updates = updates
  frame.cell_update_count = #snapshot.cell_updates
  frame.cell_count = snapshot.cell_count
  frame.glyphs = snapshot.glyphs
  frame.glyph_count = snapshot.glyph_count or 0
  frame.atlas_pixels = snapshot.atlas_pixels
  frame.atlas_bytes = snapshot.atlas_bytes or 0
  frame.atlas_width = snapshot.atlas_width or 0
  frame.atlas_height = snapshot.atlas_height or 0
  frame.atlas_generation = snapshot.atlas_generation or 0
  frame.frame = snapshot.frame
  frame.resource_flags = snapshot.resource_flags or 0
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_gl_area_submit_snapshot(presentation, frame) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:text_input_inject_smoke()
  if native.kiwi_gtk_host_text_input_inject_smoke(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:key_text_inject_smoke()
  if native.kiwi_gtk_host_key_text_inject_smoke(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:key_variants_inject_smoke()
  if native.kiwi_gtk_host_key_variants_inject_smoke(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:accessibility_new()
  local window = self
  local presentation = native_presentation(window)
  if presentation == nil then return nil, "GTK terminal presentation is unavailable" end
  return {
    update = function(_, projection, title, focused)
      local result = native.kiwi_gtk_terminal_presentation_accessibility_update(presentation,
        projection.text, #projection.text, projection.character_count,
        projection.caret_offset, projection.selection_start, projection.selection_end,
        focused and 1 or 0, title)
      if result ~= 0 then return true end
      return false, ffi.string(native.kiwi_gtk_host_last_error())
    end,
    poll = function() end,
    destroy = function() end,
  }
end

function Window:clipboard_read(maximum_bytes)
  local buffer = ffi.new("char[?]", maximum_bytes + 1)
  local bytes = ffi.new("size_t[1]")
  local result = native.kiwi_gtk_host_clipboard_read(self.handle, buffer, maximum_bytes, bytes)
  if result == 1 then return ffi.string(buffer, bytes[0]) end
  return nil, result == -1 and "over-limit" or "unavailable"
end

function Window:clipboard_write(text)
  return native.kiwi_gtk_host_clipboard_write(self.handle, text) ~= 0 and true or false, "platform-error"
end

function Window:clipboard_mime_types(primary)
  if primary and not self:primary_supported() then return nil, "ENOSYS" end
  local count = ffi.new("size_t[1]")
  local formats = native.kiwi_gtk_host_clipboard_formats(self.handle, primary and 1 or 0, count)
  local types = {}
  for index = 0, math.min(tonumber(count[0]), 64) - 1 do types[#types + 1] = ffi.string(formats[index]) end
  return types
end

function Window:clipboard_mime_revision(primary)
  local revision = native.kiwi_gtk_host_clipboard_revision(self.handle, primary and 1 or 0)
  if revision ~= 0 then return revision end
end

function Window:clipboard_mime_read(primary, mime, maximum_bytes)
  local types, status = self:clipboard_mime_types(primary)
  if not types then return nil, status end
  local selected
  for _, available in ipairs(types) do
    if available == mime then selected = mime; break end
    if mime == "text/plain" and available == "text/plain;charset=utf-8" then selected = available end
  end
  if not selected then return nil, "missing" end
  local request = require("kiwi.platform.gtk_primary_read").mime(native, self.handle, primary, selected, maximum_bytes)
  if not request then return nil, "EBUSY" end
  return request
end

function Window:clipboard_mime_write(primary, items)
  local entries = ffi.new("KiwiGtkClipboardItem[?]", #items)
  for index, item in ipairs(items) do
    local entry = entries[index - 1]
    entry.mime, entry.bytes, entry.length = item.mime, item.bytes, #item.bytes
  end
  local result = native.kiwi_gtk_host_clipboard_mime_write(self.handle, primary and 1 or 0, entries, #items)
  if result == 1 then return true end
  return nil, result == -1 and "ENOSYS" or "EIO"
end

function Window:primary_supported() return native.kiwi_gtk_host_primary_supported(self.handle) ~= 0 end
function Window:primary_write(text)
  if not self:primary_supported() then return false, "unavailable" end
  return native.kiwi_gtk_host_primary_write(self.handle, text) ~= 0, "platform-error"
end
function Window:primary_read(maximum_bytes)
  local display = native.kiwi_gtk_host_primary_display(self.handle)
  if display ~= nil then return require("kiwi.platform.primary_read").new(display, maximum_bytes) end
  if not self:primary_supported() then return nil, "unavailable" end
  return require("kiwi.platform.gtk_primary_read").new(native, self.handle, maximum_bytes)
end

function Window:notify(title, body)
  assert(type(title) == "string" and type(body) == "string", "GTK notification needs strings")
  if native.kiwi_gtk_host_notify(self.handle, title, body) ~= 0 then return true end
  return false, "platform-error"
end

function Window:set_progress(progress, state)
  assert(type(progress) == "number" and progress % 1 == 0 and progress >= 0 and progress <= 100,
    "GTK progress must be an integer from 0 through 100")
  assert(type(state) == "number" and state % 1 == 0 and state >= 0 and state <= 4,
    "GTK progress state must be an integer from 0 through 4")
  local presentation = native_presentation(self)
  if presentation == nil then return false, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_set_progress(presentation, progress, state) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:progress_round_trip()
  local presentation = native_presentation(self)
  if presentation == nil then return nil, "GTK terminal presentation is unavailable" end
  if native.kiwi_gtk_terminal_presentation_progress_round_trip(presentation) ~= 0 then return true end
  return false, ffi.string(native.kiwi_gtk_host_last_error())
end

function Window:open_uri(uri)
  return native.kiwi_gtk_host_open_uri(self.handle, uri) ~= 0 and true or false, "platform-error"
end

function Window:open_text_file(path)
  assert(type(path) == "string" and #path > 0 and not path:find("\0", 1, true), "GTK text-file opener needs a non-empty NUL-free path")
  return native.kiwi_gtk_host_open_text_file(self.handle, path) ~= 0 and true or false, "platform-error"
end

function Window:set_title(title)
  assert(type(title) == "string" and not title:find("\0", 1, true), "GTK title must be a NUL-free string")
  self.title = title
  local presentation = native_presentation(self)
  if presentation ~= nil then native.kiwi_gtk_terminal_presentation_set_title(presentation, title)
  else native.kiwi_gtk_host_set_title(root_window(self).handle, title) end
end

function Window:set_size(width, height) native.kiwi_gtk_host_set_size(self.handle, width, height) end

function Window:set_position() end

function Window:geometry() return { height = self.height, width = self.width, x = 0, y = 0 } end

function Window:iconify() self.minimized = true end

function Window:restore() self.minimized = false; self.resized = true end

function Window:drawable_size()
  local width, height = ffi.new("int[1]"), ffi.new("int[1]")
  local presentation = native_presentation(self)
  if presentation ~= nil then
    native.kiwi_gtk_terminal_presentation_drawable_size(presentation, width, height)
  else
    native.kiwi_gtk_host_drawable_size(root_window(self).handle, width, height)
  end
  return width[0], height[0]
end

function Window:content_scale()
  local presentation = native_presentation(self)
  local scale = presentation ~= nil and native.kiwi_gtk_terminal_presentation_content_scale(presentation)
    or native.kiwi_gtk_host_content_scale(root_window(self).handle)
  return scale, scale
end

function Window:should_close() return native.kiwi_gtk_host_should_close(self.handle) ~= 0 end

function Window:request_close() native.kiwi_gtk_host_request_close(self.handle) end

function Window:request_focus() native.kiwi_gtk_host_request_focus(self.handle) end
function Window:is_focused() return native.kiwi_gtk_terminal_has_focus(native_presentation(self)) ~= 0 end

function Window:uses_wayland_subsurface()
  return native.kiwi_gtk_host_uses_wayland_subsurface(self.handle) ~= 0
end

function Window:take_shader_reload_request() return false end

function Window:time() return native.kiwi_gtk_host_time() end

function Window:poll_events() Window.pump(self, 0) end

function Window:wait_events(timeout) Window.pump(self, timeout) end

function Window:watch_ptys(ptys)
  if self.pty_watch == nil then self.pty_watch = PtyWatch.new(native, native.kiwi_gtk_host_create_pty_watch) end
  self.pty_watch:update(ptys)
end

function Window:watch_files(paths)
  if self.file_watch == nil then self.file_watch = require("kiwi.platform.file_watch").new(native, paths)
  else self.file_watch:update(paths) end
  return self.file_watch
end

function Window:destroy()
  if self.pty_watch then self.pty_watch:destroy(); self.pty_watch = nil end
  if self.file_watch then self.file_watch:destroy(); self.file_watch = nil end
  if self.root ~= nil then
    local root = self.root
    if root.handle ~= nil then
      root.retired_tabs = root.retired_tabs or {}
      local known = false
      for _, tab in ipairs(root.retired_tabs) do if tab == self then known = true; break end end
      if not known then root.retired_tabs[#root.retired_tabs + 1] = self end
    else
      for _, callback in pairs(self.callbacks or {}) do callback:free() end
      self.callbacks = {}
    end
    self.presentation = nil
    return
  end
  if self.handle ~= nil then
    native.kiwi_gtk_host_destroy(self.handle)
    self.handle = nil
    live_windows = live_windows - 1
  end
  for _, callback in pairs(self.callbacks or {}) do callback:free() end
  self.callbacks = {}
  for _, tab in ipairs(self.tabs or {}) do
    if tab ~= self then
      for _, callback in pairs(tab.callbacks or {}) do callback:free() end
      tab.callbacks = {}
      tab.presentation = nil
    end
  end
  for _, tab in ipairs(self.retired_tabs or {}) do
    for _, callback in pairs(tab.callbacks or {}) do callback:free() end
    tab.callbacks = {}
  end
  self.tabs = nil
  self.retired_tabs = nil
end

function Window.live_count() return live_windows end

function Window.pump(window, timeout)
  local primary_reads = package.loaded["kiwi.platform.primary_read"]
  if primary_reads then timeout = primary_reads.wait_timeout(timeout) end
  assert(type(timeout) == "number" and timeout >= 0, "event wait timeout must be non-negative")
  -- UINT32_MAX means no timer; finite waits must not round into the sentinel.
  local milliseconds = timeout == math.huge and 4294967295
    or math.min(4294967294, math.max(0, math.ceil(timeout * 1000)))
  native.kiwi_gtk_host_pump(window.handle, milliseconds)
  if primary_reads then primary_reads.reap() end
end

function Window.poll_events_for(windows)
  for _, window in ipairs(windows) do Window.pump(window, 0) end
end

function Window.wait_events_for(timeout, windows)
  if windows[1] then Window.pump(windows[1], timeout) end
end

-- GTK may invoke a Lua input/window callback after many callback-free turns.
require("jit").off(Window.pump, true)

return Window
