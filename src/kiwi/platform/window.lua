local ffi = require("ffi")
local glfw = require("kiwi.ffi.glfw")
local Correlation = require("kiwi.input.correlation")
local PtyWatch = require("kiwi.process.pty_watch")

ffi.cdef[[
size_t strnlen(const char* text, size_t maximum);
double kiwi_surface_prepare_events(double timeout);
void kiwi_surface_dispatch_events(void);
void kiwi_surface_destroy_event_watch(void);
int kiwi_open_uri(const char* uri);
int kiwi_open_text_file(const char* path);
int kiwi_cocoa_private_pasteboard_round_trip(const char* text, size_t text_bytes);
int kiwi_cocoa_accessibility_round_trip(void* window);
typedef struct KiwiCocoaTextInput KiwiCocoaTextInput;
typedef void (*KiwiCocoaTextInputCallback)(void* userdata, const char* text, size_t text_bytes, int32_t selection_start, int32_t selection_end);
typedef void (*KiwiCocoaMenuCallback)(void* userdata, uint32_t action);
typedef int (*KiwiCocoaAutomationCallback)(void* userdata, uint32_t action);
KiwiCocoaTextInput* kiwi_cocoa_text_input_new(void* window, KiwiCocoaTextInputCallback preedit, KiwiCocoaTextInputCallback commit, void* userdata);
void kiwi_cocoa_text_input_destroy(KiwiCocoaTextInput* adapter);
typedef int (*KiwiCocoaKeyFilter)(void* userdata, uint32_t key_code, uint32_t modifiers, int phase);
void kiwi_cocoa_text_input_set_key_filter(KiwiCocoaTextInput* adapter, KiwiCocoaKeyFilter filter);
void kiwi_cocoa_text_input_set_option_as_alt(KiwiCocoaTextInput* adapter, int option_as_alt);
int kiwi_cocoa_text_input_sending_alt(KiwiCocoaTextInput* adapter);
void kiwi_cocoa_text_input_set_caret(KiwiCocoaTextInput* adapter, double x, double y, double width, double height);
int kiwi_cocoa_text_input_round_trip(void* window);
int kiwi_cocoa_text_input_inject_smoke(KiwiCocoaTextInput* adapter);
int kiwi_cocoa_system_appearance(void* window);
void kiwi_cocoa_wait(double seconds);
void kiwi_cocoa_set_appearance(void* window, int dark);
void kiwi_cocoa_name_app(void);
int kiwi_cocoa_restore_position(GLFWwindow* window, int x, int y);
int kiwi_cocoa_menu_install(void* window, KiwiCocoaMenuCallback callback, void* userdata);
void kiwi_cocoa_menu_remove(void* window);
int kiwi_cocoa_menu_invoke_smoke(void* window, uint32_t action);
int kiwi_cocoa_menu_set_shortcut(uint32_t action, const char* key, uint32_t modifiers);
int kiwi_cocoa_prepare_window(void* window);
void kiwi_cocoa_window_set_subtitle(void* window, const char* text);
int kiwi_cocoa_window_covered(void* window);
int kiwi_cocoa_bell(void* window, int audible, int seen);
void kiwi_cocoa_dock_badge(int count);
int kiwi_tab_status_set(void *window, const char *kind, int progress, const char *text);
const char *kiwi_tab_status_test(void *window);
void kiwi_tab_folder_set(void *window, const char *lead, const char *folder);
const char *kiwi_tab_names_test(const char *folders);
int kiwi_cocoa_secure_input(int wanted, int checked);
int kiwi_cocoa_secure_input_holding(void);
unsigned char IsSecureEventInputEnabled(void);
uint32_t kiwi_cocoa_context_menu(void* window, const char* spec);
uint32_t kiwi_cocoa_context_menu_smoke(void* window, const char* spec, uint32_t index);
void kiwi_cocoa_confirm_answer_smoke(void* window, int accept, double delay);
int kiwi_cocoa_confirm_close(void* window, const char* message, const char* informative, const char* button);
int kiwi_cocoa_menu_shortcut(uint32_t action, char* output, size_t capacity);
int kiwi_cocoa_toolbar_invoke_smoke(void* window, uint32_t action);
int kiwi_cocoa_window_set_represented_directory(void* window, const char* uri);
int kiwi_cocoa_window_directory_round_trip(void* window);
int kiwi_cocoa_window_represented_directory_matches(void* window, const char* path);
int kiwi_cocoa_automation_install(void* window, KiwiCocoaAutomationCallback callback, void* userdata);
void kiwi_cocoa_automation_remove(void* window);
int kiwi_cocoa_automation_invoke_smoke(void* window, uint32_t action);
int kiwi_cocoa_window_present(void* window, void* source, int tabs_enabled);
int kiwi_cocoa_window_tabs_round_trip(void* first, void* second);
int kiwi_cocoa_window_is_standalone(void* window);
uintptr_t kiwi_cocoa_window_tab_membership(void* window, unsigned int* index, unsigned int* count, int* selected);
int kiwi_cocoa_window_move_tab(void* window, void* target, int anchored, int before);
void kiwi_cocoa_focus_window(void* window);
int kiwi_cocoa_precise_scroll_delta(void* window, double* delta_y);
int kiwi_cocoa_window_detach_tab(void* window);
int kiwi_cocoa_window_select_tab(void* window, unsigned int index);
int kiwi_cocoa_window_select_next_tab(void* window);
int kiwi_cocoa_window_select_previous_tab(void* window);
int kiwi_palette_show(void* window, const char* text, KiwiCocoaMenuCallback callback, void* userdata);
void kiwi_palette_remove(void* window);
const char* kiwi_palette_test(const char* request);
int kiwi_stats_show(const char* json, int front);
const char* kiwi_stats_take(void);
const char* kiwi_stats_test(const char* request);
typedef void (*KiwiCocoaOutputAction)(uint32_t action, const char* query, size_t bytes);
int kiwi_cocoa_output_bar_place(void* window, int x, int y, int width, int height, int scrollback, KiwiCocoaOutputAction callback);
int kiwi_cocoa_output_bar_height(void* window);
void kiwi_cocoa_output_bar_update(void* window, const char* command, const char* query, const char* status, int filter);
void kiwi_cocoa_output_bar_focus(void* window, int entry);
int kiwi_cocoa_output_bar_has_focus(void* window);
int kiwi_cocoa_terminal_has_keyboard(void* window);
typedef void (*KiwiRewindAction)(int32_t action, double value);
double kiwi_rewind_height(double width);
void kiwi_rewind_place(void* window, double x, double y, double width, double height, KiwiRewindAction action);
void kiwi_rewind_update(void* window, double position, int32_t playing, int32_t speed, const char* headline, const char* detail);
void kiwi_rewind_marks(void* window, int32_t count, const double* positions, const int32_t* kinds, const char* const* labels);
void kiwi_rewind_ticks(void* window, int32_t count, const double* positions, const char* const* labels);
void kiwi_rewind_hide(void* window, int32_t animated);
void kiwi_cocoa_output_bar_hide(void* window);
int kiwi_cocoa_output_bar_input_smoke(void* window, const char* verb, const char* value);
int kiwi_cocoa_notification_prepare(void);
int kiwi_cocoa_notify(void* window, const char* title, const char* body, long long token, int permission);
const char* kiwi_cocoa_notification_take_answer(void);
void kiwi_cocoa_notification_answer_smoke(long long token, const char* text);
void kiwi_changes_start(int id, const char* directory, const char* base);
const char* kiwi_changes_take(void);
void kiwi_changes_finish(void);
void kiwi_keep_awake(int on);
int kiwi_timeline_show(const char* json, int front);
void kiwi_timeline_close(void);
const char* kiwi_timeline_take(void);
const char* kiwi_timeline_test(const char* request);
void kiwi_inbox_place(void* window, double width);
void kiwi_inbox_focus(void* window, const char* part);
int kiwi_inbox_has_focus(void* window);
int kiwi_inbox_set(const char* json);
int kiwi_inbox_found(const char* json);
const char* kiwi_inbox_take(void);
const char* kiwi_inbox_test(void* window, const char* request);
void kiwi_notes_place(void* window, double width);
int kiwi_notes_show(void* window, const char* json);
int kiwi_notes_style(const char* json);
void kiwi_notes_focus(void* window, int wanted);
int kiwi_notes_has_focus(void* window);
int kiwi_notes_insert(void* window);
void kiwi_notes_say(void* window, const char* text);
int kiwi_notes_add(const char* path, const char* text);
const char* kiwi_notes_text(const char* path);
const char* kiwi_notes_take(void);
void kiwi_notes_finish(void);
const char* kiwi_notes_test(void* window, const char* request);
void kiwi_compare_set(int side, const char* title, const char* text, size_t bytes);
void kiwi_compare_clipboard(int side);
int kiwi_compare_show(const char* json, int front);
const char* kiwi_compare_take(void);
const char* kiwi_compare_test(const char* request);
void kiwi_cocoa_notice(void* window, const char* text);
void kiwi_cocoa_notification_remove_bridge(void* window);
int kiwi_cocoa_notification_take_click(void* window);
int kiwi_cocoa_notification_click_smoke(void* window);
int kiwi_cocoa_progress_set(void* window, uint32_t progress, uint32_t state);
int kiwi_cocoa_progress_round_trip(void* window);
void kiwi_cocoa_progress_remove_bridge(void* window);
int kiwi_cocoa_key_variants(int scancode, uint32_t* layout_key, uint32_t* shifted_key);
typedef void (*KiwiCocoaToolsAction)(uint32_t action, uint32_t row, uint32_t column, const char* value, size_t bytes);
int kiwi_cocoa_tools_show(void* window, int kind, const char* const* columns, size_t count, KiwiCocoaToolsAction callback);
void kiwi_cocoa_tools_rows(void* window, const char* const* cells, size_t count, int finished, int partial);
void kiwi_cocoa_tools_close(void* window);
void kiwi_cocoa_tools_status(void* window, const char* status);
int kiwi_cocoa_tools_test_input(void* window, const char* operation, const char* payload);
void kiwi_cocoa_clipboard_toast(void* window, int kind);
int kiwi_cocoa_clipboard_toast_test_kind(void* window);
int kiwi_cocoa_reduce_motion(void);
void kiwi_cocoa_hide_pointer(void);
typedef int (*KiwiCocoaChromeAction)(int kind, int id, int action, double x, double y);
typedef struct { int region, state, y; const char* label; } KiwiCocoaMapMark;
typedef struct { int kind, id, x, y, width, height; double value, upper, page; const char* label; const KiwiCocoaMapMark* marks; int mark_count; } KiwiCocoaChromeItem;
int kiwi_cocoa_scrollers_stay_visible(void);
void kiwi_cocoa_workspace_chrome(void* window, const KiwiCocoaChromeItem* items, size_t count, KiwiCocoaChromeAction callback);
int kiwi_cocoa_tab_test_reorder(void* window, unsigned int index);
int kiwi_cocoa_chrome_test_input(void* window, int kind, int id, int invoke, double x, double y);
typedef uint32_t (*KiwiCocoaPaneDrag)(int, uint32_t, uint32_t, double, double);
void kiwi_cocoa_set_pane_drag(void* window, uint32_t id, KiwiCocoaPaneDrag callback);
int kiwi_cocoa_pane_drag_test(void* window, int phase, double x, double y);
typedef struct {
  double content_width, content_height, backing_width, backing_height, display_width, display_height;
  int window_number, key, active, visible, terminal_responder;
  int app_windows, hidden_windows;
  double frame_width, frame_height;
  int tab_bar_visible;
} KiwiCocoaDesktopProbe;
int kiwi_cocoa_desktop_probe(void* window, KiwiCocoaDesktopProbe* probe);
typedef struct {
  uint32_t display, pixel_width, pixel_height;
  double scale, mode_hz, maximum_hz;
} KiwiCocoaDisplayTiming;
int kiwi_cocoa_display_timing(void* window, KiwiCocoaDisplayTiming* timing);
const char* kiwi_surface_last_error(void);
int kiwi_quick_expect(void);
int kiwi_quick_prepare(void* window);
void kiwi_quick_release(void* window);
int kiwi_quick_screen(double* frame);
void kiwi_quick_place(void* window, double x, double y, double width, double height);
void kiwi_quick_allow_drawing(double seconds);
void kiwi_quick_show(void* window, int edge, double duration);
void kiwi_quick_hide(void* window, int edge, double duration, int restore);
int kiwi_quick_state(void* window);
double kiwi_quick_seen_at(void);
double kiwi_quick_idle_seconds(void);
int kiwi_quick_set_key(int code, uint32_t modifiers);
double kiwi_quick_take_press(void);
int kiwi_quick_take_quit(void);
void kiwi_overview_watch_pinch(int wanted);
typedef int (*KiwiMergeAsk)(int phase, uint32_t source, uint32_t target, double x, double y, int flags, double* rect);
void kiwi_merge_configure(const char* mode, KiwiMergeAsk ask);
void kiwi_merge_register(void* window, uint32_t id);
const char* kiwi_merge_test(const char* request, void* window, void* other);
int kiwi_overview_take(int* pane);
int kiwi_overview_begin(void* window, const char* font);
int kiwi_overview_update(const uint8_t* json, size_t bytes);
void kiwi_overview_place(int pane, void* window, double x, double y, double width, double height);
void kiwi_overview_screen(int pane, const uint32_t* cells, int columns, int rows, double cell_width, double cell_height,
  uint32_t background, int cursor_column, int cursor_row, uint32_t cursor_color);
void kiwi_overview_present(int fingers);
void kiwi_overview_close(int pane);
int kiwi_overview_state(int* selection, int* number);
void kiwi_overview_test_pinch(double amount, int part);
void kiwi_peek_show(void* window, const uint8_t* json, size_t bytes, double x, double y, double width, double height, int stays);
void kiwi_peek_hide(void);
int kiwi_peek_visible(void);
int kiwi_peek_ready(void* window, double seconds);
void kiwi_cocoa_menu_bar_checked(int checked);
void kiwi_cocoa_notch_checked(int checked);
int kiwi_menu_bar_set(const char* json);
int kiwi_notch_set(const char* json);
int kiwi_notch_focus(void);
int kiwi_display(int which);
double kiwi_double_click_seconds(void);
void kiwi_never_activate(void);
void kiwi_display_watch(void);
void kiwi_say_soon(const char* topic, const char* text);
const char* kiwi_display_test(const char* settings);
int kiwi_settings_show(const char* json, int front);
int kiwi_paste_review(void* window, const char* json);
const char* kiwi_paste_review_test(const char* request);
char* kiwi_choose_file(void* window, const char* prompt, const char* message, const char* directory);
void free(void* pointer);
int kiwi_paste_review_picture(const char* json, const char* look, const char* path);
int kiwi_project_picture(const char* json, const char* look, const char* path);
int kiwi_reply_picture(const char* title, const char* question, const char* look, const char* path);
int kiwi_rewind_picture(double width, const char* look, const char* path);
void* kiwi_cocoa_bar_sample(const char* name, int width);
void* kiwi_cocoa_chrome_sample(void);
void* kiwi_cocoa_tools_sample(int kind);
int kiwi_panel_draw(void* view, const char* look, const char* path);
const char* kiwi_panel_audit(void);
const char* kiwi_settings_take(void);
void kiwi_settings_reveal(const char* path);
const char* kiwi_settings_test(const char* request);
const char* kiwi_notch_take(void);
const char* kiwi_notch_test(const char* request);
void kiwi_mascot_place(void* window, int place, double x, double y, double side, int mirrored, int liveliness, double sleep_after);
void kiwi_mascot_show(void* window, int shown);
void kiwi_mascot_tell(void* window, const char* resting, const char* moment);
void kiwi_mascot_notch(int liveliness);
const char* kiwi_mascot_test(void* window, int click);
int kiwi_mascot_picture(const char* path, double side);
const char* kiwi_menu_bar_take(void);
void kiwi_apple_script_listen(const char* events);
const char* kiwi_apple_script_take(void);
void kiwi_apple_script_reply(const char* json);
const char* kiwi_apple_script_test(const char* source);
int kiwi_script_menu_set(const char* json);
const char* kiwi_script_menu_take(void);
const char* kiwi_script_menu_test(const char* request);
const char* kiwi_menu_bar_test(const char* request);
int kiwi_project_begin(void* window, const char* json);
void kiwi_project_cancel(void* window);
const char* kiwi_project_take(void);
const char* kiwi_project_bookmark(const char* path);
const char* kiwi_project_resolve(const char* bookmark);
void kiwi_project_announce(const char* path);
void kiwi_project_listen(void);
const char* kiwi_project_test(const char* request);
]]

local root = os.getenv("KIWI_ROOT") or "."
local native_path = os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib"
local native_ok, native = pcall(ffi.load, native_path)
if not native_ok then error("Unable to load Kiwi native bridge at " .. native_path .. "; run make native: " .. tostring(native)) end

local Window = {}
Window.__index = Window

local live_windows, initialized, held = 0, false, false
local cocoa_menu_actions = {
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
for index = 1, 15 do cocoa_menu_actions[13 + index] = "session-target-" .. index end
for _, entry in ipairs(require("kiwi.app.interaction_actions").entries) do cocoa_menu_actions[entry.id] = entry.action end
local cocoa_menu_action_ids = {}
for identifier, name in pairs(cocoa_menu_actions) do cocoa_menu_action_ids[name] = identifier end

local function glfw_error()
  local description = ffi.new("const char*[1]")
  local code = glfw.lib.glfwGetError(description)
  if description[0] == nil then
    return string.format("GLFW error %d", code)
  end
  return string.format("GLFW error %d: %s", code, ffi.string(description[0]))
end

local function pc101_base_key(key)
  if key >= string.byte("A") and key <= string.byte("Z") then return key + 0x20 end
  if key >= 0x20 and key <= 0x7e then return key end
end

-- GLFW exposes a deliberately small portable cursor set. OSC 22 uses CSS
-- names; diagonal and move names therefore project to the nearest GLFW shape.
local glfw_pointer_shapes = {
  ["auto"] = 0,
  ["cell"] = glfw.constants.crosshair_cursor,
  ["col-resize"] = glfw.constants.resize_ew_cursor,
  ["crosshair"] = glfw.constants.crosshair_cursor,
  ["default"] = 0,
  ["e-resize"] = glfw.constants.resize_ew_cursor,
  ["ew-resize"] = glfw.constants.resize_ew_cursor,
  ["move"] = glfw.constants.arrow_cursor,
  ["n-resize"] = glfw.constants.resize_ns_cursor,
  ["ne-resize"] = glfw.constants.resize_ns_cursor,
  ["nesw-resize"] = glfw.constants.resize_ns_cursor,
  ["no-drop"] = glfw.constants.not_allowed_cursor,
  ["not-allowed"] = glfw.constants.not_allowed_cursor,
  ["ns-resize"] = glfw.constants.resize_ns_cursor,
  ["nw-resize"] = glfw.constants.resize_ns_cursor,
  ["nwse-resize"] = glfw.constants.resize_ns_cursor,
  ["pointer"] = glfw.constants.pointing_hand_cursor,
  ["row-resize"] = glfw.constants.resize_ns_cursor,
  ["s-resize"] = glfw.constants.resize_ns_cursor,
  ["se-resize"] = glfw.constants.resize_ns_cursor,
  ["sw-resize"] = glfw.constants.resize_ns_cursor,
  ["text"] = glfw.constants.ibeam_cursor,
  ["vertical-text"] = glfw.constants.ibeam_cursor,
  ["w-resize"] = glfw.constants.resize_ew_cursor,
}

function Window.new(width, height, title, options)
  options = options or {}
  assert(options.visible == nil or type(options.visible) == "boolean", "window visibility must be a boolean")
  assert(options.focused == nil or type(options.focused) == "boolean", "window focus must be a boolean")
  if not initialized then
    -- GLFW otherwise changes the process directory to Contents/Resources in an app bundle,
    -- and every shell would start there.
    glfw.lib.glfwInitHint(glfw.constants.cocoa_chdir_resources, glfw.constants.no)
    native.kiwi_cocoa_name_app()
  end
  if not initialized and glfw.lib.glfwInit() == 0 then
    error("Unable to initialize GLFW: " .. glfw_error())
  end
  initialized = true

  glfw.lib.glfwWindowHint(glfw.constants.client_api, glfw.constants.no_api)
  glfw.lib.glfwWindowHint(glfw.constants.resizable, glfw.constants.yes)
  glfw.lib.glfwWindowHint(glfw.constants.visible, options.visible == false and glfw.constants.no or glfw.constants.yes)
  glfw.lib.glfwWindowHint(glfw.constants.focused, options.focused == false and glfw.constants.no or glfw.constants.yes)
  glfw.lib.glfwWindowHint(glfw.constants.scale_framebuffer, glfw.constants.yes)
  glfw.lib.glfwWindowHint(glfw.constants.transparent_framebuffer, glfw.constants.yes)
  glfw.lib.glfwWindowHint(glfw.constants.decorated, options.decorated == false and glfw.constants.no or glfw.constants.yes)
  local handle = glfw.lib.glfwCreateWindow(width, height, title, nil, nil)
  if handle == nil then
    if live_windows == 0 and not held then glfw.lib.glfwTerminate(); initialized = false end
    error("Unable to create a native GLFW window: " .. glfw_error())
  end
  live_windows = live_windows + 1

  local self = setmetatable({
    handle = handle,
    resized = true,
    minimized = false,
    debug_dirty = false,
    debug_boundaries = false,
    debug_metrics = false,
    shader_reload_requested = false,
    modifiers = 0,
    suppress_text = false,
    release_mode = options.release_mode == true,
    callbacks = {},
    cursors = {},
  }, Window)
  self.input_correlation = Correlation.new(function(codepoints, event)
    if self.on_text then self.on_text(codepoints, event) end
  end)
  self.callbacks.resize = ffi.cast("GLFWframebuffersizefun", function(_, drawable_width, drawable_height)
    self.resized = true
    self.minimized = self.ordered_out or drawable_width <= 0 or drawable_height <= 0
  end)
  self.callbacks.key = ffi.cast("GLFWkeyfun", function(_, key, scancode, action, modifiers)
    self.input_correlation:flush()
    self.modifiers = modifiers
    local variants = self:cocoa_key_variants(scancode, key)
    if self.cocoa_text_input ~= nil and native.kiwi_cocoa_text_input_sending_alt(self.cocoa_text_input) ~= 0 then
      variants = variants or {}
      variants.option_as_alt = true
    end
    local input = self.on_key and self.on_key(key, action, modifiers, variants)
    -- Suppression belongs to this physical key event, including handled
    -- releases; a shortcut without a character callback must not eat the
    -- next printable character.
    self.suppress_text = action ~= glfw.constants.release and input ~= nil and input.suppress_text == true
    if input and input.defer_text then
      self.input_correlation:defer({ key = key, scancode = scancode, action = action, modifiers = modifiers, variants = variants })
      return
    end
    if input and input.handled then return end
    -- With Command, so the plain function keys reach programs.
    local debug = not self.release_mode and action == glfw.constants.press and modifiers == glfw.constants.mod_super
    if debug and key == glfw.constants.key_f2 then
      self.debug_dirty = not self.debug_dirty
    elseif debug and key == glfw.constants.key_f3 then
      self.debug_boundaries = not self.debug_boundaries
    elseif debug and key == glfw.constants.key_f4 then
      self.debug_metrics = not self.debug_metrics
    elseif debug and key == glfw.constants.key_f5 then
      self.shader_reload_requested = true
    elseif action == glfw.constants.press and key == glfw.constants.key_escape then
      glfw.lib.glfwSetWindowShouldClose(self.handle, 1)
    end
  end)
  self.callbacks.character = ffi.cast("GLFWcharfun", function(_, codepoint)
    if self.input_correlation:text(codepoint) then return end
    if self.suppress_text then
      self.suppress_text = false
      return
    end
    if self.on_text then self.on_text({ codepoint }, nil) end
  end)
  self.callbacks.cursor_position = ffi.cast("GLFWcursorposfun", function(_, x, y)
    if self.on_pointer then self.on_pointer({ kind = "motion", x = x, y = y, modifiers = self.modifiers }) end
  end)
  self.callbacks.mouse_button = ffi.cast("GLFWmousebuttonfun", function(_, button, action, modifiers)
    self.modifiers = modifiers
    if self.on_pointer then
      local x, y = self:cursor_position()
      self.on_pointer({ kind = "button", button = button, action = action == glfw.constants.press and "press" or action == glfw.constants.release and "release" or "unknown", time = glfw.lib.glfwGetTime(), double_click = native_ok and native.kiwi_double_click_seconds() or nil, x = x, y = y, modifiers = modifiers })
    end
  end)
  self.callbacks.scroll = ffi.cast("GLFWscrollfun", function(_, xoffset, yoffset)
    if self.on_pointer then
      local x, y = self:cursor_position()
      local points
      if native_ok then
        self.precise_scroll_delta = self.precise_scroll_delta or ffi.new("double[1]")
        if native.kiwi_cocoa_precise_scroll_delta(self.handle, self.precise_scroll_delta) ~= 0 then
          points = tonumber(self.precise_scroll_delta[0])
        end
      end
      self.on_pointer({ kind = "wheel", delta = yoffset, precise_points = points,
        horizontal_delta = xoffset, x = x, y = y, modifiers = self.modifiers })
    end
  end)
  self.callbacks.focus = ffi.cast("GLFWwindowfocusfun", function(_, focused)
    if self.on_focus then self.on_focus(focused ~= 0) end
  end)
  self.callbacks.iconify = ffi.cast("GLFWwindowiconifyfun", function(_, iconified)
    self.minimized = iconified ~= 0
    self.resized = true
  end)
  self.callbacks.content_scale = ffi.cast("GLFWwindowcontentscalefun", function()
    self.resized = true
  end)
  glfw.lib.glfwSetFramebufferSizeCallback(handle, self.callbacks.resize)
  glfw.lib.glfwSetKeyCallback(handle, self.callbacks.key)
  glfw.lib.glfwSetCharCallback(handle, self.callbacks.character)
  glfw.lib.glfwSetCursorPosCallback(handle, self.callbacks.cursor_position)
  glfw.lib.glfwSetMouseButtonCallback(handle, self.callbacks.mouse_button)
  glfw.lib.glfwSetScrollCallback(handle, self.callbacks.scroll)
  glfw.lib.glfwSetWindowFocusCallback(handle, self.callbacks.focus)
  glfw.lib.glfwSetWindowIconifyCallback(handle, self.callbacks.iconify)
  glfw.lib.glfwSetWindowContentScaleCallback(handle, self.callbacks.content_scale)
  self.callbacks.drop = ffi.cast("GLFWdropfun", function(_, count, paths)
    if not self.on_drop then return end
    local list = {}
    for index = 0, math.min(count, 256) - 1 do
      if paths[index] ~= nil then list[#list + 1] = ffi.string(paths[index]) end
    end
    self.on_drop(list)
  end)
  glfw.lib.glfwSetDropCallback(handle, self.callbacks.drop)
  return self
end

function Window:is_active()
  return glfw.lib.glfwGetWindowAttrib(self.handle, glfw.constants.focused) ~= 0
end

function Window:set_input_handlers(on_text, on_key, on_pointer, on_focus)
  self.on_text = on_text
  self.on_key = on_key
  self.on_pointer = on_pointer
  self.on_focus = on_focus
end

-- Receive the paths of files dropped on the window.
function Window:set_drop_handler(on_drop)
  self.on_drop = on_drop
end

function Window:clear_input_handlers()
  if self.callbacks.pane_drag then self:disable_pane_drag() end
  self:set_input_handlers(nil, nil, nil, nil)
  self.on_pre_key = nil
end

function Window:set_pointer_shape(shape)
  local cursor_shape = glfw_pointer_shapes[shape]
  if cursor_shape == nil then return false, "unsupported-pointer-shape" end
  if self.handle == nil then return false, "window-closed" end
  if cursor_shape == 0 then
    glfw.lib.glfwSetCursor(self.handle, nil)
    return true
  end
  local cursor = self.cursors[cursor_shape]
  if cursor == nil then
    cursor = glfw.lib.glfwCreateStandardCursor(cursor_shape)
    if cursor == nil then return false, glfw_error() end
    self.cursors[cursor_shape] = cursor
  end
  glfw.lib.glfwSetCursor(self.handle, cursor)
  return true
end

function Window:cursor_position()
  local x = ffi.new("double[1]")
  local y = ffi.new("double[1]")
  glfw.lib.glfwGetCursorPos(self.handle, x, y)
  return x[0], y[0]
end

function Window:clipboard_read(maximum_bytes)
  assert(type(maximum_bytes) == "number" and maximum_bytes >= 1 and maximum_bytes % 1 == 0, "clipboard read limit must be a positive integer")
  glfw.lib.glfwGetError(nil)
  local value = glfw.lib.glfwGetClipboardString(self.handle)
  local code = glfw.lib.glfwGetError(nil)
  if value == nil then return nil, "unavailable" end
  if code ~= 0 then return nil, "platform-error" end
  local length = tonumber(ffi.C.strnlen(value, maximum_bytes + 1))
  if length > maximum_bytes then return nil, "over-limit" end
  return ffi.string(value, length)
end

function Window:clipboard_write(text)
  assert(type(text) == "string" and not text:find("\0", 1, true), "clipboard text must be a NUL-free string")
  glfw.lib.glfwGetError(nil)
  glfw.lib.glfwSetClipboardString(self.handle, text)
  if glfw.lib.glfwGetError(nil) ~= 0 then return false, "platform-error" end
  return true
end

function Window:cocoa_private_clipboard_round_trip(text)
  assert(type(text) == "string" and #text > 0 and not text:find("\0", 1, true), "Cocoa pasteboard text must be a non-empty NUL-free string")
  if native.kiwi_cocoa_private_pasteboard_round_trip(text, #text) == 0 then
    return false, ffi.string(native.kiwi_surface_last_error())
  end
  return true
end

function Window:cocoa_accessibility_round_trip()
  if native.kiwi_cocoa_accessibility_round_trip(self.handle) == 0 then
    return false, ffi.string(native.kiwi_surface_last_error())
  end
  return true
end

function Window:cocoa_text_input_round_trip()
  if native.kiwi_cocoa_text_input_round_trip(self.handle) == 0 then
    return false, ffi.string(native.kiwi_surface_last_error())
  end
  return true
end

local key_codes
-- The GLFW key for a macOS virtual key code, or nil.
local function key_from_code(code)
  if key_codes == nil then
    key_codes = {}
    for key = 32, 348 do -- GLFW_KEY_SPACE to GLFW_KEY_LAST
      local scancode = glfw.lib.glfwGetKeyScancode(key)
      if scancode >= 0 then key_codes[scancode] = key end
    end
  end
  return key_codes[code]
end

-- Offer a key to on_pre_key before the input method can turn it into text;
-- returns true when Kiwi took it. Phase: 0 press, 1 repeat, 2 release. A key
-- taken on press keeps its repeats and its release, which GLFW never sees.
function Window:filter_key(code, modifiers, phase)
  local key = key_from_code(code)
  if key == nil then return false end
  local claimed = self.claimed_keys[code]
  if phase == 2 then
    self.claimed_keys[code] = nil
    if claimed and self.on_key then self.on_key(key, glfw.constants.release, modifiers) end
    return claimed == true
  end
  local action = phase == 1 and glfw.constants.repeat_action or glfw.constants.press
  local taken = self.on_pre_key ~= nil and self.on_pre_key(key, modifiers, action) ~= nil
  if phase == 0 then self.claimed_keys[code] = taken or nil end
  return taken or (phase == 1 and claimed == true)
end

function Window:enable_cocoa_text_input(on_preedit, on_commit)
  assert(type(on_preedit) == "function" and type(on_commit) == "function", "Cocoa text input needs preedit and commit callbacks")
  if self.cocoa_text_input ~= nil then return true end
  self.callbacks.cocoa_preedit = ffi.cast("KiwiCocoaTextInputCallback", function(_, text, text_bytes, selection_start, selection_end)
    local value = tonumber(text_bytes) == 0 and "" or ffi.string(text, tonumber(text_bytes))
    on_preedit(value, tonumber(selection_start), tonumber(selection_end))
  end)
  self.callbacks.cocoa_commit = ffi.cast("KiwiCocoaTextInputCallback", function(_, text, text_bytes)
    local value = tonumber(text_bytes) == 0 and "" or ffi.string(text, tonumber(text_bytes))
    on_commit(value)
  end)
  self.cocoa_text_input = native.kiwi_cocoa_text_input_new(self.handle, self.callbacks.cocoa_preedit, self.callbacks.cocoa_commit, nil)
  if self.cocoa_text_input == nil then
    self.callbacks.cocoa_preedit = nil
    self.callbacks.cocoa_commit = nil
    return nil, ffi.string(native.kiwi_surface_last_error())
  end
  self.claimed_keys = {}
  self.callbacks.cocoa_key_filter = ffi.cast("KiwiCocoaKeyFilter", function(_, code, modifiers, phase)
    return self:filter_key(tonumber(code), tonumber(modifiers), phase) and 1 or 0
  end)
  native.kiwi_cocoa_text_input_set_key_filter(self.cocoa_text_input, self.callbacks.cocoa_key_filter)
  return true
end

local option_as_alt = { [false] = 0, [true] = 1, left = 2, right = 3 }

function Window:set_option_as_alt(value)
  if self.cocoa_text_input == nil then return end
  local setting = assert(option_as_alt[value], "unknown Option setting") -- assert also returns its message
  native.kiwi_cocoa_text_input_set_option_as_alt(self.cocoa_text_input, setting)
end

function Window:set_cocoa_text_input_caret(x, y, width, height)
  if self.cocoa_text_input == nil then return false end
  for _, value in ipairs({ x, y, width, height }) do
    assert(type(value) == "number" and value == value and value > -math.huge and value < math.huge, "Cocoa text-input caret coordinates must be finite")
  end
  native.kiwi_cocoa_text_input_set_caret(self.cocoa_text_input, x, y, width, height)
  return true
end

function Window:cocoa_text_input_inject_smoke()
  if self.cocoa_text_input == nil then return nil, "Cocoa text input is not enabled" end
  if native.kiwi_cocoa_text_input_inject_smoke(self.cocoa_text_input) == 0 then
    return false, ffi.string(native.kiwi_surface_last_error())
  end
  return true
end

function Window:set_appearance(appearance)
  native.kiwi_cocoa_set_appearance(self.handle, appearance == nil and -1 or appearance == "dark" and 1 or 0)
end

function Window:system_appearance()
  local value = native.kiwi_cocoa_system_appearance(self.handle)
  if value == 1 then return "dark" end
  if value == 0 then return "light" end
  return nil
end

function Window:cocoa_key_variants(scancode, key)
  if scancode < 0 then return nil end
  local base_key = pc101_base_key(key)
  if base_key == nil then return nil end
  local layout_key = ffi.new("uint32_t[1]")
  local shifted_key = ffi.new("uint32_t[1]")
  if native.kiwi_cocoa_key_variants(scancode, layout_key, shifted_key) == 0 then return nil end
  return {
    layout_key = tonumber(layout_key[0]),
    shifted_key = tonumber(shifted_key[0]),
    base_key = base_key,
  }
end

function Window:enable_cocoa_menu(handler)
  assert(type(handler) == "function", "Cocoa menu needs an action handler")
  self.callbacks.cocoa_menu = ffi.cast("KiwiCocoaMenuCallback", function(_, action)
    local name = cocoa_menu_actions[tonumber(action)]
    if name == nil then return end
    local ok, message = pcall(handler, name)
    if not ok then io.stderr:write("Kiwi Cocoa menu action failed: ", tostring(message), "\n") end
  end)
  if native.kiwi_cocoa_menu_install(self.handle, self.callbacks.cocoa_menu, nil) ~= 0 then return true end
  self.callbacks.cocoa_menu:free()
  self.callbacks.cocoa_menu = nil
  return false, ffi.string(native.kiwi_surface_last_error())
end

-- Install the toolbar and fit the frame to the screen before the terminal sizes its grid.
function Window:cocoa_prepare_window()
  return native.kiwi_cocoa_prepare_window(self.handle) ~= 0
end

local attention = {}

-- How many of this window's panes wait for the user. The Dock icon shows the
-- total for every window.
function Window:set_attention(count)
  if (attention[self] or 0) == count then return end
  attention[self] = count > 0 and count or nil
  local total = 0
  for _, waiting in pairs(attention) do total = total + waiting end
  native.kiwi_cocoa_dock_badge(total)
end

local secure = { manual = false, windows = {}, wanted = false }

local function apply_secure_input()
  secure.wanted = secure.manual or next(secure.windows) ~= nil
  native.kiwi_cocoa_secure_input(secure.wanted and 1 or 0, secure.manual and 1 or 0)
end

-- The menu switch, which covers every window until it is turned off.
function Window:toggle_secure_input()
  secure.manual = not secure.manual
  apply_secure_input()
end

-- Say whether this window is reading a password. Returns whether secure input is on,
-- which it only is while Kiwi is the active app.
function Window:set_secure_input(reading_secret)
  if (secure.windows[self] ~= nil) ~= reading_secret then
    secure.windows[self] = reading_secret or nil
    apply_secure_input()
  end
  return secure.wanted and native.kiwi_cocoa_secure_input_holding() ~= 0
end

-- Whether Kiwi holds secure input, and whether macOS reports it on for any app.
function Window:cocoa_secure_input_smoke()
  return { holding = native.kiwi_cocoa_secure_input_holding() ~= 0, system = native.IsSecureEventInputEnabled() ~= 0 }
end

function Window:ring_cocoa_bell(audible, seen)
  return native.kiwi_cocoa_bell(self.handle, audible and 1 or 0, seen and 1 or 0) ~= 0
end

-- Show the context menu for ContextMenu.items() and return the chosen action name.
function Window:show_cocoa_context_menu(items)
  local spec = require("kiwi.app.context_menu").spec(items, cocoa_menu_action_ids)
  local chosen = native.kiwi_cocoa_context_menu(self.handle, spec)
  return require("kiwi.app.context_menu").chosen(items, tonumber(chosen), cocoa_menu_actions)
end

-- Open the context menu and choose the item at a zero-based menu index from inside
-- menu tracking. Used by the Cocoa smoke.
function Window:cocoa_context_menu_smoke(items, index)
  local spec = require("kiwi.app.context_menu").spec(items, cocoa_menu_action_ids)
  return require("kiwi.app.context_menu").chosen(items, tonumber(native.kiwi_cocoa_context_menu_smoke(self.handle, spec, index)), cocoa_menu_actions)
end

-- Press a button of the next sheet, so an automated run can answer it.
function Window:cocoa_confirm_answer_smoke(accept, delay)
  native.kiwi_cocoa_confirm_answer_smoke(self.handle, accept and 1 or 0, delay)
end

-- Ask about a risky paste. Returns the number of the choice, 0 for none, or nil when no sheet can be shown.
function Window:review_paste(question)
  local answer = native.kiwi_paste_review(glfw.lib.glfwGetCocoaWindow(self.handle), Window.paste_review_json(question))
  return answer >= 0 and answer or nil
end

function Window.paste_review_json(question)
  local Json, choices = require("kiwi.json"), {}
  for index, choice in ipairs(question.choices) do choices[index] = { title = choice.title, note = choice.note, preview = Json.array(choice.preview) } end
  return Json.encode({ title = question.title, reasons = Json.array(question.reasons), choices = Json.array(choices), chosen = question.chosen })
end

-- Ask for a file: its path, or false when the user picks none.
function Window:choose_file(prompt, message, directory)
  local path = native.kiwi_choose_file(glfw.lib.glfwGetCocoaWindow(self.handle), prompt, message, directory or "")
  if path == nil then return false end
  local chosen = ffi.string(path)
  ffi.C.free(path)
  return chosen
end

-- Draws the sheet into a file without showing it.
-- For the checks: draw a panel that no window shows, "light" or "dark" with "-contrast", into a file, or nowhere for "".
function Window.paste_review_picture(question, look, path) return native.kiwi_paste_review_picture(Window.paste_review_json(question), look, path) ~= 0 end
function Window.project_picture(request, look, path) return native.kiwi_project_picture(request, look, path) ~= 0 end
function Window.reply_picture(title, question, look, path) return native.kiwi_reply_picture(title, question, look, path) ~= 0 end
function Window.rewind_picture(width, look, path) return native.kiwi_rewind_picture(width, look, path) ~= 0 end
function Window.bar_sample(name, width) return native.kiwi_cocoa_bar_sample(name, width) end
function Window.chrome_sample() return native.kiwi_cocoa_chrome_sample() end
function Window.tools_sample(kind) return native.kiwi_cocoa_tools_sample(kind) end
function Window.panel_draw(view, look, path) return native.kiwi_panel_draw(view, look, path) ~= 0 end
-- What VoiceOver would find in the panel drawn last: a line for each problem, then one for each element.
function Window.panel_audit() return ffi.string(native.kiwi_panel_audit()) end

-- Ask whether to terminate running jobs. Returns true to close, false to keep the jobs,
-- and nil when the platform has no native alert (callers then close as before).
function Window:confirm_close(message, informative, button)
  local answer = native.kiwi_cocoa_confirm_close(self.handle, message, informative, button)
  if answer < 0 then return nil end
  return answer == 1
end

-- The same question for the whole application, as an application-modal alert.
function Window.confirm_application_close(message, informative, button)
  local answer = native.kiwi_cocoa_confirm_close(nil, message, informative, button)
  if answer < 0 then return nil end
  return answer == 1
end

function Window:cancel_close()
  glfw.lib.glfwSetWindowShouldClose(self.handle, 0)
end

-- Show the given shortcuts, from Actions:menu_shortcuts(), as menu key equivalents.
function Window:set_cocoa_menu_shortcuts(shortcuts)
  assert(type(shortcuts) == "table", "Cocoa menu shortcuts must be a table")
  Window.menu_keys = shortcuts -- the script's menus show them too
  for identifier, name in pairs(cocoa_menu_actions) do
    local shortcut = shortcuts[name]
    native.kiwi_cocoa_menu_set_shortcut(identifier, shortcut and shortcut.key or nil, shortcut and shortcut.modifiers or 0)
  end
  return true
end

function Window:cocoa_menu_shortcut(action)
  local identifier = cocoa_menu_action_ids[action]
  if identifier == nil then return nil end
  local buffer = ffi.new("char[16]")
  if native.kiwi_cocoa_menu_shortcut(identifier, buffer, 16) == 0 then return nil end
  local modifiers, key = ffi.string(buffer):match("^(%d+) (.*)$")
  return { key = key, modifiers = tonumber(modifiers) }
end

function Window:cocoa_menu_invoke_smoke(action)
  local identifier = cocoa_menu_action_ids[action]
  if identifier == nil then return nil, "Cocoa menu smoke names an unknown action" end
  if native.kiwi_cocoa_menu_invoke_smoke(self.handle, identifier) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_toolbar_invoke_smoke(action)
  local identifier = cocoa_menu_action_ids[action]
  if identifier == nil then return nil, "Cocoa toolbar smoke names an unknown action" end
  if native.kiwi_cocoa_toolbar_invoke_smoke(self.handle, identifier) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_set_represented_directory(uri)
  assert(uri == nil or (type(uri) == "string" and #uri <= 2048), "Cocoa proxy URL needs a bounded URI")
  if native.kiwi_cocoa_window_set_represented_directory(self.handle, uri) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_directory_round_trip()
  if native.kiwi_cocoa_window_directory_round_trip(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_represented_directory_matches(path)
  assert(path == nil or (type(path) == "string" and path:sub(1, 1) == "/"), "Cocoa proxy URL matching needs an absolute path")
  if native.kiwi_cocoa_window_represented_directory_matches(self.handle, path) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:enable_cocoa_automation(handler)
  assert(type(handler) == "function", "Cocoa automation needs an action handler")
  self:disable_cocoa_automation()
  local callback = ffi.cast("KiwiCocoaAutomationCallback", function(_, action)
    local name = cocoa_menu_actions[tonumber(action)]
    if name == nil then return 0 end
    local ok, handled = pcall(handler, name)
    if not ok then
      io.stderr:write("Kiwi Cocoa automation action failed: ", tostring(handled), "\n")
      return 0
    end
    return handled == true and 1 or 0
  end)
  if native.kiwi_cocoa_automation_install(self.handle, callback, nil) ~= 0 then
    self.callbacks.cocoa_automation = callback
    return true
  end
  callback:free()
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:disable_cocoa_automation()
  if self.handle ~= nil then native.kiwi_cocoa_automation_remove(self.handle) end
  if self.callbacks.cocoa_automation ~= nil then
    self.callbacks.cocoa_automation:free()
    self.callbacks.cocoa_automation = nil
  end
end

function Window:cocoa_automation_invoke_smoke(action)
  local identifier = cocoa_menu_action_ids[action]
  if identifier == nil then return nil, "Cocoa automation smoke names an unknown action" end
  if native.kiwi_cocoa_automation_invoke_smoke(self.handle, identifier) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_window_tabs_round_trip(peer)
  if type(peer) ~= "table" or peer.handle == nil then return nil, "Cocoa window-tab smoke needs a live peer window" end
  if native.kiwi_cocoa_window_tabs_round_trip(self.handle, peer.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_present(source, tabs_enabled)
  if native.kiwi_cocoa_window_present(self.handle, source and source.handle, tabs_enabled and 1 or 0) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_window_is_standalone()
  if native.kiwi_cocoa_window_is_standalone(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_detach_tab()
  assert(self.handle ~= nil, "detaching a tab needs a live Cocoa window")
  return native.kiwi_cocoa_window_detach_tab(self.handle) ~= 0
end

function Window:cocoa_tab_membership()
  if self.handle == nil then return nil end
  if not self.tab_probe then
    self.tab_probe = { index = ffi.new("unsigned int[1]"), count = ffi.new("unsigned int[1]"), selected = ffi.new("int[1]") }
  end
  local probe = self.tab_probe
  local id = native.kiwi_cocoa_window_tab_membership(self.handle, probe.index, probe.count, probe.selected)
  if id == 0 then return nil end
  return tostring(id), tonumber(probe.index[0]), tonumber(probe.count[0]), probe.selected[0] ~= 0
end

local pane_drag_phases = { [0] = "prepare", "motion", "leave", "drop" }

function Window:enable_pane_drag(id, handler)
  if self.callbacks.pane_drag then self:disable_pane_drag() end
  local callback = ffi.cast("KiwiCocoaPaneDrag", function(phase, source, pane, x, y)
    local ok, result = pcall(handler, pane_drag_phases[phase], source, pane, x, y)
    if ok then return result or 0 end
    io.stderr:write("Kiwi Cocoa pane drag failed: ", tostring(result), "\n")
    return 0
  end)
  native.kiwi_cocoa_set_pane_drag(self.handle, id, callback)
  native.kiwi_merge_register(glfw.lib.glfwGetCocoaWindow(self.handle), id)
  self.callbacks.pane_drag = callback
end

function Window:disable_pane_drag()
  local callback = self.callbacks.pane_drag
  if not callback then return end
  native.kiwi_cocoa_set_pane_drag(self.handle, 0, nil)
  native.kiwi_merge_register(glfw.lib.glfwGetCocoaWindow(self.handle), 0)
  callback:free()
  self.callbacks.pane_drag = nil
end

function Window:cocoa_pane_drag_test(phase, x, y)
  return native.kiwi_cocoa_pane_drag_test(self.handle, phase, x, y) ~= 0
end

function Window:request_focus()
  native.kiwi_cocoa_focus_window(self.handle)
end

function Window:move_cocoa_tab(target, anchored, before)
  return native.kiwi_cocoa_window_move_tab(self.handle, target.handle, anchored and 1 or 0, before and 1 or 0) ~= 0
end

function Window:has_transparent_framebuffer()
  return glfw.lib.glfwGetWindowAttrib(self.handle, glfw.constants.transparent_framebuffer) ~= 0
end

function Window:cocoa_select_window_tab(index)
  assert(type(index) == "number" and index >= 1 and index <= 16 and index % 1 == 0, "tab index must be 1 through 16")
  local selected = native.kiwi_cocoa_window_select_tab(self.handle, index)
  if selected < 0 then return nil, ffi.string(native.kiwi_surface_last_error()) end
  return selected ~= 0
end

function Window:cocoa_select_next_window_tab()
  if native.kiwi_cocoa_window_select_next_tab(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_select_previous_window_tab()
  if native.kiwi_cocoa_window_select_previous_tab(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

local function palette_text(value, limit)
  value = value or ""
  assert(type(value) == "string", "palette entries hold text")
  if value:find("%c") then value = value:gsub("%c+", " ") end
  if #value <= limit then return value end
  while value:find("^[\128-\191]", limit + 1) do limit = limit - 1 end
  return value:sub(1, limit)
end

-- `entries`: { action, title, description, shortcut, kind, icon, weight, hidden }; see native/palette.swift
-- and kiwi.app.palette. `handler(action)` runs once the palette has closed.
function Window.palette_listing(entries, heading)
  assert(type(entries) == "table" and #entries > 0, "the palette needs an entry")
  local main = not heading or heading == "Command Palette"
  local lines = { palette_text(heading or "Command Palette", 256) .. "\31" .. (main and "Search for a command, tab or setting" or palette_text(heading, 256)) }
  for index, entry in ipairs(entries) do
    assert(type(entry.action) == "string" and #entry.action > 0, "a palette entry needs an action")
    local title = palette_text(entry.title, 512)
    assert(title ~= "", "a palette entry needs a title")
    lines[index + 1] = table.concat({ entry.kind or "", title, palette_text(entry.description, 512), entry.shortcut or "", entry.icon or "", tostring(entry.weight or 0), entry.hidden and "0" or "1" }, "\31")
  end
  return table.concat(lines, "\30")
end

function Window:show_cocoa_command_palette(entries, handler, heading)
  assert(type(handler) == "function", "Cocoa command palette needs an action handler")
  if self.callbacks.cocoa_command_palette == nil then
    self.callbacks.cocoa_command_palette = ffi.cast("KiwiCocoaMenuCallback", function(_, row)
      local entry = self.cocoa_palette_entries and self.cocoa_palette_entries[tonumber(row)]
      if not entry then return end
      local ok, message = pcall(self.cocoa_palette_handler, entry.action)
      if not ok then io.stderr:write("Kiwi Cocoa command palette action failed: ", tostring(message), "\n") end
    end)
  end
  if native.kiwi_palette_show(glfw.lib.glfwGetCocoaWindow(self.handle), Window.palette_listing(entries, heading), self.callbacks.cocoa_command_palette, nil) == 0 then return false, "the palette rejected its entries" end
  self.cocoa_palette_entries, self.cocoa_palette_handler = entries, handler
  return true
end

function Window:cocoa_command_palette_invoke_smoke()
  if native.kiwi_palette_test("invoke") ~= nil then return true end
  return false, "the palette is not open or has no entry"
end

function Window:cocoa_prepare_notifications()
  if native.kiwi_cocoa_notification_prepare() ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

-- True once after the user clicked a notification this window posted.
function Window:cocoa_take_notification_click()
  return native.kiwi_cocoa_notification_take_click(self.handle) ~= 0
end

function Window:cocoa_notification_click_smoke()
  return native.kiwi_cocoa_notification_click_smoke(self.handle) ~= 0
end

-- `question`, if any, is `{ token = NUMBER, kind = "permission" }` and adds buttons to answer it.
function Window:cocoa_notify(title, body, question)
  assert(type(title) == "string" and #title > 0 and #title <= 128
    and not title:find("\0", 1, true) and not title:find("\r", 1, true) and not title:find("\n", 1, true),
    "Cocoa notification title must be bounded NUL-free single-line text")
  assert(type(body) == "string" and #body <= 1024
    and not body:find("\0", 1, true) and not body:find("\r", 1, true) and not body:find("\n", 1, true),
    "Cocoa notification body must be bounded NUL-free single-line text")
  if native.kiwi_cocoa_notify(self.handle, title, body, question and question.token or 0, question and question.kind == "permission" and 1 or 0) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_set_progress(progress, state)
  assert(type(progress) == "number" and progress % 1 == 0 and progress >= 0 and progress <= 100, "Cocoa progress must be an integer from 0 through 100")
  assert(type(state) == "number" and state % 1 == 0 and state >= 0 and state <= 4, "Cocoa progress state must be an integer from 0 through 4")
  if native.kiwi_cocoa_progress_set(self.handle, progress, state) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:cocoa_progress_round_trip()
  if native.kiwi_cocoa_progress_round_trip(self.handle) ~= 0 then return true end
  return false, ffi.string(native.kiwi_surface_last_error())
end

function Window:open_uri(uri)
  assert(type(uri) == "string" and #uri > 0 and not uri:find("\0", 1, true), "URI opener needs a non-empty NUL-free URI")
  if native.kiwi_open_uri(uri) ~= 0 then return false, "platform-error" end
  return true
end

function Window:open_text_file(path)
  assert(type(path) == "string" and #path > 0 and not path:find("\0", 1, true), "text-file opener needs a non-empty NUL-free path")
  if native.kiwi_open_text_file(path) ~= 0 then return false, "platform-error" end
  return true
end

function Window:take_shader_reload_request()
  local requested = self.shader_reload_requested
  self.shader_reload_requested = false
  return requested
end

function Window:set_title(title)
  glfw.lib.glfwSetWindowTitle(self.handle, title)
end

-- A tab titled by its folder shows only the folder's name. The window keeps the whole path.
function Window:set_tab_folder(lead, folder)
  native.kiwi_tab_folder_set(glfw.lib.glfwGetCocoaWindow(self.handle), lead or "", folder or "")
end

function Window.tab_names(folders)
  return ffi.string(native.kiwi_tab_names_test(table.concat(folders, "\n")))
end

-- Marks the window's tab with what its programs do, or takes the mark off without a kind.
-- Returns whether a tab bar is there to show it.
function Window:set_tab_status(kind, progress, text)
  return native.kiwi_tab_status_set(glfw.lib.glfwGetCocoaWindow(self.handle), kind or "", progress or -1, text or "") ~= 0
end

function Window:tab_status()
  local text = native.kiwi_tab_status_test(glfw.lib.glfwGetCocoaWindow(self.handle))
  return text ~= nil and ffi.string(text) or ""
end

-- Text beside the title that is not part of the tab's name.
function Window:set_subtitle(text)
  native.kiwi_cocoa_window_set_subtitle(self.handle, text)
end

-- Whether other windows hide this one entirely.
function Window:is_covered()
  return native.kiwi_cocoa_window_covered(self.handle) ~= 0
end

function Window:set_size(width, height)
  assert(type(width) == "number" and width >= 1 and width % 1 == 0, "window width must be a positive integer")
  assert(type(height) == "number" and height >= 1 and height % 1 == 0, "window height must be a positive integer")
  glfw.lib.glfwSetWindowSize(self.handle, width, height)
end

function Window:set_position(x, y)
  assert(type(x) == "number" and x % 1 == 0, "window x position must be an integer")
  assert(type(y) == "number" and y % 1 == 0, "window y position must be an integer")
  glfw.lib.glfwSetWindowPos(self.handle, x, y)
end

-- Moves to a saved position, or onto a display when that one is gone.
function Window:restore_position(x, y)
  return native.kiwi_cocoa_restore_position(self.handle, x, y) ~= 0
end

function Window:geometry()
  local x = ffi.new("int[1]")
  local y = ffi.new("int[1]")
  local width = ffi.new("int[1]")
  local height = ffi.new("int[1]")
  glfw.lib.glfwGetWindowPos(self.handle, x, y)
  glfw.lib.glfwGetWindowSize(self.handle, width, height)
  return { height = height[0], width = width[0], x = x[0], y = y[0] }
end

function Window:iconify()
  glfw.lib.glfwIconifyWindow(self.handle)
end

function Window:restore()
  glfw.lib.glfwRestoreWindow(self.handle)
end

function Window:drawable_size()
  local width = ffi.new("int[1]")
  local height = ffi.new("int[1]")
  glfw.lib.glfwGetFramebufferSize(self.handle, width, height)
  return width[0], height[0]
end

function Window:content_scale()
  local xscale = ffi.new("float[1]")
  local yscale = ffi.new("float[1]")
  glfw.lib.glfwGetWindowContentScale(self.handle, xscale, yscale)
  return xscale[0], yscale[0]
end

function Window:should_close()
  return glfw.lib.glfwWindowShouldClose(self.handle) ~= 0
end

function Window:request_close()
  glfw.lib.glfwSetWindowShouldClose(self.handle, 1)
end

local function flush_input_correlations(windows)
  for _, window in ipairs(windows) do
    if window.handle ~= nil then window.input_correlation:flush() end
  end
end

-- AppKit autoreleases closed windows. Without a pool per turn they would stay,
-- with their drawing memory, until Kiwi quits.
function Window.begin_turn() return ffi.C.objc_autoreleasePoolPush() end
function Window.end_turn(pool) ffi.C.objc_autoreleasePoolPop(pool) end

function Window.poll_events_for(windows)
  assert(type(windows) == "table", "event polling needs a window list")
  glfw.lib.glfwPollEvents()
  flush_input_correlations(windows)
end

function Window.wait_events_for(timeout, windows)
  assert(type(timeout) == "number" and timeout >= 0, "event wait timeout must be non-negative")
  assert(type(windows) == "table", "event waiting needs a window list")
  if timeout == 0 then glfw.lib.glfwPollEvents()
  elseif timeout == math.huge then native.kiwi_cocoa_wait(1e9)
  else native.kiwi_cocoa_wait(timeout) end
  flush_input_correlations(windows)
end

function Window:poll_events()
  Window.poll_events_for({ self })
end

function Window:wait_events(timeout)
  Window.wait_events_for(timeout, { self })
end

function Window:time()
  return glfw.lib.glfwGetTime()
end

-- The same time without a window, for records that outlive one.
function Window.clock()
  return glfw.lib.glfwGetTime()
end

function Window:watch_ptys(ptys)
  if self.pty_watch == nil then self.pty_watch = PtyWatch.new(native, native.kiwi_surface_create_pty_watch) end
  self.pty_watch:update(ptys)
end

function Window:watch_files(paths)
  if self.file_watch == nil then self.file_watch = require("kiwi.platform.file_watch").new(native, paths)
  else self.file_watch:update(paths) end
  return self.file_watch
end

local pasteboard = require("kiwi.platform.cocoa_clipboard").new(native)

function Window:clipboard_mime_types(primary)
  if primary then return nil, "ENOSYS" end
  return (self.cocoa_test_pasteboard or pasteboard):types()
end

function Window:clipboard_mime_revision(primary)
  if not primary then return (self.cocoa_test_pasteboard or pasteboard):revision() end
end

function Window:clipboard_mime_read(primary, mime, maximum)
  if primary then return nil, "ENOSYS" end
  local bytes, reason = (self.cocoa_test_pasteboard or pasteboard):read(mime, maximum)
  if not bytes then return nil, reason end
  -- The shared Kitty state machine also accepts asynchronously fulfilled GDK reads.
  return { poll = function() return bytes end, destroy = function() end }
end

function Window:clipboard_write_rich(text, html)
  return (self.cocoa_test_pasteboard or pasteboard):write({ { mime = "text/plain", bytes = text }, { mime = "text/html", bytes = html } })
end

function Window:clipboard_mime_write(primary, items)
  if primary then return nil, "ENOSYS" end
  return (self.cocoa_test_pasteboard or pasteboard):write(items)
end

pcall(ffi.cdef, [[
typedef int (*KiwiCocoaDropCallback)(void* userdata, int kind, double x, double y, int operations, const char* mimes);
int kiwi_cocoa_drop_install(void* window, KiwiCocoaDropCallback callback, void* userdata);
void kiwi_cocoa_drop_remove(void* window);
int kiwi_cocoa_drop_read(const char* mime, size_t maximum, KiwiCocoaPasteboardData* output);
]])
local drop_kinds = { "move", "drop", "leave" }
local drop_errors = { [0] = "ENOENT", [-1] = "EPERM", [-2] = "EFBIG", [-3] = "EIO", [-4] = "EINVAL" }

-- Report drags over the window: handler(kind, x, y, operations, mimes), with
-- kind "move", "drop" or "leave" and x, y in window points from the top
-- left. It returns 0 to refuse, 1 copy, 2 move, or nil to leave the drag to
-- the ordinary file-drop handler.
function Window:enable_drop_events(handler)
  assert(type(handler) == "function", "drop events need a handler")
  if self.callbacks.cocoa_drop then return true end
  self.callbacks.cocoa_drop = ffi.cast("KiwiCocoaDropCallback", function(_, kind, x, y, operations, mimes)
    local ok, result = pcall(handler, drop_kinds[kind], x, y, operations, mimes ~= nil and ffi.string(mimes) or "")
    if not ok then
      io.stderr:write("Kiwi drag and drop failed: ", tostring(result), "\n")
      return -1
    end
    return result == nil and -1 or result
  end)
  if native.kiwi_cocoa_drop_install(self.handle, self.callbacks.cocoa_drop, nil) == 1 then return true end
  self.callbacks.cocoa_drop:free()
  self.callbacks.cocoa_drop = nil
  return false
end

-- The dropped data for a MIME type; valid only while a "drop" is handled.
function Window:drop_read(mime, maximum)
  local data = ffi.new("KiwiCocoaPasteboardData[1]")
  local status = native.kiwi_cocoa_drop_read(mime, maximum, data)
  if status ~= 1 then return nil, drop_errors[status] or "EIO" end
  local bytes = ffi.string(data[0].bytes, tonumber(data[0].length))
  native.kiwi_cocoa_pasteboard_release(data)
  return bytes
end

function Window:cocoa_desktop_probe()
  local value = ffi.new("KiwiCocoaDesktopProbe[1]")
  if native.kiwi_cocoa_desktop_probe(self.handle, value) == 0 then return nil end
  local view = value[0]
  return { window_number = view.window_number, key = view.key ~= 0, active = view.active ~= 0,
    visible = view.visible ~= 0, terminal_responder = view.terminal_responder ~= 0,
    width = view.content_width, height = view.content_height, backing_width = view.backing_width,
    backing_height = view.backing_height, display_width = view.display_width, display_height = view.display_height,
    app_windows = view.app_windows, hidden_windows = view.hidden_windows,
    frame_width = view.frame_width, frame_height = view.frame_height, tab_bar_visible = view.tab_bar_visible ~= 0 }
end

function Window:cocoa_display_timing()
  local value = ffi.new("KiwiCocoaDisplayTiming[1]")
  if native.kiwi_cocoa_display_timing(self.handle, value) == 0 then return nil end
  local mode = value[0]
  return { display = mode.display, pixel_width = mode.pixel_width, pixel_height = mode.pixel_height,
    scale = mode.scale, mode_hz = mode.mode_hz, maximum_hz = mode.maximum_hz }
end

function Window:cocoa_palette_test_select(title, invoke)
  return native.kiwi_palette_test((invoke and "choose " or "probe ") .. title) ~= nil
end

function Window:cocoa_tab_test_reorder(index)
  return native.kiwi_cocoa_tab_test_reorder(self.handle, index) ~= 0
end

function Window:cocoa_chrome_test_input(kind, id, invoke, x, y)
  return native.kiwi_cocoa_chrome_test_input(self.handle, kind, id, invoke and 1 or 0, x or 0, y or 0) ~= 0
end

function Window:cocoa_enable_private_test_pasteboard()
  self.cocoa_test_pasteboard = require("kiwi.platform.cocoa_clipboard").private_for_test(native)
end

function Window:scrollers_stay_visible()
  return native.kiwi_cocoa_scrollers_stay_visible() ~= 0
end

local map_states = { succeeded = 0, unknown = 0, failed = 1, running = 2 }

function Window:sync_workspace_chrome(items, handler)
  if not self.callbacks.chrome then
    self.callbacks.chrome = ffi.cast("KiwiCocoaChromeAction", function(kind, id, action, x, y)
      local ok, result = pcall(self.chrome_handler, kind, id, action, x, y)
      if not ok then io.stderr:write("Kiwi Cocoa pane control failed: ", tostring(result), "\n") end
      return ok and result and 1 or 0
    end)
  end
  self.chrome_handler = handler
  local entries = #items > 0 and ffi.new("KiwiCocoaChromeItem[?]", #items) or nil
  local held = {} -- keeps each map's marks alive until the call returns
  for index, item in ipairs(items) do
    local entry = entries[index - 1]
    entry.kind, entry.id = item.kind, item.id
    entry.x, entry.y, entry.width, entry.height = item.x, item.y, item.width, item.height
    entry.value, entry.upper, entry.page, entry.label = item.value or 0, item.upper or 0, item.page or 0, item.label
    if item.marks then
      local marks = ffi.new("KiwiCocoaMapMark[?]", #item.marks)
      for at, mark in ipairs(item.marks) do
        local target = marks[at - 1]
        target.region, target.state, target.y, target.label = mark.region.id, map_states[mark.kind], mark.y, mark.label
      end
      held[#held + 1], entry.marks, entry.mark_count = marks, marks, #item.marks
    end
  end
  native.kiwi_cocoa_workspace_chrome(self.handle, entries, #items, self.callbacks.chrome)
end

-- In the order of the texts in surface_macos.m.
local clipboard_toasts = { copy = 1, paste = 2, copy_over_limit = 3, copy_failed = 4, paste_over_limit = 5, paste_failed = 6, paste_unavailable = 7,
  input_dropped = 8, fold_waits = 9, fold_none = 10, folded = 11, fold_opened = 12,
  pin_none = 13, pin_unknown = 14, pin_elsewhere = 15, pin_room = 16 }

function Window:clipboard_toast(kind)
  native.kiwi_cocoa_clipboard_toast(self.handle, clipboard_toasts[kind] or 0)
end

-- Until the mouse moves.
function Window:hide_pointer() native.kiwi_cocoa_hide_pointer() end

function Window:reduce_motion() return native.kiwi_cocoa_reduce_motion() ~= 0 end

function Window:cocoa_clipboard_toast_test_kind()
  return native.kiwi_cocoa_clipboard_toast_test_kind(self.handle)
end

local tools_actions = { "close", "insert", "run", "open-block", "copy-field", "copy-row", "save-template" }

function Window:show_command_tools(view, handler)
  self.tools_handler = handler
  if not self.callbacks.command_tools then
    self.callbacks.command_tools = ffi.cast("KiwiCocoaToolsAction", function(action, row, column, value, bytes)
      local ok, reason = pcall(self.tools_handler, tools_actions[tonumber(action)], tonumber(row), tonumber(column),
        value ~= nil and ffi.string(value, tonumber(bytes)) or nil)
      if not ok then io.stderr:write("Kiwi Cocoa command tools action failed: ", tostring(reason), "\n") end
    end)
  end
  if view.template then
    local fields = ffi.new("const char *[2]", { view.template.preview, view.template.path })
    return native.kiwi_cocoa_tools_show(self.handle, 4, fields, 2, self.callbacks.command_tools) ~= 0
  end
  local result = view.result
  local count = result and #result.columns or 0
  local columns = result and ffi.new("const char *[?]", count) or nil
  if columns then
    for index, title in ipairs(result.columns) do columns[index - 1] = title end
  end
  local kind = not result and 1 or result.region_ids and 2 or 3
  return native.kiwi_cocoa_tools_show(self.handle, kind, columns, count, self.callbacks.command_tools) ~= 0
end

function Window:update_command_tools(result, offset)
  local total, width = #result.rows, #result.columns
  local cells = total > offset and ffi.new("const char *[?]", (total - offset) * width) or nil
  for row = offset + 1, total do
    for column = 1, width do
      cells[(row - offset - 1) * width + column - 1] = result.rows[row][column]
    end
  end
  native.kiwi_cocoa_tools_rows(self.handle, cells, total - offset,
    result.finished and 1 or 0, result.truncated and 1 or 0)
end

function Window:command_tools_status(message)
  native.kiwi_cocoa_tools_status(self.handle, message)
end

function Window:close_command_tools()
  native.kiwi_cocoa_tools_close(self.handle)
  self.tools_handler = nil
end

function Window:cocoa_tools_test_input(operation, payload)
  return native.kiwi_cocoa_tools_test_input(self.handle, operation, payload or "") ~= 0
end

local output_actions = {
  "query", "previous", "next", "filter", "copy", "escape", "close", "page-up", "page-down", "edit",
}

function Window:place_output_bar(x, y, width, height, handler, scrollback)
  self.output_bar_handler = handler
  if self.callbacks.output_bar == nil then
    self.callbacks.output_bar = ffi.cast("KiwiCocoaOutputAction", function(action, query, bytes)
      local name = output_actions[tonumber(action)]
      local ok, reason = pcall(self.output_bar_handler, name, query ~= nil and ffi.string(query, tonumber(bytes)) or nil)
      if not ok then io.stderr:write("Kiwi Cocoa Find action failed: ", tostring(reason), "\n") end
    end)
  end
  return native.kiwi_cocoa_output_bar_place(self.handle, x, y, width, height,
    scrollback and 1 or 0, self.callbacks.output_bar)
end

function Window:update_output_bar(command, query, status, filter)
  native.kiwi_cocoa_output_bar_update(self.handle, command, query, status, filter and 1 or 0)
end

function Window:output_bar_height()
  return native.kiwi_cocoa_output_bar_height(self.handle)
end

function Window:focus_output_bar(entry)
  native.kiwi_cocoa_output_bar_focus(self.handle, entry and 1 or 0)
end

function Window:cocoa_output_bar_input_smoke(verb, value)
  return native.kiwi_cocoa_output_bar_input_smoke(self.handle, verb, value or "") ~= 0
end

function Window:terminal_has_keyboard() return native.kiwi_cocoa_terminal_has_keyboard(self.handle) ~= 0 end

function Window:output_bar_has_focus()
  return native.kiwi_cocoa_output_bar_has_focus(self.handle) ~= 0
end

function Window:hide_output_bar()
  native.kiwi_cocoa_output_bar_hide(self.handle)
  self.output_bar_handler = nil
end

function Window:destroy()
  if self.callbacks.pane_drag then self:disable_pane_drag() end
  if self.pty_watch then self.pty_watch:destroy(); self.pty_watch = nil end
  if self.file_watch then self.file_watch:destroy(); self.file_watch = nil end
  self.input_correlation:flush()
  self:set_attention(0)
  self:set_secure_input(false)
  if self.cocoa_text_input ~= nil then
    native.kiwi_cocoa_text_input_destroy(self.cocoa_text_input)
    self.cocoa_text_input = nil
    if self.callbacks.cocoa_preedit ~= nil then self.callbacks.cocoa_preedit:free(); self.callbacks.cocoa_preedit = nil end
    if self.callbacks.cocoa_commit ~= nil then self.callbacks.cocoa_commit:free(); self.callbacks.cocoa_commit = nil end
  end
  if self.handle ~= nil then
    if self.quick then native.kiwi_quick_release(self.quick); self.quick = nil end
    glfw.lib.glfwSetCursor(self.handle, nil)
    for shape, cursor in pairs(self.cursors) do
      glfw.lib.glfwDestroyCursor(cursor)
      self.cursors[shape] = nil
    end
    native.kiwi_cocoa_notification_remove_bridge(self.handle)
    native.kiwi_cocoa_progress_remove_bridge(self.handle)
    self:hide_output_bar()
    self:hide_rewind(false)
    native.kiwi_cocoa_workspace_chrome(self.handle, nil, 0, nil)
    self:clipboard_toast()
    self:close_command_tools()
    native.kiwi_palette_remove(glfw.lib.glfwGetCocoaWindow(self.handle))
    native.kiwi_cocoa_menu_remove(self.handle)
    -- A LuaJIT callback slot is a limited, process-wide resource, and it keeps
    -- its Lua closure alive until freed.
    if self.callbacks.cocoa_menu ~= nil then self.callbacks.cocoa_menu:free(); self.callbacks.cocoa_menu = nil end
    if self.callbacks.cocoa_drop ~= nil then
      native.kiwi_cocoa_drop_remove(self.handle)
      self.callbacks.cocoa_drop:free()
      self.callbacks.cocoa_drop = nil
    end
    self:disable_cocoa_automation()
    if self.cocoa_test_pasteboard then
      self.cocoa_test_pasteboard:close_private_test_board()
      self.cocoa_test_pasteboard = nil
    end
    glfw.lib.glfwDestroyWindow(self.handle)
    self.handle = nil
    live_windows = live_windows - 1
    assert(live_windows >= 0, "GLFW window lifetime underflow")
    if live_windows == 0 and not held then
      glfw.lib.glfwTerminate()
      initialized = false
    end
  end
  local callback_names = {}
  for name in pairs(self.callbacks) do callback_names[#callback_names + 1] = name end
  for _, name in ipairs(callback_names) do
    local callback = self.callbacks[name]
    if callback ~= nil then callback:free(); self.callbacks[name] = nil end
  end
end

function Window.live_count()
  return live_windows
end

-- Keep the application running while it has no window.
function Window.hold(wanted)
  held = wanted
  if not held and initialized and live_windows == 0 then glfw.lib.glfwTerminate(); initialized = false end
end

-- Make this new, hidden window the quick terminal's floating panel.
-- Call right before creating the quick terminal's window.
function Window.quick_expect()
  assert(native.kiwi_quick_expect() ~= 0, "macOS did not accept the quick terminal's window")
end

function Window:quick_prepare()
  local cocoa = glfw.lib.glfwGetCocoaWindow(self.handle)
  assert(native.kiwi_quick_prepare(cocoa) ~= 0, "macOS did not accept the quick terminal's window")
  self.quick, self.ordered_out, self.minimized = cocoa, true, true
end

function Window:quick_place(frame) native.kiwi_quick_place(self.quick, frame.x, frame.y, frame.width, frame.height) end
function Window:quick_allow_drawing(seconds) native.kiwi_quick_allow_drawing(seconds) end

function Window:quick_show(edge, duration)
  native.kiwi_quick_show(self.quick, edge, duration)
  apply_secure_input() -- it can have the keyboard while another app is active
end

function Window:quick_hide(edge, duration, restore)
  native.kiwi_quick_hide(self.quick, edge, duration, restore and 1 or 0)
  apply_secure_input()
end

-- Whether it is ordered in, and whether it or its sheet or palette has the keyboard.
function Window:quick_state()
  local state = native.kiwi_quick_state(self.quick)
  return state % 2 == 1, state >= 2
end

-- The usable frame of the screen with the pointer, in points with y going up.
function Window.quick_screen()
  local frame = ffi.new("double[4]")
  if native.kiwi_quick_screen(frame) == 0 then return nil, "no screen" end
  return { x = frame[0], y = frame[1], width = frame[2], height = frame[3] }
end

function Window.quick_seen_at() return native.kiwi_quick_seen_at() end
function Window.quick_idle_seconds() return native.kiwi_quick_idle_seconds() end
function Window.quick_take_quit() return native.kiwi_quick_take_quit() ~= 0 end
function Window.quick_take_press() return native.kiwi_quick_take_press() end

-- Listen for a key everywhere, or stop for nil. Returns 0, 1 when macOS uses it, or Carbon's error.
function Window.quick_set_key(key)
  if not key then return native.kiwi_quick_set_key(-1, 0) end
  local code, modifiers = require("kiwi.app.actions").chord_codes(key, glfw.constants)
  return native.kiwi_quick_set_key(glfw.lib.glfwGetKeyScancode(code), modifiers)
end

-- Joining windows by dragging, driven by kiwi.app.window_merge. One callback for the life of Kiwi.
local merge_ask, merge_handler
local merge_phases = { [0] = "offer", "drop", "joined" }
function Window.merge_configure(mode, handler)
  merge_handler = handler
  merge_ask = merge_ask or ffi.cast("KiwiMergeAsk", function(phase, source, target, x, y, flags, rect)
    local ok, result = pcall(merge_handler, merge_phases[phase], source, target, x, y, flags, rect)
    if ok then return result or 0 end
    io.stderr:write("Kiwi could not join two windows: ", tostring(result), "\n")
    return 0
  end)
  native.kiwi_merge_configure(mode, merge_ask)
end
function Window.merge_test(request, window, other)
  local function native_window(of) return of and glfw.lib.glfwGetCocoaWindow(of.handle) or nil end
  return ffi.string(native.kiwi_merge_test(request, native_window(window), native_window(other)))
end

-- The pane overview, driven by kiwi.app.overview.
local overview_pane, overview_events = ffi.new("int[2]"), { "pinch", "choose", "closed" }
function Window.overview_watch_pinch(wanted) native.kiwi_overview_watch_pinch(wanted and 1 or 0) end
function Window.overview_take()
  local event = native.kiwi_overview_take(overview_pane)
  return overview_events[event], overview_pane[0]
end
function Window.overview_begin(window, font) return native.kiwi_overview_begin(glfw.lib.glfwGetCocoaWindow(window.handle), font) ~= 0 end
function Window.overview_update(json) return native.kiwi_overview_update(ffi.cast("const uint8_t*", json), #json) ~= 0 end
function Window.overview_place(pane, window, x, y, width, height)
  native.kiwi_overview_place(pane, glfw.lib.glfwGetCocoaWindow(window.handle), x, y, width, height)
end
function Window.overview_screen(...) native.kiwi_overview_screen(...) end
function Window.overview_present(fingers) native.kiwi_overview_present(fingers and 1 or 0) end
function Window.overview_close(pane) native.kiwi_overview_close(pane) end
function Window.overview_test_pinch(amount, part) native.kiwi_overview_test_pinch(amount, part) end
-- Whether it is open, whether it has the keyboard, the selected pane and the panel's window number.
function Window.overview_state()
  local state = native.kiwi_overview_state(overview_pane, overview_pane + 1)
  return state % 2 == 1, state >= 2, overview_pane[0], overview_pane[1]
end

-- Peek's panel, driven by kiwi.app.peek.
function Window:peek_show(json, x, y, width, height, stays)
  native.kiwi_peek_show(glfw.lib.glfwGetCocoaWindow(self.handle), ffi.cast("const uint8_t*", json), #json, x, y, width, height, stays and 1 or 0)
end
function Window:peek_hide() native.kiwi_peek_hide() end
function Window:peek_visible()
  local number = native.kiwi_peek_visible()
  return number ~= 0, number
end
function Window:peek_ready(seconds) return native.kiwi_peek_ready(glfw.lib.glfwGetCocoaWindow(self.handle), seconds) ~= 0 end

local function text(value) if value ~= nil then return ffi.string(value) end end

-- Show the menu bar item with this JSON listing, or remove it for nil.
function Window.menu_bar_set(listing) assert(native.kiwi_menu_bar_set(listing) ~= 0, "the menu bar item rejected its listing") end
-- Show the notch panel with this JSON listing, or remove it for nil.
function Window.notch_set(listing) assert(native.kiwi_notch_set(listing) ~= 0, "the notch panel rejected its listing") end
function Window.notch_focus() return native.kiwi_notch_focus() ~= 0 end
-- The Mac's accessibility settings for the display. The checks can pretend others, and read what was said since.
function Window.reduce_transparency() return native.kiwi_display(1) ~= 0 end
function Window.never_activate() native.kiwi_never_activate() end -- for test programs
function Window.steady_cursor() return native.kiwi_display(4) ~= 0 end
function Window.display_watch() native.kiwi_display_watch() end
function Window.display_test(settings) return ffi.string(native.kiwi_display_test(settings)) end
-- To VoiceOver, once this topic's text has stopped changing.
function Window.say_soon(topic, words) native.kiwi_say_soon(topic, words) end
function Window.settings_show(listing, front) assert(native.kiwi_settings_show(listing, front and 1 or 0) ~= 0, "the Settings window rejected its listing") end
function Window.settings_open(path, reveal) if reveal then native.kiwi_settings_reveal(path) else native.kiwi_open_text_file(path) end end
function Window.palette_fill(entries, heading) return native.kiwi_palette_show(nil, Window.palette_listing(entries, heading), nil, nil) ~= 0 end
function Window.paste_review_test(request) return text(native.kiwi_paste_review_test(request)) end
function Window.palette_test(request) return text(native.kiwi_palette_test(request)) end
function Window.stats_show(listing, front) assert(native.kiwi_stats_show(listing, front and 1 or 0) ~= 0, "the Command Stats window rejected its listing") end
function Window.stats_take() return text(native.kiwi_stats_take()) end
function Window.stats_test(request) return text(native.kiwi_stats_test(request)) end
function Window.settings_take() return text(native.kiwi_settings_take()) end
function Window.settings_test(request) return text(native.kiwi_settings_test(request)) end
-- The kiwi in the corner, driven by kiwi.app.mascot. Places: 0 none, 1 over the panes, 2 the title bar.
function Window:mascot_place(place, x, y, side, mirrored, liveliness, sleep_after)
  native.kiwi_mascot_place(glfw.lib.glfwGetCocoaWindow(self.handle), place, x, y, side, mirrored and 1 or 0, liveliness, sleep_after)
end
function Window:mascot_show(shown) native.kiwi_mascot_show(glfw.lib.glfwGetCocoaWindow(self.handle), shown and 1 or 0) end
function Window:mascot_tell(resting, moment) native.kiwi_mascot_tell(glfw.lib.glfwGetCocoaWindow(self.handle), resting, moment or "") end
function Window:mascot_state(click) return text(native.kiwi_mascot_test(glfw.lib.glfwGetCocoaWindow(self.handle), click and 1 or 0)) end
function Window.mascot_notch(liveliness) native.kiwi_mascot_notch(liveliness or -1) end
function Window.notch_take() return text(native.kiwi_notch_take()) end
function Window.notch_test(request) return text(native.kiwi_notch_test(request)) end
function Window.menu_bar_take() return text(native.kiwi_menu_bar_take()) end
function Window.menu_bar_test(request) return text(native.kiwi_menu_bar_test(request)) end
-- The Lua script's menus in the main menu: a JSON array, and the action of each item that was chosen.
function Window.menu_shortcuts() return Window.menu_keys end
function Window.script_menu_set(menus) assert(native.kiwi_script_menu_set(menus) ~= 0, "the main menu rejected the script's menus") end
function Window.script_menu_take() return text(native.kiwi_script_menu_take()) end
function Window.script_menu_test(request) return text(native.kiwi_script_menu_test(request)) end
function Window.apple_script_listen(events) native.kiwi_apple_script_listen(events) end
function Window.apple_script_take() return text(native.kiwi_apple_script_take()) end
function Window.apple_script_reply(answer) native.kiwi_apple_script_reply(answer) end
function Window.apple_script_test(source) return text(native.kiwi_apple_script_test(source)) end
function Window.notification_take_answer() return text(native.kiwi_cocoa_notification_take_answer()) end
function Window.notification_answer_smoke(token, answer) native.kiwi_cocoa_notification_answer_smoke(token, answer) end
function Window.changes_start(id, directory, base) native.kiwi_changes_start(id, directory, base) end
function Window.changes_take() return text(native.kiwi_changes_take()) end
function Window.changes_finish() native.kiwi_changes_finish() end
function Window.keep_awake(on) native.kiwi_keep_awake(on and 1 or 0) end
function Window.timeline_show(listing, front) assert(native.kiwi_timeline_show(listing, front and 1 or 0) ~= 0, "the timeline rejected its listing") end
function Window.timeline_close() native.kiwi_timeline_close() end
function Window.timeline_take() return text(native.kiwi_timeline_take()) end
function Window.inbox_set(listing) assert(native.kiwi_inbox_set(listing) ~= 0, "the inbox rejected its listing") end
function Window.inbox_found(results) assert(native.kiwi_inbox_found(results) ~= 0, "the inbox rejected what was found") end
function Window.inbox_take() return text(native.kiwi_inbox_take()) end
function Window:inbox_place(width) native.kiwi_inbox_place(glfw.lib.glfwGetCocoaWindow(self.handle), width) end
function Window:inbox_focus(part) native.kiwi_inbox_focus(glfw.lib.glfwGetCocoaWindow(self.handle), part) end
function Window:inbox_has_focus() return native.kiwi_inbox_has_focus(glfw.lib.glfwGetCocoaWindow(self.handle)) ~= 0 end
function Window:inbox_test(request) return text(native.kiwi_inbox_test(glfw.lib.glfwGetCocoaWindow(self.handle), request)) end
function Window:notes_place(width) native.kiwi_notes_place(glfw.lib.glfwGetCocoaWindow(self.handle), width) end
function Window:notes_show(place) assert(native.kiwi_notes_show(glfw.lib.glfwGetCocoaWindow(self.handle), place) ~= 0, "the notes rejected their place") end
function Window.notes_style(style) assert(native.kiwi_notes_style(style) ~= 0, "the notes rejected their style") end
function Window:notes_focus(wanted) native.kiwi_notes_focus(glfw.lib.glfwGetCocoaWindow(self.handle), wanted and 1 or 0) end
function Window:notes_has_focus() return native.kiwi_notes_has_focus(glfw.lib.glfwGetCocoaWindow(self.handle)) ~= 0 end
function Window:notes_insert() return native.kiwi_notes_insert(glfw.lib.glfwGetCocoaWindow(self.handle)) ~= 0 end
function Window:notes_say(words) native.kiwi_notes_say(glfw.lib.glfwGetCocoaWindow(self.handle), words) end
function Window.notes_add(path, words) return native.kiwi_notes_add(path, words) ~= 0 end
function Window.notes_text(path) return text(native.kiwi_notes_text(path)) end
function Window.notes_take() return text(native.kiwi_notes_take()) end
function Window.notes_finish() native.kiwi_notes_finish() end
function Window:notes_test(request) return text(native.kiwi_notes_test(glfw.lib.glfwGetCocoaWindow(self.handle), request)) end
function Window.compare_set(side, title, words) native.kiwi_compare_set(side, title, words, words and #words or 0) end
function Window.compare_clipboard(side) native.kiwi_compare_clipboard(side) end
function Window.compare_show(style, front) assert(native.kiwi_compare_show(style, front and 1 or 0) ~= 0, "the compare window rejected its style") end
function Window.compare_take() return text(native.kiwi_compare_take()) end
function Window.compare_test(request) return text(native.kiwi_compare_test(request)) end
function Window:notice(words) native.kiwi_cocoa_notice(self.handle, words) end
function Window.timeline_test(request) return text(native.kiwi_timeline_test(request)) end
function Window.notch_checked(shown) native.kiwi_cocoa_notch_checked(shown and 1 or 0) end
function Window.menu_bar_checked(shown) native.kiwi_cocoa_menu_bar_checked(shown and 1 or 0) end

function Window.project_begin(window, request) return native.kiwi_project_begin(glfw.lib.glfwGetCocoaWindow(window.handle), request) ~= 0 end
function Window.project_cancel(window) native.kiwi_project_cancel(glfw.lib.glfwGetCocoaWindow(window.handle)) end
function Window.project_take() return text(native.kiwi_project_take()) end
function Window.project_bookmark(path) return text(native.kiwi_project_bookmark(path)) end
function Window.project_resolve(bookmark) return text(native.kiwi_project_resolve(bookmark)) end
function Window.project_announce(path) native.kiwi_project_announce(path) end
function Window.project_listen() native.kiwi_project_listen() end
function Window.project_test(request) return text(native.kiwi_project_test(request)) end

-- Rewind's timeline, native/rewind.swift. Rectangles are in points from the window's top left.
local rewind_actions = { "scrub", "release", "play", "speed", "now", "step", "command", "scroll" }
local rewind_kinds = { failed = 1, running = 2 }

function Window.rewind_height(width) return tonumber(native.kiwi_rewind_height(width)) end

function Window:place_rewind(x, y, width, height, handler)
  self.rewind_handler = handler
  self.callbacks.rewind = self.callbacks.rewind or ffi.cast("KiwiRewindAction", function(action, value)
    local ok, reason = pcall(self.rewind_handler, rewind_actions[tonumber(action)], tonumber(value))
    if not ok then io.stderr:write("Kiwi rewind action failed: ", tostring(reason), "\n") end
  end)
  native.kiwi_rewind_place(glfw.lib.glfwGetCocoaWindow(self.handle), x, y, width, height, self.callbacks.rewind)
end

function Window:update_rewind(position, playing, speed, headline, detail)
  native.kiwi_rewind_update(glfw.lib.glfwGetCocoaWindow(self.handle), position, playing and 1 or 0, speed, headline, detail)
end

local function rewind_items(items)
  local count = #items
  local positions, kinds, labels = ffi.new("double[?]", count + 1), ffi.new("int32_t[?]", count + 1), ffi.new("const char*[?]", count + 1)
  for index, item in ipairs(items) do
    positions[index - 1], kinds[index - 1], labels[index - 1] = item.position, rewind_kinds[item.kind] or 0, item.label
  end
  return count, positions, kinds, labels
end

function Window:mark_rewind(marks)
  local count, positions, kinds, labels = rewind_items(marks)
  native.kiwi_rewind_marks(glfw.lib.glfwGetCocoaWindow(self.handle), count, positions, kinds, labels)
end

function Window:tick_rewind(ticks)
  local count, positions, _, labels = rewind_items(ticks)
  native.kiwi_rewind_ticks(glfw.lib.glfwGetCocoaWindow(self.handle), count, positions, labels)
end

function Window:hide_rewind(animated)
  native.kiwi_rewind_hide(glfw.lib.glfwGetCocoaWindow(self.handle), animated and 1 or 0)
end

-- AppKit can deliver a resize, focus or input event from inside almost any window
-- call. LuaJIT panics ("bad callback") if that reaches Lua from a compiled trace,
-- and a call can become hot long before it first does. Compile only plain reads.
local reads = { time = true, clock = true, should_close = true, is_active = true, drawable_size = true, content_scale = true, geometry = true }
for name, method in pairs(Window) do
  if type(method) == "function" and not reads[name] then require("jit").off(method, true) end
end

return Window
