local Assert = require("tests.assert")
local Color = require("kiwi.renderer.color")
local Config = require("kiwi.config")
local Filesystem = require("kiwi.platform.filesystem")

return {
  regex_hint_rules_compile_and_reject_bad_actions_and_patterns = function()
    local config = Config.parse([[hint-regex = copy | \bKIWI-[0-9]+\b
hint-regex = open-path | (/tmp/|src/)[a-z]+\.lua
hint-regex = open | https://example\.org/[^ ]+]], "test")
    Assert.equal(#config.hint_regexes, 3)
    Assert.equal(config.hint_regexes[2].action, "open-path")
    Assert.truthy(config.hint_regexes[1].program.states)
    for _, value in ipairs({ "run | .*", "copy | (", "copy | " }) do
      Assert.equal(pcall(Config.parse, "hint-regex = " .. value, "test"), false)
    end
    Assert.equal(pcall(Config.parse, string.rep("hint-regex = copy | demo\n", 9), "test"), false)
  end,
  configuration_imports_layer_and_track_nested_sources_and_reject_cycles = function()
    local root = os.tmpname()
    local first, second, shared = root .. "-first", root .. "-second", root .. "-shared"
    local function write(path, text)
      local file = assert(io.open(path, "wb")); assert(file:write(text)); file:close()
    end
    local function local_name(path) return path:match("[^/]+$") end
    local ok, reason = pcall(function()
      write(root, "font-size = 17\nimport = " .. local_name(first) .. "\nimport = " .. local_name(second))
      write(first, "import = " .. local_name(shared) .. "\nfont-size = 22\nscrollbar = never")
      write(second, "import = " .. local_name(shared) .. "\nscrollbar = always")
      write(shared, "bell = off\nfont-size = 20")
      local dependencies = {}
      local config, path = Config.load(root, function() end, { on_dependency = function(file) dependencies[file] = true end })
      Assert.equal(path, root)
      Assert.equal(config.font_size, 17)
      Assert.equal(config.bell, "off")
      Assert.equal(config.scrollbar, "always")
      for _, dependency in ipairs({ root, first, second, shared }) do Assert.truthy(dependencies[dependency]) end
      write(shared, "import = ./" .. local_name(root))
      local valid, err = pcall(Config.load, root, function() end)
      Assert.equal(valid, false)
      Assert.truthy(err:find("import cycle", 1, true))
      os.remove(shared)
      dependencies = {}
      Assert.equal(pcall(Config.load, root, function() end, { on_dependency = function(file) dependencies[file] = true end }), false)
      Assert.truthy(dependencies[shared])
    end)
    for _, path in ipairs({ root, first, second, shared }) do os.remove(path) end
    assert(ok, reason)
  end,
  tabs_stay_at_the_top_and_other_placements_are_refused = function()
    Assert.equal(Config.parse("", "test").confirm_close, true)
    Assert.equal(Config.parse("confirm-close = false", "test").confirm_close, false)
    Assert.equal(Config.parse("", "test").activity_indicators, true)
    Assert.equal(Config.parse("", "test").clipboard_paste_protection, "careful")
    Assert.equal(Config.parse("", "test").copy_on_select, false)
    local commands = Config.parse("command-map = false\ncommand-timer = false\ncommand-timer-after = 30", "test")
    Assert.equal(commands.command_map, false); Assert.equal(commands.command_timer, false); Assert.equal(commands.command_timer_after, 30)
    Assert.equal(Config.parse("", "test").widgets, true); Assert.equal(Config.parse("widgets = false", "test").widgets, false)
    Assert.equal(Config.parse("", "test").command_map, true); Assert.equal(Config.parse("", "test").command_timer_after, 5)
    Assert.equal(Config.parse("", "test").fold_long_output, 0); Assert.equal(Config.parse("fold-long-output = 200", "test").fold_long_output, 200)
    Assert.equal(Config.parse("", "test").drag_to_merge, "shift"); Assert.equal(Config.parse("drag-to-merge = pause", "test").drag_to_merge, "pause")
    Assert.truthy(not pcall(Config.parse, "drag-to-merge = yes", "test"))
    Assert.equal(Config.parse("", "test").progress_bar, true); Assert.equal(Config.parse("progress-bar = false", "test").progress_bar, false)
    for _, bad in ipairs({ "command-map = 1", "progress-bar = 2", "command-timer-after = 0", "fold-long-output = -1" }) do Assert.truthy(not pcall(Config.parse, bad, "test")) end
    Assert.equal(Config.cursor_style(Config.parse("", "test")), 1)
    local fonts = Config.parse('font-features = "ss01, -zero, cv02=3"\nfont-family-bold = "Menlo"\nfont-family-bold-italic = "Monaco"', "test")
    Assert.equal(#fonts.font_features, 3)
    Assert.equal(fonts.font_features[1].value, 1); Assert.equal(fonts.font_features[2].value, 0); Assert.equal(fonts.font_features[3].value, 3)
    Assert.equal(fonts.font_family_bold, "Menlo"); Assert.equal(fonts.font_family_bold_italic, "Monaco")
    for _, bad in ipairs({ "font-features = toolong", "font-features = ss01,,zero", "font-features = ss01=x" }) do Assert.truthy(not pcall(Config.parse, bad, "test")) end
    Assert.equal(Config.cursor_style(Config.parse("cursor-style = bar\ncursor-style-blink = false", "test")), 6)
    Assert.equal(Config.parse("minimum-contrast = 4.5", "test").minimum_contrast, 4.5)
    Assert.equal(Config.parse("window-padding-x = 0\nwindow-padding-y = 12", "test").window_padding_y, 12)
    for _, bad in ipairs({ "cursor-style = beam", "minimum-contrast = 0.5", "minimum-contrast = nan", "window-padding-x = -1", "mouse-hide-while-typing = 1" }) do
      Assert.truthy(not pcall(Config.parse, bad, "test"))
    end
    Assert.equal(Config.parse("", "test").copy_animation, true)
    Assert.equal(Config.parse("copy-animation = false", "test").copy_animation, false)
    Assert.equal(Config.window_appearance(Config.parse("background = \"#22252c\"", "test")), "dark")
    Assert.equal(Config.window_appearance(Config.parse("background = \"#fdf6e3\"", "test")), "light")
    Assert.equal(Config.window_appearance(Config.parse("background = \"#fdf6e3\"\nwindow-theme = dark", "test")), "dark")
    Assert.equal(Config.window_appearance(Config.parse("window-theme = system", "test")), nil)
    Assert.equal(Config.window_appearance(Config.parse("theme = system", "test")), nil)
    Assert.equal(Config.window_appearance(Config.parse("theme = system\nappearance = dark", "test")), "dark")
    Assert.equal(Config.window_appearance(Config.parse("theme = system\nappearance = light", "test")), "light")
    Assert.equal(pcall(Config.parse, "window-theme = blue", "test"), false)
    Assert.equal(Config.parse("copy-on-select = true", "test").copy_on_select, true)
    Assert.equal(Config.parse("", "test").copy_format, "rich")
    Assert.equal(Config.parse("copy-format = plain", "test").copy_format, "plain")
    Assert.truthy(not pcall(Config.parse, "copy-format = rtf", "test"))
    Assert.equal(Config.parse("", "test").cursor_click_to_move, true)
    Assert.equal(Config.parse("cursor-click-to-move = false", "test").cursor_click_to_move, false)
    Assert.equal(Config.parse("clipboard-trim-trailing-spaces = false", "test").clipboard_trim_trailing_spaces, false)
    Assert.equal(Config.parse("clipboard-paste-protection = true", "test").clipboard_paste_protection, true)
    Assert.equal(Config.parse("clipboard-paste-protection = false", "test").clipboard_paste_protection, false)
    Assert.equal(Config.parse("clipboard-paste-protection = careful", "test").clipboard_paste_protection, "careful")
    Assert.equal(pcall(Config.parse, "clipboard-paste-protection = maybe", "test"), false)
    local watch = Config.parse("watch-interval = 30\nwatch-highlight = start\nwatch-chart = false\nwatch-pause-hidden = true", "test")
    Assert.equal(watch.watch_interval, 30); Assert.equal(watch.watch_highlight, "start"); Assert.equal(watch.watch_chart, false); Assert.equal(watch.watch_pause_hidden, true)
    Assert.equal(pcall(Config.parse, "watch-interval = 0", "test"), false); Assert.equal(pcall(Config.parse, "watch-highlight = on", "test"), false)
    local paste = Config.parse("clipboard-paste-large = 0\nclipboard-paste-suggest = false\nclipboard-paste-strip-prompts = true", "test")
    Assert.equal(paste.clipboard_paste_large, 0); Assert.equal(paste.clipboard_paste_suggest, false); Assert.equal(paste.clipboard_paste_strip_prompts, true)
    Assert.equal(Config.parse("", "test").macos_auto_secure_input, true)
    Assert.equal(Config.parse("macos-auto-secure-input = false", "test").macos_auto_secure_input, false)
    Assert.equal(Config.parse("", "test").macos_option_as_alt, false)
    for raw, value in pairs({ ["true"] = true, ["false"] = false, left = "left", ["\"right\""] = "right" }) do
      Assert.equal(Config.parse("macos-option-as-alt = " .. raw, "test").macos_option_as_alt, value)
    end
    Assert.truthy(not pcall(Config.parse, "macos-option-as-alt = both", "test"))
    Assert.equal(Config.parse("", "test").dock_badge, true)
    Assert.equal(Config.parse("dock-badge = false", "test").dock_badge, false)
    Assert.equal(Config.parse("", "test").notify_on_program_status, "never")
    Assert.equal(Config.parse("notify-on-program-status = unfocused", "test").notify_on_program_status, "unfocused")
    Assert.truthy(not pcall(Config.parse, "notify-on-program-status = system", "test"))
    Assert.equal(Config.parse("program-status-sound = true", "test").program_status_sound, true)
    Assert.equal(Config.parse("activity-indicators = false", "test").activity_indicators, false)
    Assert.equal(Config.parse("", "test").undo_close_seconds, 10)
    Assert.equal(Config.parse("undo-close-seconds = 0", "test").undo_close_seconds, 0)
    Assert.truthy(not pcall(Config.parse, "undo-close-seconds = 601", "test"))
    Assert.truthy(not pcall(Config.parse, "undo-close-seconds = -1", "test"))
    Assert.equal(Config.parse("", "test").bell, "system")
    Assert.equal(Config.parse("bell = Attention", "test").bell, "attention")
    Assert.equal(pcall(Config.parse, "bell = loud", "test"), false)
    -- Existing configurations that name the top edge still load.
    Assert.equal(Config.parse("tab-bar-position = top", "test").tab_bar_position, nil)
    Assert.equal(Config.parse("tab-bar-position = Top", "test").bell, "system")
    for _, edge in ipairs({ "bottom", "left", "right", "middle" }) do
      local ok, reason = pcall(Config.parse, "tab-bar-position = " .. edge, "test")
      Assert.equal(ok, false)
      Assert.truthy(reason:find("tab-bar-position was removed: tabs are always at the top", 1, true), reason)
    end
  end,
  custom_shader_files_are_relative_watched_bounded_and_compared_by_contents = function()
    local path = os.tmpname()
    local shader = path .. ".wgsl"
    local function save(target, value)
      local file = assert(io.open(target, "wb")); assert(file:write(value)); file:close()
    end
    local ok, message = pcall(function()
      save(path, 'custom-shader = "' .. shader:match("[^/]+$") .. '"\ncustom-shader-animation = true\n')
      save(shader, "first source")
      local dependencies = {}
      local first = Config.load(path, function() return nil end, { on_dependency = function(value) dependencies[value] = true end })
      Assert.equal(first.custom_shader, shader)
      Assert.equal(first.custom_shader_source, "first source")
      Assert.equal(first.custom_shader_animation, true)
      Assert.truthy(dependencies[shader])
      save(shader, "second source")
      local second = Config.load(path, function() return nil end)
      Assert.truthy(not Config.equivalent(first, second))
      for _, value in ipairs({ "", "a\0b", string.rep("x", Config.maximum_shader_bytes + 1) }) do
        save(shader, value)
        Assert.truthy(not pcall(Config.load, path, function() return nil end))
      end
      -- lines in one file run in order; another file's line, or "", starts again
      save(shader, "source")
      local line, environment = 'custom-shader = "' .. shader .. '"\n', function() return nil end
      save(path, line .. line)
      local chain = Config.load(path, environment)
      Assert.equal(#chain.custom_shaders, 2); Assert.equal(chain.custom_shaders[2].path, shader); Assert.equal(chain.custom_shaders[2].source, "source")
      Assert.equal(#Config.parse('custom-shader = "/b.glsl"', path, chain).custom_shaders, 1)
      Assert.equal(Config.parse(line .. 'custom-shader = ""\ncustom-shader = "/c.glsl"', path).custom_shader, "/c.glsl")
      Assert.equal(Config.parse('custom-shader = ""', path, chain).custom_shaders, nil)
      Assert.truthy(not pcall(Config.parse, line:rep(Config.maximum_shaders + 1), path))
      os.remove(shader)
      Assert.truthy(not pcall(Config.load, path, function() return nil end))
      local disabled = Config.parse('custom-shader = ""', path, first)
      Assert.equal(disabled.custom_shader, nil)
      Assert.equal(disabled.custom_shader_source, nil)
      Assert.truthy(not pcall(Config.parse, "custom-shader-animation = sometimes", "test"))
    end)
    os.remove(path); os.remove(shader)
    assert(ok, message)
  end,
  background_opacity_is_finite_bounded_and_defaults_to_opaque = function()
    Assert.equal(Config.parse("", "test").background_opacity, 1)
    for _, value in ipairs({ "0", "0.75", "1" }) do
      Assert.equal(Config.parse("background-opacity = " .. value, "test").background_opacity, tonumber(value))
    end
    for _, value in ipairs({ "-0.1", "1.01", "nan", "inf", "1e999", "transparent" }) do
      Assert.truthy(not pcall(Config.parse, "background-opacity = " .. value, "test"))
    end
    local Alpha = require("kiwi.gpu.surface_alpha")
    local mode, supported = Alpha.select({ [0] = 1, 2, 3 }, 3, true)
    Assert.equal(mode, 2); Assert.equal(supported, true)
    mode, supported = Alpha.select({ [0] = 1, 3 }, 2, true)
    Assert.equal(mode, 3); Assert.equal(supported, true)
    mode, supported = Alpha.select({ [0] = 1 }, 1, true)
    Assert.equal(mode, 1); Assert.equal(supported, false)
    mode, supported = Alpha.select({ [0] = 1, 2 }, 2, false)
    Assert.equal(mode, 1); Assert.equal(supported, false)
  end,
  configuration_parses_a_bounded_theme_and_explicit_overrides = function()
    local config = Config.parse([[ 
      # one comment
      theme = nord
      font-family = "Noto Sans Mono"
      font-size = 18
      ligatures = true
      scrollbar = never
      mouse-shift-capture = never
      osc52-read = allow
      osc52-write = true
      notify-on-command-finish = unfocused
      notify-on-command-finish-after = 30
      shell-integration = none
      macos-applescript = false
      palette-1 = #010203
      foreground = #112233
    ]], "test")
    Assert.equal(config.theme, "nord")
    Assert.equal(config.font_family, "Noto Sans Mono")
    Assert.equal(config.font_size, 18)
    Assert.equal(config.ligatures, true)
    Assert.equal(config.scrollbar, "never")
    Assert.equal(config.mouse_shift_capture, "never")
    Assert.equal(config.osc52_read, "allow")
    Assert.equal(config.osc52_write, true)
    Assert.equal(config.notify_on_command_finish, "unfocused")
    Assert.equal(config.notify_on_command_finish_after, 30)
    Assert.equal(config.shell_integration, "none")
    Assert.equal(config.macos_applescript, false)
    Assert.equal(Color.unpack(config.palette[1]).green, 2)
    Assert.equal(Color.unpack(config.foreground).red, 0x11)
  end,
  configuration_rejects_unknown_or_invalid_values = function()
    Assert.truthy(not pcall(Config.parse, "unknown = true", "test"))
    Assert.truthy(not pcall(Config.parse, "font-size = 0", "test"))
    Assert.truthy(not pcall(Config.parse, "background = teal", "test"))
    Assert.truthy(not pcall(Config.parse, "theme = unknown", "test"))
    Assert.truthy(not pcall(Config.parse, "shell-integration = always", "test"))
    Assert.truthy(not pcall(Config.parse, "mouse-shift-capture = prompt", "test"))
    Assert.truthy(not pcall(Config.parse, "scrollbar = system", "test"))
    Assert.truthy(not pcall(Config.parse, "osc52-read = ask", "test"))
    Assert.truthy(not pcall(Config.parse, "notify-on-command-finish = sometimes", "test"))
    Assert.truthy(not pcall(Config.parse, "notify-on-command-finish-after = -1", "test"))
    Assert.truthy(not pcall(Config.parse, "macos-applescript = enabled", "test"))
  end,
  configuration_defaults_to_bounded_macos_applescript_actions = function()
    local config = Config.parse("", "test")
    Assert.equal(config.macos_applescript, true)
    Assert.equal(config.mouse_shift_capture, false)
    Assert.equal(config.scrollbar, "always")
    Assert.equal(config.osc52_read, "deny")
    Assert.equal(config.notify_on_command_finish, "never")
    Assert.equal(config.notify_on_command_finish_after, 5)
  end,
  configuration_environment_overrides_file_values_without_mutating_other_values = function()
    local config = Config.parse("font-size = 14\nligatures = false\n", "test")
    local values = {
      KIWI_FONT_PX = "22",
      KIWI_LIGATURES = "1",
      KIWI_SCROLLBACK = "3000",
      KIWI_SCROLLBAR = "never",
      KIWI_MOUSE_SHIFT_CAPTURE = "always",
      KIWI_OSC52_READ = "allow",
      KIWI_NOTIFY_ON_COMMAND_FINISH = "always",
      KIWI_NOTIFY_ON_COMMAND_FINISH_AFTER = "10",
      KIWI_SHELL_INJECTION = "none",
    }
    Config.apply_environment(config, function(name) return values[name] end)
    Assert.equal(config.font_size, 22)
    Assert.equal(config.ligatures, true)
    Assert.equal(config.scrollback_limit, 3000)
    Assert.equal(config.scrollbar, "never")
    Assert.equal(config.mouse_shift_capture, "always")
    Assert.equal(config.osc52_read, "allow")
    Assert.equal(config.notify_on_command_finish, "always")
    Assert.equal(config.notify_on_command_finish_after, 10)
    Assert.equal(config.font_family, "JetBrains Mono")
    Assert.equal(config.shell_integration, "none")
  end,
  configuration_bounds_scrollback_by_lines_and_memory = function()
    local config = Config.parse("")
    Assert.equal(config.scrollback_limit, 50000)
    Assert.equal(config.scrollback_memory, 50 * 1024 * 1024)
    config = Config.parse("scrollback-limit = 10\nscrollback-memory = 8")
    Assert.equal(config.scrollback_limit, 10)
    Assert.equal(config.scrollback_memory, 8 * 1024 * 1024)
    for _, value in ipairs({ "0", "4097", "1.5", "lots" }) do
      Assert.truthy(not pcall(Config.parse, "scrollback-memory = " .. value), value)
    end
  end,
  configuration_bounds_rewind_and_can_turn_it_off = function()
    Assert.equal(Config.parse("").rewind_memory, 8 * 1024 * 1024)
    Assert.equal(Config.parse("rewind-memory = 0").rewind_memory, 0)
    Assert.equal(Config.parse("rewind-memory = 64").rewind_memory, 64 * 1024 * 1024)
    for _, value in ipairs({ "-1", "1025", "1.5", "lots" }) do Assert.truthy(not pcall(Config.parse, "rewind-memory = " .. value), value) end
  end,
  configuration_command_line_overrides_are_bounded_and_take_precedence = function()
    local config = Config.load(nil, function(name)
      return ({ KIWI_FONT_PX = "16" })[name]
    end, {
      appearance = "dark",
      command_line_overrides = {
        { key = "theme", value = "dracula" },
        { key = "font-size", value = "18" },
        { key = "shell-integration", value = "none" },
      },
    })
    Assert.equal(config.theme, "dracula")
    Assert.equal(config.font_size, 18)
    Assert.equal(config.shell_integration, "none")
    Assert.equal(Color.unpack(config.background).red, 0x28)
    Assert.truthy(not pcall(Config.apply_command_line, config, { { key = "keybind", value = "ctrl+a = new-tab" } }))
    Assert.truthy(not pcall(Config.apply_command_line, config, { { key = "theme", value = "bad\nvalue" } }))
  end,
  configuration_default_path_prefers_xdg = function()
    Assert.equal(Config.default_path(function(name)
      return ({ XDG_CONFIG_HOME = "/tmp/xdg", HOME = "/tmp/home" })[name]
    end), "/tmp/xdg/kiwi/config")
  end,
  configuration_uses_mac_application_support_after_xdg = function()
    local paths = Config.default_paths(function(name)
      return ({ XDG_CONFIG_HOME = "/tmp/xdg", HOME = "/tmp/home" })[name]
    end)
    Assert.equal(paths[1], "/tmp/xdg/kiwi/config")
    Assert.equal(paths[2], "/tmp/home/Library/Application Support/io.github.gongahkia.kiwi/config")
  end,
  configuration_selects_the_effective_or_highest_precedence_edit_path = function()
    local environment = function(name)
      return ({ XDG_CONFIG_HOME = "/tmp/xdg", HOME = "/tmp/home" })[name]
    end
    Assert.equal(Config.edit_path(nil, "/tmp/loaded", environment), "/tmp/loaded")
    Assert.equal(Config.edit_path("relative-config", nil, environment), "relative-config")
    Assert.equal(Config.edit_path(nil, nil, environment), "/tmp/home/Library/Application Support/io.github.gongahkia.kiwi/config")
    Assert.equal(Config.edit_path(nil, nil, function() return nil end), nil)
  end,
  configuration_edit_template_is_parseable_and_comment_only = function()
    Assert.equal(Config.edit_template:sub(1, 1), "#")
    local config = Config.parse(Config.edit_template, "template")
    Assert.equal(config.theme, "kiwi")
    Assert.equal(config.font_size, 18)
  end,
  configuration_initialization_creates_parent_directories_and_never_replaces_a_file = function()
    local directories = {}
    local created_path
    local created_contents
    local initialized, status = Filesystem.ensure_new_file("/tmp/kiwi/config", "# template\n", {
      mkdir = function(path)
        directories[#directories + 1] = path
        return true, "exists"
      end,
      create = function(path, contents)
        created_path = path
        created_contents = contents
        return true, "created"
      end,
    })
    Assert.truthy(initialized)
    Assert.equal(status, "created")
    Assert.equal(table.concat(directories, ","), "/tmp,/tmp/kiwi")
    Assert.equal(created_path, "/tmp/kiwi/config")
    Assert.equal(created_contents, "# template\n")
    local retained, retained_status = Filesystem.ensure_new_file("/tmp/kiwi/config", "# replacement\n", {
      mkdir = function() return true, "exists" end,
      create = function() return true, "exists" end,
    })
    Assert.truthy(retained)
    Assert.equal(retained_status, "exists")
    Assert.truthy(not pcall(Filesystem.ensure_new_file, "relative/config", "# template\n"))
  end,
  configuration_later_sources_preserve_prior_values_without_resetting_them = function()
    local base = Config.parse("theme = dracula\nfont-size = 15\n", "base")
    local override = Config.parse("font-family = \"Noto Sans Mono\"\n", "override", base)
    Assert.equal(override.theme, "dracula")
    Assert.equal(override.font_size, 15)
    Assert.equal(override.font_family, "Noto Sans Mono")
    Assert.equal(Color.unpack(override.background).blue, 0x36)
  end,
  configuration_exposes_the_expanded_builtin_theme_catalogue = function()
    local names = table.concat(Config.theme_names(), ",")
    Assert.truthy(names:find("catppuccin%-mocha") ~= nil)
    Assert.truthy(names:find("dracula") ~= nil)
    Assert.truthy(names:find("gruvbox%-dark") ~= nil)
    Assert.truthy(names:find("solarized%-light") ~= nil)
    Assert.truthy(names:find("tokyo%-night") ~= nil)
  end,
  configuration_resolves_system_appearance_to_a_named_theme_before_renderer_use = function()
    local dark = Config.parse("theme = system\ntheme-dark = dracula\ntheme-light = solarized-light\n", "test", nil, { appearance = "dark" })
    local light = Config.parse("theme = system\ntheme-dark = dracula\ntheme-light = solarized-light\n", "test", nil, { appearance = "light" })
    Assert.equal(dark.theme_mode, "system")
    Assert.equal(dark.resolved_appearance, "dark")
    Assert.equal(light.resolved_appearance, "light")
    Assert.equal(Color.unpack(dark.background).red, 0x28)
    Assert.equal(Color.unpack(light.background).red, 0xfd)
  end,
  configuration_preserves_explicit_colours_when_system_appearance_changes = function()
    local dark = Config.parse([[theme = system
theme-dark = dracula
theme-light = solarized-light
foreground = #010203
palette-1 = #a0b0c0
]], "test", nil, { appearance = "dark" })
    local light = Config.parse("appearance = light\n", "platform", dark, { appearance = "light" })
    Assert.equal(light.resolved_appearance, "light")
    Assert.equal(Color.unpack(light.background).red, 0xfd)
    Assert.equal(Color.unpack(light.foreground).red, 1)
    Assert.equal(Color.unpack(light.palette[1]).green, 0xb0)
  end,
  configuration_loads_external_themes_as_bounded_colour_data_only = function()
    local requested
    local config = Config.parse([[theme-file = /trusted/theme.conf
foreground = #010203
]], "test", nil, {
      theme_loader = function(path)
        requested = path
        return Config.parse_theme([[foreground = #112233
background = #445566
palette-1 = #778899
selection-color = #aabbcc
]], path)
      end,
    })
    Assert.equal(requested, "/trusted/theme.conf")
    Assert.equal(config.theme_mode, "external")
    Assert.equal(config.theme_file, "/trusted/theme.conf")
    Assert.equal(Color.unpack(config.background).green, 0x55)
    Assert.equal(Color.unpack(config.palette[1]).blue, 0x99)
    Assert.equal(Color.unpack(config.foreground).red, 0x01)
    Assert.truthy(not pcall(Config.parse_theme, "font-size = 20\nforeground = #112233\nbackground = #445566\n", "test"))
  end,
  configuration_records_bounded_product_keybinding_overrides = function()
    local config = Config.parse([[keybind = ctrl+shift+t = none
keybind = ctrl+alt+t = new-tab
keybind = ctrl+a > n = new-window
]], "test")
    Assert.equal(#config.keybindings, 3)
    Assert.equal(config.keybindings[1].action, "none")
    Assert.equal(config.keybindings[2].chord, "alt+control+t")
    Assert.equal(config.keybindings[3].chord, "control+a>n")
  end,
  configuration_records_bounded_custom_command_palette_entries = function()
    local config = Config.parse([[command-palette-entry = title:"Open a tab", description:"Create a fresh terminal tab.", action:new-tab
command-palette-entry =
command-palette-entry = title:Reload, action:reload-config
]], "test")
    Assert.equal(#config.command_palette_entries, 3)
    local entries = require("kiwi.app.actions").palette_entries(config.command_palette_entries)
    Assert.equal(#entries, 1)
    Assert.equal(entries[1].title, "Reload")
    Assert.truthy(not pcall(Config.parse, "command-palette-entry = title:Unsafe, action:command-palette", "test"))
  end,
  configuration_validates_named_launch_profiles = function()
    local config = Config.parse([[profile = {"name":"build","label":"Build host","command":["ssh","dev@build","an argument"],"directory":"/tmp/build dir","theme":"nord"}
profile = {"name":"shell"}
]], "test")
    local build = Config.find_profile(config, "build")
    Assert.equal(build.label, "Build host")
    Assert.equal(build.command[3], "an argument")
    Assert.equal(build.directory, "/tmp/build dir")
    Assert.equal(Color.unpack(Config.profile_colors(config, build).background).red, 0x2e)
    Assert.equal(Config.find_profile(config, "shell").label, "shell")
    Assert.equal(Config.find_profile(config, "missing"), nil)
    for _, value in ipairs({
      '{"name":"../bad"}', '{"name":"build","label":false}', '{"name":"build","directory":"relative"}',
      '{"name":"build","command":"ssh dev@build"}', '{"name":"build","command":[]}',
      '{"name":"build","command":["ssh",null]}', '{"name":"build","theme":"missing"}',
      '{"name":"build","profile":"shell"}',
    }) do
      Assert.truthy(not pcall(Config.parse, "profile = " .. value, "test"))
    end
    Assert.truthy(not pcall(Config.parse, 'profile = {"name":"build"}', "test", config))
  end,
  configuration_allows_a_cleared_full_command_palette_and_bounds_directives = function()
    local Actions = require("kiwi.app.actions")
    local entries = { "command-palette-entry =" }
    for index = 1, Actions.maximum_palette_entries do
      entries[#entries + 1] = "command-palette-entry = title:New " .. index .. ", action:new-tab"
    end
    local config = Config.parse(table.concat(entries, "\n"), "test")
    Assert.equal(#Actions.palette_entries(config.command_palette_entries), Actions.maximum_palette_entries)
    local too_many = {}
    for _ = 1, Actions.maximum_palette_directives + 1 do too_many[#too_many + 1] = "command-palette-entry =" end
    Assert.truthy(not pcall(Config.parse, table.concat(too_many, "\n"), "test"))
  end,
  configuration_parses_explicit_osc9_host_effect_policies = function()
    local config = Config.parse("osc9-notifications = system\nosc9-progress = system\n", "test")
    Assert.equal(config.osc9_notifications, "system")
    Assert.equal(config.osc9_progress, "system")
    Assert.truthy(not pcall(Config.parse, "osc9-notifications = always", "test"))
    Assert.truthy(not pcall(Config.parse, "osc9-progress = true", "test"))
  end,
}
