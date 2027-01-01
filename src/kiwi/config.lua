local Color = require("kiwi.renderer.color")
local Tuning = require("kiwi.tuning")
local FontDefaults = require("kiwi.font.defaults")
local Actions = require("kiwi.app.actions")
local Filesystem = require("kiwi.platform.filesystem")
local Regex = require("kiwi.input.regex")
local Launch = require("kiwi.session.launch")
local Contrast = require("kiwi.terminal.contrast")
local Keys = require("kiwi.config_keys")

local Config = {}

Config.maximum_bytes = 64 * 1024
Config.maximum_lines = 512
Config.maximum_shader_bytes = 64 * 1024
Config.maximum_shaders = 8
Config.maximum_script_bytes = 256 * 1024
Config.maximum_theme_bytes = 32 * 1024
Config.maximum_theme_lines = 256

Config.edit_template = [[# Kiwi configuration
#
# This file is read on launch, when saved, and by Reload Configuration (Command+Shift+comma). Uncomment and
# adjust only the settings you want to override. See docs/USER_GUIDE.md for the
# complete, bounded configuration surface.
#
# theme = kiwi
# import = "common.conf"
# live-config-reload = true
# diagnostics-report = false
# cursor-style = block
# cursor-style-blink = true
# cursor-blink-interval = 0.5
# minimum-contrast = 1
# window-padding-x = 6
# window-padding-y = 6
# mouse-hide-while-typing = false
# mouse-scroll-multiplier = 1
# word-separators = paths
# peek-delay = 0.25
# peek-show = files, images, colors, commits
# clipboard-toast = true
# copy-on-select = false
# copy-format = rich
# cursor-click-to-move = true
# copy-animation = true
# window-theme = auto
# ambient-mode = false
# ambient-schedule = sun
# ambient-place = auto
# ambient-day-at = 07:00
# ambient-night-at = 19:00
# ambient-day-theme = auto
# ambient-night-theme = auto
# ambient-dawn-theme = none
# ambient-dusk-theme = none
# ambient-transition = 60
# mascot = false
# mascot-place = pane
# mascot-corner = bottom-right
# mascot-size = 48
# mascot-liveliness = normal
# mascot-reacts = running, results, agents, bells
# mascot-after = 3
# mascot-sleep = 300
# clipboard-trim-trailing-spaces = true
# confirm-close = true
# clipboard-paste-protection = careful
# clipboard-paste-large = 1
# clipboard-paste-suggest = true
# clipboard-paste-strip-prompts = false
# activity-indicators = true
# dock-badge = true
# notes-sidebar = false
# notes-scope = project
# notes-folder = ~/Documents/Kiwi Notes
# notes-width = 320
# notes-font = mono
# notes-font-size = 13
# notes-spelling = true
# browser = true
# browser-place = sidebar
# browser-width = 480
# browser-page-width = fit
# browser-links = local
# browser-live-reload = true
# browser-from-shell = true
# browser-stream-network = false
# browser-keep-data = true
# browser-popups = true
# browser-in-projects = true
# browser-inspector = true
# browser-scripts = false
# compare-view = side
# compare-whitespace = exact
# compare-words = true
# compare-context = 3
# compare-font-size = 12
# undo-close-seconds = 10
# undo-close-count = 8
# rewind-pause = 3
# command-map-show = all
# pin-delay = 0.3
# key-sequence-timeout = 1
# search-all-length = 20
# inbox-after = 10
# inbox-width = 272
# inbox-show = waiting, working, settled
# quick-terminal-key = ctrl+grave
# quick-terminal-position = top
# quick-terminal-size = 50%
# quick-terminal-autohide = true
# quick-terminal-animation-duration = 0.2
# menu-bar-item = false
# menu-bar-after = 2
# menu-bar-commands = true
# menu-bar-icon = filled
# menu-bar-badge = color
# menu-bar-animation = true
# menu-bar-states = waiting, failed, running
# menu-bar-text = none
# menu-bar-hide-when-idle = false
# menu-bar-show = waiting, running, failed, show-kiwi, new-window, quick-terminal, overview, about
# menu-bar-list-length = 8
# menu-bar-failed-minutes = 10
# notch-panel = false
# notch-show = commands, results, pins, passwords
# notch-when = away
# notch-after = 10
# notch-stay = 4
# notch-beside = mark, time
# notch-progress = percent
# notch-open = hover
# notch-hover-delay = 0.15
# notch-haptics = true
# notch-animation = true
# notch-width = 420
# notch-buttons = new-window, quick-terminal, overview
# notch-display = notch
# notch-in-full-screen = true
# palette-show = tabs, projects, settings
# palette-recent-commands = 8
# command-history = session
# command-history-days = 90
# agent-changes = true
# keep-awake-while-working = true
# keep-awake-quiet-minutes = 10
# bell = system
# hint-regex = copy | \bKIWI-[0-9]+\b
# profile = {"name":"fish","label":"Fish","command":["fish"],"theme":"nord"}
# font-family = "JetBrains Mono"
# font-size = 18
# background-opacity = 1.0
# custom-shader = "effects/crt.glsl"
# custom-shader-animation = false
# ligatures = false
# contextual-alternates = false
# scrollback-limit = 50000
# scrollback-memory = 50
# rewind-memory = 8
# restore-scrollback = false
# restore-command-blocks = false
# scrollbar = always
# command-map = true
# progress-bar = true
# overview-pinch = true
# drag-to-merge = shift
# peek = true
# command-timer = true
# command-timer-after = 5
# widgets = true
# watch-interval = 2
# watch-highlight = last
# watch-chart = true
# watch-pause-hidden = false
# fold-long-output = 0
# mouse-shift-capture = false
# osc52-read = deny
# osc52-write = false
# shell-integration = auto
# macos-applescript = true
# macos-applescript-access = state, control
# macos-option-as-alt = false
# macos-auto-secure-input = true
# notify-on-program-status = never
# program-status-sound = false
# notify-on-command-finish = never
# notify-on-command-finish-after = 5
# keybind = ctrl+shift+t = new-tab
]]

local command_line_keys = {
  ["appearance"] = true,
  ["font-family"] = true,
  ["font-size"] = true,
  ["scrollback-limit"] = true,
  ["scrollbar"] = true,
  ["shell-integration"] = true,
  ["theme"] = true,
  ["theme-file"] = true,
}

local themes = {
  kiwi = {
    foreground = "#d8dee9",
    background = "#20242b",
  },
  nord = {
    foreground = "#d8dee9",
    background = "#2e3440",
    palette = {
      [0] = "#3b4252", [1] = "#bf616a", [2] = "#a3be8c", [3] = "#ebcb8b",
      [4] = "#81a1c1", [5] = "#b48ead", [6] = "#88c0d0", [7] = "#e5e9f0",
      [8] = "#4c566a", [9] = "#bf616a", [10] = "#a3be8c", [11] = "#ebcb8b",
      [12] = "#81a1c1", [13] = "#b48ead", [14] = "#8fbcbb", [15] = "#eceff4",
    },
  },
  light = {
    foreground = "#2e3440",
    background = "#eceff4",
  },
  dracula = {
    foreground = "#f8f8f2",
    background = "#282a36",
    palette = {
      [0] = "#21222c", [1] = "#ff5555", [2] = "#50fa7b", [3] = "#f1fa8c",
      [4] = "#bd93f9", [5] = "#ff79c6", [6] = "#8be9fd", [7] = "#f8f8f2",
      [8] = "#6272a4", [9] = "#ff6e6e", [10] = "#69ff94", [11] = "#ffffa5",
      [12] = "#d6acff", [13] = "#ff92df", [14] = "#a4ffff", [15] = "#ffffff",
    },
  },
  ["gruvbox-dark"] = {
    foreground = "#ebdbb2",
    background = "#282828",
    palette = {
      [0] = "#282828", [1] = "#cc241d", [2] = "#98971a", [3] = "#d79921",
      [4] = "#458588", [5] = "#b16286", [6] = "#689d6a", [7] = "#a89984",
      [8] = "#928374", [9] = "#fb4934", [10] = "#b8bb26", [11] = "#fabd2f",
      [12] = "#83a598", [13] = "#d3869b", [14] = "#8ec07c", [15] = "#ebdbb2",
    },
  },
  ["solarized-dark"] = {
    foreground = "#839496",
    background = "#002b36",
    palette = {
      [0] = "#073642", [1] = "#dc322f", [2] = "#859900", [3] = "#b58900",
      [4] = "#268bd2", [5] = "#d33682", [6] = "#2aa198", [7] = "#eee8d5",
      [8] = "#002b36", [9] = "#cb4b16", [10] = "#586e75", [11] = "#657b83",
      [12] = "#839496", [13] = "#6c71c4", [14] = "#93a1a1", [15] = "#fdf6e3",
    },
  },
  ["solarized-light"] = {
    foreground = "#657b83",
    background = "#fdf6e3",
    palette = {
      [0] = "#073642", [1] = "#dc322f", [2] = "#859900", [3] = "#b58900",
      [4] = "#268bd2", [5] = "#d33682", [6] = "#2aa198", [7] = "#eee8d5",
      [8] = "#002b36", [9] = "#cb4b16", [10] = "#586e75", [11] = "#657b83",
      [12] = "#839496", [13] = "#6c71c4", [14] = "#93a1a1", [15] = "#fdf6e3",
    },
  },
  ["tokyo-night"] = {
    foreground = "#c0caf5",
    background = "#1a1b26",
    palette = {
      [0] = "#15161e", [1] = "#f7768e", [2] = "#9ece6a", [3] = "#e0af68",
      [4] = "#7aa2f7", [5] = "#bb9af7", [6] = "#7dcfff", [7] = "#a9b1d6",
      [8] = "#414868", [9] = "#ff899d", [10] = "#9fe044", [11] = "#faba4a",
      [12] = "#8db0ff", [13] = "#c7a9ff", [14] = "#a4daff", [15] = "#c0caf5",
    },
  },
  ["catppuccin-mocha"] = {
    foreground = "#cdd6f4",
    background = "#1e1e2e",
    palette = {
      [0] = "#45475a", [1] = "#f38ba8", [2] = "#a6e3a1", [3] = "#f9e2af",
      [4] = "#89b4fa", [5] = "#f5c2e7", [6] = "#94e2d5", [7] = "#bac2de",
      [8] = "#585b70", [9] = "#f38ba8", [10] = "#a6e3a1", [11] = "#f9e2af",
      [12] = "#89b4fa", [13] = "#f5c2e7", [14] = "#94e2d5", [15] = "#a6adc8",
    },
  },
}

local function copy_table(source)
  local copy = {}
  for key, value in pairs(source) do
    if type(value) == "table" then
      copy[key] = copy_table(value)
    else
      copy[key] = value
    end
  end
  return copy
end

local function trim(value)
  return value:match("^%s*(.-)%s*$")
end

local function parse_string(value, line)
  value = trim(value)
  if value:sub(1, 1) ~= '"' then
    if value == "" then error("configuration line " .. line .. " has an empty value") end
    return value
  end
  if value:sub(-1) ~= '"' or #value < 2 then error("configuration line " .. line .. " has an unterminated string") end
  local output = {}
  local index = 2
  while index < #value do
    local byte = value:sub(index, index)
    if byte == "\\" then
      index = index + 1
      local escaped = value:sub(index, index)
      if escaped == '"' or escaped == "\\" then
        output[#output + 1] = escaped
      elseif escaped == "n" then
        output[#output + 1] = "\n"
      else
        error("configuration line " .. line .. " has an unsupported string escape")
      end
    else
      output[#output + 1] = byte
    end
    index = index + 1
  end
  return table.concat(output)
end

local function parse_boolean(value, line)
  value = parse_string(value, line)
  if value == "true" then return true end
  if value == "false" then return false end
  error("configuration line " .. line .. " must use true or false")
end

local function parse_integer(value, line, minimum, maximum)
  local number = tonumber(parse_string(value, line))
  if number == nil or number % 1 ~= 0 or number < minimum or (maximum and number > maximum) then
    error("configuration line " .. line .. " has an out-of-range integer")
  end
  return number
end

function Config.parse_color(value, line)
  value = parse_string(value, line or "?")
  local red, green, blue = value:match("^#([%x][%x])([%x][%x])([%x][%x])$")
  if red == nil then error("configuration line " .. tostring(line or "?") .. " needs a #RRGGBB colour") end
  return Color.pack(tonumber(red, 16), tonumber(green, 16), tonumber(blue, 16), 0xff)
end

local function defaults()
  return Tuning.defaults({
    theme = "kiwi",
    theme_mode = "named",
    theme_dark = "kiwi",
    theme_light = "light",
    theme_file = nil,
    live_config_reload = true,
    diagnostics_report = false,
    appearance = "system",
    resolved_appearance = "dark",
    font_family = FontDefaults.family,
    font_path = nil,
    font_size = 18,
    ligatures = false,
    contextual_alternates = false,
    scrollback_limit = 50000,
    scrollback_memory = 50 * 1024 * 1024, -- bytes per pane; the setting is in MiB
    rewind_memory = 8 * 1024 * 1024, -- bytes per pane; 0 records nothing
    restore_scrollback = false,
    restore_command_blocks = false,
    scrollbar = "always",
    command_map = true,
    progress_bar = true,
    overview_pinch = true,
    drag_to_merge = "shift",
    peek = true,
    command_timer = true,
    command_timer_after = 5,
    widgets = true,
    watch_interval = 2, -- seconds
    watch_highlight = "last", -- changes since the "last" run or the "start", or "off"
    watch_chart = true,
    watch_pause_hidden = false,
    fold_long_output = 0, -- lines; 0 folds nothing by itself
    ambiguous_width = 1,
    foreground = nil,
    background = nil,
    background_opacity = 1,
    custom_shader_animation = false,
    palette = {},
    selection_color = nil,
    search_color = nil,
    hyperlink_color = nil,
    command_region_color = nil,
    color_overrides = { palette = {} },
    command_regions = false,
    keybindings = {},
    command_palette_entries = {},
    session_ssh_hosts = {},
    profiles = {},
    hint_regexes = {},
    mouse_shift_capture = false,
    osc52_read = "deny",
    osc52_write = false,
    osc9_notifications = "off",
    clipboard_toast = true,
    copy_on_select = false,
    copy_format = "rich",
    cursor_click_to_move = true,
    cursor_style = "block",
    cursor_style_blink = true,
    minimum_contrast = 1,
    window_padding_x = 6,
    window_padding_y = 6,
    mouse_hide_while_typing = false,
    copy_animation = true,
    window_theme = "auto",
    ambient_mode = false,
    ambient_schedule = "sun",
    ambient_place = "auto",
    ambient_day_at = "07:00",
    ambient_night_at = "19:00",
    ambient_day_theme = "auto",
    ambient_night_theme = "auto",
    ambient_dawn_theme = "none",
    ambient_dusk_theme = "none",
    ambient_transition = 60,
    mascot = false,
    mascot_place = "pane",
    mascot_corner = "bottom-right",
    mascot_size = 48,
    mascot_liveliness = "normal",
    mascot_reacts = { running = true, results = true, agents = true, bells = true },
    mascot_after = 3,
    mascot_sleep = 300,
    clipboard_trim_trailing_spaces = true,
    confirm_close = true,
    clipboard_paste_protection = "careful", -- or true, which asks less, or false
    clipboard_paste_large = 1,
    clipboard_paste_suggest = true,
    clipboard_paste_strip_prompts = false,
    macos_option_as_alt = false,
    macos_auto_secure_input = true,
    activity_indicators = true,
    dock_badge = true,
    program_status_sound = false,
    notify_on_program_status = "never",
    undo_close_seconds = 10,
    quick_terminal_key = nil,
    quick_terminal_position = "top",
    quick_terminal_size = { { value = 50, unit = "%" } },
    quick_terminal_autohide = true,
    quick_terminal_animation_duration = 0.2,
    menu_bar_item = false,
    menu_bar_commands = true,
    menu_bar_icon = "filled",
    menu_bar_badge = "color",
    menu_bar_animation = true,
    menu_bar_states = { waiting = true, failed = true, running = true },
    menu_bar_text = "none",
    menu_bar_hide_when_idle = false,
    menu_bar_show = { waiting = true, running = true, failed = true, ["show-kiwi"] = true, ["new-window"] = true, ["quick-terminal"] = true, overview = true, about = true },
    menu_bar_list_length = 8,
    menu_bar_failed_minutes = 10,
    notch_panel = false,
    notch_show = { commands = true, results = true, pins = true, passwords = true, bells = false, agents = false },
    notch_when = "away",
    notch_after = 10,
    notch_stay = 4,
    notch_beside = { mark = true, time = true, name = false },
    notch_progress = "percent",
    notch_open = "hover",
    notch_hover_delay = 0.15,
    notch_haptics = true,
    notch_animation = true,
    notch_width = 420,
    notch_buttons = { ["new-window"] = true, ["quick-terminal"] = true, overview = true, settings = false },
    notch_display = "notch",
    notch_in_full_screen = true,
    palette_show = { tabs = true, projects = true, settings = true },
    palette_recent_commands = 8,
    command_history = "session",
    command_history_days = 90,
    agent_changes = true,
    inbox = false,
    notes_sidebar = false,
    notes_scope = "project",
    notes_folder = "",
    notes_width = 320,
    notes_font = "mono",
    notes_font_size = 13,
    notes_spelling = true,
    browser = true,
    browser_place = "sidebar",
    browser_width = 480,
    browser_page_width = "fit",
    browser_links = "local",
    browser_live_reload = true,
    browser_from_shell = true,
    browser_stream_network = false,
    browser_keep_data = true,
    browser_popups = true,
    browser_in_projects = true,
    browser_inspector = true,
    browser_scripts = false,
    compare_view = "side",
    compare_whitespace = "exact",
    compare_words = true,
    compare_context = 3,
    compare_font_size = 12,
    keep_awake_while_working = true,
    bell = "system",
    osc9_progress = "off",
    notify_on_command_finish = "never",
    notify_on_command_finish_after = 5,
    shell_integration = "auto",
    macos_applescript = true, macos_applescript_access = "state,control",
  })
end

local function assert_builtin_theme(name, line)
  if themes[name] == nil then error("configuration line " .. line .. " names an unknown theme: " .. name) end
  return name
end

local function parse_appearance(value, line)
  value = parse_string(value, line)
  if value ~= "system" and value ~= "dark" and value ~= "light" then
    error("configuration line " .. line .. " appearance must be system, dark, or light")
  end
  return value
end

local function parse_osc52_read_policy(value, line)
  value = parse_string(value, line)
  if value ~= "allow" and value ~= "deny" then
    error("configuration line " .. line .. " osc52-read must be allow or deny")
  end
  return value
end

local function parse_mouse_shift_capture(value, line)
  value = parse_string(value, line)
  if value == "true" then return true end
  if value == "false" then return false end
  if value == "always" or value == "never" then return value end
  error("configuration line " .. line .. " mouse-shift-capture must be true, false, always, or never")
end

local function parse_scrollbar_policy(value, line)
  value = parse_string(value, line)
  if value ~= "always" and value ~= "never" then
    error("configuration line " .. line .. " scrollbar must be always or never")
  end
  return value
end

-- The look of the title bar, find bar and sheets; nil follows macOS. A theme that
-- already follows macOS must, or the window could no longer tell when it changes.
function Config.window_appearance(config)
  if config.window_theme == "light" or config.window_theme == "dark" then return config.window_theme end
  if config.window_theme == "system" or config.theme_mode == "system" and config.appearance == "system" and not config.ambient_mode then return nil end
  return Contrast.is_dark(config.background) and "dark" or "light"
end

function Config.resolve_appearance(preference, system_appearance)
  assert(preference == "system" or preference == "dark" or preference == "light", "appearance preference must be system, dark, or light")
  if preference ~= "system" then return preference end
  return system_appearance == "light" and "light" or "dark"
end

local function empty_color_overrides()
  return { palette = {} }
end

local function apply_color_overrides(config)
  local overrides = config.color_overrides or empty_color_overrides()
  for _, field in ipairs({ "foreground", "background", "selection_color", "search_color", "hyperlink_color", "command_region_color" }) do
    if overrides[field] ~= nil then config[field] = overrides[field] end
  end
  for index, colour in pairs(overrides.palette or {}) do config.palette[index] = colour end
end

local function parse_osc9_policy(value, line)
  value = parse_string(value, line)
  if value ~= "off" and value ~= "system" then
    error("configuration line " .. line .. " OSC 9 policy must be off or system")
  end
  return value
end

local function parse_notify_policy(value, line, key)
  value = parse_string(value, line)
  if value ~= "never" and value ~= "unfocused" and value ~= "always" then
    error("configuration line " .. line .. " " .. key .. " must be never, unfocused, or always")
  end
  return value
end

local function parse_option_as_alt(value, line)
  if value == "left" or value == "right" or value == '"left"' or value == '"right"' then return (value:gsub('"', "")) end
  if value ~= "true" and value ~= "false" then error("configuration line " .. line .. " macos-option-as-alt must be true, false, left, or right") end
  return value == "true"
end

local function apply_theme(config, name, line)
  local theme = themes[assert_builtin_theme(name, line)]
  config.theme = name
  config.foreground = Config.parse_color(theme.foreground, line)
  config.background = Config.parse_color(theme.background, line)
  config.palette = {}
  for index, value in pairs(theme.palette or {}) do config.palette[index] = Config.parse_color(value, line) end
end

function Config.profile_colors(config, profile)
  if profile and profile.theme then
    local colors = {}
    apply_theme(colors, profile.theme, "profile " .. profile.name)
    return colors
  end
  return { foreground = config.foreground, background = config.background, palette = config.palette }
end

local quick_positions = { top = true, bottom = true, left = true, right = true, center = true }

-- "40%", "300px" or two of them: how far the window comes out, then its other side.
local function parse_quick_size(raw, line)
  local sizes = {}
  for part in (parse_string(raw, line) .. ","):gmatch("([^,]*),") do
    local digits, unit = part:match("^%s*(%d+)%s*(%%?p?x?)%s*$")
    local value = tonumber(digits)
    if not value or not (unit == "%" and value >= 10 and value <= 100 or unit == "px" and value >= 100 and value <= 10000) then
      error("configuration line " .. line .. " quick-terminal-size needs 10% to 100%, or 100px to 10000px")
    end
    sizes[#sizes + 1] = { value = value, unit = unit }
  end
  if #sizes > 2 then error("configuration line " .. line .. " quick-terminal-size takes at most two sizes") end
  return sizes
end

local function parse_profile(raw, line)
  local prefix = "configuration line " .. line .. " profile "
  local decoded, profile = pcall(require("kiwi.json").decode, raw, true)
  if not decoded or type(profile) ~= "table" then error(prefix .. "needs a JSON object") end
  local allowed = { name = true, label = true, command = true, directory = true, theme = true }
  for key in pairs(profile) do
    if not allowed[key] then error(prefix .. "has an unknown field: " .. tostring(key)) end
  end
  if not Launch.valid_profile_name(profile.name) then error(prefix .. "has an invalid name") end
  profile.label = profile.label == nil and profile.name or profile.label
  local valid_label = type(profile.label) == "string" and #profile.label <= 96
    and profile.label:find("%S") and not profile.label:find("%c")
  if valid_label then
    local decoder = require("kiwi.terminal.utf8").Decoder.new(function(_, _, replaced)
      if replaced then valid_label = false end
    end)
    for index = 1, #profile.label do decoder:feed_byte(profile.label:byte(index)) end
    decoder:finish()
  end
  if not valid_label then error(prefix .. "has an invalid label") end
  if profile.theme ~= nil and (type(profile.theme) ~= "string" or not themes[profile.theme]) then
    error(prefix .. "needs a built-in theme")
  end
  local accepted, reason = Launch.validate(profile)
  if not accepted then error(prefix .. reason) end
  return profile
end

function Config.find_profile(configuration, name)
  for _, profile in ipairs(configuration.profiles) do
    if profile.name == name then return profile end
  end
  return nil, "unknown profile: " .. name
end

local external_theme_keys = {
  ["background"] = true,
  ["command-region-color"] = true,
  ["foreground"] = true,
  ["hyperlink-color"] = true,
  ["search-color"] = true,
  ["selection-color"] = true,
}

function Config.parse_theme(text, source)
  assert(type(text) == "string", "theme text must be a string")
  source = source or "theme"
  if #text > Config.maximum_theme_bytes then error("theme " .. source .. " exceeds " .. Config.maximum_theme_bytes .. " bytes") end
  local theme = { palette = {} }
  local count = 0
  for raw_line in (text .. "\n"):gmatch("(.-)\n") do
    count = count + 1
    if count > Config.maximum_theme_lines then error("theme " .. source .. " exceeds " .. Config.maximum_theme_lines .. " lines") end
    local line = trim(raw_line)
    if line ~= "" and line:sub(1, 1) ~= "#" then
      local key, value = line:match("^([a-z][a-z0-9%-]*)%s*=%s*(.-)%s*$")
      if key == nil then error("theme line " .. count .. " must use key = value") end
      if external_theme_keys[key] then
        local colour = parse_string(value, count)
        Config.parse_color(colour, count)
        theme[key:gsub("%-", "_")] = colour
      else
        local palette_index = key:match("^palette%-(%d+)$")
        if palette_index == nil then error("theme line " .. count .. " has an unsafe key: " .. key) end
        palette_index = tonumber(palette_index)
        if palette_index > 255 then error("theme line " .. count .. " palette index must be 0 through 255") end
        theme.palette[palette_index] = Config.parse_color(value, count)
      end
    end
  end
  if theme.foreground == nil or theme.background == nil then error("theme " .. source .. " needs foreground and background colours") end
  return theme
end

function Config.load_theme(path)
  assert(type(path) == "string" and path:sub(1, 1) == "/" and not path:find("\0", 1, true), "theme-file must be an absolute NUL-free path")
  local handle = io.open(path, "rb")
  if handle == nil then error("could not open theme file: " .. path) end
  local text = handle:read(Config.maximum_theme_bytes + 1)
  handle:close()
  if text == nil then error("could not read theme file: " .. path) end
  return Config.parse_theme(text, path)
end

local function apply_external_theme(config, path, theme)
  config.theme = "external"
  config.theme_mode = "external"
  config.theme_file = path
  config.color_overrides = empty_color_overrides()
  config.foreground = Config.parse_color(theme.foreground, path)
  config.background = Config.parse_color(theme.background, path)
  config.palette = copy_table(theme.palette)
  for _, field in ipairs({ "selection_color", "search_color", "hyperlink_color", "command_region_color" }) do
    if theme[field] ~= nil then config[field] = theme[field] end
  end
end

-- "ss01, -zero, cv02=3" as OpenType tags and values.
local function parse_font_features(raw, line)
  local text, features = parse_string(raw, line), {}
  for item in (text .. ","):gmatch("%s*(.-)%s*,") do
    local sign, tag, value = item:match("^([+-]?)(%w%w%w%w)$")
    if not tag then sign = nil; tag, value = item:match("^(%w%w%w%w)%s*=%s*(%d%d?)$") end
    if not tag or #features >= 32 then error("configuration line " .. line .. " font-features needs up to 32 tags such as ss01, -zero, or cv02=3") end
    features[#features + 1] = { tag = tag, value = sign and (sign == "-" and 0 or 1) or tonumber(value) }
  end
  return features, text
end

local cursor_styles = { block = 1, underline = 3, bar = 5 }

-- The configured cursor as a DECSCUSR number.
function Config.cursor_style(config)
  return cursor_styles[config.cursor_style] + (config.cursor_style_blink and 0 or 1)
end

-- Settings that are one of a few words, a list of them, or a number between bounds.
local words = {
  ["menu-bar-icon"] = { "filled", "outline" }, ["menu-bar-badge"] = { "color", "plain" }, ["menu-bar-text"] = { "none", "count", "time" },
  ["notch-when"] = { "away", "always" }, ["notch-open"] = { "hover", "click" }, ["notch-progress"] = { "percent", "time" }, ["notch-display"] = { "notch", "menu-bar", "active" },
}
Config.lists = {
  ["menu-bar-states"] = { "waiting", "failed", "running" },
  ["menu-bar-show"] = { "waiting", "running", "failed", "show-kiwi", "new-window", "quick-terminal", "overview", "about" },
  ["notch-show"] = { "commands", "results", "pins", "passwords", "bells", "agents" },
  ["notch-beside"] = { "mark", "time", "name" },
  ["notch-buttons"] = { "new-window", "quick-terminal", "overview", "settings" },
  ["palette-show"] = { "tabs", "projects", "settings" },
}
local bounds = { ["menu-bar-list-length"] = { 1, 30 }, ["menu-bar-failed-minutes"] = { 0, 1440 },
  ["notch-after"] = { 1, 3600 }, ["notch-stay"] = { 0, 60 }, ["notch-width"] = { 360, 600 } }

local function sentence(names, last)
  return #names < 2 and names[1] or table.concat(names, ", ", 1, #names - 1) .. " " .. last .. " " .. names[#names]
end

local decimals = {}
for key, choices in pairs(Tuning.words) do words[key] = choices end
for key, names in pairs(Tuning.lists) do Config.lists[key] = names end
for _, one in ipairs(Tuning.integers) do bounds[one[1]] = { one[3], one[4] } end
for _, one in ipairs(Tuning.numbers) do decimals[one[1]] = { one[3], one[4] } end

local function apply_choice(config, key, raw, line)
  local field = key:gsub("-", "_")
  if words[key] then
    local value, known = parse_string(raw, line), false
    for _, word in ipairs(words[key]) do known = known or word == value end
    if not known then error("configuration line " .. line .. " " .. key .. " must be " .. sentence(words[key], "or")) end
    config[field] = value
  elseif Config.lists[key] then
    local chosen = {}
    for _, name in ipairs(Config.lists[key]) do chosen[name] = false end
    for name in (parse_string(raw, line) .. ","):gmatch("%s*([^,]*),") do
      name = name:gsub("%s+$", "")
      if name ~= "none" then
        if chosen[name] == nil then error("configuration line " .. line .. " " .. key .. " lists " .. sentence(Config.lists[key], "and")) end
        chosen[name] = true
      end
    end
    config[field] = chosen
  elseif bounds[key] then config[field] = parse_integer(raw, line, bounds[key][1], bounds[key][2])
  elseif decimals[key] then
    local value, least, most = tonumber(parse_string(raw, line)), decimals[key][1], decimals[key][2]
    if not value or not (value >= least and value <= most) then error("configuration line " .. line .. " " .. key .. " must be " .. least .. " to " .. most) end
    config[field] = value
  elseif key == "word-separators" then
    local value = parse_string(raw, line)
    if not Tuning.word_breaks(value) then error("configuration line " .. line .. " word-separators must be paths, words, or the characters themselves, without letters and digits") end
    config.word_separators = value
  else return false end
  return true
end

local text_choices = { ["notes-scope"] = "project shared", ["notes-font"] = "mono system", ["browser-place"] = "sidebar window", ["browser-page-width"] = "fit phone tablet laptop desktop", ["browser-links"] = "never local all", ["compare-view"] = "side inline", ["compare-whitespace"] = "exact ends ignore" }

local browser_switches = { browser = true, ["browser-live-reload"] = true, ["browser-from-shell"] = true, ["browser-stream-network"] = true, ["browser-keep-data"] = true, ["browser-popups"] = true, ["browser-in-projects"] = true,
  ["browser-inspector"] = true, ["browser-scripts"] = true }

local function apply_value(config, key, raw, line)
  if apply_choice(config, key, raw, line) then return end
  if key == "font-family" then
    config.font_family = parse_string(raw, line)
  elseif key == "font-family-bold" or key == "font-family-italic" or key == "font-family-bold-italic" then
    config[(key:gsub("-", "_"))] = parse_string(raw, line)
  elseif key == "font-features" then
    config.font_features, config.font_features_text = parse_font_features(raw, line)
  elseif key == "font-path" then
    config.font_path = parse_string(raw, line)
  elseif key == "live-config-reload" then
    config.live_config_reload = parse_boolean(raw, line)
  elseif key == "diagnostics-report" then
    config.diagnostics_report = parse_boolean(raw, line)
  elseif key == "clipboard-toast" then
    config.clipboard_toast = parse_boolean(raw, line)
  elseif key == "copy-on-select" then
    config.copy_on_select = parse_boolean(raw, line)
  elseif key == "copy-format" then
    config.copy_format = parse_string(raw, line)
    if config.copy_format ~= "rich" and config.copy_format ~= "plain" then error("configuration line " .. line .. " copy-format must be rich or plain") end
  elseif key == "cursor-click-to-move" then
    config.cursor_click_to_move = parse_boolean(raw, line)
  elseif key == "cursor-style" then
    config.cursor_style = parse_string(raw, line)
    if not cursor_styles[config.cursor_style] then error("configuration line " .. line .. " cursor-style must be block, bar, or underline") end
  elseif key == "cursor-style-blink" then
    config.cursor_style_blink = parse_boolean(raw, line)
  elseif key == "minimum-contrast" then
    local contrast = tonumber(parse_string(raw, line))
    if contrast == nil or not (contrast >= 1 and contrast <= 21) then
      error("configuration line " .. line .. " minimum-contrast must be between 1 and 21")
    end
    config.minimum_contrast = contrast
  elseif key == "window-padding-x" then
    config.window_padding_x = parse_integer(raw, line, 0, 200)
  elseif key == "window-padding-y" then
    config.window_padding_y = parse_integer(raw, line, 0, 200)
  elseif key == "mouse-hide-while-typing" then
    config.mouse_hide_while_typing = parse_boolean(raw, line)
  elseif key == "copy-animation" then
    config.copy_animation = parse_boolean(raw, line)
  elseif key:sub(1, 8) == "ambient-" then
    require("kiwi.app.ambient").parse_setting(config, key, raw, line, function(name) return themes[name] ~= nil end)
  elseif key:sub(1, 6) == "mascot" then
    require("kiwi.app.mascot").parse_setting(config, key, raw, line)
  elseif key == "window-theme" then
    if raw ~= "auto" and raw ~= "system" and raw ~= "light" and raw ~= "dark" then
      error("configuration line " .. line .. " window-theme must be auto, system, light, or dark")
    end
    config.window_theme = raw
  elseif key == "clipboard-trim-trailing-spaces" then
    config.clipboard_trim_trailing_spaces = parse_boolean(raw, line)
  elseif key == "clipboard-paste-protection" then
    if raw ~= "true" and raw ~= "false" and raw ~= "careful" then error("configuration line " .. line .. " clipboard-paste-protection must be true, false or careful") end
    config.clipboard_paste_protection = raw == "careful" and raw or raw == "true"
  elseif key == "clipboard-paste-large" then
    config.clipboard_paste_large = parse_integer(raw, line, 0, 16)
  elseif key == "clipboard-paste-suggest" then
    config.clipboard_paste_suggest = parse_boolean(raw, line)
  elseif key == "clipboard-paste-strip-prompts" then
    config.clipboard_paste_strip_prompts = parse_boolean(raw, line)
  elseif key == "confirm-close" then
    config.confirm_close = parse_boolean(raw, line)
  elseif key == "macos-auto-secure-input" then
    config.macos_auto_secure_input = parse_boolean(raw, line)
  elseif key == "macos-option-as-alt" then
    config.macos_option_as_alt = parse_option_as_alt(raw, line)
  elseif key == "undo-close-seconds" then
    config.undo_close_seconds = parse_integer(raw, line, 0, 600)
  elseif key == "quick-terminal-key" then
    local value = parse_string(raw, line)
    config.quick_terminal_key = value ~= "none" and Actions.global_key(value, line) or nil
  elseif key == "quick-terminal-position" then
    config.quick_terminal_position = parse_string(raw, line)
    if not quick_positions[config.quick_terminal_position] then error("configuration line " .. line .. " quick-terminal-position must be top, bottom, left, right or center") end
  elseif key == "quick-terminal-size" then
    config.quick_terminal_size = parse_quick_size(raw, line)
  elseif key == "quick-terminal-autohide" then
    config.quick_terminal_autohide = parse_boolean(raw, line)
  elseif key == "quick-terminal-animation-duration" then
    local value = tonumber(parse_string(raw, line))
    if not value or not (value >= 0 and value <= 1) then error("configuration line " .. line .. " quick-terminal-animation-duration must be 0 to 1 second") end
    config.quick_terminal_animation_duration = value
  elseif key == "menu-bar-item" or key == "menu-bar-animation" or key == "menu-bar-hide-when-idle" then
    config[(key:gsub("-", "_"))] = parse_boolean(raw, line)
  elseif key == "notch-panel" or key == "notch-haptics" or key == "notch-animation" or key == "notch-in-full-screen" then
    config[(key:gsub("-", "_"))] = parse_boolean(raw, line)
  elseif key == "notch-hover-delay" then
    local value = tonumber(parse_string(raw, line))
    if not value or not (value >= 0 and value <= 2) then error("configuration line " .. line .. " notch-hover-delay must be 0 to 2 seconds") end
    config.notch_hover_delay = value
  elseif key == "palette-recent-commands" then
    config.palette_recent_commands = parse_integer(raw, line, 0, 50)
  elseif key == "command-history" then
    local value = parse_string(raw, line)
    if value ~= "off" and value ~= "session" and value ~= "saved" then error("configuration line " .. line .. " command-history must be off, session or saved") end
    config.command_history = value
  elseif key == "command-history-days" then
    config.command_history_days = parse_integer(raw, line, 0, 3650)
  elseif key == "inbox" then
    config.inbox = parse_boolean(raw, line)
  elseif key == "notes-sidebar" or key == "notes-spelling" or key == "compare-words" then
    config[(key:gsub("-", "_"))] = parse_boolean(raw, line)
  elseif browser_switches[key] then config[(key:gsub("-", "_"))] = parse_boolean(raw, line)
  elseif key == "browser-width" then config.browser_width = parse_integer(raw, line, 300, 3000)
  elseif key == "notes-width" then config.notes_width = parse_integer(raw, line, 220, 800)
  elseif key == "notes-font-size" or key == "compare-font-size" then config[(key:gsub("-", "_"))] = parse_integer(raw, line, 8, 48)
  elseif key == "compare-context" then config.compare_context = parse_integer(raw, line, 0, 100)
  elseif text_choices[key] or key == "notes-scope" or key == "notes-font" or key == "compare-view" or key == "compare-whitespace" then
    local value, allowed = parse_string(raw, line), text_choices[key]
    if not (" " .. allowed .. " "):find(" " .. value .. " ", 1, true) or value == "" then error("configuration line " .. line .. " " .. key .. " must be one of: " .. allowed:gsub(" ", ", ")) end
    config[(key:gsub("-", "_"))] = value
  elseif key == "notes-folder" then
    local value = parse_string(raw, line)
    if value ~= "" and not value:find("^~?/") and value ~= "~" then error("configuration line " .. line .. " notes-folder must start with / or ~/") end
    config.notes_folder = value
  elseif key == "agent-changes" then
    config.agent_changes = parse_boolean(raw, line)
  elseif key == "keep-awake-while-working" then
    config.keep_awake_while_working = parse_boolean(raw, line)
  elseif key == "menu-bar-commands" then
    config.menu_bar_commands = parse_boolean(raw, line)
  elseif key == "dock-badge" then
    config.dock_badge = parse_boolean(raw, line)
  elseif key == "program-status-sound" then
    config.program_status_sound = parse_boolean(raw, line)
  elseif key == "notify-on-program-status" then
    config.notify_on_program_status = parse_notify_policy(raw, line, key)
  elseif key == "activity-indicators" then
    config.activity_indicators = parse_boolean(raw, line)
  elseif key == "font-size" then
    config.font_size = parse_integer(raw, line, 1, 256)
  elseif key == "ligatures" then
    config.ligatures = parse_boolean(raw, line)
  elseif key == "contextual-alternates" then
    config.contextual_alternates = parse_boolean(raw, line)
  elseif key == "scrollback-limit" then
    config.scrollback_limit = parse_integer(raw, line, 0, 1000000)
  elseif key == "scrollback-memory" then
    config.scrollback_memory = parse_integer(raw, line, 1, 4096) * 1024 * 1024
  elseif key == "rewind-memory" then
    config.rewind_memory = parse_integer(raw, line, 0, 1024) * 1024 * 1024
  elseif key == "restore-scrollback" then
    config.restore_scrollback = parse_boolean(raw, line)
  elseif key == "restore-command-blocks" then
    config.restore_command_blocks = parse_boolean(raw, line)
  elseif key == "scrollbar" then
    config.scrollbar = parse_scrollbar_policy(raw, line)
  elseif key == "peek" then
    config.peek = parse_boolean(raw, line)
  elseif key == "drag-to-merge" then
    local value = parse_string(raw, line)
    if value ~= "shift" and value ~= "pause" and value ~= "never" then error("configuration line " .. line .. " drag-to-merge must be shift, pause or never") end
    config.drag_to_merge = value
  elseif key == "overview-pinch" then
    config.overview_pinch = parse_boolean(raw, line)
  elseif key == "progress-bar" then
    config.progress_bar = parse_boolean(raw, line)
  elseif key == "command-map" then
    config.command_map = parse_boolean(raw, line)
  elseif key == "command-timer" then
    config.command_timer = parse_boolean(raw, line)
  elseif key == "command-timer-after" then
    config.command_timer_after = parse_integer(raw, line, 1, 86400)
  elseif key == "widgets" then
    config.widgets = parse_boolean(raw, line)
  elseif key == "watch-interval" then
    config.watch_interval = parse_integer(raw, line, 1, 86400)
  elseif key == "watch-highlight" then
    if raw ~= "last" and raw ~= "start" and raw ~= "off" then error("configuration line " .. line .. " watch-highlight must be last, start or off") end
    config.watch_highlight = raw
  elseif key == "watch-chart" then
    config.watch_chart = parse_boolean(raw, line)
  elseif key == "watch-pause-hidden" then
    config.watch_pause_hidden = parse_boolean(raw, line)
  elseif key == "fold-long-output" then
    config.fold_long_output = parse_integer(raw, line, 0, 1000000)
  elseif key == "bell" then
    local bell = parse_string(raw, line):lower()
    if bell ~= "system" and bell ~= "attention" and bell ~= "off" then
      error("configuration line " .. line .. " bell must be system, attention, or off")
    end
    config.bell = bell
  elseif key == "tab-bar-position" then
    -- Tabs are always at the top. The key stays so existing "top" lines load.
    if parse_string(raw, line):lower() ~= "top" then
      error("configuration line " .. line .. " tab-bar-position was removed: tabs are always at the top")
    end
  elseif key == "ambiguous-width" then
    config.ambiguous_width = parse_integer(raw, line, 1, 2)
  elseif key == "foreground" then
    config.foreground = Config.parse_color(raw, line)
    config.color_overrides.foreground = config.foreground
  elseif key == "custom-shader" then
    local path = parse_string(raw, line)
    if #path > 4096 or path:find("%z") or path:find("[\r\n]") then
      error("configuration line " .. line .. " custom-shader needs a bounded file path")
    end
    config.custom_shader = path ~= "" and path or nil
    config.custom_shader_source, config.custom_shaders = nil, nil
  elseif key == "script" then
    local path = parse_string(raw, line)
    if #path > 4096 or path:find("%z") or path:find("[\r\n]") then
      error("configuration line " .. line .. " script needs a bounded file path")
    end
    config.script = path ~= "" and path or nil
    config.script_source = nil
  elseif key == "custom-shader-animation" then
    config.custom_shader_animation = parse_boolean(raw, line)
  elseif key == "background-opacity" then
    local opacity = tonumber(parse_string(raw, line))
    if opacity == nil or opacity ~= opacity or opacity < 0 or opacity > 1 then
      error("configuration line " .. line .. " background-opacity must be between 0 and 1")
    end
    config.background_opacity = opacity
  elseif key == "background" then
    config.background = Config.parse_color(raw, line)
    config.color_overrides.background = config.background
  elseif key == "selection-color" then
    config.selection_color = parse_string(raw, line)
    Config.parse_color(config.selection_color, line)
    config.color_overrides.selection_color = config.selection_color
  elseif key == "search-color" then
    config.search_color = parse_string(raw, line)
    Config.parse_color(config.search_color, line)
    config.color_overrides.search_color = config.search_color
  elseif key == "hyperlink-color" then
    config.hyperlink_color = parse_string(raw, line)
    Config.parse_color(config.hyperlink_color, line)
    config.color_overrides.hyperlink_color = config.hyperlink_color
  elseif key == "command-region-color" then
    config.command_region_color = parse_string(raw, line)
    Config.parse_color(config.command_region_color, line)
    config.color_overrides.command_region_color = config.command_region_color
  elseif key == "command-regions" then
    config.command_regions = parse_boolean(raw, line)
  elseif key == "mouse-shift-capture" then
    config.mouse_shift_capture = parse_mouse_shift_capture(raw, line)
  elseif key == "keybind" then
    if #config.keybindings >= Actions.maximum_bindings then
      error("configuration line " .. line .. " exceeds " .. Actions.maximum_bindings .. " keybindings")
    end
    config.keybindings[#config.keybindings + 1] = Actions.parse(parse_string(raw, line), line)
  elseif key == "command-palette-entry" then
    if #config.command_palette_entries >= Actions.maximum_palette_directives then
      error("configuration line " .. line .. " exceeds " .. Actions.maximum_palette_directives .. " command-palette directives")
    end
    config.command_palette_entries[#config.command_palette_entries + 1] = Actions.parse_palette_entry(raw, line)
  elseif key == "hint-regex" then
    local action, pattern = parse_string(raw, line):match("^([a-z%-]+)%s*|%s*(.+)$")
    if action ~= "copy" and action ~= "open" and action ~= "open-path" then
      error("configuration line " .. line .. " hint-regex requires copy, open or open-path followed by | and a pattern")
    end
    if #config.hint_regexes >= 8 then error("configuration line " .. line .. " exceeds eight hint-regex rules") end
    local program, reason = Regex.compile(pattern)
    if not program then error("configuration line " .. line .. " invalid hint regex: " .. reason) end
    config.hint_regexes[#config.hint_regexes + 1] = { action = action, program = program }
  elseif key == "profile" then
    if #config.profiles >= 16 then error("configuration line " .. line .. " exceeds 16 profiles") end
    local profile = parse_profile(raw, line)
    if Config.find_profile(config, profile.name) then
      error("configuration line " .. line .. " repeats profile " .. profile.name)
    end
    config.profiles[#config.profiles + 1] = profile
  elseif key == "session-ssh-host" then
    local host = parse_string(raw, line)
    if #host > 64 or not host:match("^[A-Za-z0-9][A-Za-z0-9._@%-]*$") then
      error("configuration line " .. line .. " session-ssh-host needs an SSH alias or user@host of at most 64 bytes")
    end
    for _, configured in ipairs(config.session_ssh_hosts) do
      if configured == host then error("configuration line " .. line .. " repeats session-ssh-host") end
    end
    if #config.session_ssh_hosts == 16 then error("configuration line " .. line .. " exceeds 16 session SSH hosts") end
    config.session_ssh_hosts[#config.session_ssh_hosts + 1] = host
  elseif key == "osc52-write" then
    config.osc52_write = parse_boolean(raw, line)
  elseif key == "osc52-read" then
    config.osc52_read = parse_osc52_read_policy(raw, line)
  elseif key == "osc9-notifications" then
    config.osc9_notifications = parse_osc9_policy(raw, line)
  elseif key == "osc9-progress" then
    config.osc9_progress = parse_osc9_policy(raw, line)
  elseif key == "notify-on-command-finish" then
    config.notify_on_command_finish = parse_notify_policy(raw, line, key)
  elseif key == "notify-on-command-finish-after" then
    config.notify_on_command_finish_after = parse_integer(raw, line, 0, 86400)
  elseif key == "shell-integration" then
    local mode = parse_string(raw, line)
    if mode ~= "auto" and mode ~= "none" then error("configuration line " .. line .. " shell-integration must be auto or none") end
    config.shell_integration = mode
  elseif key == "macos-applescript" then
    config.macos_applescript = parse_boolean(raw, line)
  elseif key == "macos-applescript-access" then
    local access = parse_string(raw, line):gsub("%s", "")
    local granted, reason = require("kiwi.app.control_schema").access(access)
    if not granted then error("configuration line " .. line .. " macos-applescript-access: " .. reason) end
    config.macos_applescript_access = access
  else
    local palette_index = key:match("^palette%-(%d+)$")
    if palette_index == nil then error("configuration line " .. line .. " has an unknown key: " .. key) end
    palette_index = tonumber(palette_index)
    if palette_index > 255 then error("configuration line " .. line .. " palette index must be 0 through 255") end
    config.palette[palette_index] = Config.parse_color(raw, line)
    config.color_overrides.palette[palette_index] = config.palette[palette_index]
  end
end

function Config.parse(text, source, base, options)
  options = options or {}
  assert(type(text) == "string", "configuration text must be a string")
  if #text > Config.maximum_bytes then error("configuration " .. (source or "input") .. " exceeds " .. Config.maximum_bytes .. " bytes") end
  local assignments, imports = {}, {}
  local count = 0
  for raw_line in (text .. "\n"):gmatch("(.-)\n") do
    count = count + 1
    if count > Config.maximum_lines then error("configuration " .. (source or "input") .. " exceeds " .. Config.maximum_lines .. " lines") end
    local line = trim(raw_line)
    if line ~= "" and line:sub(1, 1) ~= "#" then
      local key, value = line:match("^([a-z][a-z0-9%-]*)%s*=%s*(.-)%s*$")
      if key == nil then error("configuration line " .. count .. " must use key = value") end
      if key ~= "import" and not Keys.find(key) and not key:find("^palette%-%d+$") then error("configuration line " .. count .. " has an unknown key: " .. key) end
      local target = key == "import" and imports or assignments
      target[#target + 1] = { key = key, value = value, line = count }
    end
  end
  for _, assignment in ipairs(imports) do
    if not options.import then error("configuration line " .. assignment.line .. " import requires a file") end
    local path = parse_string(assignment.value, assignment.line)
    if path == "" or path:find("%c") or #path > Filesystem.maximum_path_bytes then
      error("configuration line " .. assignment.line .. " invalid import path")
    end
    base = options.import(path, base)
  end
  local config = base and copy_table(base) or defaults()
  local requested_theme
  local requested_theme_line
  local requested_theme_file
  local requested_theme_file_line
  local theme_settings_changed = false
  for _, assignment in ipairs(assignments) do
    if assignment.key == "theme" then
      local name = parse_string(assignment.value, assignment.line)
      if name ~= "system" then assert_builtin_theme(name, assignment.line) end
      requested_theme = name
      requested_theme_line = assignment.line
      theme_settings_changed = true
    elseif assignment.key == "theme-dark" then
      config.theme_dark = assert_builtin_theme(parse_string(assignment.value, assignment.line), assignment.line)
      theme_settings_changed = true
    elseif assignment.key == "theme-light" then
      config.theme_light = assert_builtin_theme(parse_string(assignment.value, assignment.line), assignment.line)
      theme_settings_changed = true
    elseif assignment.key == "appearance" then
      config.appearance = parse_appearance(assignment.value, assignment.line)
      theme_settings_changed = true
    elseif assignment.key == "theme-file" then
      requested_theme_file = parse_string(assignment.value, assignment.line)
      requested_theme_file_line = assignment.line
      theme_settings_changed = true
    end
  end
  if requested_theme ~= nil and requested_theme_file ~= nil then
    error("configuration line " .. requested_theme_file_line .. " cannot combine theme-file with theme")
  end
  if requested_theme_file ~= nil then
    local loader = options.theme_loader
    if loader == nil then error("configuration line " .. requested_theme_file_line .. " theme-file needs a trusted theme loader") end
    apply_external_theme(config, requested_theme_file, loader(requested_theme_file))
  elseif requested_theme ~= nil then
    config.color_overrides = empty_color_overrides()
    if requested_theme == "system" then
      config.theme_file = nil
      config.theme_mode = "system"
      config.resolved_appearance = Config.resolve_appearance(config.appearance, options.appearance)
      apply_theme(config, config.resolved_appearance == "light" and config.theme_light or config.theme_dark, requested_theme_line)
      config.theme_mode = "system"
    else
      config.theme_file = nil
      config.theme_mode = "named"
      apply_theme(config, requested_theme, requested_theme_line)
    end
  elseif config.foreground == nil then
    apply_theme(config, config.theme, 0)
  elseif theme_settings_changed and config.theme_mode == "system" then
    config.resolved_appearance = Config.resolve_appearance(config.appearance, options.appearance)
    apply_theme(config, config.resolved_appearance == "light" and config.theme_light or config.theme_dark, "appearance")
    apply_color_overrides(config)
    config.theme_mode = "system"
  end
  local shaders = {}
  for _, assignment in ipairs(assignments) do
    if assignment.key ~= "theme" and assignment.key ~= "theme-dark" and assignment.key ~= "theme-light"
      and assignment.key ~= "appearance" and assignment.key ~= "theme-file" then
      apply_value(config, assignment.key, assignment.value, assignment.line)
      if assignment.key == "custom-shader" then
        -- Lines in one file run in order, as in Ghostty. The first one replaces what an import or an earlier file chose.
        local path = config.custom_shader
        if path and path:sub(1, 1) ~= "/" then path = (source and source:match("^(.*)/[^/]+$") or ".") .. "/" .. path end
        if path then shaders[#shaders + 1] = { path = path } else shaders = {} end
        if #shaders > Config.maximum_shaders then error("configuration line " .. assignment.line .. " at most " .. Config.maximum_shaders .. " custom-shader lines can be used") end
        config.custom_shader = shaders[1] and shaders[1].path
        config.custom_shaders = shaders[1] and copy_table(shaders) or nil
      end
      if assignment.key == "script" and config.script and config.script:sub(1, 1) ~= "/" then
        config.script = (source and source:match("^(.*)/[^/]+$") or ".") .. "/" .. config.script
      end
    end
  end
  Actions.palette_entries(config.command_palette_entries)
  return config
end

function Config.default_paths(environment)
  environment = environment or os.getenv
  local paths = {}
  local xdg = environment("XDG_CONFIG_HOME")
  local home = environment("HOME")
  if type(xdg) == "string" and #xdg > 0 then
    paths[#paths + 1] = xdg .. "/kiwi/config"
  elseif type(home) == "string" and #home > 0 then
    paths[#paths + 1] = home .. "/.config/kiwi/config"
  end
  if type(home) == "string" and #home > 0 then
    paths[#paths + 1] = home .. "/Library/Application Support/io.github.gongahkia.kiwi/config"
  end
  return paths
end

function Config.default_path(environment)
  return Config.default_paths(environment)[1]
end

function Config.edit_path(explicit_path, loaded_path, environment)
  if loaded_path ~= nil then
    assert(type(loaded_path) == "string" and #loaded_path > 0 and not loaded_path:find("\0", 1, true), "loaded configuration path must be non-empty and NUL-free")
    return loaded_path
  end
  if explicit_path ~= nil then
    assert(type(explicit_path) == "string" and #explicit_path > 0 and not explicit_path:find("\0", 1, true), "explicit configuration path must be non-empty and NUL-free")
    return explicit_path
  end
  local paths = Config.default_paths(environment)
  return paths[#paths]
end

function Config.apply_environment(config, environment)
  environment = environment or os.getenv
  local values = {
    ["font-path"] = environment("KIWI_FONT"),
    ["font-family"] = environment("KIWI_FONT_FAMILY"),
    ["font-size"] = environment("KIWI_FONT_PX"),
    ["ligatures"] = environment("KIWI_LIGATURES") == "1" and "true" or environment("KIWI_LIGATURES") == "0" and "false" or nil,
    ["contextual-alternates"] = environment("KIWI_CALT") == "1" and "true" or environment("KIWI_CALT") == "0" and "false" or nil,
    ["scrollback-limit"] = environment("KIWI_SCROLLBACK"),
    ["scrollbar"] = environment("KIWI_SCROLLBAR"),
    ["ambiguous-width"] = environment("KIWI_AMBIGUOUS_WIDTH"),
    ["selection-color"] = environment("KIWI_SELECTION_COLOR"),
    ["search-color"] = environment("KIWI_SEARCH_COLOR"),
    ["hyperlink-color"] = environment("KIWI_HYPERLINK_COLOR"),
    ["command-region-color"] = environment("KIWI_COMMAND_REGION_COLOR"),
    ["command-regions"] = environment("KIWI_COMMAND_REGIONS") == "1" and "true" or environment("KIWI_COMMAND_REGIONS") == "0" and "false" or nil,
    ["mouse-shift-capture"] = environment("KIWI_MOUSE_SHIFT_CAPTURE"),
    ["osc52-read"] = environment("KIWI_OSC52_READ"),
    ["osc52-write"] = environment("KIWI_OSC52_WRITE") == "1" and "true" or environment("KIWI_OSC52_WRITE") == "0" and "false" or nil,
    ["notify-on-command-finish"] = environment("KIWI_NOTIFY_ON_COMMAND_FINISH"),
    ["notify-on-command-finish-after"] = environment("KIWI_NOTIFY_ON_COMMAND_FINISH_AFTER"),
    ["shell-integration"] = environment("KIWI_SHELL_INJECTION"),
  }
  for key, value in pairs(values) do
    if value ~= nil and value ~= "" then apply_value(config, key, value, "environment " .. key) end
  end
  return config
end

local function quoted_command_line_value(value)
  if type(value) ~= "string" or value == "" or value:find("\0", 1, true) then
    error("command-line configuration values must be non-empty NUL-free strings")
  end
  for index = 1, #value do
    local byte = value:byte(index)
    if byte < 0x20 or byte == 0x7f then
      error("command-line configuration values cannot contain control bytes")
    end
  end
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

function Config.apply_command_line(config, overrides, options)
  assert(type(config) == "table", "command-line configuration needs a configuration table")
  assert(type(overrides) == "table", "command-line configuration overrides must be a table")
  if #overrides == 0 then return config end
  local lines = {}
  for index, override in ipairs(overrides) do
    if type(override) ~= "table" or command_line_keys[override.key] ~= true then
      error("command-line configuration override " .. index .. " has an unsupported key")
    end
    lines[index] = override.key .. " = " .. quoted_command_line_value(override.value)
  end
  return Config.parse(table.concat(lines, "\n"), "command line", config, options)
end

function Config.load(path, environment, options)
  options = options or {}
  local explicit = path ~= nil
  local paths = explicit and { path } or Config.default_paths(environment)
  local function dependency(candidate)
    if options.on_dependency then options.on_dependency(candidate) end
  end
  for _, candidate in ipairs(paths) do dependency(candidate) end
  local function theme_loader(candidate)
    dependency(candidate)
    return (options.theme_loader or Config.load_theme)(candidate)
  end
  local visiting, depth, files = {}, 0, 0
  local function read(candidate, base, required)
    if depth > 0 then dependency(candidate) end
    if #candidate > Filesystem.maximum_path_bytes then error("configuration path is too long: " .. candidate) end
    local canonical = Filesystem.realpath(candidate)
    if canonical and visiting[canonical] then error("configuration import cycle at " .. candidate) end
    if depth >= 8 or files >= 32 then error("configuration imports exceed 8 levels or 32 files") end
    local handle, unopened, code = io.open(candidate, "rb")
    if handle == nil then
      if required then error("could not open configuration file: " .. candidate) end
      if code ~= 2 and code ~= 20 then error("could not open configuration file: " .. tostring(unopened)) end -- it is there, so its settings are wanted
      return base, false
    end
    local text, reason = handle:read(Config.maximum_bytes + 1)
    handle:close()
    if reason then error("could not read configuration file: " .. candidate .. ": " .. tostring(reason)) end
    local identity = canonical or candidate
    depth, files, visiting[identity] = depth + 1, files + 1, true
    local result = Config.parse(text or "", candidate, base, {
      appearance = options.appearance,
      theme_loader = theme_loader,
      import = function(imported, inherited)
        if imported:sub(1, 1) ~= "/" then
          imported = (candidate:match("^(.*)/[^/]+$") or ".") .. "/" .. imported
        end
        local fine, result, found = pcall(read, imported, inherited, true)
        if not fine then error(tostring(result):find(" (in ", 1, true) and result or tostring(result) .. " (in " .. imported .. ")", 0) end
        return result, found
      end,
    })
    depth, visiting[identity] = depth - 1, nil
    return result, true
  end
  local config = Config.parse("", "defaults")
  local loaded_path
  for _, candidate in ipairs(paths) do
    local loaded
    config, loaded = read(candidate, config, explicit)
    if loaded then loaded_path = candidate end
  end
  config = Config.apply_environment(config, environment)
  config = Config.apply_command_line(config, options.command_line_overrides or {}, {
    appearance = options.appearance,
    theme_loader = theme_loader,
  })
  config.path = loaded_path
  for index, shader in ipairs(config.custom_shaders or {}) do
    dependency(shader.path)
    local file, reason = io.open(shader.path, "rb")
    if not file then error("could not open custom shader " .. shader.path .. ": " .. tostring(reason)) end
    local source = file:read(Config.maximum_shader_bytes + 1)
    file:close()
    if not source or #source == 0 or #source > Config.maximum_shader_bytes or source:find("%z") then
      error("custom shader must contain 1 through " .. Config.maximum_shader_bytes .. " bytes of NUL-free WGSL or GLSL")
    end
    shader.source = source
    if index == 1 then config.custom_shader_source = source end
  end
  if config.script then
    -- Watched like an import, so editing the script reloads it.
    dependency(config.script)
    local file, reason = io.open(config.script, "rb")
    if not file then error("could not open script " .. config.script .. ": " .. tostring(reason)) end
    local source = file:read(Config.maximum_script_bytes + 1) or ""
    file:close()
    if #source > Config.maximum_script_bytes or source:find("%z") then
      error("script must contain at most " .. Config.maximum_script_bytes .. " bytes of NUL-free Lua")
    end
    config.script_source = source
  end
  return config, loaded_path
end

function Config.theme_names()
  local names = {}
  for name in pairs(themes) do names[#names + 1] = name end
  table.sort(names)
  return names
end

local function equal_value(left, right, root)
  if type(left) ~= type(right) then return false end
  if type(left) ~= "table" then return left == right end
  for key, value in pairs(left) do
    if not (root and (key == "host_effects" or key == "path")) and not equal_value(value, right[key], false) then return false end
  end
  for key in pairs(right) do
    if not (root and (key == "host_effects" or key == "path")) and left[key] == nil then return false end
  end
  return true
end

function Config.equivalent(left, right)
  return equal_value(left, right, true)
end

return Config
