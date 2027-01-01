-- The macOS host: GLFW windows with AppKit chrome. Window construction and the
-- process-wide event queue stay out of the terminal controller.
local Window = require("kiwi.platform.window")
local glfw = require("kiwi.ffi.glfw").constants

local Host = {
  keymap = glfw,
  keyboard_supported_flags = 0x1f,
  native_tabs = true,
  platform = "OSX",
}

function Host.new(geometry, title, options, hidden)
  options = options or {}
  if options.quick_terminal then Window.quick_expect() end
  return Window.new(
    geometry and geometry.width or 1600,
    geometry and geometry.height or 960,
    title,
    { release_mode = options.release_mode, visible = not hidden, decorated = not options.quick_terminal }
  )
end

function Host.await_events(application, window, timeout)
  return application:await_events(window, timeout)
end

function Host.has_transparent_framebuffer(window)
  return window:has_transparent_framebuffer()
end

function Host.create_surface(instance, window)
  return require("kiwi.ffi.wgpu").surface.kiwi_surface_from_glfw(instance, window.handle)
end

-- Keep a closed window's Metal layer for the next window; see
-- kiwi_surface_take_layer and Context's spare surfaces.
function Host.take_layer(window)
  local layer = require("kiwi.ffi.wgpu").surface.kiwi_surface_take_layer(window.handle)
  if layer == nil then return nil end
  return layer
end

function Host.adopt_layer(window, layer)
  return require("kiwi.ffi.wgpu").surface.kiwi_surface_adopt_layer(window.handle, layer) ~= 0
end

function Host.flush_layer(window, clear)
  return require("kiwi.ffi.wgpu").surface.kiwi_surface_flush_layer(window.handle, clear and 1 or 0) ~= 0
end

function Host.release_layer(layer)
  require("kiwi.ffi.wgpu").surface.kiwi_surface_release_layer(layer)
end

function Host.set_drawable_size(window, width, height)
  return require("kiwi.ffi.wgpu").surface.kiwi_surface_set_drawable_size(window.handle, width, height) ~= 0
end

function Host.surface_error()
  return require("ffi").string(require("kiwi.ffi.wgpu").surface.kiwi_surface_last_error())
end

function Host.present_window(window, options, native_tabs)
  if options.quick_terminal then return true end -- shown on request
  local source = options.host_tab_source_id and options.application:controller(options.host_tab_source_id)
  return window:cocoa_present(source and source.window, native_tabs)
end

function Host.enable_text_input(window, on_preedit, on_commit)
  return window:enable_cocoa_text_input(on_preedit, on_commit)
end

function Host.set_text_input_caret(window, x, y, width, height)
  return window:set_cocoa_text_input_caret(x, y, width, height)
end

function Host.accessibility_new(window)
  return require("kiwi.ffi.accessibility").new(window)
end

function Host.live_count()
  return Window.live_count()
end

function Host.system_appearance(window)
  return window:system_appearance()
end

function Host.open_text_file(window, path)
  return window:open_text_file(path)
end

function Host.set_pointer_shape(window, shape)
  return window:set_pointer_shape(shape)
end

function Host.configure_host_effects(window, configuration)
  assert(type(configuration) == "table", "Cocoa host effects need configuration")
  local notifications_enabled = configuration.osc9_notifications == "system"
    or configuration.notify_on_command_finish ~= "never"
    or configuration.notify_on_program_status ~= "never"
  if not notifications_enabled then return true end
  return window:cocoa_prepare_notifications()
end

function Host.take_notification_click(window)
  return window:cocoa_take_notification_click()
end

function Host.notify(window, title, body, question)
  return window:cocoa_notify(title, body, question)
end

function Host.set_progress(window, progress, state)
  return window:cocoa_set_progress(progress, state)
end

function Host.set_represented_directory(window, uri)
  return window:cocoa_set_represented_directory(uri)
end

function Host.represented_directory_matches(window, path)
  return window:cocoa_represented_directory_matches(path)
end

function Host.select_window_tab(window, index)
  return window:cocoa_select_window_tab(index)
end

function Host.select_next_window_tab(window)
  return window:cocoa_select_next_window_tab()
end

function Host.select_previous_window_tab(window)
  return window:cocoa_select_previous_window_tab()
end

function Host.set_product_action_handler(window, handler)
  return window:enable_cocoa_menu(handler)
end

function Host.ring_bell(window, audible, seen)
  return window:ring_cocoa_bell(audible, seen)
end

function Host.set_secure_input(window, reading_secret)
  return window:set_secure_input(reading_secret)
end

function Host.toggle_secure_input(window)
  window:toggle_secure_input()
end

function Host.set_appearance(window, appearance) window:set_appearance(appearance) end

function Host.set_option_as_alt(window, value)
  window:set_option_as_alt(value)
end

function Host.set_attention(window, count)
  window:set_attention(count)
end

function Host.show_context_menu(window, items)
  return window:show_cocoa_context_menu(items)
end

function Host.set_menu_shortcuts(window, actions)
  return window:set_cocoa_menu_shortcuts(actions:menu_shortcuts())
end

function Host.invoke_product_action_smoke(window, action)
  return window:cocoa_menu_invoke_smoke(action)
end

function Host.invoke_toolbar_action_smoke(window, action)
  return window:cocoa_toolbar_invoke_smoke(action)
end

function Host.set_automation_action_handler(window, handler)
  return window:enable_cocoa_automation(handler)
end

function Host.remove_automation_action_handler(window)
  return window:disable_cocoa_automation()
end

function Host.invoke_automation_action_smoke(window, action)
  return window:cocoa_automation_invoke_smoke(action)
end

function Host.show_command_palette(window, entries, handler, heading)
  return window:show_cocoa_command_palette(entries, handler, heading)
end

function Host.invoke_command_palette_smoke(window)
  return window:cocoa_command_palette_invoke_smoke()
end

function Host.run(options, title, controller)
  assert(type(controller) == "function", "GLFW host needs a controller")
  local window = Host.new(options.geometry, title, options, true)
  if options.quick_terminal then
    local ready, reason = pcall(function()
      window:quick_prepare()
      window:quick_place(options.geometry)
    end)
    if not ready then window:destroy(); error(reason, 0) end
  else window:cocoa_prepare_window() end
  return controller(window, Host, options)
end

return Host
