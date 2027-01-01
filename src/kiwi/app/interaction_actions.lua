-- Internal product-action catalogue shared by shortcuts, palettes and host adapters.
local Interaction = {}
local SearchInput = require("kiwi.input.search_input")
local HintsInput = require("kiwi.input.hints_input")
Interaction.entries = {
  { id = 29, action = "previous-tab", kind = "workspace", title = "Previous Tab", description = "Focus the previous terminal tab." },
  { id = 30, action = "next-pane", kind = "workspace", title = "Next Pane", description = "Focus the next pane in layout order." },
  { id = 31, action = "previous-pane", kind = "workspace", title = "Previous Pane", description = "Focus the previous pane in layout order." },
  { id = 32, action = "focus-pane-left", kind = "workspace", title = "Focus Pane Left", description = "Focus the nearest pane to the left." },
  { id = 33, action = "focus-pane-right", kind = "workspace", title = "Focus Pane Right", description = "Focus the nearest pane to the right." },
  { id = 34, action = "focus-pane-up", kind = "workspace", title = "Focus Pane Above", description = "Focus the nearest pane above." },
  { id = 35, action = "focus-pane-down", kind = "workspace", title = "Focus Pane Below", description = "Focus the nearest pane below." },
  { id = 36, action = "toggle-pane-zoom", kind = "workspace", title = "Zoom Pane", description = "Toggle the active pane between full window and split layout." },
  { id = 37, action = "resize-pane-left", kind = "workspace", title = "Move Divider Left", description = "Move the nearest vertical divider left by two cells." },
  { id = 38, action = "resize-pane-right", kind = "workspace", title = "Move Divider Right", description = "Move the nearest vertical divider right by two cells." },
  { id = 39, action = "resize-pane-up", kind = "workspace", title = "Move Divider Up", description = "Move the nearest horizontal divider up by two cells." },
  { id = 40, action = "resize-pane-down", kind = "workspace", title = "Move Divider Down", description = "Move the nearest horizontal divider down by two cells." },
  { id = 41, action = "equalize-splits", kind = "workspace", title = "Equalize Splits", description = "Reset each divider in this tab to equal halves." },
  { id = 42, action = "increase-font-size", kind = "font", title = "Increase Font Size", description = "Increase the font size in this window." },
  { id = 43, action = "decrease-font-size", kind = "font", title = "Decrease Font Size", description = "Decrease the font size in this window." },
  { id = 44, action = "reset-font-size", kind = "font", title = "Reset Font Size", description = "Restore the configured font size." },
  { id = 45, action = "scroll-to-top", kind = "terminal", title = "Scroll to Top", description = "Show the oldest retained history." },
  { id = 46, action = "scroll-to-bottom", kind = "terminal", title = "Scroll to Bottom", description = "Return to the live terminal output." },
  { id = 47, action = "clear-scrollback", kind = "terminal", title = "Clear Scrollback", description = "Remove retained history while keeping the current screen." },
  { id = 48, action = "select-all", kind = "terminal", title = "Select All", description = "Select all retained text in the current screen buffer." },
  { id = 49, action = "copy", kind = "terminal", title = "Copy", description = "Copy the selected text." },
  { id = 50, action = "paste", kind = "terminal", title = "Paste", description = "Paste clipboard text into the active terminal." },
  { id = 51, action = "search", kind = "terminal", title = "Find", description = "Search retained terminal text." },
  { id = 52, action = "search-next", kind = "terminal", title = "Find Next", description = "Navigate to the next search match." },
  { id = 53, action = "search-previous", kind = "terminal", title = "Find Previous", description = "Navigate to the previous search match." },
}
for index = 1, 9 do
  Interaction.entries[#Interaction.entries + 1] = {
    id = 53 + index, action = "goto-tab-" .. index, kind = "workspace", palette = false,
    title = "Go to Tab " .. index, description = "Focus tab " .. index .. " in this window.",
  }
end
Interaction.entries[#Interaction.entries + 1] = {
  id = 63, action = "search-regex", kind = "terminal", title = "Find Regular Expression",
  description = "Search retained text using a bounded regular expression.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 64, action = "toggle-vi-mode", kind = "terminal", title = "Toggle Vi Mode",
  description = "Navigate and select retained text with the keyboard.",
}
Interaction.kinds = {}
Interaction.entries[#Interaction.entries + 1] = {
  id = 65, action = "open-url-hints", kind = "terminal", title = "Open URL Hints",
  description = "Choose a visible link with the keyboard, then open it.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 66, action = "copy-url-hints", kind = "terminal", title = "Copy URL Hints",
  description = "Choose a visible link with the keyboard, then copy its URL.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 69, action = "copy-command-output", kind = "terminal", title = "Copy Command Output",
  description = "Copy the selected or most recent completed command's retained output.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 70, action = "page-command-output", kind = "panel", title = "Page Command Output",
  description = "Read and copy the selected or most recent completed command's output.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 71, action = "compose-command", kind = "panel", title = "Compose Command",
  description = "Edit a multiline command before sending it to the shell prompt.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 81, action = "view-command-output", kind = "panel", title = "View Command Output",
  description = "List the files, commits and other items in the selected or most recent output, with keys to act on them.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 72, action = "open-result-table", kind = "panel", title = "Open Result Table",
  description = "Filter, sort, and copy fields from the latest result in this pane.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 73, action = "browse-command-blocks", kind = "panel", title = "Browse Command Blocks",
  description = "Find completed commands by output and open the selected block.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 74, action = "quit-application", palette = false,
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 75, action = "regex-hints", kind = "terminal", title = "Regex Hints",
  description = "Choose visible text matched by your configured hint patterns.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 76, action = "swap-pane-left", kind = "workspace", title = "Swap Pane Left",
  description = "Exchange the active pane with the nearest pane to the left.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 77, action = "swap-pane-right", kind = "workspace", title = "Swap Pane Right",
  description = "Exchange the active pane with the nearest pane to the right.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 78, action = "swap-pane-up", kind = "workspace", title = "Swap Pane Up",
  description = "Exchange the active pane with the nearest pane above.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 79, action = "swap-pane-down", kind = "workspace", title = "Swap Pane Down",
  description = "Exchange the active pane with the nearest pane below.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 80, action = "toggle-secure-input", kind = "application", title = "Secure Keyboard Entry",
  description = "Keep other apps from reading what you type while Kiwi is in front, or stop doing so.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 82, action = "compare-command-output", kind = "panel", title = "Compare With Previous Run",
  description = "Show what changed in a command's output since the last time you ran it.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 83, action = "toggle-quick-terminal", kind = "application", title = "Quick Terminal",
  description = "Show or hide the quick terminal over whatever is in front.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 90, action = "show-overview", kind = "application", title = "Pane Overview",
  description = "Show every pane of every window at once, and what waits for you.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 93, action = "open-project", kind = "application", title = "Open Project…",
  description = "Open a folder with the tabs, splits and directories saved for it.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 94, action = "save-project", kind = "application", title = "Save Project…",
  description = "Save this window's tabs, splits and directories for its project folder.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 95, action = "toggle-menu-bar-item", kind = "application", title = "Show Kiwi in Menu Bar",
  description = "Show or hide the menu bar item that says what is running, failed or waiting for you.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 118, action = "show-command-stats", kind = "application", title = "Command Stats",
  description = "The commands you use most, how long they take and how often they fail.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 105, action = "show-settings", kind = "application", title = "Settings…",
  description = "Change how Kiwi looks and what it does.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 104, action = "toggle-notch-panel", kind = "application", title = "Show Kiwi in the Notch",
  description = "Show or hide the panel at the notch: commands that take a while, how they ended and password prompts.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 140, action = "focus-notch-panel", kind = "application", title = "Focus Notch",
  description = "Open the panel at the notch and use it with the keyboard: arrows, Return, and numbers for answers.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 91, action = "rewind", kind = "panel", title = "Rewind",
  description = "Scrub back through what this pane showed, full-screen programs included.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 96, action = "toggle-fold", kind = "command", title = "Fold Command Output",
  description = "Show a finished command's output as one line, or open it again.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 97, action = "fold-all", kind = "command", title = "Fold All Output",
  description = "Fold the output of every finished command, or open them all again.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 98, action = "pin-command", kind = "command", title = "Pin Command",
  description = "Keep a finished command's output in a small pane and run it again when files change.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 128, action = "watch-command", kind = "command", title = "Watch Command",
  description = "Run a finished command again every few seconds in a small pane, and show what changes.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 129, action = "follow-file", kind = "command", title = "Follow File…",
  description = "Show new lines of a file as they come, such as a log. Uses the selected path, or asks for a file.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 99, action = "show-waiting-pane", kind = "application", title = "Show Pane Waiting for You",
  description = "Go to the pane that has waited longest for your answer, or else to a failed or finished one.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 100, action = "show-agent-changes", kind = "application", title = "Files Changed by Agent",
  description = "List the files that changed since this pane's agent was last given a prompt.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 101, action = "show-agent-timeline", kind = "application", title = "Agent Timeline",
  description = "Show how long each agent worked and how long it waited for you.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 102, action = "show-inbox", kind = "application", title = "Inbox",
  description = "Show a sidebar with everything that waits for you, runs or failed, in every tab.",
}
Interaction.entries[#Interaction.entries + 1] = {
  id = 103, action = "search-all-tabs", kind = "application", title = "Search All Tabs",
  description = "Find text in the history of every pane.",
}
for _, entry in ipairs({
  { id = 120, action = "show-notes", title = "Notes", description = "Show a sidebar for notes beside the terminal, for this project or for all." },
  { id = 121, action = "add-to-notes", title = "Add to Notes", description = "Add the selection, or else the last command's output, to the notes." },
  { id = 122, action = "add-output-to-notes", title = "Add Output to Notes", description = "Add the selected or most recent completed command and its output to the notes." },
  { id = 123, action = "insert-from-notes", title = "Put Line From Notes at Prompt", description = "Put the notes' selection or current line at the prompt, without running it." },
  { id = 124, action = "compare-from", title = "Compare From Here", description = "Remember the selection, or else the last command's output, as the first text to compare." },
  { id = 125, action = "compare-with", title = "Compare With This", description = "Compare the remembered text with the selection, or else with the last command's output." },
  { id = 126, action = "compare-clipboard", title = "Compare With Clipboard", description = "Compare the clipboard's text with the selection, or else with the last command's output." },
  { id = 160, action = "show-browser", title = "Preview", description = "Show a web page or a local file beside the terminal." },
  { id = 161, action = "focus-browser", title = "Switch Between Page and Shell", description = "Move the keyboard between the preview and the terminal." },
  { id = 163, action = "move-browser", title = "Preview in Its Own Window or Back", description = "Move the page to a window of its own, or back into the sidebar." },
  { id = 164, action = "show-page-errors", title = "Errors of the Page", description = "List what the page in the preview complained about, with file and line." },
  { id = 165, action = "keep-page-picture", title = "Keep a Picture of the Page", description = "Remember how the page in the preview looks, to compare it later." },
  { id = 166, action = "compare-page", title = "Compare the Page with Its Picture", description = "Show the kept picture beside the page as it is now." },
  { id = 162, action = "preview-link", title = "Preview Last Link", description = "Open the newest web address in the output beside the terminal." },
  { id = 127, action = "compare-texts", title = "Compare Texts…", description = "Open a window to compare any two texts: files, notes or the clipboard." },
}) do
  entry.kind = "application"
  Interaction.entries[#Interaction.entries + 1] = entry
end
for _, entry in ipairs(Interaction.entries) do Interaction.kinds[entry.action] = entry.kind end

function Interaction.font_target(action, current, configured, steps)
  if action == "reset-font-size" then return configured end
  if action == "increase-font-size" then return math.min(256, current + (steps or 1)) end
  if action == "decrease-font-size" then return math.max(1, current - (steps or 1)) end
  error("unknown font action")
end

function Interaction.tab_index(action)
  return tonumber(action:match("^goto%-tab%-([1-9])$"))
end

function Interaction.workspace(action, workspace, columns, rows)
  local index = Interaction.tab_index(action)
  if index then
    local tab = workspace.tabs[index]
    if tab == nil or tab.id == workspace.active_tab_id then return false end
    return workspace:focus_tab(tab.id)
  end
  if action == "previous-tab" then return workspace:focus_relative_tab(-1) end
  if action == "next-pane" then return workspace:focus_relative_pane(1) end
  if action == "previous-pane" then return workspace:focus_relative_pane(-1) end
  if action == "toggle-pane-zoom" then return workspace:toggle_zoom(columns, rows) end
  if action == "equalize-splits" then return workspace:equalize_splits() end
  local direction = action:match("^focus%-pane%-(%a+)$")
  if direction then return workspace:focus_direction(direction, columns, rows) end
  direction = action:match("^swap%-pane%-(%a+)$")
  if direction then return workspace:swap_direction(direction, columns, rows) end
  direction = action:match("^resize%-pane%-(%a+)$")
  if direction then return workspace:resize_active_split(direction, 2, columns, rows) end
  return nil, "unknown workspace action"
end

function Interaction.terminal(action, state, clipboard, enqueue, hint_regexes, paste_event, confirm_paste)
  if action == "open-url-hints" or action == "copy-url-hints" then
    state:hints_begin(action == "copy-url-hints" and "copy" or "open"); return true
  end
  if action == "regex-hints" then state:hints_begin("regex", hint_regexes); return true end
  if action == "toggle-vi-mode" then return state:vi_toggle() end
  if action == "copy" then
    if state.hints and state.hints.active then return HintsInput.activate(state, clipboard, nil, "copy") end
    return clipboard:copy(state)
  end
  if action == "copy-command-output" then
    local text, reason = state:command_output(clipboard.maximum_bytes)
    if text == nil then return nil, reason end
    local copied, status = clipboard:copy_text(text)
    return copied or nil, status
  end
  if action == "paste" then
    if state.hints and state.hints.active then return nil, "hints-active" end
    if SearchInput.editing(state) then return SearchInput.paste(state, clipboard) end
    if state.vi and state.vi.active then return nil, "vi-active" end
    if paste_event and state.modes.clipboard_paste_events then return paste_event() end
    local bytes, reason = clipboard:paste(state, nil, confirm_paste)
    if bytes == nil then return nil, reason end
    if enqueue(bytes) == false then return nil, "program not reading" end
    state:scroll_history(-state.scrollback:size()) -- show where it went
    return true
  end
  if action == "scroll-to-top" or action == "scroll-to-bottom" then
    if state.active_screen ~= state.primary then return false end
    state:scroll_history(action == "scroll-to-top" and state.scrollback:size() or -state.scrollback:size())
    return true
  end
  if action == "clear-scrollback" then return state:clear_scrollback() end
  if action == "select-all" then state:select_all(); return true end
  if action == "search" then state:search_begin("forward"); return true end
  if action == "search-regex" then state:search_begin("forward", "regex"); return true end
  if action == "search-next" or action == "search-previous" then
    local direction = action == "search-next" and "forward" or "backward"
    local match, status
    if state:search_view().editing then match, status = state:search_submit(direction)
    else match, status = state:search_navigate(direction) end
    if match == nil then return status == "searching" or nil, status end
    return true
  end
  return nil, "unknown terminal action"
end

return Interaction
