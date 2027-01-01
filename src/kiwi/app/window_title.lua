-- Window title used when neither the shell nor a profile names the window.
local WindowTitle = {}

WindowTitle.application = "Kiwi"

local function abbreviate(path, home)
  if type(home) == "string" and #home > 1 and home:sub(1, 1) == "/" then
    home = home:gsub("/+$", "")
    if path == home then return "~" end
    if path:sub(1, #home + 1) == home .. "/" then return "~" .. path:sub(#home + 1) end
  end
  return path
end

-- macOS terminals title an untitled window by its working directory, abbreviated with ~.
function WindowTitle.fallback(directory, home)
  if type(directory) ~= "string" or directory:sub(1, 1) ~= "/" or directory:find("%c") then
    return WindowTitle.application
  end
  return abbreviate(directory, home)
end

-- A title that ends in the pane's folder, split into what stands before it and the folder.
function WindowTitle.split(title, directory, home)
  local folder = WindowTitle.fallback(directory, home)
  if folder == WindowTitle.application or title:sub(-#folder) ~= folder then return nil end
  return title:sub(1, -#folder - 1), folder
end

return WindowTitle
