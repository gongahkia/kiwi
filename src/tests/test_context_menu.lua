local Assert = require("tests.assert")
local ContextMenu = require("kiwi.app.context_menu")
local glfw = require("kiwi.ffi.glfw").constants

local function press(button, modifiers)
  return { kind = "button", action = "press", button = button, modifiers = modifiers or 0 }
end

return {
  context_menu_opens_on_secondary_and_control_click = function()
    Assert.equal(ContextMenu.requested(press(1), "none", glfw), true)
    Assert.equal(ContextMenu.requested(press(0, glfw.mod_control), "none", glfw), true)
    Assert.equal(ContextMenu.requested(press(0), "none", glfw), false)
    Assert.equal(ContextMenu.requested(press(0, bit.bor(glfw.mod_control, glfw.mod_shift)), "none", glfw), false)
    Assert.equal(ContextMenu.requested({ kind = "button", action = "release", button = 1 }, "none", glfw), false)
    Assert.equal(ContextMenu.requested({ kind = "motion" }, "none", glfw), false)
  end,

  context_menu_leaves_clicks_to_mouse_tracking_programs = function()
    Assert.equal(ContextMenu.requested(press(1), "normal", glfw), false)
    Assert.equal(ContextMenu.requested(press(0, glfw.mod_control), "any", glfw), false)
  end,

  context_menu_enables_copy_only_with_a_selection = function()
    Assert.equal(ContextMenu.items(false)[1].enabled, false)
    Assert.equal(ContextMenu.items(true)[1].enabled, true)
  end,

  context_menu_folds_and_opens_the_command_under_it = function()
    Assert.equal(#ContextMenu.items(false), 9)
    Assert.equal(ContextMenu.items(false, {})[11].title, "Fold Output")
    Assert.equal(ContextMenu.items(false, { fold = "closed" })[11].title, "Open Output")
  end,

  context_menu_compares_and_notes_a_selection_or_a_command = function()
    for _, items in ipairs({ ContextMenu.items(true), ContextMenu.items(false, {}) }) do
      Assert.equal(items[#items].action, "add-to-notes"); Assert.equal(items[#items - 3].action, "compare-from")
    end
  end,

  context_menu_spec_drops_unknown_actions_and_extra_separators = function()
    local spec = ContextMenu.spec({ "separator", { action = "copy", title = "Copy", enabled = false }, "separator",
      { action = "unknown", title = "Unknown", enabled = true }, "separator",
      { action = "paste", title = "Paste", enabled = true }, "separator" }, { copy = 49, paste = 50 })
    Assert.equal(spec, "49\t0\tCopy\n-\n50\t1\tPaste")
  end,
}
