-- Walks every setting: each has a line in kiwi.config_keys, reloads without being rejected, and is read by
-- something other than the parser. A setting that is added without this fails here.
local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Keys = require("kiwi.config_keys")
local Reload = require("kiwi.app.configuration_reload")
local Settings = require("kiwi.app.settings")
local State = require("kiwi.terminal.state")
local Terminal = require("kiwi.session.terminal")
local Workspace = require("kiwi.session.workspace")

local function write(path, text)
  local file = assert(io.open(path, "wb"))
  file:write(text); file:close()
  return path
end

-- The whole configuration with one setting changed, through the same path as a saved file.
local function loaded(key)
  local base, made = os.tmpname(), {}
  local value = key and key.sample
  local files = { ["@theme"] = "foreground = #ffffff\nbackground = #123456\n", ["@shader"] = "fn kiwi_effect() {}\n", ["@script"] = "kiwi.log('x')\n" }
  if files[value] then made[1] = write(base .. ".extra", files[value]); value = '"' .. made[1] .. '"' end
  write(base, key and key.name .. " = " .. value .. "\n" or "")
  local ok, result = pcall(Config.load, base, function() end, { appearance = "dark" })
  os.remove(base); if made[1] then os.remove(made[1]) end
  if not ok then error((key and key.name or "") .. ": " .. tostring(result), 0) end
  return result
end

local function resource() return { cell_width = 8, cell_height = 16, destroy = function() end, invalidate = function() end } end

local function setup(configuration)
  local workspace = Workspace.new()
  local session = { renderer = resource(), metrics = {}, terminal = Terminal.new({ columns = 20, rows = 3, state_options = {
    cell_width = 8, cell_height = 16, scrollback_limit = configuration.scrollback_limit, scrollback_memory = configuration.scrollback_memory,
    ambiguous_width = configuration.ambiguous_width } }) }
  workspace:new_tab(session)
  return workspace, session
end

local function reload(workspace, session, current, candidate)
  local plan, reason = Reload.prepare({ current = current, candidate = candidate, workspace = workspace, font = resource(),
    dimensions = function() return 20, 3 end, new_font = resource, new_renderer = resource })
  if not plan then return nil, reason end
  plan:activate(); plan:finish()
  return Terminal.state(session.terminal)
end

local function source(path) local file = assert(io.open(path, "rb")); local text = file:read("*a"); file:close(); return text end

local function readers()
  local text, list = {}, assert(io.popen("find src/kiwi -name '*.lua' ! -path '*/bench/*'"))
  for path in list:lines() do
    if not path:find("kiwi/config[%w_]*%.lua$") and not path:find("app/settings%.lua$") then text[#text + 1] = source(path) end
  end
  list:close()
  return table.concat(text, "\n")
end

-- Fields with another name than their setting, or read under a part of it.
local fields = { ["theme"] = "foreground", ["window-theme"] = "window_appearance", ["cursor-style-blink"] = "cursor_style", ["theme-file"] = "foreground",
  ["command-palette-entry"] = "command_palette_entries", ["keybind"] = "keybindings", ["hint-regex"] = "hint_regexes", ["profile"] = "profiles", ["session-ssh-host"] = "session_ssh_hosts",
  ["theme-dark"] = "background", ["theme-light"] = "background", ["appearance"] = "background", ["custom-shader"] = "custom_shaders", ["script"] = "script_source" }

-- What a pane's state must show after the reload.
local effects = {
  ["scrollback-limit"] = function(state) return state.scrollback.limit == 1234 end,
  ["scrollback-memory"] = function(state) return state.scrollback.memory_limit == 7 * 1024 * 1024 end,
  ["ambiguous-width"] = function(state) return state.width_policy.ambiguous_width == 2 end,
  ["osc52-read"] = function(state) return state.osc52_read == true end,
  ["osc52-write"] = function(state) return state.osc52_write == true end,
  ["widgets"] = function(state) return state.widgets_enabled == false end,
  ["fold-long-output"] = function(state) return state.fold_long_output == 40 end,
  ["background"] = function(state) return bit.band(state.colors.background, 0xffffff) == 0x123456 end,
  ["foreground"] = function(state) return bit.band(state.colors.foreground, 0xffffff) == 0x123456 end,
}

return {
  every_setting_reloads_in_an_open_window = function()
    local current, used = loaded(), readers()
    for _, key in ipairs(Keys.list) do
      local candidate = loaded(key)
      if key.applies ~= "never" then
        -- A dark or light theme shows only under `theme = system`; that they parse is enough here.
        if key.name ~= "theme-dark" and key.name ~= "theme-light" and key.name ~= "appearance" then
          Assert.truthy(not Config.equivalent(current, candidate), key.name .. " changes nothing, or its sample is the default")
        end
        local workspace, session = setup(current)
        local state, reason = reload(workspace, session, current, candidate)
        Assert.truthy(state, key.name .. " was rejected: " .. tostring(reason))
        if effects[key.name] then Assert.truthy(effects[key.name](state), key.name .. " did not reach the open pane") end
        session.terminal:close()
        local field = fields[key.name] or key.name:find("^ambient%-%a+%-theme$") and "ambient_mode" or key.name:gsub("%-", "_") -- ambient.lua builds those names
        Assert.truthy(used:find("%f[%w_]" .. field .. "%f[^%w_]"), key.name .. " is read by nothing but the parser")
      end
    end
  end,

  settings_that_need_new_shells_say_so_in_settings_and_the_guide = function()
    local guide = source("docs/USER_GUIDE.md")
    for _, key in ipairs(Keys.list) do
      Assert.truthy(key.applies == "now" or key.applies == "new shells" or key.applies == "never", key.name)
      if key.applies == "new shells" then
        Assert.truthy(guide:find("`" .. key.name .. "` applies to new", 1, true), key.name .. " is not explained in the User Guide")
        Settings.each(function(item) if item.key == key.name then Assert.truthy(item.detail:find("New tabs", 1, true), key.name .. " does not say so in Settings") end end)
      end
    end
  end,

  every_control_in_settings_and_every_template_line_is_a_known_setting = function()
    Settings.each(function(item) Assert.truthy(item.kind == "button" or Keys.find(item.key), item.key) end)
    for key in Config.edit_template:gmatch("\n# ([a-z][a-z0-9%-]*) = ") do Assert.truthy(key == "import" or Keys.find(key), key) end
    Assert.truthy(not pcall(Config.parse, "no-such-setting = 1"))
    local _, reason = pcall(Config.parse, "font-size = 12\nno-such-setting = 1")
    Assert.truthy(tostring(reason):find("line 2", 1, true) and tostring(reason):find("no-such-setting", 1, true), reason)
  end,

  a_setting_reads_back_as_text_that_means_the_same = function()
    local defaults = loaded()
    for _, key in ipairs(Keys.list) do
      local candidate = loaded(key)
      local text = Keys.text(candidate, key.name, Config.lists)
      if text and not key.many and key.sample:sub(1, 1) ~= "@" then
        local again = Config.parse(key.name .. " = " .. text, "again", nil, { appearance = "dark" })
        Assert.equal(Keys.text(again, key.name, Config.lists), text, key.name)
        if key.name ~= "theme-dark" and key.name ~= "theme-light" and key.name ~= "appearance" then
          Assert.truthy(Keys.text(defaults, key.name, Config.lists) ~= text, key.name .. " reads back as its default")
        end
      end
    end
  end,

  a_lower_history_limit_drops_the_oldest_lines_and_keeps_the_rest = function()
    local current = loaded()
    local workspace, session = setup(current)
    for line = 1, 500 do session.terminal:write("line " .. line .. "\r\n") end
    Assert.equal(Terminal.state(session.terminal).scrollback:size(), 498)
    local candidate = Config.parse("scrollback-limit = 40", "test", current)
    local state = assert(reload(workspace, session, current, candidate))
    Assert.equal(state.scrollback:size(), 40)
    Assert.truthy(state:range_text({ scope = "primary", start = { row_index = 1, column = 0 }, finish = { row_index = 1, column = 20 } }, 100):find("line 459", 1, true))
    session.terminal:write("more\r\n")
    Assert.equal(state.scrollback:size(), 40)
    state = assert(reload(workspace, session, candidate, Config.parse("scrollback-limit = 0", "test", candidate)))
    Assert.equal(state.scrollback:size(), 0)
    session.terminal:close()
  end,

  a_new_width_counts_for_text_written_afterwards = function()
    local state = State.new(20, 3)
    state:write_codepoint("\194\161"); state:write_codepoint("x") -- ¡ is ambiguous
    Assert.equal(state:get(1, 0).glyph, "x")
    state:configure_history(50000, 1024 * 1024, 2)
    Assert.equal(state:get(1, 0).glyph, "x")
  end,

  each_feature_is_configured_at_start_and_again_at_reload = function()
    local text = source("src/kiwi/app/host_controller.lua")
    for name in source("src/kiwi/app/window_manager.lua"):gmatch("function Manager:(configure_[%w_]+)") do
      local _, count = text:gsub("application:" .. name .. "%(", "")
      Assert.truthy(count >= 2 or name == "configure_merge", name .. " is called " .. count .. " times; a reload would miss it")
    end
  end,
}
