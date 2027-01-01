-- Turns an answer given outside the terminal (a notification, the menu bar item) into the
-- bytes for the program that asked. When it is unsure it sends nothing, and the pane is shown.
local PaneText = require("kiwi.app.pane_text")

local Reply = { maximum_bytes = 1000, maximum_options = 9, maximum_screen_bytes = 256 * 1024, gap = 5 }

-- A line of a numbered menu: its number, its label and whether the pointer is on it.
local function numbered(line)
  line = line:gsub("^%s*│", ""):gsub("│%s*$", "")
  local pointer, rest = false, line:match("^%s*(.-)%s*$")
  for _, mark in ipairs({ "❯", "›", "▶", ">" }) do
    if rest:sub(1, #mark) == mark then pointer, rest = true, rest:sub(#mark + 1):match("^%s*(.*)$"); break end
  end
  local number, label = rest:match("^(%d)[%.%)]%s+(%S.*)$")
  if number then return tonumber(number), label, pointer end
end

-- The menu on the screen: a list numbered from 1 with a pointer on one of its lines, as
-- `{ "Yes", "No, …" }`. Nil when there is none, or when a number would only tick a box.
function Reply.options(text)
  local lines, at = {}, nil
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  for index = #lines, 1, -1 do
    local number, _, pointer = numbered(lines[index])
    if number and pointer then at = index; break end
  end
  if not at then return nil end
  local first, label = numbered(lines[at])
  local options = { [first] = label }
  for _, step in ipairs({ -1, 1 }) do
    local wanted, index, last = first + step, at + step, at
    while lines[index] and math.abs(index - last) <= Reply.gap and wanted >= 1 and wanted <= Reply.maximum_options do
      local number, text_here = numbered(lines[index])
      if number == wanted then options[wanted], wanted, last = text_here, wanted + step, index
      elseif number then break end
      index = index + step
    end
  end
  if not options[1] or not options[2] then return nil end
  for _, option in ipairs(options) do
    if option:find("^%[.?%]") then return nil end
    for _, box in ipairs({ "☐", "☑", "☒", "◻", "◼" }) do if option:sub(1, #box) == box then return nil end end
  end
  return options
end

-- The option an answer means: its number, its label, or the one label that starts with it as a
-- word. "yes" and "no" take the first such label, which programs make the plain one.
function Reply.choose(options, answer)
  answer = answer:lower()
  if answer:match("^%d$") then return options[tonumber(answer)] and tonumber(answer) or nil end
  local found
  for number, label in ipairs(options) do
    label = label:lower()
    if label == answer then return number end
    if label:sub(1, #answer) == answer and not label:sub(#answer + 1):match("^[%w\128-\255]") then
      if not found then found = number elseif answer ~= "yes" and answer ~= "no" then return nil end
    end
  end
  return found
end

-- The bytes that give `answer` to a program showing `state`, whose status record is `record`,
-- or nil and why the user has to look at the pane.
function Reply.bytes(state, record, answer)
  if type(answer) ~= "string" then return nil, "no answer" end
  answer = answer:gsub("\194[\128-\159]", " "):gsub("%c", " "):match("^%s*(.-)%s*$")
  if answer == "" then return nil, "the answer is empty" end
  if #answer > Reply.maximum_bytes then return nil, "the answer is too long" end
  if record.state == "blocked" and record.kind == "auth" then return nil, "signing in needs the pane itself" end
  local screen = PaneText.read(state, nil, nil, Reply.maximum_screen_bytes)
  local options = screen and Reply.options(screen.text)
  if options then
    local number = Reply.choose(options, answer)
    if not number then return nil, "the answer is not one of the choices" end
    return tostring(number)
  end
  if record.state == "blocked" and record.kind == "permission" then return nil, "the choices are not on the screen" end
  return PaneText.input(state, answer, true) .. "\r"
end

return Reply
