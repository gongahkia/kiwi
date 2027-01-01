-- Every setting Kiwi knows: the one list behind the parser (an unlisted key is an error), the control API's
-- settings actions and the test that proves each one reloads. A new setting needs a line here first.
--
-- `applies`: "now" in every open window, "new shells" only in tabs and panes opened afterwards, or "never"
-- for a name that is only still accepted. `sample`: a valid value other than the default, for the test.
-- `many`: every line counts, not only the last.
local Keys = { list = {}, by_name = {} }

local function now(...)
  for index = 1, select("#", ...), 2 do Keys.list[#Keys.list + 1] = { name = select(index, ...), sample = (select(index + 1, ...)), applies = "now" } end
end
local function many(...)
  local first = #Keys.list + 1
  now(...)
  for index = first, #Keys.list do Keys.list[index].many = true end
end

now("theme", "nord", "theme-dark", "nord", "theme-light", "solarized-light", "appearance", "light", "theme-file", "@theme",
  "foreground", "#123456", "background", "#123456", "selection-color", "#123456", "search-color", "#123456", "hyperlink-color", "#123456",
  "command-region-color", "#123456", "background-opacity", "0.9", "minimum-contrast", "4.5", "window-theme", "dark",
  "custom-shader-animation", "true", "window-padding-x", "12", "window-padding-y", "12")
now("font-family", "Courier", "font-family-bold", "Courier", "font-family-italic", "Courier", "font-family-bold-italic", "Courier",
  "font-path", "/System/Library/Fonts/Menlo.ttc", "font-features", "zero", "font-size", "21", "ligatures", "true", "contextual-alternates", "true",
  "cursor-style", "bar", "cursor-style-blink", "false", "ambiguous-width", "2")
now("scrollback-limit", "1234", "scrollback-memory", "7", "rewind-memory", "3", "restore-scrollback", "true", "restore-command-blocks", "true",
  "scrollbar", "never", "fold-long-output", "40", "widgets", "false", "command-regions", "true")
now("command-map", "false", "command-timer", "false", "command-timer-after", "9", "command-history", "saved", "command-history-days", "30",
  "palette-recent-commands", "3", "palette-show", "tabs", "progress-bar", "false", "peek", "false", "overview-pinch", "false", "drag-to-merge", "pause",
  "activity-indicators", "false", "dock-badge", "false", "undo-close-seconds", "20", "confirm-close", "false", "mouse-hide-while-typing", "true",
  "mouse-shift-capture", "always", "cursor-click-to-move", "false")
now("clipboard-toast", "false", "clipboard-trim-trailing-spaces", "false", "clipboard-paste-protection", "false", "clipboard-paste-large", "3", "clipboard-paste-suggest", "false",
  "clipboard-paste-strip-prompts", "true", "copy-on-select", "true",
  "copy-format", "plain", "copy-animation", "false", "osc52-read", "allow", "osc52-write", "true")
now("watch-interval", "9", "watch-highlight", "start", "watch-chart", "false", "watch-pause-hidden", "true")
now("bell", "off", "osc9-notifications", "system", "osc9-progress", "system", "notify-on-command-finish", "always", "notify-on-command-finish-after", "9",
  "notify-on-program-status", "always", "program-status-sound", "true", "keep-awake-while-working", "false", "agent-changes", "false", "inbox", "true")
now("quick-terminal-key", "ctrl+grave", "quick-terminal-position", "left", "quick-terminal-size", "40%", "quick-terminal-autohide", "false",
  "quick-terminal-animation-duration", "0.1")
now("menu-bar-item", "true", "menu-bar-commands", "false", "menu-bar-icon", "outline", "menu-bar-badge", "plain", "menu-bar-animation", "false",
  "menu-bar-states", "waiting", "menu-bar-text", "count", "menu-bar-hide-when-idle", "true", "menu-bar-show", "waiting", "menu-bar-list-length", "4",
  "menu-bar-failed-minutes", "20")
now("notch-panel", "true", "notch-show", "commands", "notch-when", "always", "notch-after", "20", "notch-stay", "8", "notch-beside", "time",
  "notch-progress", "time", "notch-open", "click", "notch-hover-delay", "0.5", "notch-haptics", "false", "notch-animation", "false", "notch-width", "500",
  "notch-buttons", "settings", "notch-display", "menu-bar", "notch-in-full-screen", "false")
now("ambient-mode", "true", "ambient-schedule", "times", "ambient-place", "1.35, 103.8", "ambient-day-at", "08:00", "ambient-night-at", "20:00",
  "ambient-day-theme", "light", "ambient-night-theme", "nord", "ambient-dawn-theme", "light", "ambient-dusk-theme", "nord", "ambient-transition", "5")
now("mascot", "true", "mascot-place", "notch", "mascot-corner", "top-right", "mascot-size", "64", "mascot-liveliness", "calm", "mascot-reacts", "bells",
  "mascot-after", "9", "mascot-sleep", "60")
now("notes-sidebar", "true", "notes-scope", "shared", "notes-folder", "/tmp/kiwi-notes", "notes-width", "400", "notes-font", "system",
  "notes-font-size", "15", "notes-spelling", "false", "compare-view", "inline", "compare-whitespace", "ends", "compare-words", "false",
  "compare-context", "9", "compare-font-size", "15")
now("browser", "false", "browser-place", "window", "browser-width", "600", "browser-page-width", "phone", "browser-links", "all", "browser-live-reload", "false", "browser-from-shell", "false",
  "browser-stream-network", "true", "browser-keep-data", "false", "browser-popups", "false", "browser-in-projects", "false", "browser-inspector", "false", "browser-scripts", "true")
now("cursor-blink-interval", "0.8", "mouse-scroll-multiplier", "2.5", "word-separators", "words", "peek-delay", "0.6", "peek-show", "images",
  "pin-delay", "1.5", "key-sequence-timeout", "2.5", "undo-close-count", "3", "rewind-pause", "0", "command-map-show", "failed", "search-all-length", "40",
  "inbox-after", "30", "inbox-width", "320", "inbox-show", "waiting", "menu-bar-after", "5", "keep-awake-quiet-minutes", "20")
now("macos-applescript", "false", "macos-applescript-access", "read-only", "macos-option-as-alt", "left", "macos-auto-secure-input", "false", "live-config-reload", "false",
  "diagnostics-report", "true", "script", "@script")
many("keybind", "ctrl+shift+f9 = new-tab", "command-palette-entry", 'title:"Again", action:reload-config', "hint-regex", "copy | KIWI-[0-9]+",
  "profile", '{"name":"again"}', "session-ssh-host", "build-machine", "custom-shader", "@shader")
Keys.list[#Keys.list + 1] = { name = "shell-integration", sample = "none", applies = "new shells" }
Keys.list[#Keys.list + 1] = { name = "tab-bar-position", sample = "top", applies = "never" }
for _, key in ipairs(Keys.list) do assert(not Keys.by_name[key.name], key.name); Keys.by_name[key.name] = key end
-- `palette-0` to `palette-255` are one setting with a number in its name.
local palette = { name = "palette-0", sample = "#123456", applies = "now" }

function Keys.find(name)
  local index = type(name) == "string" and name:match("^palette%-(%d+)$")
  if index then return tonumber(index) <= 255 and palette or nil end
  return Keys.by_name[name]
end

-- Where a configuration keeps the settings of many lines.
Keys.many_fields = { keybind = "keybindings", ["command-palette-entry"] = "command_palette_entries", ["hint-regex"] = "hint_regexes", profile = "profiles", ["session-ssh-host"] = "session_ssh_hosts",
  ["custom-shader"] = "custom_shaders" }

-- A copy that encodes as JSON, to compare two of them.
function Keys.plain(value)
  if type(value) ~= "table" then return type(value) == "function" and "" or value end
  local copy = {}
  for key, item in pairs(value) do copy[tostring(key)] = Keys.plain(item) end
  return copy
end

local function joined(value, names)
  local chosen = {}
  if not names then names = {}; for name in pairs(value) do names[#names + 1] = name end; table.sort(names) end
  for _, name in ipairs(names) do if value[name] then chosen[#chosen + 1] = name end end
  return #chosen > 0 and table.concat(chosen, ", ") or "none"
end

-- What a configuration holds for a setting, as the text that would stand after the =. Nil when unset, and for
-- settings of many lines.
function Keys.text(configuration, name, lists)
  local key = Keys.find(name)
  if not key or key.many or key.applies == "never" then return nil end
  local index = name:match("^palette%-(%d+)$")
  local value
  if index then value = configuration.palette[tonumber(index)]
  elseif name == "font-features" then value = configuration.font_features_text
  elseif name == "theme" and configuration.theme_mode ~= "named" then return configuration.theme_mode == "system" and "system" or nil
  else value = configuration[(name:gsub("%-", "_"))] end
  if value == nil then return nil end
  if index or name == "foreground" or name == "background" then return ("#%06x"):format(bit.band(value, 0xffffff)) end
  if name == "scrollback-memory" or name == "rewind-memory" then return ("%d"):format(value / 1024 / 1024) end
  if type(value) ~= "table" then return type(value) == "number" and ("%.10g"):format(value) or tostring(value) end
  if value.text then return value.text end -- a shortcut
  if value[1] == nil then return joined(value, lists[name]) end
  local parts = {}
  for position, size in ipairs(value) do parts[position] = size.value .. size.unit end -- quick-terminal-size
  return table.concat(parts, ", ")
end

return Keys
