-- The Features window: a switch for everything in Kiwi that can be left out. The settings file stays the
-- one place where choices live: a switch rewrites its own line there, and the usual reload applies it.
local Config = require("kiwi.config")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")

local Features = {}
Features.__index = Features

local function switch(key, title, detail, on, off) return { key = key, title = title, detail = detail, on = on or "true", off = off or "false" } end
local function shown(name, title, detail) return { key = "notch-show", part = name, title = title, detail = detail, needs = "notch-panel" } end

Features.sections = {
  { title = "See what is going on", items = {
    switch("menu-bar-item", "Menu bar item", "An icon that says what runs, failed or waits, with a list of it."),
    switch("notch-panel", "Notch panel", "Grows out of the notch while something runs. Without a notch it hangs from the top of the screen."),
    switch("inbox", "Inbox sidebar", "Open in every window from the start. Command-I shows it at any time."),
    switch("activity-indicators", "Marks on tabs", "What works, waits or failed in a tab you are not looking at."),
    switch("dock-badge", "Number on the Dock icon", "How many panes wait for you."),
    switch("notify-on-command-finish", "Notification when a command ends", "Only for a slow command in a window you are not using.", "unfocused", "never"),
  } },
  { title = "In the notch panel", items = {
    shown("commands", "Commands that take a while", "A timer, or a ring for progress."),
    shown("results", "How they ended", "Opens for a moment when a slow command ends."),
    shown("pins", "Pinned commands", "Opens when one starts to fail, or passes again."),
    shown("passwords", "Password prompts", "Says which pane asks. You type the password there, never in the panel."),
    shown("bells", "Bells", "When a program rings in a pane you are not looking at."),
    shown("agents", "Coding agents", "Questions, with their choices as buttons."),
  } },
  { title = "In the terminal", items = {
    switch("command-timer", "Command timer", "How long the command takes, and how long it usually does."),
    switch("command-map", "Command map", "Marks beside the scroll bar for each command."),
    switch("fold-long-output", "Fold long output", "Show more than 200 lines of a finished command as one.", "200", "0"),
    switch("peek", "Peek", "Look into a file, folder, image or link without opening it."),
    switch("widgets", "Widgets", "Buttons, charts and tables that programs draw."),
    switch("overview-pinch", "Pinch for the overview", "Pinch on the trackpad to see every pane."),
    switch("cursor-click-to-move", "Click to move the cursor", "In the command you are typing."),
  } },
  { title = "Copying and safety", items = {
    switch("copy-on-select", "Copy on select", "Selecting text copies it."),
    switch("copy-animation", "Shine when copying", "A band of light over what was copied."),
    switch("clipboard-toast", "\"Copied\" message", "Says that text was copied."),
    switch("clipboard-paste-protection", "Ask before risky pastes", "When pasted text could run at once."),
    switch("macos-auto-secure-input", "Protect passwords", "Keeps other apps from reading what you type at a password prompt."),
    switch("confirm-close", "Ask before closing", "When something still runs."),
  } },
  { title = "Coding agents", items = {
    switch("agent-changes", "Files an agent changed", "Keeps track of them while it works."),
    switch("keep-awake-while-working", "Keep the Mac awake", "While an agent works."),
  } },
}

function Features.new(manager, api) return setmetatable({ manager = manager, api = api }, Features) end

-- Whether a switch is on in this configuration.
function Features.value(item, configuration)
  local value = configuration[(item.key:gsub("-", "_"))]
  if item.part then return value[item.part] == true end
  if type(value) == "number" then return value > 0 end
  if type(value) == "string" then return value ~= item.off end
  return value == true
end

function Features.find(name)
  for _, section in ipairs(Features.sections) do
    for _, item in ipairs(section.items) do if name == (item.part and item.key .. "." .. item.part or item.key) then return item end end
  end
end

-- The line that makes `item` what `on` says, as a key and its value.
function Features.setting(item, on, configuration)
  if not item.part then return item.key, on and item.on or item.off end
  local names = {}
  for _, name in ipairs({ "commands", "results", "pins", "passwords", "bells", "agents" }) do
    local chosen = configuration.notch_show[name]
    if name == item.part then chosen = on end
    if chosen then names[#names + 1] = name end
  end
  return item.key, #names > 0 and table.concat(names, ", ") or "none"
end

-- The settings text with `key` set. The last line for it counts, so that one changes; the rest stays as written.
function Features.edit(text, key, value)
  local lines, at = {}, nil
  for line in (text:sub(-1) == "\n" and text or text == "" and "" or text .. "\n"):gmatch("([^\n]*)\n") do
    lines[#lines + 1] = line
    if line:match("^%s*([%w%-]+)%s*=") == key then at = #lines end
  end
  if at then lines[at] = lines[at]:match("^%s*") .. key .. " = " .. value .. (lines[at]:sub(-1) == "\r" and "\r" or "")
  else lines[#lines + 1] = key .. " = " .. value end
  return table.concat(lines, "\n") .. "\n"
end

function Features:configure(configuration, path, explicit)
  self.configuration, self.path, self.explicit = configuration, path, explicit
  if self.open then self:send(false) end
end

function Features:send(front, problem)
  local sections = {}
  for index, section in ipairs(Features.sections) do
    local items = {}
    for place, item in ipairs(section.items) do
      items[place] = { name = item.part and item.key .. "." .. item.part or item.key, title = item.title, detail = item.detail,
        on = Features.value(item, self.configuration), enabled = not item.needs or self.configuration[(item.needs:gsub("-", "_"))] == true }
    end
    sections[index] = { title = section.title, items = Json.array(items) }
  end
  self.api.features_show(Json.encode({ sections = Json.array(sections), problem = problem, welcome = self.welcome }), front)
end

function Features:show()
  if not self.configuration then return nil, "settings are not loaded" end
  self.open = true
  self:send(true)
  return true
end

function Features:set(name, on)
  local item = Features.find(name)
  if not item then return nil, "unknown feature" end
  local key, value = Features.setting(item, on, self.configuration)
  local path = Config.edit_path(self.explicit, self.path)
  if not path then return nil, "there is no place for a settings file" end
  local text, reason = "", nil
  if Filesystem.kind(path) == "file" then
    local file = io.open(path, "rb")
    text = file and file:read(Config.maximum_bytes + 1)
    if file then file:close() end
    if not text then return nil, "could not read " .. path end
  end
  local edited = Features.edit(text, key, value)
  if #edited > Config.maximum_bytes then return nil, "the settings file is full" end
  if text == "" and Filesystem.kind(path) == nil then
    local written
    written, reason = Filesystem.ensure_new_file(path, Config.edit_template .. "\n" .. edited)
    if not written then return nil, reason end
  else
    local written
    written, reason = Filesystem.replace_file(path, edited)
    if not written then return nil, reason end
  end
  self.manager:reload_configuration()
  return true
end

function Features:pump()
  if not self.open then return end
  local choice = self.api.features_take()
  if not choice then return end
  if choice == "closed" then self.open = false; return end
  local state, name = choice:match("^(o[nf]f?) (.+)$")
  local done, reason = self:set(name, state == "on")
  if not done then self:send(false, "Not saved: " .. tostring(reason)) end
end

-- Whether to offer the choice: once, for an app opened from Finder or the Dock by someone with no settings yet.
function Features.first_launch(arguments, environment)
  if #arguments > 0 or environment("__CFBundleIdentifier") ~= "io.github.gongahkia.kiwi" or environment("KIWI_LAYOUT_PATH") then return false end
  local home = environment("HOME")
  if not home or home:sub(1, 1) ~= "/" then return false end
  for _, path in ipairs(Config.default_paths(environment)) do if Filesystem.kind(path) then return false end end
  local written, state = Filesystem.ensure_new_file(home .. "/Library/Application Support/io.github.gongahkia.kiwi/welcomed", "")
  return written and state == "created" or false
end

return Features
