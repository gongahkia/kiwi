local ffi = require("ffi")
local Library = {}

-- Respect the platform loader first. Homebrew opt links also work when a
-- formula is installed but not globally linked, and do not depend on DYLD
-- variables surviving a macOS app launch.
function Library.load(name, formula, options)
  options = options or {}
  local load = options.load or ffi.load
  local prefixes = (options.architecture or ffi.arch) == "arm64"
    and { "/opt/homebrew", "/usr/local" } or { "/usr/local", "/opt/homebrew" }
  local candidates = { name }
  for _, prefix in ipairs(prefixes) do
    candidates[#candidates + 1] = prefix .. "/opt/" .. formula .. "/lib/lib" .. name .. ".dylib"
  end
  local failure
  for _, candidate in ipairs(candidates) do
    local ok, library = pcall(load, candidate)
    if ok then return library end
    failure = library
  end
  error("cannot load " .. name .. " (tried " .. table.concat(candidates, ", ") .. "): " .. tostring(failure))
end

return Library
