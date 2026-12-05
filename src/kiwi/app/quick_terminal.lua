local ffi = require("ffi")

ffi.cdef[[
struct KiwiQuickTerminalError { unsigned int domain; int code; char *message; };
void *g_application_new(const char *application_id, int flags);
int g_application_register(void *application, void *cancellable, struct KiwiQuickTerminalError **error);
int g_application_get_is_remote(void *application);
void *g_application_get_dbus_connection(void *application);
const char *g_application_get_dbus_object_path(void *application);
void *g_simple_action_new(const char *name, const void *parameter_type);
const char *g_action_get_name(void *action);
void g_action_map_add_action(void *action_map, void *action);
unsigned int g_list_model_get_n_items(void *list);
void *g_list_model_get_item(void *list, unsigned int position);
unsigned long g_signal_connect_data(void *instance, const char *signal,
  void (*callback)(void *, void *, void *), void *data, void *destroy, int flags);
void *g_dbus_connection_call_sync(void *connection, const char *name, const char *path,
  const char *interface, const char *method, void *parameters, const void *reply_type,
  int flags, int timeout_milliseconds, void *cancellable, struct KiwiQuickTerminalError **error);
void *g_variant_new_parsed(const char *format, ...);
void g_variant_unref(void *value);
char *g_compute_checksum_for_string(int checksum_type, const char *text, long length);
char *g_canonicalize_filename(const char *filename, const char *relative_to);
void g_error_free(struct KiwiQuickTerminalError *error);
void g_free(void *pointer);
void g_object_unref(void *object);

void *gdk_display_get_default(void);
void *gdk_display_get_monitors(void *display);
const char *gdk_monitor_get_connector(void *monitor);
int gtk_layer_is_supported(void);
void gtk_layer_init_for_window(void *window);
void gtk_layer_set_namespace(void *window, const char *name);
void gtk_layer_set_anchor(void *window, int edge, int anchor);
void gtk_layer_set_keyboard_mode(void *window, int mode);
void gtk_layer_set_monitor(void *window, void *monitor);
]]

local QuickTerminal = {}
QuickTerminal.__index = QuickTerminal
local actions = { "toggle", "show", "hide", "quit" }

function QuickTerminal:perform(action)
  if self.quitting then return end
  if action == "quit" then
    self.quitting = true
  elseif action == "toggle" then
    self.visible = not self.visible
  else
    self.visible = action == "show"
  end
end

function QuickTerminal:sync(window)
  if self.quitting then window:request_close(); return end
  if self.applied_visible ~= self.visible then
    window:set_quick_visibility(self.visible)
    self.applied_visible = self.visible
  end
  return window:sync_quick_visibility()
end

function QuickTerminal:close()
  self.gobject.g_object_unref(self.application)
  self.activate:free()
  if self.setup then self.setup:free() end
end

-- GApplication elects one process per Wayland display and releases the name on exit.
-- Only show and toggle start a terminal when the name has no owner.
function QuickTerminal.open(action, monitor_name)
  if ffi.os ~= "Linux" then return nil, "the quick terminal requires Linux with GTK and Wayland" end
  local display, runtime = os.getenv("WAYLAND_DISPLAY"), os.getenv("XDG_RUNTIME_DIR")
  if not display or display == "" or not runtime or runtime:sub(1, 1) ~= "/" then
    return nil, "the quick terminal requires a Wayland desktop session"
  end
  local gio = ffi.load("libgio-2.0.so.0")
  local glib = ffi.load("libglib-2.0.so.0")
  local gobject = ffi.load("libgobject-2.0.so.0")
  local display_path = glib.g_canonicalize_filename(display, runtime)
  local checksum = glib.g_compute_checksum_for_string(2, display_path, -1) -- G_CHECKSUM_SHA256
  local name = "org.gongahkia.kiwi.QuickTerminal.d" .. ffi.string(checksum)
  glib.g_free(checksum)
  glib.g_free(display_path)

  local self = setmetatable({
    application = gio.g_application_new(name, 0), gobject = gobject,
    visible = true, applied_visible = true,
  }, QuickTerminal)
  self.activate = ffi.cast("void(*)(void *, void *, void *)", function(source)
    self:perform(ffi.string(gio.g_action_get_name(source)))
  end)
  for _, command in ipairs(actions) do
    local simple = gio.g_simple_action_new(command, nil)
    gobject.g_signal_connect_data(simple, "activate", self.activate, nil, nil, 0)
    gio.g_action_map_add_action(self.application, simple)
    gobject.g_object_unref(simple)
  end

  local error_ptr = ffi.new("struct KiwiQuickTerminalError *[1]")
  local function failure(fallback)
    local message = error_ptr[0] ~= nil and ffi.string(error_ptr[0].message) or fallback
    if error_ptr[0] ~= nil then glib.g_error_free(error_ptr[0]) end
    self:close()
    return nil, message
  end
  if gio.g_application_register(self.application, nil, error_ptr) == 0 then
    return failure("could not register the quick terminal")
  end
  local bus = gio.g_application_get_dbus_connection(self.application)
  if bus == nil then return failure("the quick terminal requires a session D-Bus connection") end
  if gio.g_application_get_is_remote(self.application) ~= 0 then
    local parameters = glib.g_variant_new_parsed(("('%s', @av [], @a{sv} {})"):format(action))
    local reply = gio.g_dbus_connection_call_sync(bus, name,
      gio.g_application_get_dbus_object_path(self.application), "org.freedesktop.Application",
      "ActivateAction", parameters, nil, 1, 5000, nil, error_ptr)
    if reply == nil then return failure("the quick terminal did not acknowledge the request") end
    glib.g_variant_unref(reply)
    self:close()
    return true
  end
  if action == "hide" or action == "quit" then
    self:close()
    return true
  end
  -- GTK4 Layer Shell must interpose Wayland calls before GTK or the GPU backend loads.
  local loaded, layer_shell = pcall(ffi.load, "libgtk4-layer-shell.so.0", true)
  if not loaded then return failure("install GTK4 Layer Shell to use the quick terminal") end
  local gtk = monitor_name and ffi.load("libgtk-4.so.1")
  self.setup = ffi.cast("int(*)(void *)", function(window)
    if layer_shell.gtk_layer_is_supported() == 0 then return 0 end
    local selected
    if monitor_name then
      local monitors = gtk.gdk_display_get_monitors(gtk.gdk_display_get_default())
      for index = 0, gio.g_list_model_get_n_items(monitors) - 1 do
        local monitor = gio.g_list_model_get_item(monitors, index)
        local connector = gtk.gdk_monitor_get_connector(monitor)
        if connector ~= nil and ffi.string(connector) == monitor_name then selected = monitor; break end
        gobject.g_object_unref(monitor)
      end
      if not selected then return -1 end
    end
    layer_shell.gtk_layer_init_for_window(window)
    if selected then
      layer_shell.gtk_layer_set_monitor(window, selected)
      gobject.g_object_unref(selected)
    end
    layer_shell.gtk_layer_set_namespace(window, "kiwi-quick-terminal")
    -- Stable GTK4 Layer Shell ABI values for left, right, top and exclusive keyboard focus.
    for edge = 0, 2 do layer_shell.gtk_layer_set_anchor(window, edge, 1) end
    layer_shell.gtk_layer_set_keyboard_mode(window, 1)
    return 1
  end)
  return self
end

return QuickTerminal
