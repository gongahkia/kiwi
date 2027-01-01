-- The errors of a page as text for somebody else: a prompt, the notes or a coding agent.
-- A page writes its errors itself, so the words are cleaned, kept short and marked as the page's. kiwi.app.browser
-- decides where they may go; they are never followed by Return.
local PageErrors = { maximum = 20, maximum_words = 600 }

-- Characters that a reader does not see, or that turn the text around: a person must see all that is handed over.
local function unseen(point)
  return point >= 0x80 and point < 0xa0 or point == 0xad or point == 0x034f or point == 0x061c or point == 0x115f or point == 0x1160 or point == 0x3164 or point == 0xffa0
    or point >= 0x180b and point <= 0x180f or point >= 0x200b and point <= 0x200f or point >= 0x2028 and point <= 0x202e or point >= 0x2060 and point <= 0x206f
    or point >= 0xfe00 and point <= 0xfe0f or point == 0xfeff or point >= 0xfff0 and point <= 0xfffb or point >= 0xe0000 and point <= 0xe0fff
end

-- One line of visible characters, at most `maximum` bytes.
function PageErrors.clean(text, maximum)
  local parts, size, index = {}, 0, 1
  text = tostring(text or ""):gsub("%s+", " "):gsub("%c", "")
  while index <= #text do
    local first = text:byte(index)
    local length = first < 0x80 and 1 or first >= 0xc2 and first < 0xe0 and 2 or first >= 0xe0 and first < 0xf0 and 3 or first >= 0xf0 and first < 0xf5 and 4 or 0
    local point = length == 1 and first or length > 0 and first % 2 ^ (7 - length) or nil
    for offset = 1, length - 1 do
      local byte = text:byte(index + offset)
      if not byte or byte < 0x80 or byte >= 0xc0 then point = nil; break end
      point = point * 64 + byte - 0x80
    end
    if not point then index = index + 1
    else
      if not unseen(point) then
        if size + length > maximum - 3 then parts[#parts + 1] = "…"; break end
        parts[#parts + 1], size = text:sub(index, index + length - 1), size + length
      end
      index = index + length
    end
  end
  return (table.concat(parts):gsub("^ +", ""):gsub(" +$", ""))
end

-- An address without what may be secret in it: a name and password, the query and the fragment.
local function plain_address(url)
  url = tostring(url or ""):gsub("[?#].*$", ""):gsub("^(%a[%w+.-]*://)[^/@]*@", "%1")
  return PageErrors.clean(url, 300)
end

function PageErrors.text(url, errors, total)
  if #errors == 0 then return "" end
  local address, origin = plain_address(url), tostring(url or ""):match("^%a[%w+.-]*://[^/]*")
  local first = math.max(1, #errors - PageErrors.maximum + 1)
  local lines = { ("Errors from the page%s. The page wrote these lines:"):format(address ~= "" and " " .. address or "") }
  for index = first, #errors do
    local entry = errors[index]
    local file = tostring(entry.file or "")
    if origin and origin:sub(1, 4) ~= "file" and file:sub(1, #origin + 1) == origin .. "/" then file = file:sub(#origin + 2) end
    file = plain_address(file)
    local line = tonumber(entry.line)
    lines[#lines + 1] = ("- %s: %s%s"):format(entry.kind == "warn" and "warning" or "error", PageErrors.clean(entry.text, PageErrors.maximum_words),
      file ~= "" and (" (%s%s)"):format(file, line and line > 0 and (":%d"):format(line) or "") or "")
  end
  local left = (total or #errors) - (#errors - first + 1)
  if left > 0 then lines[#lines + 1] = ("- and %d before these"):format(left) end
  return table.concat(lines, "\n")
end

-- The same as one word of a shell, so that Return by itself would at most look for a command of that name. An apostrophe
-- would end it, and fish also takes a backslash before one.
function PageErrors.quoted(text)
  return "'" .. text:gsub("'", "’"):gsub("\\$", "\\ ") .. "'"
end

return PageErrors
