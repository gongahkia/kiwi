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

-- The folder for a title bar: its last three parts, as Ghostty shows it. The icon beside it has the whole path.
function WindowTitle.shown(directory, home)
  local folder = WindowTitle.fallback(directory, home)
  local last = select(2, folder:gsub("[^/]+", "")) > 3 and folder:match("([^/]+/[^/]+/[^/]+)$")
  return last and "…/" .. last or folder
end

-- A command line as a title: one line, without what a title bar cannot show.
function WindowTitle.command(text)
  text = type(text) == "string" and text:match("%S[^\r\n]*") or ""
  text = text:gsub("%c", " "):gsub("%s+$", "")
  if text == "" then return nil end
  return #text > 200 and text:sub(1, 200):gsub("[\192-\255][\128-\191]*$", "") .. "…" or text
end

-- A title that ends in the pane's folder, split into what stands before it and the whole folder.
function WindowTitle.split(title, directory, home)
  local folder = WindowTitle.fallback(directory, home)
  if folder == WindowTitle.application then return nil end
  for _, form in ipairs({ folder, WindowTitle.shown(directory, home) }) do
    if title:sub(-#form) == form then return title:sub(1, -#form - 1), folder end
  end
end

return WindowTitle
