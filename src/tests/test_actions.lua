local Assert = require("tests.assert")
local Actions = require("kiwi.app.actions")
local glfw = require("kiwi.ffi.glfw").constants

return {
  palette_shortcuts_reflect_current_platform_bindings_and_removed_defaults = function()
    local mac = Actions.new({}, glfw, "OSX")
    assert(mac:shortcut_labels()["new-tab"] == "⌘T")
    local custom = Actions.new({ "clear", "cmd+k>r=reload-config" }, glfw, "OSX")
    assert(custom:shortcut_labels()["reload-config"] == "⌘K  ›  R")
    assert(custom:shortcut_labels()["new-tab"] == nil)
    local entries = Actions.palette_entries({}, mac:shortcut_labels())
    assert(entries[1].shortcut == "⌘T")
  end,
  menu_shortcuts_mirror_single_step_command_bindings = function()
    local mac = Actions.new({}, glfw, "OSX")
    local shortcuts = mac:menu_shortcuts()
    Assert.equal(shortcuts["new-tab"].key, "t")
    Assert.equal(shortcuts["new-tab"].modifiers, 8)
    Assert.equal(shortcuts["split-down"].key, "d")
    Assert.equal(shortcuts["split-down"].modifiers, 9)
    Assert.equal(shortcuts["open-configuration"].key, ",")
    Assert.equal(shortcuts["increase-font-size"].modifiers, 8)
    Assert.equal(shortcuts["next-tab"], nil)
    local custom = Actions.new({ "clear", "cmd+k>r=reload-config", "cmd+alt+t=new-tab" }, glfw, "OSX")
    shortcuts = custom:menu_shortcuts()
    Assert.equal(shortcuts["new-tab"].key, "t")
    Assert.equal(shortcuts["new-tab"].modifiers, 12)
    Assert.equal(shortcuts["reload-config"], nil)
    Assert.equal(Actions.new({}, glfw, "Linux"):menu_shortcuts()["new-tab"], nil)
  end,
  product_shortcuts_cover_pane_geometry_and_native_macos_conventions = function()
    local linux = Actions.new({}, glfw, "Linux")
    Assert.equal(linux:lookup(glfw.key_insert, glfw.mod_shift), "paste-primary")
    Assert.equal(linux:lookup(glfw.key_insert, glfw.mod_shift + glfw.mod_control), "copy-primary")
    Assert.equal(linux:lookup(glfw.key_space, glfw.mod_control + glfw.mod_shift), "toggle-vi-mode")
    Assert.equal(linux:lookup(string.byte("U"), glfw.mod_control + glfw.mod_shift), "open-url-hints")
    Assert.equal(linux:lookup(string.byte("U"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), "copy-url-hints")
    Assert.equal(linux:lookup(glfw.key_left, glfw.mod_control + glfw.mod_alt), "focus-pane-left")
    Assert.equal(linux:lookup(glfw.key_up, glfw.mod_control + glfw.mod_alt + glfw.mod_shift), "resize-pane-up")
    Assert.equal(linux:lookup(glfw.key_tab, glfw.mod_control + glfw.mod_shift), "previous-tab")
    Assert.equal(linux:lookup(61, glfw.mod_control), "increase-font-size")
    Assert.equal(linux:lookup(45, glfw.mod_control), "decrease-font-size")
    Assert.equal(linux:lookup(string.byte("C"), glfw.mod_super), nil)
    local gtk = Actions.new({}, glfw, "GTK")
    Assert.equal(gtk:lookup(string.byte("U"), glfw.mod_control + glfw.mod_shift), nil)
    Assert.equal(gtk:lookup(string.byte("U"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), nil)
    Assert.equal(gtk:lookup(string.byte("U"), glfw.mod_control + glfw.mod_alt), "open-url-hints")
    Assert.equal(gtk:lookup(string.byte("Y"), glfw.mod_control + glfw.mod_alt), "copy-url-hints")
    local mac = Actions.new({}, glfw, "OSX")
    Assert.equal(mac:lookup(glfw.key_insert, glfw.mod_shift), nil)
    Assert.equal(mac:lookup(string.byte("C"), glfw.mod_super), "copy")
    Assert.equal(mac:lookup(string.byte("F"), glfw.mod_super), "search")
    Assert.equal(mac:lookup(string.byte("F"), glfw.mod_super + glfw.mod_alt), "search-regex")
    Assert.equal(linux:lookup(string.byte("F"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), "search-regex")
    Assert.equal(mac:lookup(glfw.key_enter, glfw.mod_super + glfw.mod_shift), "toggle-pane-zoom")
    Assert.equal(mac:lookup(44, glfw.mod_super), "open-configuration")
    Assert.equal(mac:lookup(string.byte("C"), glfw.mod_control), nil)
    mac = Actions.new({ Actions.parse("cmd+c=none", "test") }, glfw, "OSX")
    Assert.equal(mac:lookup(string.byte("C"), glfw.mod_super), nil)
  end,
  numbered_tabs_and_palette_follow_macos_defaults_and_user_overrides = function()
    local mac = Actions.new({}, glfw, "OSX")
    for index = 1, 9 do
      Assert.equal(mac:lookup(string.byte(tostring(index)), glfw.mod_super), "goto-tab-" .. index)
    end
    Assert.equal(mac:lookup(string.byte("0"), glfw.mod_super), "reset-font-size")
    Assert.equal(mac:lookup(string.byte("P"), glfw.mod_super + glfw.mod_shift), "command-palette")
    Assert.equal(mac:lookup(string.byte("P"), glfw.mod_control + glfw.mod_shift), "command-palette")
    local custom = Actions.new({ Actions.parse("cmd+1=none"), Actions.parse("cmd+shift+p=new-tab") }, glfw, "OSX")
    Assert.equal(custom:lookup(string.byte("1"), glfw.mod_super), nil)
    Assert.equal(custom:lookup(string.byte("P"), glfw.mod_super + glfw.mod_shift), "new-tab")
    local linux = Actions.new({ Actions.parse("alt+1=goto-tab-1") }, glfw, "Linux")
    Assert.equal(linux:lookup(string.byte("1"), glfw.mod_super), nil)
    Assert.equal(linux:lookup(string.byte("1"), glfw.mod_alt), "goto-tab-1")
  end,
  product_action_defaults_preserve_workspace_shortcuts = function()
    local actions = Actions.new({}, glfw)
    Assert.equal(actions:lookup(string.byte("T"), glfw.mod_control + glfw.mod_shift), "new-tab")
    Assert.equal(actions:lookup(glfw.key_enter, glfw.mod_control + glfw.mod_shift), "split-right")
    Assert.equal(actions:lookup(string.byte("P"), glfw.mod_control + glfw.mod_shift), "command-palette")
    Assert.equal(actions:lookup(string.byte("M"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), "move-session-select-window")
    Assert.equal(actions:lookup(string.byte("D"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), "duplicate-session-select-window")
    Assert.equal(actions:lookup(glfw.key_f6, 0), "reload-config")
  end,
  product_actions_replace_and_remove_exact_default_chords = function()
    local actions = Actions.new({
      Actions.parse("ctrl+shift+t = none", "test"),
      Actions.parse("ctrl+alt+t = new-tab", "test"),
      Actions.parse("ctrl+shift+alt+m = move-session-new-window", "test"),
    }, glfw)
    Assert.equal(actions:lookup(string.byte("T"), glfw.mod_control + glfw.mod_shift), nil)
    Assert.equal(actions:lookup(string.byte("T"), glfw.mod_control + glfw.mod_alt), "new-tab")
    Assert.equal(actions:lookup(string.byte("M"), glfw.mod_control + glfw.mod_shift + glfw.mod_alt), "move-session-new-window")
  end,
  product_actions_support_bounded_non_ambiguous_key_sequences = function()
    local actions = Actions.new({
      Actions.parse("clear", "test"),
      Actions.parse("ctrl+a > n = new-window", "test"),
      Actions.parse("ctrl+a > ctrl+n > t = new-tab", "test"),
    }, glfw)
    local action, status = actions:lookup(string.byte("A"), glfw.mod_control, 1)
    Assert.equal(action, nil)
    Assert.equal(status, "pending")
    Assert.equal(actions:lookup(string.byte("N"), 0, 1.1), "new-window")
    action, status = actions:lookup(string.byte("A"), glfw.mod_control, 2)
    Assert.equal(action, nil)
    Assert.equal(status, "pending")
    action, status = actions:lookup(string.byte("N"), glfw.mod_control, 2.1)
    Assert.equal(action, nil)
    Assert.equal(status, "pending")
    Assert.equal(actions:lookup(string.byte("T"), 0, 2.2), "new-tab")
    action, status = actions:lookup(string.byte("A"), glfw.mod_control, 3)
    Assert.equal(action, nil)
    Assert.equal(status, "pending")
    Assert.equal(actions:lookup(string.byte("N"), 0, 4.1), nil)
    Assert.equal(actions:bindings_view()[1].binding, "65:2>78:0")
  end,
  product_actions_reject_ambiguous_or_overlong_key_sequences = function()
    Assert.truthy(not pcall(Actions.parse, "ctrl+a>b>c>d=new-tab", "test"))
    Assert.truthy(not pcall(Actions.parse, "ctrl+a>=new-tab", "test"))
    Assert.truthy(not pcall(function()
      Actions.new({ Actions.parse("clear", "test"), Actions.parse("ctrl+a=new-tab", "test"), Actions.parse("ctrl+a>b=new-window", "test") }, glfw)
    end))
    Assert.truthy(not pcall(function()
      Actions.new({ Actions.parse("clear", "test"), Actions.parse("ctrl+a>b=new-window", "test"), Actions.parse("ctrl+a=new-tab", "test") }, glfw)
    end))
  end,
  product_actions_clear_defaults_without_accepting_unknown_actions_or_keys = function()
    local actions = Actions.new({ Actions.parse("clear", "test") }, glfw)
    Assert.equal(actions:lookup(glfw.key_f6, 0), nil)
    Assert.truthy(not pcall(Actions.parse, "ctrl+shift+t = launch-shell", "test"))
    Assert.truthy(not pcall(Actions.parse, "ctrl+banana = new-tab", "test"))
    Assert.truthy(not pcall(Actions.parse, "ctrl+f13 = new-tab", "test"))
  end,
  product_action_palette_is_bounded_detached_and_excludes_the_palette_opener = function()
    local entries = Actions.palette_entries()
    Assert.equal(#entries, 49)
    Assert.equal(entries[1].action, "new-tab")
    Assert.truthy(entries[1].title ~= "")
    Assert.truthy(entries[1].description ~= "")
    entries[1].title = "mutated"
    Assert.equal(Actions.palette_entries()[1].title, "New Tab")
    local configuration_entry = false
    for _, entry in ipairs(entries) do
      Assert.truthy(entry.action ~= "command-palette")
      if entry.action == "open-configuration" then configuration_entry = true end
    end
    Assert.truthy(configuration_entry)
  end,
  product_action_palette_accepts_bounded_custom_entries_and_clear = function()
    local custom = Actions.parse_palette_entry([[title:"Reload, safely", description:"Reload the trusted \"theme\".", action:reload-config]], "test")
    local entries = Actions.palette_entries({ custom })
    Assert.equal(#entries, #Actions.palette_entries() + 1)
    Assert.equal(entries[#entries].title, "Reload, safely")
    Assert.equal(entries[#entries].description, [[Reload the trusted "theme".]])
    entries = Actions.palette_entries({ Actions.parse_palette_entry("", "test"), custom })
    Assert.equal(#entries, 1)
    Assert.equal(entries[1].action, "reload-config")
  end,
  product_action_palette_rejects_unsafe_or_malformed_custom_entries = function()
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:Loop, action:command-palette", "test"))
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:Unknown, action:launch-shell", "test"))
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:Only a title", "test"))
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:\255, action:new-tab", "test"))
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:Bad, action:new-tab, action:close-pane", "test"))
    Assert.truthy(not pcall(Actions.parse_palette_entry, "title:Bad, action:new-tab,", "test"))
  end,
  product_action_palette_enforces_its_final_entry_limit_after_clear = function()
    local custom = Actions.parse_palette_entry("title:New, action:new-tab", "test")
    local configured = { Actions.parse_palette_entry("", "test") }
    for _ = 1, Actions.maximum_palette_entries do configured[#configured + 1] = custom end
    Assert.equal(#Actions.palette_entries(configured), Actions.maximum_palette_entries)
    configured[#configured + 1] = custom
    Assert.truthy(not pcall(Actions.palette_entries, configured))
  end,
  product_actions_build_bounded_private_session_target_entries = function()
    local entries = Actions.session_target_entries({
      { id = 2, title = "Window 2" },
      { id = 7, title = "Window 7" },
    }, "move")
    Assert.equal(entries[1].action, "session-target-1")
    Assert.equal(entries[2].description, "Move the active live terminal session here.")
    Assert.equal(Actions.session_target_index("session-target-15"), 15)
    Assert.equal(Actions.session_target_index("session-target-16"), nil)
    Assert.truthy(not pcall(Actions.session_target_entries, {}, "move"))
    Assert.truthy(not pcall(Actions.session_target_entries, { { title = "\255" } }, "duplicate"))
  end,
}
