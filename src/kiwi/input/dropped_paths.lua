-- Turn files dropped on a terminal into shell words, as Terminal does: each path is
-- backslash-escaped, paths are separated by spaces, and a trailing space follows.
local DroppedPaths = {}

DroppedPaths.maximum_paths = 256
DroppedPaths.maximum_bytes = 64 * 1024

local function escape(path)
  if #path == 0 or path:find("[%z\1-\31\127]") then return nil end
  return (path:gsub("[^%w%.%-_/+,:@%%=~\128-\255]", "\\%0"))
end

-- Returns the text to paste, or nil and a reason when nothing usable was dropped.
-- Paths with control characters cannot be escaped safely and are skipped.
function DroppedPaths.text(paths)
  assert(type(paths) == "table", "dropped paths must be a list")
  local words, bytes = {}, 0
  for index = 1, math.min(#paths, DroppedPaths.maximum_paths) do
    local word = type(paths[index]) == "string" and escape(paths[index]) or nil
    if word then
      bytes = bytes + #word + 1
      if bytes > DroppedPaths.maximum_bytes then return nil, "over-limit" end
      words[#words + 1] = word
    end
  end
  if #words == 0 then return nil, "empty" end
  return table.concat(words, " ") .. " "
end

return DroppedPaths
