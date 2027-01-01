local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Features = require("kiwi.app.features")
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
  features_every_switch_names_a_setting_that_it_can_turn_on_and_off = function()
    local defaults, seen = Config.parse("", "test"), {}
    for _, section in ipairs(Features.sections) do
      for _, item in ipairs(section.items) do
        local name = item.part and item.key .. "." .. item.part or item.key
        Assert.equal(seen[name], nil); seen[name] = true
        Assert.equal(Features.find(name), item)
        for _, on in ipairs({ true, false, true }) do
          local key, value = Features.setting(item, on, defaults)
          Assert.equal(Features.value(item, Config.parse(key .. " = " .. value, "test")), on, name)
        end
      end
    end
  end,

  features_edit_changes_one_line_and_keeps_the_rest = function()
    Assert.equal(Features.edit("", "peek", "false"), "peek = false\n")
    Assert.equal(Features.edit("# mine\n# peek = true\nfont-size = 14", "peek", "false"), "# mine\n# peek = true\nfont-size = 14\npeek = false\n")
    Assert.equal(Features.edit("peek = true\n\n  peek=true\nfont-size = 14\n", "peek", "false"), "peek = true\n\n  peek = false\nfont-size = 14\n")
    Assert.equal(Features.edit("peek = true\r\nx = 1\r\n", "peek", "false"), "peek = false\r\nx = 1\r\n")
  end,

  features_write_through_a_link_and_keep_permissions = function()
    with_folder(function(folder)
      write(folder .. "/real", "# notes\npeek = true\n")
      os.execute("/bin/chmod 640 '" .. folder .. "/real'; /bin/ln -s real '" .. folder .. "/config'")
      local reloads, sent, choice = 0, {}, nil
      local features = Features.new({ reload_configuration = function() reloads = reloads + 1 end },
        { features_show = function(text, front) sent[#sent + 1] = Json.decode(text); sent[#sent].front = front end, features_take = function() local now = choice; choice = nil; return now end })
      features:configure(Config.load(folder .. "/config"), folder .. "/config")
      Assert.truthy(features:show())
      choice = "off peek"; features:pump()
      Assert.equal(read(folder .. "/real"), "# notes\npeek = false\n")
      choice = "on notch-show.agents"; features:pump()
      Assert.equal(read(folder .. "/real"), "# notes\npeek = false\nnotch-show = commands, results, pins, passwords, agents\n")
      Assert.equal(reloads, 2)
      Assert.equal(#sent, 1)
      local listing = assert(io.popen("/usr/bin/stat -f '%Lp %HT' '" .. folder .. "/real' '" .. folder .. "/config'; /bin/ls -A '" .. folder .. "'"))
      Assert.equal(listing:read("*a"), "640 Regular File\n755 Symbolic Link\nconfig\nreal\n"); listing:close()
      os.execute("/bin/chmod 440 '" .. folder .. "/real'")
      choice = "on peek"; features:pump()
      Assert.truthy(sent[2].problem:find("read-only", 1, true), sent[2].problem)
      Assert.equal(sent[2].front, false)
      choice = "closed"; features:pump()
      features:configure(Config.load(folder .. "/config"), folder .. "/config")
      Assert.equal(#sent, 2, "a closed window is not filled")
    end)
  end,

  features_create_the_settings_file_when_there_is_none = function()
    with_folder(function(folder)
      local path = folder .. "/new/config"
      local features = Features.new({ reload_configuration = function() end }, {})
      features:configure(Config.parse("", "test"), nil, path)
      Assert.truthy(features:set("notch-panel", true))
      Assert.equal(Config.load(path).notch_panel, true)
    end)
  end,

  features_are_offered_once_and_only_to_a_new_user_of_the_app = function()
    with_folder(function(home)
      local values = { HOME = home }
      local function environment(name) return values[name] end
      Assert.equal(Features.first_launch({}, environment), false)
      values.__CFBundleIdentifier = "io.github.gongahkia.kiwi"
      Assert.equal(Features.first_launch({ "--config" }, environment), false)
      Assert.equal(Features.first_launch({}, environment), true)
      Assert.equal(Features.first_launch({}, environment), false)
    end)
    with_folder(function(home)
      os.execute("/bin/mkdir -p '" .. home .. "/.config/kiwi'"); write(home .. "/.config/kiwi/config", "")
      Assert.equal(Features.first_launch({}, function(name) return ({ HOME = home, __CFBundleIdentifier = "io.github.gongahkia.kiwi" })[name] end), false)
    end)
  end,
}
