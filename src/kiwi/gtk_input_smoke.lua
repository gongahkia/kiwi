local Window = require("kiwi.platform.gtk_window")
local glfw = require("kiwi.ffi.glfw").constants
local Keyboard = require("kiwi.input.keyboard")
local SelectionPointer = require("kiwi.input.selection_pointer")

local window
local ok, message = xpcall(function()
  window = Window.new(320, 200, "Kiwi GTK input smoke")
  local preedit
  local committed
  local correlated
  local variants
  local alternate_key_sequence
  window:set_input_handlers(function(codepoints, event)
    correlated = { codepoints = codepoints, event = event }
  end, function(key, action, modifiers, key_variants)
    if action == glfw.press and key_variants.base_key == string.byte("a") then
      variants = key_variants
      local encoded = Keyboard.key(key, action, modifiers, { keyboard_flags = 5 }, glfw, key_variants)
      alternate_key_sequence = encoded and encoded.bytes
    end
    if key == string.byte("A") and action == 1 then
      return { defer_text = true, handled = true }
    end
  end)
  assert(window:enable_text_input(function(text, cursor_begin, cursor_end)
    preedit = { cursor_begin = cursor_begin, cursor_end = cursor_end, text = text }
  end, function(text)
    committed = text
  end))
  assert(window:set_text_input_caret(12, 18, 9, 18))
  local injected, reason = window:text_input_inject_smoke()
  assert(injected, "GTK text-input smoke injection failed: " .. tostring(reason))
  assert(preedit and preedit.text == "é" and preedit.cursor_begin == 3 and preedit.cursor_end == 3,
    "GTK text-input preedit did not preserve UTF-8 byte offsets")
  assert(committed == "✓", "GTK text-input commit did not preserve Unicode text")
  injected, reason = window:key_text_inject_smoke()
  assert(injected, "GTK key/text smoke injection failed: " .. tostring(reason))
  assert(correlated and correlated.event.key == string.byte("A") and correlated.codepoints[1] == string.byte("a"),
    "GTK key/text correlation did not retain the deferred key and committed text")
  assert(window.keyboard_supported_flags == 0x1f,
    "GTK key capability probe did not qualify Kitty alternate-key reporting")
  injected, reason = window:key_variants_inject_smoke()
  assert(injected, "GTK key-variant smoke injection failed: " .. tostring(reason))
  assert(variants and variants.layout_key >= 0x20 and variants.shifted_key >= 0x20 and variants.base_key == string.byte("a"),
    "GTK key-variant bridge did not produce a Kitty flag-4 tuple")
  local expected_alternate_key_sequence = string.format("\27[%d:%d:%d;6u",
    variants.layout_key, variants.shifted_key, variants.base_key)
  assert(alternate_key_sequence == expected_alternate_key_sequence,
    "GTK key-variant bridge did not encode the active-layout Kitty flag-4 tuple")
  local control_key
  window.on_key = function(key, action, modifiers, key_variants)
    control_key = Keyboard.key(key, action, modifiers, {}, glfw, key_variants)
  end
  local event = require("ffi").new("KiwiGtkKeyEvent", {
    keyval = string.byte("c"), unicode_key = string.byte("c"),
    modifiers = glfw.mod_control, action = 1,
  })
  window.callbacks.key(nil, event)
  assert(control_key and control_key.bytes == "\3", "GTK lowercase key identity lost Ctrl-C")
  local pointer
  window.on_pointer = function(event) pointer = event end
  for gdk_button, shared_button in ipairs({ 0, 2, 1 }) do
    window.callbacks.pointer(nil, 2, 10, 20, 0, 0, gdk_button, 1, 3)
    assert(pointer.button == shared_button and pointer.modifiers == 3 and pointer.action == "press",
      "GTK pointer bridge swapped middle/right or lost modifiers")
  end
  local clicks, count = SelectionPointer.new()
  window.on_pointer = function(event)
    assert(type(event.time) == "number" and event.time > 0, "GTK button timestamp is missing")
    count = clicks:next_click(event)
  end
  window.callbacks.pointer(nil, 2, 10, 20, 0, 0, 1, 1, 0)
  assert(count == 1)
  window.callbacks.pointer(nil, 2, 10, 20, 0, 0, 1, 1, 0)
  assert(count == 2, "GTK button events did not form a double click")
end, debug.traceback)

if window then window:destroy() end
assert(ok, message)
print("GTK text, alternate-key, and pointer callback smoke passed.")
