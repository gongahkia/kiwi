local Assert = require("tests.assert")
local glfw = require("kiwi.ffi.glfw").constants
local Keyboard = require("kiwi.input.keyboard")

return {
  keyboard_application_escape_is_unambiguous_and_defers_to_kitty = function()
    Assert.equal(Keyboard.key(glfw.key_escape, glfw.press, 0, { application_escape = true }, glfw).bytes, "\27O[")
    Assert.equal(Keyboard.key(glfw.key_escape, glfw.press, 0, {}, glfw).bytes, "\27")
    Assert.equal(Keyboard.key(glfw.key_escape, glfw.release, 0, { application_escape = true }, glfw), nil)
    Assert.equal(Keyboard.key(glfw.key_escape, glfw.press, 0, { application_escape = true, keyboard_flags = 1 }, glfw).bytes, "\27[27u")
  end,
  keyboard_encodes_text_and_terminal_control_keys = function()
    Assert.equal(Keyboard.text(0x20ac), "€")
    Assert.equal(Keyboard.key(glfw.key_enter, glfw.press, 0, {}, glfw).bytes, "\r")
    Assert.equal(Keyboard.key(glfw.key_backspace, glfw.press, 0, {}, glfw).bytes, "\127")
    Assert.equal(Keyboard.key(glfw.key_backspace, glfw.press, 0, { backarrow = true }, glfw).bytes, "\b")
    Assert.equal(Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control, {}, glfw).bytes, "\003")
  end,
  keyboard_sends_option_as_alt_only_when_the_key_was_typed_as_alt = function()
    local alt, control, shift = glfw.mod_alt, glfw.mod_control, glfw.mod_shift
    local function bytes(key, modifiers, modes, variants)
      variants = variants or {}
      variants.option_as_alt = true
      local result = Keyboard.key(key, glfw.press, modifiers, modes or {}, glfw, variants)
      return result and result.bytes, result and result.suppress_text
    end
    local text, suppressed = bytes(string.byte("B"), alt)
    Assert.equal(text, "\27b")
    Assert.truthy(suppressed)
    Assert.equal(bytes(string.byte("B"), alt + shift), "\27B")
    Assert.equal(bytes(string.byte("."), alt, {}, { layout_key = 46, shifted_key = 62 }), "\27.")
    Assert.equal(bytes(string.byte("."), alt + shift, {}, { layout_key = 46, shifted_key = 62 }), "\27>")
    Assert.equal(bytes(string.byte("3"), alt), "\0273")
    Assert.equal(bytes(string.byte("Q"), alt, {}, { layout_key = 97, shifted_key = 65 }), "\27a") -- the layout's letter
    Assert.equal(bytes(string.byte("F"), alt + control), "\27\6")
    Assert.equal(bytes(glfw.key_backspace, alt), "\27\127")
    Assert.equal(bytes(glfw.key_enter, alt), "\27\r")
    Assert.equal(bytes(glfw.key_left, alt, { application_cursor = true }), "\27b")
    Assert.equal(bytes(glfw.key_up, alt), "\27[1;3A")
    Assert.equal(bytes(string.byte("A"), alt, { keyboard_flags = 1 }), "\27[97;3u")
    Assert.equal(bytes(string.byte("A"), alt, { modify_other_keys = 1 }), "\27[27;3;97~")
    local all = { keyboard_flags = 24 }
    Assert.equal(Keyboard.should_defer_text(string.byte("A"), glfw.press, alt, all, glfw, { option_as_alt = true }), false)
    Assert.equal(bytes(string.byte("A"), alt, all), "\27[97;3u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, alt, {}, glfw), nil)
    Assert.equal(Keyboard.key(glfw.key_backspace, glfw.press, alt, {}, glfw).bytes, "\127")
  end,
  keyboard_sends_function_and_modified_keys_to_ordinary_programs = function()
    local alt, control, shift, super = glfw.mod_alt, glfw.mod_control, glfw.mod_shift, glfw.mod_super
    local function bytes(key, modifiers, modes)
      local result = Keyboard.key(key, glfw.press, modifiers, modes or {}, glfw)
      return result and result.bytes
    end
    for key, expected in pairs({ [glfw.key_f1] = "\27OP", [glfw.key_f4] = "\27OS", [glfw.key_f5] = "\27[15~", [glfw.key_f6] = "\27[17~", [glfw.key_f12] = "\27[24~" }) do
      Assert.equal(bytes(key, 0), expected)
      Assert.equal(bytes(key, super), nil)
    end
    Assert.equal(bytes(glfw.key_f1, shift), "\27[1;2P")
    Assert.equal(bytes(glfw.key_f5, control), "\27[15;5~")
    Assert.equal(bytes(glfw.key_tab, shift), "\27[Z")
    Assert.equal(bytes(glfw.key_tab, 0), "\t")
    Assert.equal(bytes(glfw.key_left, control), "\27[1;5D")
    Assert.equal(bytes(glfw.key_right, control + shift, { application_cursor = true }), "\27[1;6C")
    Assert.equal(bytes(glfw.key_left, alt), "\27b")
    Assert.equal(bytes(glfw.key_right, alt), "\27f")
    Assert.equal(bytes(glfw.key_home, shift), "\27[1;2H")
    Assert.equal(bytes(261, control), "\27[3;5~")
    Assert.equal(bytes(glfw.key_page_up, control), "\27[5;5~")
    Assert.equal(Keyboard.key(glfw.key_page_up, glfw.press, shift, {}, glfw).local_action, "scroll_up")
    Assert.equal(bytes(glfw.key_up, 0, { application_cursor = true }), "\27OA")
    Assert.equal(bytes(glfw.key_up, super), "\27[A")
  end,
  keyboard_encodes_xterm_modify_other_keys_without_duplicate_text = function()
    local level_one = { modify_other_keys = 1 }
    local level_two = { modify_other_keys = 2 }
    local level_three = { modify_other_keys = 3 }
    local alt = Keyboard.key(string.byte("A"), glfw.press, glfw.mod_alt, level_one, glfw)
    Assert.equal(alt.bytes, "\27[27;3;97~")
    Assert.truthy(alt.suppress_text)
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_shift, level_one, glfw), nil)
    local control = Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control, level_two, glfw)
    Assert.equal(control.bytes, "\27[27;5;99~")
    Assert.truthy(control.suppress_text)
    local plain = Keyboard.key(string.byte("A"), glfw.press, 0, level_three, glfw)
    Assert.equal(plain.bytes, "\27[27;1;97~")
    Assert.truthy(plain.suppress_text)
  end,
  keyboard_tracks_normal_and_application_cursor_modes = function()
    Assert.equal(Keyboard.key(glfw.key_up, glfw.press, 0, { application_cursor = false }, glfw).bytes, "\27[A")
    Assert.equal(Keyboard.key(glfw.key_up, glfw.press, 0, { application_cursor = true }, glfw).bytes, "\27OA")
    Assert.equal(Keyboard.key(glfw.key_page_up, glfw.press, glfw.mod_shift, {}, glfw).local_action, "scroll_up")
  end,
  keyboard_encodes_numeric_and_application_keypads = function()
    Assert.equal(Keyboard.key(glfw.key_kp_1, glfw.press, 0, {}, glfw).bytes, "1")
    Assert.equal(Keyboard.key(glfw.key_kp_decimal, glfw.press, 0, {}, glfw).bytes, ".")
    Assert.equal(Keyboard.key(glfw.key_kp_enter, glfw.press, 0, { application_keypad = true }, glfw).bytes, "\27OM")
    local one = Keyboard.key(glfw.key_kp_1, glfw.press, 0, { application_keypad = true }, glfw)
    Assert.equal(one.bytes, "\27Oq")
    Assert.truthy(one.suppress_text)
    Assert.equal(Keyboard.key(glfw.key_kp_1, glfw.release, 0, { application_keypad = true }, glfw), nil)
    Assert.equal(Keyboard.key(glfw.key_kp_1, glfw.press, 0, { application_keypad = true, keyboard_flags = 8 }, glfw), nil)
  end,
  keyboard_reserves_control_shift_clipboard_actions = function()
    local copy = Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control + glfw.mod_shift, { keyboard_flags = 1 }, glfw)
    Assert.equal(copy.local_action, "copy")
    Assert.truthy(copy.suppress_text)
    local paste = Keyboard.key(string.byte("V"), glfw.press, glfw.mod_control + glfw.mod_shift, { keyboard_flags = 1 }, glfw)
    Assert.equal(paste.local_action, "paste")
    Assert.equal(Keyboard.key(string.byte("F"), glfw.press, glfw.mod_control + glfw.mod_shift, { keyboard_flags = 1 }, glfw).local_action, "search_begin")
    Assert.equal(Keyboard.key(string.byte("G"), glfw.press, glfw.mod_control + glfw.mod_shift, {}, glfw).local_action, "search_next")
    Assert.equal(Keyboard.key(string.byte("R"), glfw.press, glfw.mod_control + glfw.mod_shift, {}, glfw).local_action, "search_previous")
    Assert.equal(Keyboard.key(string.byte("O"), glfw.press, glfw.mod_control + glfw.mod_shift, {}, glfw).local_action, "open_hyperlink")
    Assert.truthy(Keyboard.key(string.byte("V"), glfw.repeat_action, glfw.mod_control + glfw.mod_shift, {}, glfw).suppress_text)
  end,
  keyboard_reserves_control_alt_command_region_navigation = function()
    local previous = Keyboard.key(string.byte("P"), glfw.press, glfw.mod_control + glfw.mod_alt, { keyboard_flags = 1 }, glfw)
    Assert.equal(previous.local_action, "region_previous_prompt")
    Assert.truthy(previous.suppress_text)
    Assert.equal(Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control + glfw.mod_alt + glfw.mod_shift, {}, glfw).local_action, "region_next_command")
    Assert.equal(Keyboard.key(string.byte("O"), glfw.repeat_action, glfw.mod_control + glfw.mod_alt, {}, glfw).local_action, "region_previous_output")
  end,
  keyboard_encodes_the_kitty_disambiguation_subset = function()
    local modes = { keyboard_flags = 1 }
    local control_c = Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control, modes, glfw)
    Assert.equal(control_c.bytes, "\27[99;5u")
    Assert.truthy(control_c.suppress_text)
    local alt_shift_a = Keyboard.key(string.byte("A"), glfw.press, glfw.mod_alt + glfw.mod_shift, modes, glfw)
    Assert.equal(alt_shift_a.bytes, "\27[97;4u")
    Assert.truthy(alt_shift_a.suppress_text)
    Assert.equal(Keyboard.key(glfw.key_escape, glfw.press, 0, modes, glfw).bytes, "\27[27u")
    Assert.equal(Keyboard.key(glfw.key_up, glfw.press, glfw.mod_shift, modes, glfw).bytes, "\27[1;2A")
    Assert.equal(Keyboard.key(glfw.key_f6, glfw.press, glfw.mod_control, modes, glfw).bytes, "\27[17;5~")
    Assert.equal(Keyboard.key(glfw.key_up, glfw.release, glfw.mod_shift, modes, glfw), nil)
  end,
  keyboard_reports_kitty_event_types_for_non_text_keys = function()
    local modes = { keyboard_flags = 2 }
    Assert.equal(Keyboard.key(glfw.key_up, glfw.press, 0, modes, glfw).bytes, "\27[1;1:1A")
    Assert.equal(Keyboard.key(glfw.key_up, glfw.repeat_action, 0, modes, glfw).bytes, "\27[1;1:2A")
    Assert.equal(Keyboard.key(glfw.key_up, glfw.release, 0, modes, glfw).bytes, "\27[1;1:3A")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.release, 0, modes, glfw), nil)
  end,
  keyboard_reports_all_kitty_keys_as_escape_codes = function()
    local modes = { keyboard_flags = 8 }
    local letter = Keyboard.key(string.byte("A"), glfw.press, 0, modes, glfw)
    Assert.equal(letter.bytes, "\27[97u")
    Assert.truthy(letter.suppress_text)
    Assert.equal(Keyboard.text(string.byte("a"), modes), nil)
    Assert.equal(Keyboard.key(glfw.key_enter, glfw.press, 0, modes, glfw).bytes, "\27[13u")
    Assert.equal(Keyboard.key(string.byte("C"), glfw.press, glfw.mod_control + glfw.mod_shift, modes, glfw).bytes, "\27[99;6u")
    local event_modes = { keyboard_flags = 10 }
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, 0, event_modes, glfw).bytes, "\27[97;1:1u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.release, 0, event_modes, glfw).bytes, "\27[97;1:3u")
  end,
  keyboard_reports_kitty_associated_text_only_with_all_key_reporting = function()
    local modes = { keyboard_flags = 24 }
    local key = Keyboard.key(string.byte("A"), glfw.press, glfw.mod_shift, modes, glfw, { associated_text = { string.byte("A") } })
    Assert.equal(key.bytes, "\27[97;2;65u")
    Assert.equal(Keyboard.text_sequence({ 0x00e5 }, modes), "\27[0;;229u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_shift, { keyboard_flags = 16 }, glfw, { associated_text = { string.byte("A") } }), nil)
  end,
  keyboard_reports_kitty_alternate_key_variants_only_when_negotiated = function()
    local variants = { layout_key = string.byte("q"), shifted_key = string.byte("Q"), base_key = string.byte("a") }
    local modes = { keyboard_flags = 5 }
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_control, modes, glfw, variants).bytes, "\27[113::97;5u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_control + glfw.mod_shift, modes, glfw, variants).bytes, "\27[113:81:97;6u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_shift, { keyboard_flags = 12 }, glfw, variants).bytes, "\27[113:81:97;2u")
    Assert.equal(Keyboard.key(string.byte("A"), glfw.press, glfw.mod_control, { keyboard_flags = 1 }, glfw, variants).bytes, "\27[113;5u")
  end,
  keyboard_reports_unicode_layout_and_pc101_variants = function()
    local variants = { layout_key = 0x0430, shifted_key = 0x0410, base_key = string.byte("a") }
    local modes = { keyboard_flags = 5 }
    Assert.equal(Keyboard.key(0x0430, glfw.press, glfw.mod_control, modes, glfw, variants).bytes, "\27[1072::97;5u")
    Assert.equal(Keyboard.key(0x0410, glfw.press, glfw.mod_control + glfw.mod_shift, modes, glfw, variants).bytes, "\27[1072:1040:97;6u")
    local all_keys = Keyboard.key(0x0430, glfw.press, 0, { keyboard_flags = 24 }, glfw, {
      associated_text = { 0x0430 }, layout_key = 0x0430,
    })
    Assert.equal(all_keys.bytes, "\27[1072;;1072u")
    Assert.truthy(all_keys.suppress_text)
    local colliding_scalar = Keyboard.key(glfw.key_f6, glfw.press, glfw.mod_control, modes, glfw, {
      unicode_key = 0x0127, layout_key = 0x0127, shifted_key = 0x0126, base_key = string.byte("h"),
    })
    Assert.equal(colliding_scalar.bytes, "\27[295::104;5u")
  end,
}
