-- The Settings window and the settings file are two ways to the same lines. The file stays the one place
-- where choices live: a control rewrites its own line there, a reset takes the line out, and the usual
-- reload applies it. A change in an editor moves the controls. What only the file can say is listed.
local Actions = require("kiwi.app.actions")
local Attributes = require("kiwi.terminal.attributes")
local Config = require("kiwi.config")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")

local Settings = {}
Settings.__index = Settings

local function row(kind, key, title, detail, more)
  local item = { kind = kind, key = key, title = title, detail = detail }
  for name, value in pairs(more or {}) do item[name] = value end
  return item
end
local function switch(key, title, detail, more) return row("switch", key, title, detail, more) end
local function number(key, title, detail, minimum, maximum, step, more)
  local item = row("number", key, title, detail, more)
  item.minimum, item.maximum, item.step = minimum, maximum, step
  return item
end
local function choice(key, title, detail, options, more)
  local item = row("choice", key, title, detail, more)
  item.options = options
  return item
end
local function reacts(name, title, detail) return switch("mascot-reacts", title, detail, { part = name, needs = "mascot", kinds = require("kiwi.app.mascot").kinds }) end
local function shown(name, title, detail) return switch("notch-show", title, detail, { part = name, needs = "notch-panel" }) end
local function notch(name, part, title, detail) return switch("notch-" .. name, title, detail, { part = part, needs = "notch-panel" }) end
local function bar(name, part, title, detail) return switch("menu-bar-" .. name, title, detail, { part = part, needs = "menu-bar-item" }) end
local function peeks(name, title, detail) return switch("peek-show", title, detail, { part = name, needs = "peek" }) end
local function inboxes(name, title, detail) return switch("inbox-show", title, detail, { part = name }) end
local function own(key, title, detail, more) return row("color", key, title, detail, more) end
local function found(name, title, detail) return switch("palette-show", title, detail, { part = name }) end

local themes = {}
for _, name in ipairs(Config.theme_names()) do
  themes[#themes + 1] = { name, (name:gsub("%-", " "):gsub("(%a)(%a*)", function(first, rest) return first:upper() .. rest end)) }
end
local theme_choices = { { "system", "Follow macOS" } }
for _, theme in ipairs(themes) do theme_choices[#theme_choices + 1] = theme end
local function with(first, title) local options = { { first, title } }; for _, theme in ipairs(themes) do options[#options + 1] = theme end; return options end
local hours, places = {}, { { "auto", "From the time zone" } }
for half = 0, 47 do local text = ("%02d:%02d"):format(math.floor(half / 2), half % 2 * 30); hours[half + 1] = { text, text } end
for city in ("Amsterdam Athens Auckland Bangkok Berlin Buenos_Aires Cairo Chicago Denver Dubai Hong_Kong Istanbul Jakarta Johannesburg Kolkata Lagos London Los_Angeles Madrid Manila Mexico_City Nairobi New_York Oslo Paris Rome Sao_Paulo Seoul Shanghai Singapore Stockholm Sydney Tokyo Toronto Vancouver"):gmatch("%S+") do
  places[#places + 1] = { (city:gsub("_", " ")), (city:gsub("_", " ")) }
end
local policies = { { "never", "Never" }, { "unfocused", "When Kiwi is in the background" }, { "always", "Always" } }
local mib = 1024 * 1024

Settings.pages = {
  { id = "general", title = "General", icon = "gearshape.fill", color = "gray", groups = {
    { items = {
      switch("confirm-close", "Ask before closing", "When something still runs."),
      number("undo-close-seconds", "Undo Close", "How long a closed tab or pane can come back.", 0, 600, 5, { unit = "s", zero = "Off" }),
      number("undo-close-count", "Closed ones kept", "In each window.", 1, 32, 1),
      switch("restore-scrollback", "Restore text", "Bring back recent text with a saved window."),
      switch("restore-command-blocks", "Restore commands", "Bring back finished commands with it."),
    } },
    { title = "Shell and scripting", items = {
      choice("shell-integration", "Shell integration", "Lets Kiwi know where commands start and end. New tabs and panes only.", { { "auto", "Automatic" }, { "none", "Off" } }),
      switch("macos-applescript", "AppleScript and Shortcuts", "Let other apps control Kiwi."),
      choice("macos-applescript-access", "They may", "Everything includes typing, reading your text and changing settings.", { { "state,control", "Open and arrange windows" }, { "read-only", "Only look, and read text" }, { "full", "Do everything" } }, { needs = "macos-applescript", free = true }),
    } },
  } },
  { id = "appearance", title = "Appearance", icon = "paintpalette.fill", color = "purple", preview = "theme", groups = {
    { title = "Colors", items = {
      choice("theme", "Theme", nil, theme_choices, { drops = { "theme-file" } }),
      choice("theme-dark", "In dark mode", nil, themes, { system_theme = true }),
      choice("theme-light", "In light mode", nil, themes, { system_theme = true }),
      choice("window-theme", "Title bar and sheets", nil, { { "auto", "Match the theme" }, { "system", "Follow macOS" }, { "light", "Light" }, { "dark", "Dark" } }),
      number("background-opacity", "Background opacity", nil, 0, 1, 0.05, { percent = true }),
      number("minimum-contrast", "Minimum contrast", "Makes faint text readable. 1 changes nothing.", 1, 21, 0.5),
    } },
    { title = "Text", items = {
      row("font", "font-family", "Font", nil, { drops = { "font-path" } }),
      number("font-size", "Size", nil, 8, 48, 1, { unit = "px", top = 256 }),
      switch("ligatures", "Ligatures", "Draw pairs such as -> as one sign, if the font has them."),
      switch("contextual-alternates", "Shapes that fit their neighbors", "Contextual alternates, if the font has them."),
      row("font", "font-family-bold", "Bold text", nil, { zero = "Same font" }),
      row("font", "font-family-italic", "Slanted text", nil, { zero = "Same font" }),
      row("font", "font-family-bold-italic", "Bold slanted text", nil, { zero = "Same font" }),
      row("text", "font-features", "Font features", "Such as ss01, -zero or cv02=3.", { zero = "None" }),
    } },
    { title = "Cursor and space", items = {
      choice("cursor-style", "Cursor", nil, { { "block", "Block" }, { "bar", "Bar" }, { "underline", "Underline" } }),
      switch("cursor-style-blink", "Blinking cursor", "It stays still if macOS is set to prefer that."),
      number("cursor-blink-interval", "Blink every", nil, 0.1, 2, 0.1, { unit = "s", needs = "cursor-style-blink" }),
      number("window-padding-x", "Space at the sides", nil, 0, 60, 1, { unit = "px", top = 200 }),
      number("window-padding-y", "Space above and below", nil, 0, 60, 1, { unit = "px", top = 200 }),
    } },
    { title = "Colors of your own", items = {
      own("foreground", "Text", "These stay when you choose another theme."), own("background", "Background"),
      own("selection-color", "Selection", nil, { usual = "#5e81ac" }), own("search-color", "Found text", nil, { usual = "#ebcb8b" }), own("hyperlink-color", "Links", nil, { usual = "#88c0d0" }),
    } },
    { title = "Ambient mode", items = {
      switch("ambient-mode", "Shift with the time of day", "Colors drift between a day and a night theme. Used in place of the theme above."),
      choice("ambient-schedule", "Follow", nil, { { "sun", "Sunrise and sunset" }, { "times", "Fixed times" }, { "macos", "Light and dark mode of macOS" } }, { needs = "ambient-mode" }),
      choice("ambient-place", "Place", "For the sun. Worked out on this Mac, without asking for your location.", places, { needs = "ambient-mode", free = true }),
      choice("ambient-day-at", "Day at", "With fixed times.", hours, { needs = "ambient-mode", free = true }),
      choice("ambient-night-at", "Night at", "With fixed times.", hours, { needs = "ambient-mode", free = true }),
      choice("ambient-day-theme", "By day", nil, with("auto", "As in light mode"), { needs = "ambient-mode" }),
      choice("ambient-night-theme", "By night", nil, with("auto", "As in dark mode"), { needs = "ambient-mode" }),
      choice("ambient-dawn-theme", "At dawn", nil, with("none", "None"), { needs = "ambient-mode" }),
      choice("ambient-dusk-theme", "At dusk", nil, with("none", "None"), { needs = "ambient-mode" }),
      number("ambient-transition", "Drift for", "Following macOS it takes 5 minutes at most.", 0, 240, 10, { unit = "min", zero = "At once", needs = "ambient-mode" }),
    } },
    { title = "Effect over the whole window", items = {
      row("file", "custom-shader", "Shader", "A WGSL file with a kiwi_effect function, such as scan lines."),
      switch("custom-shader-animation", "Keep it moving", "For shaders that use time. Draws all the time, which takes more power.", { needs = "custom-shader" }),
    } },
  } },
  { id = "terminal", title = "Terminal", icon = "terminal.fill", color = "black", groups = {
    { title = "Commands", items = {
      switch("command-timer", "Command timer", "How long the command takes, and how long it usually does."),
      number("command-timer-after", "Show the timer after", nil, 1, 60, 1, { unit = "s", top = 86400, needs = "command-timer" }),
      switch("progress-bar", "Progress bar", "A line along the top of a pane while its program reports progress."),
      switch("command-map", "Command map", "Marks beside the scroll bar for each command."),
      choice("command-map-show", "Show on the map", nil, { { "all", "Every command" }, { "failed", "Only those that failed" } }, { needs = "command-map" }),
      switch("command-regions", "Lines between commands", "Where a prompt, a command and its output begin."),
      own("command-region-color", "Color of these lines", nil, { usual = "#88c0d0", needs = "command-regions" }),
      number("fold-long-output", "Fold long output", "Show a finished command with more lines than this as one.", 0, 2000, 50, { unit = "lines", zero = "Off", top = 1000000 }),
      switch("widgets", "Widgets", "Buttons, charts and tables that programs draw."),
    } },
    { title = "Watching", items = {
      number("watch-interval", "Run a watched command every", "For new ones. Press + and - in the pane to change one.", 1, 60, 1, { unit = "s", top = 86400 }),
      choice("watch-highlight", "Mark what changed", nil, { { "last", "Since the last run" }, { "start", "Since the first run" }, { "off", "Never" } }),
      switch("watch-chart", "Chart numbers", "A number that changes, over time."),
      switch("watch-pause-hidden", "Pause when hidden", "Watched commands and followed files wait until you look at their pane."),
      number("pin-delay", "Run a pinned command again after", "Once its files stop changing.", 0.1, 10, 0.1, { unit = "s" }),
    } },
    { title = "History", items = {
      number("scrollback-limit", "Lines kept", "In each pane.", 0, 200000, 5000, { top = 1000000, zero = "None" }),
      number("scrollback-memory", "Memory for them", "In each pane. The oldest lines go when it is full.", 10, 500, 10, { unit = "MB", scale = mib, top = 4096 }),
      number("rewind-memory", "Rewind memory", "In each pane, for going back in time.", 0, 64, 4, { unit = "MB", zero = "Off", scale = mib, top = 1024 }),
      number("rewind-pause", "Shorten pauses in Rewind to", "For what is recorded from now on.", 0, 60, 1, { unit = "s", zero = "Not at all", top = 3600 }),
      choice("scrollbar", "Scroll bar", nil, { { "always", "Show" }, { "never", "Hide" } }),
    } },
    { title = "Text", items = {
      choice("ambiguous-width", "Signs such as ○ and ※", "Two cells suit Chinese, Japanese and Korean text.", { { "1", "One cell" }, { "2", "Two cells" } }),
    } },
  } },
  { id = "mouse", title = "Mouse & Peek", icon = "computermouse.fill", color = "gray", groups = {
    { title = "Mouse and trackpad", items = {
      number("mouse-scroll-multiplier", "Scrolling speed", "1 is as fast as macOS scrolls.", 0.1, 5, 0.1, { unit = "×", top = 10 }),
      choice("word-separators", "A double click selects", "In the file you can list the characters that end a word.", { { "paths", "Whole paths and links" }, { "words", "Single words" } }, { free = true }),
      switch("cursor-click-to-move", "Click to move the cursor", "In the command you are typing."),
      switch("mouse-hide-while-typing", "Hide the pointer while typing"),
      choice("mouse-shift-capture", "Shift with the mouse", "In programs that use the mouse, such as editors.", { { "false", "Selects, unless the program asks" }, { "true", "Goes to the program, unless it declines" }, { "always", "Always goes to the program" }, { "never", "Always selects" } }),
      switch("overview-pinch", "Pinch for the overview", "Pinch on the trackpad to see every pane."),
    } },
    { title = "Peek", items = {
      switch("peek", "Peek", "Hold Command and point at a name to look inside without opening it."),
      number("peek-delay", "After pointing for", nil, 0, 2, 0.05, { unit = "s", zero = "At once", needs = "peek" }),
      peeks("files", "Files and folders"), peeks("images", "Images"), peeks("colors", "Colors"), peeks("commits", "Git commits"),
    } },
  } },
  { id = "commands", title = "Palette & History", icon = "magnifyingglass", color = "green", groups = {
    { title = "Command palette", items = {
      number("palette-recent-commands", "Recent commands", "Choosing one types it at the prompt and doesn't run it.", 0, 20, 1, { zero = "None", top = 50 }),
      found("tabs", "Open tabs"),
      found("projects", "Saved projects"),
      found("settings", "Settings pages"),
    } },
    { title = "Search in all tabs", items = { number("search-all-length", "Matches for each pane", "The latest ones.", 5, 100, 5) } },
    { title = "Command history", items = {
      choice("command-history", "Keep finished commands", "For recent commands and Command Stats. Commands typed after a space, or that look like they hold a password or key, are left out.",
        { { "session", "Until Kiwi quits" }, { "saved", "On this Mac" }, { "off", "Never" } }),
      number("command-history-days", "Forget after", nil, 0, 365, 30, { unit = "days", zero = "Never", top = 3650 }),
    } },
  } },
  { id = "notch", title = "Notch", icon = "macbook", color = "blue", preview = "notch", groups = {
    { items = {
      switch("notch-panel", "Show Kiwi in the notch", "Grows out of the notch while something runs. Without a notch it hangs from the top of the screen."),
      choice("notch-when", "Show", nil, { { "away", "Panes I am not looking at" }, { "always", "Every pane" } }, { needs = "notch-panel" }),
      number("notch-after", "For commands that take at least", "One that reports progress shows at once.", 1, 120, 1, { unit = "s", top = 3600, needs = "notch-panel" }),
      number("notch-stay", "Open by itself for", "When something ends or needs you.", 0, 30, 1, { unit = "s", top = 60, zero = "Never", needs = "notch-panel" }),
    } },
    { title = "What it shows", items = {
      shown("commands", "Commands that take a while", "A timer, or a ring for progress."),
      shown("results", "How they ended", "Opens for a moment when a slow command ends."),
      shown("pins", "Pinned commands", "Opens when one starts to fail, or passes again."),
      shown("passwords", "Password prompts", "Says which pane asks. You type the password there, never in the panel."),
      shown("bells", "Bells", "When a program rings in a pane you are not looking at."),
      shown("agents", "Coding agents", "Questions, with their choices as buttons."),
    } },
    { title = "Beside the notch", items = {
      notch("beside", "mark", "Icon or progress ring"), notch("beside", "time", "Time or progress"), notch("beside", "name", "Name of the command", "Takes room from the menu bar."),
      choice("notch-progress", "With known progress, show", nil, { { "percent", "The percentage" }, { "time", "The time so far" } }, { needs = "notch-panel" }),
    } },
    { title = "Opening it", items = {
      choice("notch-open", "Opens when I", nil, { { "hover", "Point at it" }, { "click", "Click it" } }, { needs = "notch-panel" }),
      number("notch-hover-delay", "After pointing for", nil, 0, 1, 0.05, { unit = "s", top = 2, zero = "At once", needs = { "notch-panel", "notch-open=hover" } }),
      switch("notch-haptics", "Tap on the trackpad as it opens", nil, { needs = "notch-panel" }),
      switch("notch-animation", "Animate it", nil, { needs = "notch-panel" }),
      number("notch-width", "Width when open", nil, 360, 600, 20, { needs = "notch-panel" }),
    } },
    { title = "Buttons when it is open", items = {
      notch("buttons", "new-window", "New Window"), notch("buttons", "quick-terminal", "Quick Terminal"), notch("buttons", "overview", "Overview"), notch("buttons", "settings", "Settings"),
    } },
    { title = "Where", items = {
      choice("notch-display", "Display", "With more than one.", { { "notch", "The one with a notch" }, { "menu-bar", "The main one" }, { "active", "The one I am using" } }, { needs = "notch-panel" }),
      switch("notch-in-full-screen", "Also over full-screen apps", nil, { needs = "notch-panel" }),
    } },
  } },
  { id = "mascot", title = "Mascot", icon = "bird.fill", color = "green", preview = "mascot", groups = {
    { items = {
      switch("mascot", "Keep a kiwi", "A small bird that reacts to what you run. It steps aside for text and takes no clicks or keys."),
      choice("mascot-place", "Lives in", "In the notch it needs the notch panel.", { { "pane", "A corner of the pane" }, { "title", "The title bar" }, { "notch", "The notch panel" } }, { needs = "mascot" }),
      choice("mascot-corner", "Corner", "Of the pane.", { { "bottom-right", "Bottom right" }, { "bottom-left", "Bottom left" }, { "top-right", "Top right" }, { "top-left", "Top left" } }, { needs = "mascot" }),
      number("mascot-size", "Size", "In the title bar and the notch it is as big as fits.", 24, 160, 4, { unit = "px", needs = "mascot" }),
      choice("mascot-liveliness", "Temper", nil, { { "calm", "Calm" }, { "normal", "Normal" }, { "lively", "Lively" } }, { needs = "mascot" }),
      number("mascot-sleep", "Falls asleep after", "Without anything new.", 0, 3600, 60, { unit = "s", zero = "Never", top = 86400, needs = "mascot" }),
    } },
    { title = "What it reacts to", items = {
      reacts("running", "Running commands", "Puts on its hard hat and watches."),
      reacts("results", "How they ended", "A party when one passes, a tear when one fails."),
      reacts("agents", "Coding agents", "When one works, asks or finishes."),
      reacts("bells", "Bells"),
      number("mascot-after", "Ignore commands under", nil, 0, 60, 1, { unit = "s", zero = "None", top = 86400, needs = "mascot" }),
    } },
  } },
  { id = "bar", title = "Menu Bar", icon = "menubar.rectangle", color = "teal", preview = "menu-bar", groups = {
    { items = {
      switch("menu-bar-item", "Show Kiwi in the menu bar", "An icon that says what runs, failed or waits, with a list of it."),
      switch("menu-bar-hide-when-idle", "Hide it when nothing is going on", nil, { needs = "menu-bar-item" }),
      number("menu-bar-after", "For commands that take at least", "In the inbox too.", 1, 60, 1, { unit = "s", top = 3600 }),
    } },
    { title = "Icon", items = {
      choice("menu-bar-icon", "Style", nil, { { "filled", "Filled" }, { "outline", "Outline" } }, { needs = "menu-bar-item" }),
      choice("menu-bar-badge", "Badge", "When something failed or needs you.", { { "color", "In color" }, { "plain", "Like the icon" } }, { needs = "menu-bar-item" }),
      choice("menu-bar-text", "Beside the icon", nil, { { "none", "Nothing" }, { "count", "How many" }, { "time", "Time or progress of a command" } }, { needs = "menu-bar-item" }),
      switch("menu-bar-animation", "Moving dots", "While a command runs, for up to an hour.", { needs = "menu-bar-item" }),
    } },
    { title = "The icon changes when something", items = {
      bar("states", "waiting", "Needs you"), bar("states", "failed", "Failed"), bar("states", "running", "Runs"),
    } },
    { title = "Lists in its menu", items = {
      bar("show", "waiting", "Waiting for you"), bar("show", "running", "Running"), bar("show", "failed", "Recently failed"),
      number("menu-bar-list-length", "Entries in each list", nil, 1, 30, 1, { needs = "menu-bar-item" }),
      number("menu-bar-failed-minutes", "Keep failures you have seen", nil, 0, 120, 5, { unit = "min", top = 1440, zero = "Not at all", needs = "menu-bar-item" }),
      switch("menu-bar-commands", "Show commands by name", "Here and in the notch. Turn it off if commands can hold secrets."),
    } },
    { title = "Buttons in its menu", items = {
      bar("show", "show-kiwi", "Show Kiwi"), bar("show", "new-window", "New Window"), bar("show", "quick-terminal", "Quick Terminal"),
      bar("show", "overview", "Pane Overview"), bar("show", "about", "About Kiwi", "Settings and Quit are always there."),
    } },
  } },
  { id = "window", title = "Windows & Tabs", icon = "macwindow", color = "teal", groups = {
    { items = {
      choice("drag-to-merge", "Join windows by dragging", "Drop a window on another to add it as a tab, or near a side to split.",
        { { "shift", "While holding Shift" }, { "pause", "After a short pause" }, { "never", "Never" } }),
      switch("activity-indicators", "Marks on tabs", "What works, waits or failed in a tab you are not looking at."),
      switch("dock-badge", "Number on the Dock icon", "How many panes wait for you."),
    } },
    { title = "Inbox", items = {
      switch("inbox", "Inbox sidebar from the start", "Command-I shows it at any time."),
      inboxes("waiting", "Needs You"), inboxes("working", "Working"), inboxes("settled", "Settled"),
      number("inbox-after", "Finished commands that took at least", "Shorter ones only when they fail.", 1, 120, 1, { unit = "s", top = 3600 }),
      number("inbox-width", "Width", nil, 220, 480, 4, { unit = "pt" }),
    } },
  } },
  { id = "quick", title = "Quick Terminal", icon = "rectangle.topthird.inset.filled", color = "indigo", groups = {
    { items = {
      row("shortcut", "quick-terminal-key", "Shortcut", "Works in every app."),
      choice("quick-terminal-position", "Position", nil, { { "top", "Top" }, { "bottom", "Bottom" }, { "left", "Left" }, { "right", "Right" }, { "center", "Center" } }),
      number("quick-terminal-size", "Size", "Of the screen.", 10, 100, 5, { unit = "%", attached = true }),
      number("quick-terminal-animation-duration", "Slide", "Seconds it takes to come and go.", 0, 1, 0.05, { unit = "s", zero = "At once" }),
      switch("quick-terminal-autohide", "Hide when you click elsewhere"),
    } },
  } },
  { id = "clipboard", title = "Copy & Paste", icon = "doc.on.clipboard.fill", color = "orange", groups = {
    { title = "Copying", items = {
      switch("copy-on-select", "Copy on select", "Selecting text copies it."),
      choice("copy-format", "Copy as", nil, { { "rich", "Text with colors" }, { "plain", "Plain text" } }),
      switch("clipboard-trim-trailing-spaces", "Leave out spaces at line ends"),
      switch("copy-animation", "Shine when copying", "A band of light over what was copied."),
      switch("clipboard-toast", "\"Copied\" message"),
    } },
    { title = "Pasting", items = {
      choice("clipboard-paste-protection", "Ask before pasting", "About text that runs at once or hides something. Careful adds sudo, deleting and downloaded scripts.", { { "false", "Never" }, { "true", "Fewer warnings" }, { "careful", "Careful" } }),
      switch("clipboard-paste-suggest", "Suggest the cleaner text", "When something in it is hidden, choose the text without it. You still decide.", { needs = "clipboard-paste-protection" }),
      number("clipboard-paste-large", "Ask about text over", nil, 0, 16, 1, { unit = "MB", zero = "Off", needs = "clipboard-paste-protection" }),
      switch("clipboard-paste-strip-prompts", "Leave out copied prompt signs", "Pastes `$ make` at a prompt as make."),
    } },
    { title = "Programs", items = {
      switch("osc52-write", "Programs may change the clipboard"),
      choice("osc52-read", "Programs may read the clipboard", "Also those on other computers, over SSH.", { { "deny", "Never" }, { "allow", "Allow" } }),
    } },
  } },
  { id = "text", title = "Notes & Compare", icon = "note.text", color = "green", groups = {
    { title = "Notes", items = {
      switch("notes-sidebar", "Notes sidebar from the start", "Command-Shift-N shows it at any time."),
      choice("notes-scope", "Open", nil, { { "project", "The project's note" }, { "shared", "The shared note" } }),
      number("notes-width", "Width", "Or drag its edge.", 220, 600, 10, { unit = "pt", top = 800 }),
      choice("notes-font", "Font", nil, { { "mono", "Fixed width" }, { "system", "System" } }),
      number("notes-font-size", "Text size", nil, 9, 24, 1, { unit = "pt", top = 48 }),
      switch("notes-spelling", "Check spelling"),
    } },
    { title = "Comparing texts", items = {
      choice("compare-view", "Layout", nil, { { "side", "Side by side" }, { "inline", "Inline" } }),
      choice("compare-whitespace", "Spaces", nil, { { "exact", "Compare them" }, { "ends", "Ignore them at line ends" }, { "ignore", "Ignore them all" } }),
      switch("compare-words", "Mark changed words"),
      number("compare-context", "Lines around a change", "The rest is folded. Click a fold to open it.", 0, 20, 1, { unit = "lines", zero = "All", top = 100 }),
      number("compare-font-size", "Text size", nil, 9, 24, 1, { unit = "pt", top = 48 }),
    } },
  } },
  { id = "browser", title = "Preview", icon = "globe", color = "blue", groups = {
    { items = {
      switch("browser", "Browser preview", "Command-Shift-O shows a page or a file beside the terminal."),
      choice("browser-place", "New pages open in", "The button in the page's bar moves it to the other place.", { { "sidebar", "The sidebar" }, { "window", "A window of their own" } }, { needs = "browser" }),
      number("browser-width", "Width of the sidebar", "Or drag its edge.", 300, 1200, 20, { unit = "pt", top = 3000, needs = "browser" }),
      choice("browser-page-width", "Pages look like on", "Wide pages are drawn smaller to fit.", { { "fit", "As wide as the preview" }, { "phone", "A phone" }, { "tablet", "A tablet" }, { "laptop", "A laptop" }, { "desktop", "A desktop" } }, { needs = "browser" }),
      choice("browser-links", "Command-click opens here", "Other links open in your browser. Command-Shift-click always opens them here.", { { "local", "Servers on this Mac" }, { "all", "All web links" }, { "never", "Nothing" } }, { needs = "browser" }),
      switch("browser-in-projects", "Save pages with projects", "A saved project opens its page again. Addresses elsewhere than on this Mac wait for a click.", { needs = "browser" }),
      switch("browser-live-reload", "Reload by itself", "When a file changes or a server on this Mac restarts.", { needs = "browser" }),
    } },
    { title = "Website data", items = {
      switch("browser-keep-data", "Keep cookies and logins", "On this Mac, apart from your browser's. The page's menu opens one page privately. Off, each page starts afresh. Files and piped HTML never use them.", { needs = "browser" }),
      row("button", "browser-clear-data", "Website data", "What pages have kept so far.", { button = "Clear Website Data…" }),
    } },
    { title = "Safety", items = {
      switch("browser-popups", "Small windows when you click", "Many sites sign you in through one. Off, pages open none. A page never opens one by itself.", { needs = "browser" }),
      switch("browser-from-shell", "kiwi browse", "Lets commands you run open a page.", { needs = "browser" }),
      switch("browser-stream-network", "Network for piped HTML", "Otherwise you allow it page by page.", { needs = "browser" }),
    } },
    { title = "Development", items = {
      switch("browser-inspector", "Web inspector", "Right-click a page, then Inspect Element.", { needs = "browser" }),
      switch("browser-scripts", "Scripts may run code in pages", "Through the control socket, as you wherever you are signed in. Scripts with the content permission can read pages even when this is off.", { needs = "browser" }),
    } },
  } },
  { id = "keyboard", title = "Keyboard", icon = "keyboard.fill", color = "gray", groups = {
    { items = {
      choice("macos-option-as-alt", "Option key", "As Alt it works in Emacs and shells, but types no accents.", { { "false", "Types accents" }, { "true", "Acts as Alt" }, { "left", "Left one acts as Alt" }, { "right", "Right one acts as Alt" } }),
      switch("macos-auto-secure-input", "Protect passwords", "Keeps other apps from reading what you type at a password prompt."),
      number("key-sequence-timeout", "Wait for the next key", "In shortcuts of several keys, such as Control-A then C.", 0.2, 5, 0.2, { unit = "s" }),
    } },
  } },
  { id = "notifications", title = "Notifications", icon = "bell.badge.fill", color = "red", groups = {
    { items = {
      choice("notify-on-command-finish", "When a command ends", nil, policies),
      number("notify-on-command-finish-after", "If it took at least", nil, 0, 300, 5, { unit = "s", top = 86400 }),
      choice("notify-on-program-status", "When a program needs you", "For programs that report it, such as coding agents.", policies),
      switch("program-status-sound", "With a sound"),
      choice("osc9-notifications", "Messages from programs", nil, { { "off", "Off" }, { "system", "As notifications" } }),
      choice("osc9-progress", "Progress from programs", nil, { { "off", "Off" }, { "system", "In the title bar" } }),
      choice("bell", "Bell", nil, { { "system", "Sound and Dock" }, { "attention", "Dock only" }, { "off", "Off" } }),
    } },
  } },
  { id = "agents", title = "Coding Agents", icon = "sparkles", color = "pink", groups = {
    { items = {
      switch("agent-changes", "Files an agent changed", "Keeps track of them while it works."),
      switch("keep-awake-while-working", "Keep the Mac awake", "While an agent works."),
      number("keep-awake-quiet-minutes", "Until it has printed nothing for", nil, 1, 120, 1, { unit = "min", needs = "keep-awake-while-working" }),
    } },
  } },
  { id = "file", title = "Settings File", icon = "doc.text.fill", color = "gray", file = true, groups = {
    { items = { switch("live-config-reload", "Apply changes as you save", "When you edit the file yourself.") } },
  } },
}

function Settings.name(item) return item.part and item.key .. "." .. item.part or item.key end

function Settings.each(visit)
  for _, page in ipairs(Settings.pages) do for _, group in ipairs(page.groups) do for _, item in ipairs(group.items) do visit(item, page) end end end
end

function Settings.find(name)
  local found
  Settings.each(function(item) if Settings.name(item) == name then found = item end end)
  return found
end

-- Whether what a control needs is so: `needs` is a setting that must be on, "setting=value", or a list of these.
function Settings.met(item, configuration)
  for _, need in ipairs(type(item.needs) == "table" and item.needs or { item.needs }) do
    local key, wanted = need:match("^([^=]+)=?(.*)$")
    local value = configuration[(key:gsub("-", "_"))]
    if wanted ~= "" and value ~= wanted or not value then return false end
  end
  return true
end

-- What a control shows for this configuration. Nil with a second value: only the file can say it.
function Settings.value(item, configuration)
  if item.kind == "button" then return nil end
  local value = configuration[(item.key:gsub("-", "_"))]
  if item.part then return value[item.part] == true end
  if item.kind == "switch" then return value == true end
  if item.key == "theme" then
    if configuration.theme_file then return nil, "From a file" end
    return configuration.theme_mode == "system" and "system" or value
  end
  if item.key == "quick-terminal-size" then
    if #value == 1 and value[1].unit == "%" then return value[1].value end
    local parts = {}
    for index, size in ipairs(value) do parts[index] = size.value .. size.unit end
    return nil, table.concat(parts, ", ")
  end
  if item.kind == "color" then
    if type(value) == "number" then return ("#%06x"):format(bit.band(value, 0xffffff)) end
    if value and #value == 9 then return nil, value end -- with its own opacity, which only the file can say
    return value and value:lower() or item.usual
  end
  if item.kind == "text" then return configuration[item.key:gsub("-", "_") .. "_text"] or "none" end
  if item.kind == "font" and item.zero then return value or "none" end
  if item.kind == "shortcut" then return value and value.text or "" end
  if item.kind == "file" then return value or "none" end
  if item.kind == "font" then
    if configuration.font_path then return nil, configuration.font_path:match("[^/]*$") end
    return value
  end
  if item.kind == "number" then return value / (item.scale or 1) end
  if item.free then -- the file can say more than the list
    for _, option in ipairs(item.options) do if option[1] == value then return value end end
    return nil, value
  end
  return tostring(value)
end

-- The text after `key =` for what a control was set to, or nil and why not.
function Settings.text(item, chosen, configuration)
  if item.part then
    local names = {}
    for _, name in ipairs(item.kinds or Config.lists[item.key]) do
      local on = configuration[(item.key:gsub("-", "_"))][name]
      if name == item.part then on = chosen == "true" end
      if on then names[#names + 1] = name end
    end
    return #names > 0 and table.concat(names, ", ") or "none"
  end
  if item.kind == "switch" then return chosen == "true" and "true" or "false" end
  if item.kind == "number" then
    local value = tonumber(chosen)
    if not value or value ~= value then return nil, "that is not a number" end
    value = math.max(item.minimum, math.min(item.top or item.maximum, value))
    return (("%.2f"):format(value):gsub("0+$", ""):gsub("%.$", "")) .. (item.attached and item.unit or "")
  end
  if item.kind == "shortcut" then
    if chosen == "" or chosen == "none" then return "none" end
    local ok, reason = pcall(Actions.global_key, chosen, "0")
    if not ok then return nil, (tostring(reason):gsub("^.*configuration line 0 ", "a shortcut ")) end
    return chosen
  end
  if item.kind == "file" and chosen == "none" then return '""' end -- also when an import sets one
  if item.kind == "color" then
    if not chosen:find("^#%x%x%x%x%x%x$") then return nil, "that is not a color" end
    return chosen:lower()
  end
  if item.kind == "font" or item.kind == "file" or item.kind == "text" then
    if chosen == "" or chosen:find("%c") then return nil, "that is not a " .. item.kind end
    return '"' .. chosen:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
  end
  for _, option in ipairs(item.options) do if option[1] == chosen then return chosen end end
  return nil, "unknown choice"
end

local function lines_of(text)
  local lines = {}
  if text ~= "" then for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end end
  return lines
end
local function key_of(line) return line:match("^%s*([%w%-]+)%s*=") end

-- The settings text with `key` set, or without it for nil. Of several lines the last counts, so that one
-- changes; the rest stays as written.
function Settings.edit(text, key, value)
  local kept, at = {}, nil
  for _, line in ipairs(lines_of(text)) do
    local own = key_of(line) == key
    if not own or value then kept[#kept + 1] = line end
    if own then at = #kept end
  end
  if value then
    if at then kept[at] = kept[at]:match("^%s*") .. key .. " = " .. value .. (kept[at]:sub(-1) == "\r" and "\r" or "")
    else kept[#kept + 1] = key .. " = " .. value end
  end
  return #kept > 0 and table.concat(kept, "\n") .. "\n" or ""
end

-- What the last line for `key` says after the =, or nil.
function Settings.line(text, key)
  local said
  for _, line in ipairs(lines_of(text)) do if key_of(line) == key then said = line:match("=%s*(.-)%s*$") end end
  return said
end

function Settings.new(manager, api) return setmetatable({ manager = manager, api = api }, Settings) end

function Settings:configure(configuration, path, explicit)
  self.configuration, self.path, self.explicit = configuration, path, explicit
  self.trial = nil
  if self.open then self:send(false, self.notice) end
end

-- What is wrong with a shader, without the words of the graphics library; nil if it is about something else.
function Settings.shader_problem(reason, path)
  local name = "“" .. tostring(path):match("[^/]*$") .. "”"
  reason = tostring(reason)
  if reason:find("could not open custom shader", 1, true) then return name .. " cannot be opened: " .. reason:match("([^:]*)$"):gsub("^%s+", "") end
  if reason:find("custom shader must contain", 1, true) then return name .. " is empty, is not text, or has more than " .. Config.maximum_shader_bytes / 1024 .. " KB" end
  if not reason:find("surface-effect", 1, true) then return nil end
  local what, line = reason:match("error: ([^\n]+)"), tonumber(reason:match("┌─ [^\n]-:(%d+):%d+"))
  local file, before = io.open(require("kiwi.paths").lua_root() .. "/kiwi/renderer/postprocess.wgsl", "rb"), 1
  if file then local _, lines = file:read("*a"):gsub("\n", ""); before = lines + 1; file:close() end -- Kiwi's own part stands before it
  if reason:find("declared return type", 1, true) then what = "it returns something else than it says it does" end
  line = line and line > before and line - before
  what = what and what:gsub("^Function %[%d+%] ", ""):gsub("[`']", "")
  return name .. " has a mistake" .. (line and " in or after line " .. line or "") .. (what and ": " .. what or "")
end

-- Whether a file can be a shader at all. Compiling it is left to the reload.
local function check_shader(path)
  local file, reason = io.open(path, "rb")
  if not file then return nil, Settings.shader_problem("could not open custom shader: " .. tostring(reason), path) end
  local source = file:read(Config.maximum_shader_bytes + 1)
  file:close()
  if not source or #source == 0 or #source > Config.maximum_shader_bytes or source:find("%z") then return nil, Settings.shader_problem("custom shader must contain", path) end
  if not source:find("fn%s+kiwi_effect%s*%(") then return nil, "“" .. path:match("[^/]*$") .. "” has no kiwi_effect function. Shaders made for other apps need changes first; the User Guide shows how one looks" end
  return true
end

-- A reload that was rejected: the old settings still apply. A shader just chosen here leaves the file again,
-- because Kiwi does not start with one that does not work.
function Settings:rejected(reason)
  local trial = self.trial
  self.trial = nil
  local text = trial and self:read()
  if text and trial.line == Settings.line(text, trial.key) then
    local restored = Filesystem.replace_file(self:file(), Settings.edit(text, trial.key, trial.before))
    self.notice = "Not used: " .. (Settings.shader_problem(reason, trial.path) or tostring(reason)) .. (restored and "" or ". Choose None, or Kiwi will not start")
  else
    local path = tostring(reason):match("could not open custom shader (.-): ") or self.configuration and self.configuration.custom_shader
    self.notice = nil
    reason = path and Settings.shader_problem(reason, path) or tostring(reason):gsub("^.-configuration line", "line")
  end
  if self.open then self:send(false, self.notice or "Not applied: " .. reason) end
end

function Settings:file() return Config.edit_path(self.explicit, self.path) end

-- The file's text, "" when there is none, or nil and why it cannot be read.
function Settings:read()
  local path = self:file()
  if not path then return nil, "there is no place for a settings file" end
  if Filesystem.kind(path) ~= "file" then return "" end
  local file, reason = io.open(path, "rb")
  local text = file and (file:read(Config.maximum_bytes + 1) or "")
  if file then file:close() end
  if not text then return nil, reason end
  return text
end

local function parsed(text, path)
  return pcall(Config.parse, text, path, nil, { import = function(_, base) return base or Config.parse("", "defaults") end, theme_loader = Config.load_theme })
end

local function hex(color) return ("#%06x"):format(bit.band(color, 0xffffff)) end

function Settings:listing(problem)
  local configuration, text, reason = self.configuration, self:read()
  local written, last, others, seen = {}, {}, {}, {}
  for _, line in ipairs(lines_of(text or "")) do
    local key = key_of(line)
    if key then written[key], last[key] = true, line end
  end
  local pages = {}
  for index, page in ipairs(Settings.pages) do
    local groups = {}
    for place, group in ipairs(page.groups) do
      local items = {}
      for position, item in ipairs(group.items) do
        local value, custom = Settings.value(item, configuration)
        local entry = { name = Settings.name(item), key = item.key, title = item.title, detail = item.detail, kind = item.kind, custom = custom,
          minimum = item.minimum, maximum = item.maximum, step = item.step, button = item.button, unit = item.unit, zero = item.zero, percent = item.percent, written = written[item.key] == true }
        if value ~= nil then entry.value = item.kind == "number" and ("%.10g"):format(value) or tostring(value) end
        if item.options then
          local options = {}
          for number_, option in ipairs(item.options) do options[number_] = { value = option[1], title = option[2] } end
          entry.options = Json.array(options)
        end
        entry.enabled = Settings.met(item, configuration)
          and (not item.system_theme or configuration.theme_mode == "system")
        if last[item.key] then -- the file says one thing and Kiwi does another
          local ok, own = parsed(last[item.key], "file")
          local said = ok and Settings.value(item, own)
          if ok and item.kind == "file" then said, value = said:match("[^/]*$"), value:match("[^/]*$") end -- the line may say where it is from the file's folder
          if ok and said ~= value then entry.overridden = true end
        end
        entry.line = last[item.key] and last[item.key]:gsub("^%s+", ""):gsub("%s+$", "") or nil
        seen[item.key], items[position] = true, entry
      end
      groups[place] = { title = group.title, items = Json.array(items) }
    end
    pages[index] = { id = page.id, title = page.title, icon = page.icon, color = page.color, preview = page.preview, file = page.file, groups = Json.array(groups) }
  end
  for _, line in ipairs(lines_of(text or "")) do
    local key = key_of(line)
    if key and not seen[key] then others[#others + 1] = (line:gsub("^%s+", ""):gsub("%s+$", "")) end
  end
  local palette = {}
  for color = 0, 15 do palette[color + 1] = hex(configuration.palette[color] or Attributes.indexed(color)) end
  return { pages = Json.array(pages), problem = problem or reason, welcome = self.welcome, path = self:file(), exists = Filesystem.kind(self:file() or "") == "file", others = Json.array(others), page = self.page,
    notch = require("kiwi.app.notch").look(configuration),
    menu_bar = require("kiwi.app.menu_bar").look(configuration),
    theme = { foreground = hex(configuration.foreground), background = hex(configuration.background), palette = Json.array(palette), font = configuration.font_path and "" or configuration.font_family,
      size = configuration.font_size, opacity = configuration.background_opacity, cursor = configuration.cursor_style } }
end

function Settings:send(front, problem) self.api.settings_show(Json.encode(self:listing(problem)), front) end

function Settings:show(page)
  if not self.configuration then return nil, "settings are not loaded" end
  self.open = true
  self.page = page
  self:send(true)
  self.page = nil
  return true
end

-- Write one line, or take it out for nil; `add` puts a line beside the others. Never leaves a file that Kiwi would reject.
function Settings:write(item, value, add)
  local path, text, reason = self:file(), self:read()
  if not text then return nil, reason end
  local ok, problem = parsed(text, path)
  if not ok then return nil, "the settings file has a mistake. " .. tostring(problem):gsub("^.-configuration line", "Line") end
  local edited = add and (text == "" or text:sub(-1) == "\n") and text .. item.key .. " = " .. value .. "\n" or add and text .. "\n" .. item.key .. " = " .. value .. "\n"
    or Settings.edit(text, item.key, value)
  for _, key in ipairs(value and item.drops or {}) do edited = Settings.edit(edited, key, nil) end
  if edited == text then return true end
  if #edited > Config.maximum_bytes then return nil, "the settings file is full" end
  ok, problem = parsed(edited, path)
  if not ok then return nil, (tostring(problem):gsub("^.-configuration line %d+ ", "")) end
  local written
  if Filesystem.kind(path) == nil then written, reason = Filesystem.ensure_new_file(path, Config.edit_template .. "\n" .. edited)
  else written, reason = Filesystem.replace_file(path, edited) end
  if not written then return nil, reason end
  self.trial = item.kind == "file" and value and value ~= '""' and { key = item.key, line = value, before = Settings.line(text, item.key), path = (value:sub(2, -2):gsub("\\(.)", "%1")) } or nil
  self.manager:reload_configuration()
  return true
end

function Settings:set(name, chosen)
  local item = Settings.find(name)
  if not item then return nil, "unknown setting" end
  if chosen == "none" and item.zero and item.kind ~= "number" then return self:write(item, nil) end -- what it is without a line
  local value, reason = Settings.text(item, chosen, self.configuration)
  if value and item.kind == "file" and chosen ~= "none" then local fine; fine, reason = check_shader(chosen); if not fine then return nil, reason end end
  if not value then return nil, reason end
  return self:write(item, value)
end

function Settings:pump()
  if not self.open then return end
  local chosen = self.api.settings_take()
  if not chosen then return end
  self.notice = nil
  if chosen == "closed" then self.open = false; return end
  local verb, name, value = chosen:match("^(%S+) ?(%S*) ?(.*)$")
  local done, reason = nil, "unknown request"
  if verb == "set" then done, reason = self:set(name, value)
  elseif verb == "reset" then
    local item = Settings.find(name)
    if item then done, reason = self:write(item, nil) end
  elseif verb == "press" and name == "browser-clear-data" then
    done, reason = pcall(function() assert(self.manager:preview():native().clear(), "no window to ask in") end)
  elseif verb == "open" or verb == "reveal" then
    local path = self:file()
    done, reason = path ~= nil, "there is no place for a settings file"
    if done and Filesystem.kind(path) == nil then done, reason = Filesystem.ensure_new_file(path, Config.edit_template) end
    if done then self.api.settings_open(path, verb == "reveal"); self:send(false) end
  end
  if not done then self:send(false, "Not saved: " .. tostring(reason)) end
end

-- Whether to offer the choice: once, for an app opened from Finder or the Dock by someone with no settings yet.
function Settings.first_launch(arguments, environment)
  if #arguments > 0 or environment("__CFBundleIdentifier") ~= "io.github.gongahkia.kiwi" or environment("KIWI_LAYOUT_PATH") then return false end
  local home = environment("HOME")
  if not home or home:sub(1, 1) ~= "/" then return false end
  for _, path in ipairs(Config.default_paths(environment)) do if Filesystem.kind(path) then return false end end
  local written, state = Filesystem.ensure_new_file(home .. "/Library/Application Support/io.github.gongahkia.kiwi/welcomed", "")
  return written and state == "created" or false
end

return Settings
