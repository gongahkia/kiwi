local Config = require("kiwi.config")
local Filesystem = require("kiwi.platform.filesystem")
local FirstLaunch = {}

-- Whether to offer the choice: once, for an app opened from Finder or the Dock by someone with no settings yet.
function FirstLaunch.check(arguments, environment)
  if #arguments > 0 or environment("__CFBundleIdentifier") ~= "io.github.gongahkia.kiwi" or environment("KIWI_LAYOUT_PATH") then return false end
  local home = environment("HOME")
  if not home or home:sub(1, 1) ~= "/" then return false end
  for _, path in ipairs(Config.default_paths(environment)) do if Filesystem.kind(path) then return false end end
  local written, state = Filesystem.ensure_new_file(home .. "/Library/Application Support/io.github.gongahkia.kiwi/welcomed", "")
  return written and state == "created" or false
end

return FirstLaunch
