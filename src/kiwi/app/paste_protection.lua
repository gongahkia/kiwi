-- What is risky about a pasted text, in plain words, and the other ways to paste it. Nothing here
-- draws or sends; native/paste_review.swift asks. No finding means no known trick, never "safe".
--
-- context: bracketed (the program marks pasted text), shell (a shell prompt is in front), step (Kiwi
-- sees when the next prompt comes), careful, large (bytes), suggest (choose the cleaner text first).
local Protection = { checked_bytes = 1024 * 1024, command_bytes = 256 * 1024, quoted_bytes = 64 * 1024,
  maximum_steps = 200, preview_head = 12, preview_lines = 40, preview_width = 300, maximum_marks = 400 }

local marker = "\27[201~"
local names = { ["\194\160"] = "no-break space", ["\194\173"] = "soft hyphen", ["\226\128\139"] = "zero-width space",
  ["\226\128\140"] = "zero-width non-joiner", ["\226\128\141"] = "zero-width joiner", ["\226\128\142"] = "left-to-right mark",
  ["\226\128\143"] = "right-to-left mark", ["\239\187\191"] = "byte order mark" }
local direction = "direction change"

-- Cyrillic and Greek letters that look like Latin ones in most fonts.
local twins = {}
for letter in ("аеорсухіјѕһԁԛԝӏАВЕКМНОРСТУХІЈЅοναρτικυΑΒΕΖΗΙΚΜΝΟΡΤΥΧ"):gmatch("[\206-\212][\128-\191]") do twins[letter] = true end

-- Programs that fetch or decode something, and those that run what they read.
local sources = { curl = true, wget = true, fetch = true, http = true, base64 = true, xxd = true }
local shells = { sh = true, bash = true, zsh = true, dash = true, ksh = true, fish = true }
local interpreters = { python = true, ruby = true, perl = true, node = true, php = true, osascript = true }
local skipped = { env = true, time = true, nohup = true, xargs = true, command = true, builtin = true, exec = true, nocorrect = true, noglob = true }

local function add(result, kind, from, to)
  local marks = result.marks
  if #marks < Protection.maximum_marks then marks[#marks + 1] = { from, to } end
  result.kinds[kind] = (result.kinds[kind] or 0) + 1
end

local function hidden_characters(text, result)
  local function each(pattern, kind)
    local from, to = text:find(pattern)
    while from do
      local which = type(kind) == "function" and kind(from, to) or type(kind) == "string" and kind
      if which then add(result, which, from, to) end
      if #result.marks >= Protection.maximum_marks then return end
      from, to = text:find(pattern, to + 1)
    end
  end
  local from, to = text:find(marker, 1, true)
  while from do add(result, "marker", from, to); from, to = text:find(marker, to + 1, true) end
  each("[\1-\8\11\12\14-\31\127]", function(at) return text:sub(at, at + #marker - 1) ~= marker and "control" end)
  if not text:find("[\194\226\239\243]") then return end
  each("\226\128[\170-\174]", "direction"); each("\226\129[\166-\169]", "direction")
  each("\243\160[\128\129][\128-\191]", "tag") -- an invisible copy of ASCII
  -- Joiners and marks belong between letters of Persian, Hindi or Arabic and inside emoji.
  each("\226\128[\139-\143]", function(at, last)
    return not (text:byte(at + 2) ~= 139 and (text:byte(at - 1) or 32) >= 128 and (text:byte(last + 1) or 32) >= 128) and "invisible"
  end)
  each("\226\129[\160-\164]", "invisible"); each("\239\187\191", "invisible"); each("\194\173", "invisible")
  each("\194\160", "space")
end

local function lookalikes(text, result)
  if not text:find("[\206-\212]") then return end
  local from, to = text:find("[%w\128-\191\206-\212]+")
  while from do
    local word = text:sub(from, to)
    if word:find("[\206-\212]") then
      local latin, twin, only = word:find("%a") ~= nil, false, true
      for letter in word:gmatch("[\206-\212][\128-\191]") do if twins[letter] then twin = true else only = false end end
      -- A name in a web address has one alphabet. There any mix counts, and so does a name of nothing but twins.
      local address = text:sub(math.max(1, from - 300), from - 1):find("://[^%s/]*$") ~= nil
      if latin and (twin or address) or address and twin and only then
        add(result, "lookalike", from, to)
        if not result.word then result.word, result.word_latin = word, latin end
      end
      if #result.marks >= Protection.maximum_marks then return end
    end
    from, to = text:find("[%w\128-\191\206-\212]+", to + 1)
  end
end

local function first_word(words)
  local first, root = 1, nil
  while words[first] do
    local word = words[first][1]
    local name = word:match("[^/]*$")
    if name == "sudo" or name == "doas" then root = root or words[first]
    elseif not (skipped[name] or word:find("^%-") or word:find("^[%a_][%w_]*=")) then break end
    first = first + 1
  end
  return first, root
end

local function deletes(words, first, whole)
  local program, flags, rest = words[first][1]:match("[^/]*$"), "", {}
  for index = first + 1, #words do
    local word = words[index][1]
    if word:find("^%-") then flags = flags .. " " .. word else rest[#rest + 1] = word end
  end
  local verb = rest[1] or ""
  if program == "rm" or program == "srm" or program == "shred" or program == "unlink" or program == "truncate" then return true end
  if program == "dd" then for _, word in ipairs(rest) do if word:find("^of=") then return true end end end
  if program:find("^mkfs") or program:find("^newfs") then return true end
  if program == "diskutil" then return verb:lower():find("^erase") ~= nil or verb:lower():find("^partition") ~= nil or verb:lower():find("^delete") ~= nil or verb == "apfs" and (rest[2] or ""):lower():find("^delete") ~= nil end
  if program == "find" then return whole:find("%s%-delete%f[%W]") ~= nil or whole:find("%s%-exec.*%f[%w]rm%f[%W]") ~= nil end
  if program == "git" then
    return whole:find("%sclean%s.*%-%a*f") ~= nil or whole:find("%sreset%s.*%-%-hard") ~= nil or whole:find("%spush%s.*%-%-force") ~= nil or whole:find("%spush%s.*%s%-%a*f") ~= nil
  end
  return program == "kubectl" and verb == "delete" or program == "docker" and (rest[2] or verb) == "prune"
end

-- Each simple command: its words with their places, and what stood before it. Quotes separate too, so
-- `sh -c 'rm x'` counts; a harmless mention can count as well.
local function commands(text, result)
  local piped, at = false, 1
  local function one(from, to)
    local words, place = {}, from
    while place <= to do
      local first, last = text:find("%S+", place)
      if not first or first > to then break end
      last = math.min(last, to)
      words[#words + 1] = { text:sub(first, last), first, last }; place = last + 1
    end
    if not words[1] then return end
    if words[1][1]:sub(1, 1) == "#" then return end
    local first, root = first_word(words)
    if root then add(result, "sudo", root[2], root[3]) end
    if not words[first] then return end
    local program = words[first][1]:match("[^/]*$")
    if deletes(words, first, text:sub(words[first][2], words[first][2] + 2000):match("^[^\n;|]*")) then add(result, "deletes", words[first][2], words[#words][3]); result.deletes = result.deletes or program end
    local argument = words[first + 1] and words[first + 1][1]
    local runs = shells[program] and argument ~= "-c" or interpreters[program:gsub("[%d.]+$", "")] and (not argument or argument == "-")
    if piped and runs then add(result, "pipe", piped, words[#words][3]) end
    if sources[program] and not piped then
      -- `sh -c "$(curl …)"`, `bash <(curl …)` and the like
      local line = text:sub(1, words[first][2] - 1):match("[^\n]*$")
      local before = line:match("^(.-)[<$]%(%s*$") or line:match("^(.-)`%s*$")
      if before then
        for word in before:gmatch("[^%s;&|\"']+") do
          local name = word:match("[^/]*$")
          if shells[name] or name == "eval" or name == "source" or name == "." then add(result, "pipe", words[first][2], words[#words][3]); break end
        end
      end
      piped = words[first][2]
    end
  end
  while at <= #text do
    local stop = text:find("[;&|\n\"'`(){}]", at)
    one(at, (stop or #text + 1) - 1)
    if not stop then break end
    local sign = text:sub(stop, stop)
    if sign == "\n" then if not text:sub(1, stop - 1):find("[|\\]%s*$", math.max(1, stop - 20)) then piped = false end
    elseif sign == ";" or text:sub(stop, stop + 1) == "||" or sign == "&" then piped = false end
    at = stop + (text:sub(stop, stop + 1) == "||" and 2 or 1)
  end
end

local function count_lines(text)
  local count = select(2, text:gsub("\n", ""))
  return text:sub(-1) == "\n" and count or count + 1
end

-- What there is to say about a text: `kinds` counts findings, `marks` are their places, in order.
function Protection.inspect(text, context)
  local result = { kinds = {}, marks = {} }
  local part = text
  if #text > Protection.checked_bytes then part, result.cut = text:sub(1, Protection.checked_bytes), true end
  hidden_characters(part, result)
  if result.cut and not result.kinds.marker and text:find(marker, 1, true) then result.kinds.marker = 1 end
  lookalikes(part, result)
  local ok = #part <= Protection.command_bytes
  commands(ok and part or part:sub(1, Protection.command_bytes), result)
  result.cut = result.cut or not ok
  if not context.bracketed and text:find("\n", 1, true) then result.kinds.runs = count_lines(text) end
  if context.large and context.large > 0 and #text >= context.large then result.kinds.large = 1 end
  table.sort(result.marks, function(a, b) return a[1] < b[1] end)
  local merged = {}
  for _, mark in ipairs(result.marks) do
    local last = merged[#merged]
    if last and mark[1] <= last[2] + 1 then last[2] = math.max(last[2], mark[2]) else merged[#merged + 1] = { mark[1], mark[2] } end
  end
  result.marks = merged
  return result
end

-- Ordinary text stays silent: it asks only when something would run by itself or is not what it looks like.
-- A command waiting at a prompt can be read there first, so what it does is a reason only when careful.
function Protection.asks(result, context)
  local kinds = result.kinds
  if kinds.marker or kinds.runs or kinds.large or kinds.control or kinds.direction or kinds.tag then return true end
  if (kinds.invisible or kinds.lookalike) and (context.shell or context.careful) then return true end
  return context.careful and (kinds.pipe or kinds.sudo or kinds.deletes or kinds.space) ~= nil or false
end

local function size(bytes) return bytes >= 1024 * 1024 and ("%.1f MB"):format(bytes / 1024 / 1024) or ("%d KB"):format(math.ceil(bytes / 1024)) end
local function grouped(number) return (tostring(number):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) end

function Protection.reasons(text, result, context)
  local kinds, reasons = result.kinds, {}
  local function say(kind, title, detail) if kinds[kind] then reasons[#reasons + 1] = { title = title, detail = detail } end end
  say("marker", "Could run by itself", "It holds a hidden code that ends a paste early, so what follows could run as a command.")
  say("runs", context.shell and "Runs at once" or "Enters each line at once", "The program in front cannot tell pasted text from typing, so each line break works like Return.")
  say("pipe", "Runs something you cannot see here", "It downloads or decodes text and hands it straight to a program that runs it.")
  say("sudo", "Runs as administrator", "It uses sudo, which can change any file on the Mac.")
  say("deletes", "Can delete files", "Look at what " .. (result.deletes or "it") .. " is given.")
  say("control", "Holds control characters", "They can act like keys you did not press.")
  say("direction", "Shows its text in another order", "Hidden characters turn the reading direction, so it may not be what it looks like.")
  say("tag", "Holds hidden text", "Characters that no font shows, but programs can read.")
  say("invisible", "Holds characters you cannot see", nil)
  say("lookalike", "Letters that only look familiar", "“" .. (result.word or ""):sub(1, 60) .. "” " .. (result.word_latin and "mixes letters from two alphabets." or "is written in letters of another alphabet."))
  say("space", "Spaces that are not spaces", "A shell reads them as part of a word.")
  say("large", "Very large", size(#text) .. " in " .. grouped(count_lines(text)) .. (count_lines(text) == 1 and " line." or " lines."))
  if result.cut and #reasons > 0 then reasons[#reasons + 1] = { title = "Only the beginning was checked", detail = "The text is too long to check all of it." } end
  return reasons
end

-- The same text with nothing that cannot be seen.
function Protection.clean(text)
  text = text:gsub("\27%[20[01]~", ""):gsub("[\1-\8\11\12\14-\31\127]", "")
  if not text:find("[\194\226\239\243]") then return text end
  text = text:gsub("\194\160", " "):gsub("\194\173", ""):gsub("\239\187\191", ""):gsub("\226\128[\170-\174]", ""):gsub("\226\129[\160-\169]", "")
    :gsub("\243\160[\128\129][\128-\191]", "")
  return (text:gsub("()(\226\128[\139-\143])()", function(from, character, to)
    local inside = character:byte(3) ~= 139 and (text:byte(from - 1) or 32) >= 128 and (text:byte(to) or 32) >= 128
    return inside and character or ""
  end))
end

local function lines_of(text)
  local lines = {}
  for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  return lines
end

local prompts = { "^%s*%$ +", "^%s*%% +", "^%s*❯ *", "^%s*➜ +" }

-- Commands copied with their `$ `: only those, with the `> ` lines that continue them. Nil when there are none.
-- The second result is how many other lines, most likely output, were left out.
function Protection.without_prompts(text)
  local kept, left, going = {}, 0, false
  for _, line in ipairs(lines_of(text)) do
    local found
    for _, prompt in ipairs(prompts) do
      local _, last = line:find(prompt)
      if last then found = line:sub(last + 1); break end
    end
    if not found and going and line:find("^> ") and kept[#kept]:find("[\\|&{]%s*$") then found = line:sub(3) end
    if found and found:find("%S") then kept[#kept + 1], going = found, true
    elseif line:find("%S") then left, going = left + 1, false end
  end
  if #kept == 0 then return nil end
  return table.concat(kept, "\n") .. (text:sub(-1) == "\n" and "\n" or ""), left
end

-- Whole commands, continued lines joined, or nil when lines depend on each other in other ways.
function Protection.steps(text)
  local steps, open = {}, false
  for _, line in ipairs(lines_of(text)) do
    local bare = line:gsub("%s+$", "")
    if bare:find("<<") or bare:find("%f[%w]do$") or bare:find("%f[%w]then$") or bare:find("%f[%w]else$") or bare:find("[{(]$") or bare:find("^%s*[})]")
      or bare:find("^%s*fi%f[%W]") or bare:find("^%s*done%f[%W]") or bare:find("^%s*esac%f[%W]") then return nil end
    if select(2, bare:gsub("'", "")) % 2 == 1 or select(2, bare:gsub('"', "")) % 2 == 1 then return nil end
    if open then steps[#steps] = steps[#steps] .. " " .. bare:gsub("^%s+", "")
    elseif bare:find("%S") and not bare:find("^%s*#") then steps[#steps + 1] = (bare:gsub("^%s+", "")) end
    if #steps > 0 and (open or bare:find("%S") and not bare:find("^%s*#")) then
      local current = steps[#steps]
      open = current:find("\\$") ~= nil or current:find("|$") ~= nil or current:find("&&$") ~= nil
      steps[#steps] = current:gsub("%s*\\$", "")
    end
  end
  return steps
end

function Protection.one_line(text, shell)
  if not shell then return (text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*\n%s*", " ")) end
  local steps = Protection.steps(text)
  if not steps or #steps == 0 then return nil end
  for _, step in ipairs(steps) do if step:find("%s#") then return nil end end -- the rest of the line would be a comment
  return table.concat(steps, " && ")
end

function Protection.quoted(text) return "'" .. text:gsub("%s+$", ""):gsub("'", "'\\''") .. "'" end

local function symbol(character)
  local byte = character:byte()
  if #character == 1 then return byte == 27 and "⟨escape⟩" or byte == 127 and "⟨delete⟩" or "⟨control-" .. string.char(byte + 64) .. "⟩" end
  local third = character:byte(3)
  return "⟨" .. (names[character] or character:byte(1) == 243 and "hidden text" or byte == 226 and (third >= 166 or character:byte(2) == 128 and third >= 170) and direction or "invisible") .. "⟩"
end

local function readable(text)
  text = text:gsub("[\1-\8\11\12\14-\31\127]", symbol):gsub("\t", "    ")
  if not text:find("[\194\226\239\243]") then return text end
  for _, pattern in ipairs({ "\194[\160\173]", "\226\128[\139-\143\170-\174]", "\226\129[\160-\169]", "\239\187\191" }) do text = text:gsub(pattern, symbol) end
  return (text:gsub("\243\160[\128\129][\128-\191]", "⟨hidden text⟩"):gsub("(⟨hidden text⟩)[⟨hidn tex⟩]+", "%1"))
end

local function boundary(text, at) -- the start of the character at or before this place
  while at > 1 and (text:byte(at) or 0) >= 0x80 and (text:byte(at) or 0) < 0xc0 do at = at - 1 end
  return at
end

-- The beginning and every line with something marked, as runs { t = text, r = risky }.
function Protection.preview(text, marks)
  local runs, shown, skipped_lines, next_mark, number, at = {}, 0, 0, 1, 0, 1
  local function put(part, risky) if part ~= "" then runs[#runs + 1] = { t = readable(part), r = risky or nil } end end
  local function gap()
    if skipped_lines > 0 then runs[#runs + 1] = { t = ("⋯ %s more %s\n"):format(grouped(skipped_lines), skipped_lines == 1 and "line" or "lines"), q = true }; skipped_lines = 0 end
  end
  while at <= #text do
    if shown >= Protection.preview_lines or number >= Protection.preview_head and next_mark > #marks then
      skipped_lines = skipped_lines + count_lines(text:sub(at)); break
    end
    local stop = text:find("\n", at, true) or #text + 1
    number = number + 1
    while marks[next_mark] and marks[next_mark][2] < at do next_mark = next_mark + 1 end
    local marked = marks[next_mark] and marks[next_mark][1] < stop
    if number <= Protection.preview_head or marked then
      gap()
      shown = shown + 1
      local from = at
      if marked and marks[next_mark][1] > at + Protection.preview_width then from = boundary(text, marks[next_mark][1] - 80) end
      local to = math.min(stop, from + Protection.preview_width)
      if to < stop then to = boundary(text, to) end
      if from > at then runs[#runs + 1] = { t = "…", q = true } end
      local place, index = from, next_mark
      while marks[index] and marks[index][1] < to do
        local first, last = math.max(place, marks[index][1]), math.min(marks[index][2], to - 1)
        put(text:sub(place, first - 1)); put(text:sub(first, last), true)
        place, index = last + 1, index + 1
      end
      put(text:sub(place, to - 1))
      if to < stop then runs[#runs + 1] = { t = "…", q = true } end
      if stop <= #text then runs[#runs + 1] = { t = stop == #text and "⏎" or "⏎\n", q = true } end
    else skipped_lines = skipped_lines + 1 end
    at = stop + 1
  end
  gap()
  return runs
end

-- The question for a text, or nil when there is nothing to ask. Each choice has the text it would paste;
-- `steps` instead for one command at a time.
function Protection.review(text, context)
  text = text:gsub("\r\n?", "\n")
  local found = Protection.inspect(text, context)
  if not Protection.asks(found, context) then return nil end
  local kinds, choices = found.kinds, {}
  local hidden = kinds.marker or kinds.control or kinds.direction or kinds.tag or kinds.invisible or kinds.space
  local base = hidden and Protection.clean(text) or text
  local also = hidden and " Hidden characters are left out." or ""
  local function offer(id, title, note, value, steps)
    if value == nil or value == "" then return end
    for _, choice in ipairs(choices) do if choice.text == value and not steps then return end end
    local seen = value == text and found or Protection.inspect(value, context)
    choices[#choices + 1] = { id = id, title = title, note = note, text = value, steps = steps, preview = Protection.preview(value, seen.marks) }
  end
  offer("plain", "As it is", nil, text)
  if hidden then offer("clean", "Without hidden characters", "Everything you cannot see is left out.", base) end
  local lines, large = count_lines(text), #text > Protection.command_bytes
  if not large then
    local commands_only, left = Protection.without_prompts(base)
    if commands_only then
      offer("prompts", "Only the commands", (left > 0 and ("Leaves out the prompt signs and %d other %s."):format(left, left == 1 and "line" or "lines") or "Leaves out the prompt signs.") .. also, commands_only)
      base = commands_only
    end
    if lines > 1 then offer("one-line", "As one line", (context.shell and "Commands are joined with &&, and nothing runs until you press Return." or "Line breaks become spaces.") .. also, Protection.one_line(base, context.shell))
    elseif kinds.runs then offer("no-return", "Without the last Return", "Nothing runs until you press Return." .. also, (base:gsub("\n+$", ""))) end
    local steps = context.step and context.shell and Protection.steps(base)
    if steps and #steps > 1 and #steps <= Protection.maximum_steps then
      offer("step", "One command at a time", "Puts the first at the prompt. Press Return to run it, and the next one follows. Control-C ends it." .. also, table.concat(steps, "\n"), steps)
    end
    if context.shell and #text <= Protection.quoted_bytes then offer("quoted", "As quoted text", "One argument for the command you are typing." .. also, Protection.quoted(base)) end
  end
  local chosen = context.suggest ~= false and hidden and #choices > 1 and 2 or 1
  return { title = ("Paste %s %s into the terminal?"):format(grouped(lines), lines == 1 and "line" or "lines"), reasons = Protection.reasons(text, found, context),
    choices = choices, chosen = chosen, kinds = kinds }
end

return Protection
