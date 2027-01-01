local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Settings = require("kiwi.app.settings")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")

local function read(path) local file = assert(io.open(path, "rb")); local text = file:read("*a"); file:close(); return text end
local function write(path, text) local file = assert(io.open(path, "wb")); file:write(text); file:close() end
local function with_folder(run)
  local path = os.tmpname(); os.remove(path); assert(os.execute("/bin/mkdir -p '" .. path .. "'") == 0)
  local ok, reason = xpcall(run, debug.traceback, Filesystem.realpath(path))
  os.execute("/bin/rm -rf '" .. path .. "'")
  if not ok then error(reason, 0) end
end

return {
  settings_every_control_writes_what_the_parser_reads_back = function()
    local defaults, seen, base = Config.parse("", "test"), {}, Config.parse("theme = system", "test")
    Settings.each(function(item)
      local name = Settings.name(item)
      Assert.equal(seen[name], nil); seen[name] = true
      if item.kind == "button" then return end -- it does something, and the file says nothing about it
      Assert.equal(Settings.find(name), item)
      for _, need in ipairs(type(item.needs) == "table" and item.needs or { item.needs }) do Assert.truthy(Settings.find(need:match("^[^=]+")), name .. " needs an unknown setting") end
      local tries = item.kind == "switch" and { "true", "false", "true" } or item.kind == "shortcut" and { "ctrl+grave", "cmd+alt+k", "" } or item.kind == "color" and { "#12abef" } or item.kind == "text" and { "ss01, -zero, cv02=3" } or item.kind == "font" and { "Menlo", 'Odd "Name"' } or item.kind == "file" and { '/a b/odd "x".wgsl', "none" }
        or item.kind == "number" and { item.minimum, item.maximum, math.min(item.maximum, item.minimum + item.step) } or {}
      if item.options then for index, option in ipairs(item.options) do tries[index] = option[1] end end
      Assert.truthy(#tries > 0, name)
      for _, chosen in ipairs(tries) do
        local text = assert(Settings.text(item, tostring(chosen), defaults))
        local back = Settings.value(item, Config.parse(item.key .. " = " .. text, "test", base))
        local wanted = item.kind == "switch" and chosen == "true" or chosen
        if item.kind == "switch" and chosen == "false" then wanted = false end
        Assert.equal(back, wanted, name)
      end
      local value, custom = Settings.value(item, defaults)
      Assert.truthy(value ~= nil or custom, name .. " shows its default")
      if item.options then
        local listed = false
        for _, option in ipairs(item.options) do listed = listed or option[1] == value end
        Assert.truthy(listed, name .. " lists its default")
      end
    end)
  end,

  settings_show_what_only_the_file_can_say = function()
    local value, custom = Settings.value(Settings.find("ambient-day-at"), Config.parse("ambient-day-at = 06:45", "test")); Assert.equal(value, nil); Assert.equal(custom, "06:45")
    value, custom = Settings.value(Settings.find("ambient-place"), Config.parse("ambient-place = 52.5, 13.4", "test")); Assert.equal(value, nil); Assert.equal(custom, "52.5, 13.4")
    Settings.each(function(item) if item.key == "ambient-place" then for _, option in ipairs(item.options) do Assert.truthy(option[1] == "auto" or require("kiwi.app.ambient").place(option[1]), option[1]) end end end)
  end,

  settings_refuse_what_the_file_could_not_hold = function()
    local defaults = Config.parse("", "test")
    Assert.equal(Settings.text(Settings.find("font-size"), "big", defaults), nil)
    Assert.equal(Settings.text(Settings.find("font-size"), "900", defaults), "256")
    Assert.equal(Settings.text(Settings.find("theme"), "no such theme", defaults), nil)
    Assert.equal(Settings.text(Settings.find("font-family"), "a\nb", defaults), nil)
    local text, reason = Settings.text(Settings.find("quick-terminal-key"), "k", defaults)
    Assert.equal(text, nil); Assert.truthy(reason:find("needs Control", 1, true), reason)
  end,

  settings_edit_changes_one_line_and_keeps_the_rest = function()
    Assert.equal(Settings.edit("", "peek", "false"), "peek = false\n")
    Assert.equal(Settings.edit("# mine\n# peek = true\nfont-size = 14", "peek", "false"), "# mine\n# peek = true\nfont-size = 14\npeek = false\n")
    Assert.equal(Settings.edit("peek = true\n\n  peek=true\nfont-size = 14\n", "peek", "false"), "peek = true\n\n  peek = false\nfont-size = 14\n")
    Assert.equal(Settings.edit("peek = true\r\nx = 1\r\n", "peek", "false"), "peek = false\r\nx = 1\r\n")
    Assert.equal(Settings.edit("# peek\npeek = true\nx = 1\n  peek = false\n", "peek", nil), "# peek\nx = 1\n")
    Assert.equal(Settings.edit("peek = true\n", "peek", nil), "")
  end,

  settings_and_the_file_follow_each_other = function()
    with_folder(function(folder)
      local path, sent, choice, notes = folder .. "/config", {}, nil, {}
      write(path, "# mine\ntheme-file = theme.conf\nkeybind = cmd+k=new-tab\nquick-terminal-size = 40%, 800px\n")
      write(folder .. "/theme.conf", "foreground = #ffffff\nbackground = #000000\n")
      local settings
      local function load() return Config.load(path, nil, { theme_loader = function() return Config.load_theme(folder .. "/theme.conf") end }) end
      local real = Config.load_theme
      Config.load_theme = function() return real(folder .. "/theme.conf") end
      local ok, failure = xpcall(function()
        settings = Settings.new({ reload_configuration = function() settings:configure(load(), path) end },
          { settings_show = function(text) sent[#sent + 1] = Json.decode(text) end, settings_take = function() local now = choice; choice = nil; return now end,
            settings_open = function(where, reveal) notes[#notes + 1] = where .. tostring(reveal) end })
        settings:configure(load(), path)
        settings:show()
        local function item(name) for _, page in ipairs(sent[#sent].pages) do for _, group in ipairs(page.groups) do for _, found in ipairs(group.items) do if found.name == name then return found end end end end end
        local function ask(request) choice = request; settings:pump() end
        Assert.equal(item("theme").custom, "From a file"); Assert.equal(item("quick-terminal-size").custom, "40%, 800px")
        Assert.equal(table.concat(sent[1].others, "|"), "theme-file = theme.conf|keybind = cmd+k=new-tab")
        ask("set theme nord")
        Assert.equal(read(path), "# mine\nkeybind = cmd+k=new-tab\nquick-terminal-size = 40%, 800px\ntheme = nord\n")
        Assert.equal(item("theme").value, "nord"); Assert.equal(item("theme").written, true); Assert.equal(item("theme-dark").enabled, false)
        ask("set quick-terminal-size 60"); Assert.equal(item("quick-terminal-size").value, "60")
        ask("reset theme"); Assert.equal(item("theme").value, "kiwi"); Assert.equal(item("theme").written, false)
        write(path, "font-size = 14\n"); settings:configure(load(), path) -- as after a save in an editor
        Assert.equal(item("font-size").value, "14"); Assert.equal(item("font-size").line, "font-size = 14")
        settings:configure(Config.parse("font-size = 30", "environment"), path)
        Assert.equal(item("font-size").overridden, true)
        write(path, "font-size = 14\nnonsense = 1\n")
        ask("set peek false")
        Assert.truthy(sent[#sent].problem:find("mistake. Line 2", 1, true), sent[#sent].problem)
        Assert.equal(read(path), "font-size = 14\nnonsense = 1\n", "a broken file is left alone")
        ask("open"); ask("reveal")
        Assert.equal(table.concat(notes, " "), path .. "false " .. path .. "true")
      end, debug.traceback)
      Config.load_theme = real
      if not ok then error(failure, 0) end
    end)
  end,

  settings_write_through_a_link_and_keep_permissions = function()
    with_folder(function(folder)
      write(folder .. "/real", "# notes\npeek = true\n")
      os.execute("/bin/chmod 640 '" .. folder .. "/real'; /bin/ln -s real '" .. folder .. "/config'")
      local reloads, sent, choice = 0, {}, nil
      local settings = Settings.new({ reload_configuration = function() reloads = reloads + 1 end },
        { settings_show = function(text, front) sent[#sent + 1] = Json.decode(text); sent[#sent].front = front end, settings_take = function() local now = choice; choice = nil; return now end })
      settings:configure(Config.load(folder .. "/config"), folder .. "/config")
      Assert.truthy(settings:show())
      choice = "set peek false"; settings:pump()
      Assert.equal(read(folder .. "/real"), "# notes\npeek = false\n")
      choice = "set notch-show.agents true"; settings:pump()
      Assert.equal(read(folder .. "/real"), "# notes\npeek = false\nnotch-show = commands, results, pins, passwords, agents\n")
      Assert.equal(reloads, 2)
      Assert.equal(#sent, 1)
      local listing = assert(io.popen("/usr/bin/stat -f '%Lp %HT' '" .. folder .. "/real' '" .. folder .. "/config'; /bin/ls -A '" .. folder .. "'"))
      Assert.equal(listing:read("*a"), "640 Regular File\n755 Symbolic Link\nconfig\nreal\n"); listing:close()
      os.execute("/bin/chmod 440 '" .. folder .. "/real'")
      choice = "set peek true"; settings:pump()
      Assert.truthy(sent[2].problem:find("read-only", 1, true), sent[2].problem)
      Assert.equal(sent[2].front, false)
      choice = "closed"; settings:pump()
      settings:configure(Config.load(folder .. "/config"), folder .. "/config")
      Assert.equal(#sent, 2, "a closed window is not filled")
    end)
  end,

  settings_do_not_keep_a_shader_that_does_not_work = function()
    with_folder(function(folder)
      local path, sent, choice, failure = folder .. "/config", {}, nil, nil
      local good = "fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32, resolution: vec2<f32>) -> vec4<f32> { return color; }"
      write(folder .. "/good.wgsl", good); write(folder .. "/bad.wgsl", "// one\n" .. good:gsub("return color", "return colour")); write(folder .. "/toy.wgsl", "void mainImage() {}"); write(folder .. "/empty.wgsl", "")
      write(path, "# mine\ncustom-shader = good.wgsl\n")
      local settings
      settings = Settings.new({ reload_configuration = function() -- the host loads the file, then compiles the shader
        local ok, loaded = pcall(Config.load, path)
        if not ok then settings:rejected(loaded) elseif failure and loaded.custom_shader and loaded.custom_shader:find("bad", 1, true) then settings:rejected(failure) else settings:configure(loaded, path) end
      end }, { settings_show = function(text) sent[#sent + 1] = Json.decode(text) end, settings_take = function() local now = choice; choice = nil; return now end })
      settings:configure(Config.load(path), path); settings:show()
      local function item(name) for _, page in ipairs(sent[#sent].pages) do for _, group in ipairs(page.groups) do for _, found in ipairs(group.items) do if found.name == name then return found end end end end end
      local function ask(request) choice = request; settings:pump(); return sent[#sent].problem end
      Assert.equal(item("custom-shader").value:match("[^/]*$"), "good.wgsl"); Assert.equal(item("custom-shader").overridden, nil, "a path from the file's folder is the same file")
      Assert.equal(item("custom-shader-animation").enabled, true)
      -- what wgpu says about line 2 of the file, behind the 25 lines that Kiwi puts before it
      failure = "shader module surface-effect for pass surface-effect from postprocess.wgsl compilation failed: wgpu error 2: Validation Error\n\nShader '' parsing error: no definition in scope for identifier: `colour`\n   ┌─ wgsl:27:10\n"
      Assert.equal(ask("set custom-shader " .. folder .. "/bad.wgsl"), "Not used: “bad.wgsl” has a mistake in or after line 2: no definition in scope for identifier: colour")
      Assert.equal(read(path), "# mine\ncustom-shader = good.wgsl\n", "the old line is back")
      settings:configure(Config.load(path), path) -- the watched file changed back
      Assert.truthy(sent[#sent].problem:find("Not used", 1, true), "the reason stays to be read")
      Assert.truthy(ask("set custom-shader " .. folder .. "/toy.wgsl"):find("no kiwi_effect function", 1, true))
      Assert.truthy(ask("set custom-shader " .. folder .. "/empty.wgsl"):find("is empty", 1, true))
      Assert.truthy(ask("set custom-shader " .. folder .. "/gone.wgsl"):find("“gone.wgsl” cannot be opened: No such file", 1, true), sent[#sent].problem)
      Assert.equal(read(path), "# mine\ncustom-shader = good.wgsl\n")
      ask("set custom-shader none")
      Assert.equal(read(path), '# mine\ncustom-shader = ""\n'); Assert.equal(item("custom-shader").value, "none"); Assert.equal(item("custom-shader-animation").enabled, false)
      ask("set custom-shader " .. folder .. "/good.wgsl")
      Assert.equal(item("custom-shader").value, folder .. "/good.wgsl"); Assert.equal(sent[#sent].problem, nil)
      failure = nil; os.remove(folder .. "/good.wgsl"); settings.manager:reload_configuration()
      Assert.equal(sent[#sent].problem, "Not applied: “good.wgsl” cannot be opened: No such file or directory")
      Assert.truthy(read(path):find("good.wgsl", 1, true), "only what was just chosen is taken back")
    end)
  end,

  settings_create_the_settings_file_when_there_is_none = function()
    with_folder(function(folder)
      local path = folder .. "/new/config"
      local settings = Settings.new({ reload_configuration = function() end }, {})
      settings:configure(Config.parse("", "test"), nil, path)
      Assert.truthy(settings:set("notch-panel", "true"))
      Assert.equal(Config.load(path).notch_panel, true)
    end)
  end,

  settings_load_when_they_are_first_asked_for = function()
    local shown = {}
    local manager = setmetatable({ options = {}, window_api = { settings_show = function(text) shown[#shown + 1] = text end } }, { __index = require("kiwi.app.window_manager") })
    manager:configure_settings(Config.parse("", "test"), "/nowhere/config")
    manager.settings_window:pump(); manager.settings_window:rejected("configuration line 1 is wrong")
    Assert.truthy(getmetatable(manager.settings_window) ~= Settings, "nothing has asked for them")
    Assert.truthy(manager:show_settings())
    Assert.equal(getmetatable(manager.settings_window), Settings); Assert.equal(#shown, 1); Assert.equal(manager.settings_window.path, "/nowhere/config")
  end,

  settings_are_offered_once_and_only_to_a_new_user_of_the_app = function()
    with_folder(function(home)
      local values = { HOME = home }
      local function environment(name) return values[name] end
      Assert.equal(require("kiwi.app.first_launch").check({}, environment), false)
      values.__CFBundleIdentifier = "io.github.gongahkia.kiwi"
      Assert.equal(require("kiwi.app.first_launch").check({ "--config" }, environment), false)
      Assert.equal(require("kiwi.app.first_launch").check({}, environment), true)
      Assert.equal(require("kiwi.app.first_launch").check({}, environment), false)
    end)
    with_folder(function(home)
      os.execute("/bin/mkdir -p '" .. home .. "/.config/kiwi'"); write(home .. "/.config/kiwi/config", "")
      Assert.equal(require("kiwi.app.first_launch").check({}, function(name) return ({ HOME = home, __CFBundleIdentifier = "io.github.gongahkia.kiwi" })[name] end), false)
    end)
  end,
}
