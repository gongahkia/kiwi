-- Reads the command a block ran from its label, which is screen text: usually the prompt, the
-- command, and sometimes a right-hand prompt.
local CommandLine = {}

-- Single quotes for POSIX shells and fish. Backslashes stay outside the quotes, where both read them alike.
function CommandLine.quote(text)
  if text:match("^[%w%._/@:+,-]+$") then return text end
  return "'" .. text:gsub("['\\]", "'\\%0'") .. "'"
end
local quote = CommandLine.quote

-- Words and operators up to a wide gap, which is where a right-hand prompt starts.
function CommandLine.tokens(text)
  local tokens, index = {}, 1
  while true do
    local first, last = text:find("^%s*", index)
    if index > 1 and last - first >= 2 and last < #text then tokens.cut = true; break end
    index = last + 1
    if index > #text then break end
    local operator = text:match("^&&", index) or text:match("^||", index) or text:match("^%d?>>?&?%d?", index) or text:match("^[|;&<()]", index)
    if operator then
      tokens[#tokens + 1], index = { operator = operator }, index + #operator
    else
      local word, begin, parts, dynamic = nil, index, {}, false
      while index <= #text do
        local byte = text:sub(index, index)
        if byte == "'" then
          local close = text:find("'", index + 1, true)
          if not close then return nil end
          parts[#parts + 1], index = text:sub(index + 1, close - 1), close + 1
        elseif byte == '"' then
          index = index + 1
          while true do
            local inner = text:sub(index, index)
            if inner == "" then return nil end
            index = index + 1
            if inner == '"' then break end
            if inner == "$" or inner == "`" then dynamic = true end
            if inner == "\\" and text:find('^["\\$`]', index) then inner, index = text:sub(index, index), index + 1 end
            parts[#parts + 1] = inner
          end
        elseif byte == "\\" then
          parts[#parts + 1], index = text:sub(index + 1, index + 1), index + 2
        elseif text:find("^%$%b()", index) then
          local _, close = text:find("^%$%b()", index)
          parts[#parts + 1], index, dynamic = text:sub(index, close), close + 1, true
        elseif byte:find("[%s|;&<>()]") then break
        else
          if byte:find("[$`*?%[{]") or byte == "~" and index == begin then dynamic = true end
          parts[#parts + 1], index = byte, index + 1
        end
      end
      word = { text = table.concat(parts), raw = text:sub(begin, index - 1), dynamic = dynamic or nil }
      tokens[#tokens + 1] = word
    end
  end
  return tokens
end

local strong = { "[%$%%>#]$", "❯$", "λ$", "»$", "›$", "⟩$", "▶$" }
local weak = { "%)$", "%]$", "➜$", "✗$", "✔$", "✘$", "→$", "%*$" }
local function ends_with(word, patterns)
  for _, pattern in ipairs(patterns) do if word:find(pattern) then return true end end
end

-- Where the command may start. A `$` or `%` before it settles that; a `)` or an arrow may be one of several.
function CommandLine.starts(label, prompt)
  prompt = prompt and prompt:match("^%s*(.-)%s*$")
  if prompt and prompt ~= "" and label:sub(1, #prompt) == prompt then return { label:sub(#prompt + 1):match("^%s*(.*)$") } end
  if prompt == "" then return { label } end
  local starts = { label }
  for word, position in label:gmatch("(%S+)%s+()") do
    local final = ends_with(word, strong)
    if final or ends_with(word, weak) then starts[#starts + 1] = label:sub(position) end
    if final then break end
  end
  return starts
end

local filters = { cat = true, egrep = true, grep = true, head = true, less = true, more = true, rg = true, sort = true, tail = true, tee = true }
local wrappers = { builtin = true, command = true, env = true, nocorrect = true, noglob = true, time = true }

-- The last command in the line, since that is the one whose output comes last.
function CommandLine.parse(text)
  local tokens = CommandLine.tokens(text)
  if not tokens then return nil end
  local segment, moved, piped, skip = {}, false, false, false
  for _, token in ipairs(tokens) do
    if skip then skip = false
    elseif token.operator == "(" or token.operator == ")" then return nil
    elseif token.operator == "|" then piped = true; segment.next_filter = true
    elseif token.operator and token.operator:find("[<>]") then skip = not token.operator:find("&%d"); segment.redirected = true
    elseif token.operator then
      if #segment > 0 then
        local program = segment[1].text
        if program == "cd" and #segment == 2 and not segment[2].dynamic and not moved then moved = segment[2].text
        elseif program == "cd" or program == "pushd" or program == "popd" or program == "z" then moved = true end
        segment, piped = {}, false
      end
    elseif segment.next_filter then
      if not filters[token.text] then return nil end
      segment.next_filter = nil
    elseif not piped then segment[#segment + 1] = token end
  end
  local sudo = false
  while segment[1] do
    local word = segment[1].text
    if word == "sudo" then sudo = true
    elseif not (wrappers[word] or word:match("^[%a_][%w_]*=")) then break end
    table.remove(segment, 1)
  end
  if not segment[1] then return nil end
  return { words = segment, moved = moved, piped = piped, sudo = sudo, cut = tokens.cut, simple = not piped and not segment.redirected }
end

-- Options that choose what a tool acts on. They are kept for the commands a view builds.
local globals = {
  git = { ["-C"] = true, ["-c"] = true, ["--git-dir"] = true, ["--work-tree"] = true, ["--namespace"] = true },
  docker = { ["-H"] = true, ["--host"] = true, ["-c"] = true, ["--context"] = true, ["--config"] = true },
  kubectl = { anywhere = true, ["-n"] = true, ["--namespace"] = true, ["--context"] = true, ["--kubeconfig"] = true, ["--cluster"] = true, ["--user"] = true },
}
globals.podman = globals.docker

-- Matches words such as "git stash list" against a parsed command: the program, then its subcommands in order.
function CommandLine.match(command, pattern)
  local wanted = {}
  for word in pattern:gmatch("%S+") do wanted[#wanted + 1] = word end
  local words = command.words
  local program = words[1].text:match("[^/]*$")
  if program ~= wanted[1] then return nil end
  local info = { program = program, args = {}, kept = {}, raw = {}, before = {}, sudo = command.sudo }
  local known, position, index = globals[program] or {}, 2, 2
  while index <= #words do
    local word = words[index]
    local text = word.text
    local name = text:match("^(%-%-[^=]+)=") or text
    if known[name] and (known.anywhere or position == 2) then
      local group = { word }
      if name == text then index = index + 1; group[2] = words[index] end
      if name == text and not group[2] then return nil end
      for _, item in ipairs(group) do
        if item.dynamic then return nil end -- the value of a variable is not on the screen
        info.kept[#info.kept + 1] = quote(item.text)
      end
      if text == "-C" and program == "git" then
        local folder = group[2].text
        info.folder = (folder:sub(1, 1) == "/" or not info.folder) and folder or info.folder .. "/" .. folder
      end
    elseif position <= #wanted then
      if text == wanted[position] then position = position + 1
      elseif text:sub(1, 1) == "-" then
        if program == "git" and position == 2 and not (text == "--no-pager" or text == "-P" or text == "-p" or text == "--paginate") then return nil end
        if position == 2 then info.before[#info.before + 1] = text end
        info.args[#info.args + 1] = text
      else return nil end
    else
      info.args[#info.args + 1], info.raw[#info.raw + 1] = text, word.raw
      if word.dynamic then info.dynamic = true end
    end
    index = index + 1
  end
  if position <= #wanted then return nil end
  info.prefix = (command.sudo and "sudo " or "") .. table.concat({ program, unpack(info.kept) }, " ")
  info.subcommand = table.concat(wanted, " ", 2)
  return info
end

function CommandLine.has(info, ...)
  for _, argument in ipairs(info.args) do
    if argument == "--" then return false end
    for index = 1, select("#", ...) do if argument == select(index, ...) then return true end end
  end
  return false
end

return CommandLine
