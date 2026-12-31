-- Views for everyday git commands. Each reads what git prints on the screen; anything it is not
-- sure about is left out, so a key never acts on a guess.
local CommandLine = require("kiwi.app.command_line")
local Items = require("kiwi.app.output_items")
local has = CommandLine.has
local Git = {}

local escapes = { a = "\a", b = "\b", t = "\t", n = "\n", v = "\v", f = "\f", r = "\r", ['"'] = '"', ["\\"] = "\\" }
-- git writes odd names as C strings: "a\tb", "\303\274".
local function unquote(name)
  local inside = name:match('^"(.*)"$')
  if not inside then return name:sub(1, 1) ~= '"' and name or nil end
  local parts, index = {}, 1
  while index <= #inside do
    local byte = inside:sub(index, index)
    if byte ~= "\\" then parts[#parts + 1], index = byte, index + 1
    else
      local octal, simple = inside:match("^[0-3][0-7][0-7]", index + 1), inside:sub(index + 1, index + 1)
      if octal then parts[#parts + 1], index = string.char(tonumber(octal, 8)), index + 4
      elseif escapes[simple] then parts[#parts + 1], index = escapes[simple], index + 2
      else return nil end
    end
  end
  return table.concat(parts)
end
Git.unquote = unquote

-- git expands wildcards in the paths it is given, so a file named *.lua must be marked literal.
local function pathspec(path, from_root)
  if from_root then return ":(top,literal)" .. path end
  if path:find("[*?%[\\]") or path:sub(1, 1) == ":" then return ":(literal)" .. path end
  return path
end

-- `path` and `old` are decoded names; a rename acts on both.
local function named_row(text, path, old, from_root)
  if not path or path == "" then return { text = text } end
  return { text = text, path = path, item = path, from_root = from_root,
    specs = old and { pathspec(old, from_root), pathspec(path, from_root) } or { pathspec(path, from_root) } }
end

local function file_row(text, name, from, from_root)
  local old = from and unquote(from)
  if from and not old then return { text = text } end
  return named_row(text, unquote(name), old, from_root)
end

local words = { A = "new", C = "copied", D = "deleted", M = "modified", R = "renamed", T = "type" }
local function status_row(kind, change, name, from, unborn)
  local row = file_row(("%-9s  %-8s  %s"):format(kind, change, from and from .. " -> " .. name or name), name, from)
  row[kind] = true
  if kind == "staged" then row[unborn and "unborn" or "unstage"] = true end
  if change == "deleted" then row.path = nil end
  return row
end

local function rename(text)
  local first, last = text:match('^(".-[^\\]") %-> (.+)$')
  if not first then first, last = text:match("^(.-) %-> (.+)$") end
  if first and last:sub(1, 1) ~= '"' and last:find(" -> ", 1, true) then return nil, nil, true end -- the names themselves hold an arrow
  return first, last
end

local sections = { ["Changes to be committed:"] = "staged", ["Changes not staged for commit:"] = "changed",
  ["Untracked files:"] = "untracked", ["Unmerged paths:"] = "conflict" }

function Git.status(text)
  local rows, section = {}, nil
  local unborn = text:find("No commits yet", 1, true) and true or nil
  for _, line in ipairs(Items.lines(text)) do
    if sections[line] then section = sections[line]
    elseif line:match("^%u.*:$") then section = nil -- ignored files and anything newer
    elseif line:match("^        ") or line:match("^\t") then
      local entry = section and (line:match("^\t(.*)$") or line:sub(9))
      if section == "untracked" then rows[#rows + 1] = status_row(section, "new", entry, nil, unborn)
      elseif section then
        local label = entry:match("^(%l[%l ]*):%s")
        if label then
          local name = entry:sub(section == "conflict" and 18 or 13) -- git pads the labels to one width
          local note = name:match(" %(([^()]*)%)$") -- submodules
          if note and (note:find("new commits", 1, true) or note:find("d content", 1, true)) then name = name:sub(1, -#note - 4) end
          local from, to, unclear
          if label == "renamed" or label == "copied" then from, to, unclear = rename(name) end
          if unclear then rows[#rows + 1] = { text = section .. "  " .. entry }
          else rows[#rows + 1] = status_row(section, label == "new file" and "new" or label == "typechange" and "type" or label, to or name, label == "renamed" and from or nil, unborn) end
        end
      end
    else
      local index, worktree, name = line:match("^([ MTADRCU?!])([ MTADRCU?!]) (.+)$")
      local code = index and index .. worktree
      if code and code ~= "  " and code ~= "!!" and not section then
        local from, to, unclear
        if index == "R" or index == "C" or worktree == "R" then from, to, unclear = rename(name) end
        name = to or name
        if unclear then rows[#rows + 1] = { text = line }
        elseif code == "??" then rows[#rows + 1] = status_row("untracked", "new", name, nil, unborn)
        elseif code:find("U") or code == "AA" or code == "DD" then rows[#rows + 1] = status_row("conflict", "both", name, nil, unborn)
        elseif not code:find("[?!]") then
          if index ~= " " then rows[#rows + 1] = status_row("staged", words[index], name, index == "R" and from or nil, unborn) end
          if worktree ~= " " then rows[#rows + 1] = status_row("changed", words[worktree], name, worktree == "R" and from or nil, unborn) end
        end
      end
    end
  end
  return rows
end

local function commit_row(hash, rest) return { text = hash .. "  " .. rest, hash = hash, item = hash } end

function Git.log(text)
  local rows, open = {}, nil
  for _, line in ipairs(Items.lines(text)) do
    local graph, body = line:match("^([*|/\\_ .-]*)(.*)$")
    local marked = graph == "" or graph:find("*", 1, true)
    local hash, rest = body:match("^commit (%x+)(.*)$")
    if hash and #hash >= 7 and marked then
      open = commit_row(hash, "")
      open.refs = rest:match("^ (%b())") -- the whole name is long, so rows show the start of it
      rows[#rows + 1] = open
    elseif open and line:match("^[|/\\ ]-    %S") then
      open.text = open.hash:sub(1, 10) .. "  " .. (open.refs and open.refs .. " " or "") .. line:match("^[|/\\ ]-    (%S.*)$") .. (open.author and "  · " .. open.author or "")
      open = nil
    elseif open then open.author = body:match("^Author: +(.-) <") or open.author
    else
      hash, rest = body:match("^(%x+) (.+)$")
      if hash and #hash >= 7 and marked then rows[#rows + 1] = commit_row(hash, rest) end
    end
  end
  for _, row in ipairs(rows) do row.author, row.refs = nil, nil end
  return rows
end

function Git.reflog(text)
  local rows = {}
  for _, line in ipairs(Items.lines(text)) do
    local hash, rest = line:match("^(%x+) (.*@{.-}.*)$")
    if hash and #hash >= 7 then rows[#rows + 1] = commit_row(hash, rest) end
  end
  return rows
end

function Git.stash(text)
  local rows = {}
  for _, line in ipairs(Items.lines(text)) do
    local stash = line:match("^(stash@{%d+}): ")
    if stash then rows[#rows + 1] = { text = line, stash = stash, item = stash } end
  end
  return rows
end

-- Names cannot hold spaces, so a line of several words is either details or `column.ui`.
local function name_columns(line, add)
  for name in line:gmatch("%S+") do if not name:find("^[-:]") and name ~= "(END)" then add(name) end end -- the pager leaves : and (END)
end

function Git.branch(text, info)
  local rows, only_remote = {}, has(info, "-r", "--remotes")
  local function add(name, shown, mark)
    local remote = name:match("^remotes/(.+)$") or only_remote and name
    local row = { text = shown, item = remote or name, ref = remote or name }
    if remote then row.switch = remote:match("^[^/]+/(.+)$")
    else row.delete = mark == " " and name or nil; row.switch = mark ~= "*" and name or nil end
    if row.switch == "HEAD" then row.switch = nil end
    rows[#rows + 1] = row
  end
  for _, line in ipairs(Items.lines(text)) do
    local mark, rest = line:match("^([ *+]) (%S.*)$")
    if mark and rest:sub(1, 1) ~= "(" and rest:sub(1, 1) ~= "-" then
      local name, after = rest:match("^(%S+)%s*(.*)$")
      if after == "" or after:match("^%x%x%x%x%x%x%x+ ") or after:match("^%x%x%x%x%x%x%x+$") or after:match("^%-> ") then add(name, line, mark)
      else name_columns(rest, function(word) add(word, "  " .. word, " ") end) end
    end
  end
  return rows
end

function Git.tag(text, info)
  local rows, notes = {}, false
  if has(info, "-d", "--delete", "-v", "--verify") or (info.exit_status or 0) ~= 0 then return rows end
  for _, argument in ipairs(info.args) do if argument:match("^%-n%d*$") then notes = true end end
  for _, line in ipairs(Items.lines(text)) do
    if notes then
      local name = line:match("^(%S+)")
      if name and name:sub(1, 1) ~= "-" then rows[#rows + 1] = { text = line, tag = name, ref = name, item = name } end
    else name_columns(line, function(name) rows[#rows + 1] = { text = name, tag = name, ref = name, item = name } end) end
  end
  return rows
end

function Git.remote(text, info)
  local rows, seen = {}, {}
  for _, argument in ipairs(info.args) do if argument ~= "-v" and argument ~= "--verbose" then return rows end end
  for _, line in ipairs(Items.lines(text)) do
    local name, url, use = line:match("^(%S+)%s+(%S+) %((%l+)%)")
    if not name then name = line:match("^(%S+)%s*$") end
    if name and name:sub(1, 1) ~= "-" and not (use == "push" and seen[name] == url) then
      seen[name] = url
      local host, path = (url or ""):match("^[%w._-]+@([%w.-]+):(.+)$")
      local web = url and (url:match("^https?://.+$") or host and "https://" .. host .. "/" .. path)
      rows[#rows + 1] = { text = line, remote = name, item = url or name, under = name .. "/*", url = web and web:gsub("%.git$", "") or nil }
    end
  end
  return rows
end

function Git.worktrees(text)
  local rows = {}
  for _, line in ipairs(Items.lines(text)) do
    local path, hash = line:match("^(/.-)%s+(%x%x%x%x%x%x%x+) [%[(].*$")
    path = path or line:match("^(/.-)%s+%(bare%)$")
    if path then rows[#rows + 1] = { text = line, path = path, item = path, ref = hash, tree = #rows > 0 and path or nil } end -- git lists the main one first
  end
  return rows
end

function Git.blame(text, info)
  local rows, file = {}, info.args[#info.args]
  if file and file:sub(1, 1) == "-" then file = nil end
  for _, line in ipairs(Items.lines(text)) do
    local hash, number = line:match("^%^?(%x+)[^(]*%(.- %d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d [+-]%d%d%d%d +(%d+)%)")
    if hash and #hash >= 7 then
      local known = hash:find("[^0]") and hash or nil
      rows[#rows + 1] = { text = line, hash = known, item = known, path = file, line = number }
    end
  end
  return rows
end

local function side(name)
  name = unquote(Items.trim(name))
  if name == "/dev/null" then return nil end
  return name
end

-- Files and hunks from a patch, --stat, --name-only or --name-status.
function Git.diff(text, info)
  local rows, file, commit, subject, in_hunk = {}, nil, nil, nil, false
  local staged, positional = has(info, "--staged", "--cached"), false
  for _, argument in ipairs(info.args) do
    if argument == "--" then break end
    if argument:sub(1, 1) ~= "-" then positional = true end
  end
  local own = info.subcommand == "diff" and not positional
  local names, stat, coded = has(info, "--name-only"), has(info, "--stat"), has(info, "--name-status")
  local function mark(row)
    row.unstaged, row.staged = own and not staged or nil, own and staged or nil
    row.commit = commit
    return row
  end
  local function start(name, from)
    file = { name = name, from = from, plus = 0, minus = 0, row = {} }
    rows[#rows + 1] = file.row
  end
  local function set(name, from)
    if not file or not name then return end
    local row = mark(named_row("", name, from, true))
    row.label = name
    for key in pairs(file.row) do file.row[key] = nil end
    for key, value in pairs(row) do file.row[key] = value end
  end
  local prefixed = true
  local function strip(name) return name and (prefixed and name:match("^[abciwo]/(.+)$") or name) end
  for number, line in ipairs(Items.lines(text)) do
    local hash = line:match("^commit (%x+)") or number == 1 and info.subcommand == "show" and line:match("^(%x+) ")
    local header = line:match("^diff %-%-git (.+)$")
    local combined = line:match("^diff %-%-cc (.+)$") or line:match("^diff %-%-combined (.+)$")
    if hash and #hash >= 7 then
      commit, file = info.subcommand == "show" and hash or nil, nil
      subject = commit_row(hash, line:match("^commit") and "" or line:sub(#hash + 2))
      rows[#rows + 1] = subject
    elseif subject and not file and line:match("^    %S") then
      subject.text, subject = subject.hash:sub(1, 10) .. "  " .. line:sub(5), nil
    elseif header or combined then
      in_hunk = false
      local half = header and header:sub(1, (#header - 1) / 2)
      prefixed = combined == nil and half ~= header:sub(#half + 2) and header:match('^"?[abciwo]/') ~= nil and header:match(' "?[abciwo]/') ~= nil
      start()
      if combined then set(side(combined))
      elseif not prefixed then if half == header:sub(#half + 2) then set(side(half)) end
      else -- both halves are the same name unless it was renamed; the ---/+++ lines settle it later
        local left, right = side(half), side(header:sub(#half + 2))
        left, right = strip(left), strip(right)
        if left and left == right then set(left) end
      end
    elseif file and line:match("^@@@* %-%d") then
      in_hunk = true
      local at, context = line:match("^@@+ .-%+(%d+)[,%d]* @@+ ?(.*)$")
      if at and file.row.path then
        local row = { text = "    line " .. at .. (context ~= "" and "  " .. context or ""), line = at }
        for key, value in pairs(file.row) do if row[key] == nil then row[key] = value end end
        file.row.line = file.row.line or at
        rows[#rows + 1] = row
      end
    elseif file and not in_hunk then
      if line:match("^%-%-%- ") then file.old = strip(side(line:sub(5))); if file.old then set(file.old) end
      elseif line:match("^%+%+%+ ") then
        local name = strip(side(line:sub(5)))
        if name then set(name, file.renamed) end
      elseif line:match("^rename from ") then file.renamed = side(line:sub(13)); set(file.renamed)
      elseif line:match("^rename to ") then set(side(line:sub(11)), file.renamed) end
    elseif file then
      if line:sub(1, 1) == "+" then file.plus = file.plus + 1 elseif line:sub(1, 1) == "-" then file.minus = file.minus + 1 end
      file.row.count = ("  +%d -%d"):format(file.plus, file.minus)
    elseif names and line ~= "" and not line:match("^%s") then rows[#rows + 1] = mark(file_row(line, line, nil, true))
    elseif coded and line:sub(1, 8):match("^%u%d*%s+$") then
      local code, name = line:sub(1, 1), line:sub(9)
      if code == "R" or code == "C" then rows[#rows + 1] = { text = line } -- two names with only blanks between them
      else rows[#rows + 1] = mark(file_row(line, name, nil, true)) end
    elseif stat then
      local name = line:match("^ (.-) +|%s+[%dB]")
      if name and (name:match("^%.%.%./") or name:find(" => ", 1, true)) then rows[#rows + 1] = { text = line } -- shortened by git
      elseif name then rows[#rows + 1] = mark(file_row(line, name, nil, true)) end
    end
  end
  for index = #rows, 1, -1 do
    local row = rows[index]
    if row.label and row.text == "" then row.text = row.label .. (row.count or "") end
    if row.text == nil then table.remove(rows, index) end
    row.label, row.count = nil, nil
  end
  return rows
end

local commit_keys = {
  { key = "enter", title = "Show", command = "git show {hash} --" },
  { key = "d", title = "Diff to now", command = "git diff {hash} --" },
  { key = "c", title = "Check out", command = "git switch --detach {hash}", confirm = true },
  { key = "p", title = "Cherry-pick", command = "git cherry-pick {hash}", confirm = true },
  { key = "x", title = "Reset here", command = "git reset --hard {hash}", confirm = true },
}

local function ref_keys(keys)
  keys[#keys + 1] = { key = "l", title = "Log", command = "git log --oneline -n 50 {ref} --" }
  keys[#keys + 1] = { key = "d", title = "Diff to now", command = "git diff {ref} --" }
  return keys
end

local function status_after(info)
  return info.prefix .. (info.subcommand == "status" and not has(info, "-s", "--short", "-sb") and " status" or " status --short")
end

Git.views = {
  { name = "git-status", title = "Git status", match = "git status", parse = Git.status, after = status_after, keys = {
    { key = "enter", title = "Diff", command = "git diff --staged -- {specs}", when = "staged" },
    { key = "enter", title = "Diff", command = "git diff -- {specs}", when = "changed" },
    { key = "enter", title = "Diff", command = "git diff -- {specs}", when = "conflict" },
    { key = "s", title = "Stage", command = "git add -- {specs}", when = "changed", refresh = true },
    { key = "s", title = "Stage", command = "git add -- {specs}", when = "untracked", refresh = true },
    { key = "s", title = "Mark resolved", command = "git add -- {specs}", when = "conflict", refresh = true, confirm = true },
    { key = "u", title = "Unstage", command = "git restore --staged -- {specs}", when = "unstage", refresh = true },
    { key = "u", title = "Unstage", command = "git rm --cached -- {specs}", when = "unborn", confirm = true },
    { key = "d", title = "Diff", command = "git diff --staged -- {specs}", when = "staged" },
    { key = "d", title = "Diff", command = "git diff -- {specs}", when = "changed" },
    { key = "d", title = "Diff", command = "git diff -- {specs}", when = "conflict" },
    { key = "x", title = "Discard", command = "git restore -- {specs}", when = "changed", confirm = true },
    { key = "x", title = "Delete", command = "git clean -fd -- {specs}", when = "untracked", confirm = true },
  } },
  { name = "git-log", title = "Git log", match = "git log", parse = Git.log, keys = commit_keys },
  { name = "git-reflog", title = "Git reflog", match = "git reflog", parse = Git.reflog, keys = commit_keys },
  { name = "git-branch", title = "Git branches", match = "git branch", parse = Git.branch, keys = ref_keys({
    { key = "enter", title = "Switch", command = "git switch {switch}" },
    { key = "enter", title = "Log", command = "git log --oneline -n 50 {ref} --" },
    { key = "c", title = "Switch", command = "git switch {switch}" },
    { key = "x", title = "Delete", command = "git branch -d {delete}", confirm = true },
  }) },
  { name = "git-diff", title = "Git diff", match = { "git diff", "git show", "git stash show" }, parse = Git.diff,
    after = function(info) return info.prefix .. " status --short" end, keys = {
    { key = "enter", title = "Show commit", command = "git show {hash} --" },
    { key = "d", title = "Diff file", command = "git diff -- {specs}", when = "unstaged" },
    { key = "d", title = "Diff file", command = "git diff --staged -- {specs}", when = "staged" },
    { key = "d", title = "Diff file", command = "git show {commit} -- {specs}" },
    { key = "s", title = "Stage file", command = "git add -- {specs}", when = "unstaged", refresh = true },
    { key = "u", title = "Unstage file", command = "git restore --staged -- {specs}", when = "staged", refresh = true },
    { key = "c", title = "Check out", command = "git switch --detach {hash}", confirm = true },
    { key = "x", title = "Discard file", command = "git restore -- {specs}", when = "unstaged", confirm = true },
  } },
  { name = "git-stash", title = "Git stashes", match = "git stash list", parse = Git.stash, keys = {
    { key = "enter", title = "Show", command = "git stash show -p {stash}" },
    { key = "d", title = "Diff", command = "git stash show -p {stash}" },
    { key = "a", title = "Apply", command = "git stash apply {stash}", confirm = true },
    { key = "p", title = "Pop", command = "git stash pop {stash}", confirm = true },
    { key = "x", title = "Drop", command = "git stash drop {stash}", confirm = true },
  } },
  { name = "git-tag", title = "Git tags", match = "git tag", parse = Git.tag, keys = ref_keys({
    { key = "enter", title = "Show", command = "git show {ref} --" },
    { key = "c", title = "Check out", command = "git switch --detach {ref}", confirm = true },
    { key = "x", title = "Delete", command = "git tag -d {tag}", confirm = true },
  }) },
  { name = "git-remote", title = "Git remotes", match = "git remote", parse = Git.remote, keys = {
    { key = "enter", title = "Branches", command = "git branch -r --list {under}" },
    { key = "f", title = "Fetch", command = "git fetch {remote}" },
    { key = "x", title = "Remove", command = "git remote remove {remote}", confirm = true },
  } },
  { name = "git-worktree", title = "Git worktrees", match = "git worktree list", parse = Git.worktrees, keys = {
    { key = "d", title = "Diff to now", command = "git diff {ref} --" },
    { key = "x", title = "Remove", command = "git worktree remove {tree}", confirm = true },
  } },
  { name = "git-blame", title = "Git blame", match = { "git blame", "git annotate" }, parse = Git.blame, keys = {
    { key = "enter", title = "Show commit", command = "git show {hash} --" },
    { key = "d", title = "Diff to now", command = "git diff {hash} --" },
  } },
}

local paged = { annotate = "lines", blame = "lines", branch = "list", diff = "lines", log = "count", reflog = "count", show = "lines", stash = "stash", tag = "list" }
local listing = { "^%-[arlv]+$", "^%-%-all$", "^%-%-remotes$", "^%-%-list$", "^%-%-verbose$", "^%-%-sort=", "^%-n%d*$" }

-- The same command without its pager and with a limit, or why it cannot be rebuilt. Only commands that read.
function Git.rerun(command, truncated)
  if not command or command.words[1].text:match("[^/]*$") ~= "git" then return nil end
  local words, at, parts = command.words, 2, { (command.sudo and "sudo " or "") .. "git", "--no-pager" }
  while words[at] and words[at].text:sub(1, 1) == "-" do
    local text = words[at].text
    if text == "--no-pager" or text == "-P" then return nil end
    if text ~= "-p" and text ~= "--paginate" then parts[#parts + 1] = words[at].raw end
    if (text == "-C" or text == "-c") and words[at + 1] then at = at + 1; parts[#parts + 1] = words[at].raw end
    at = at + 1
  end
  local subcommand, action = words[at] and words[at].text, words[at + 1] and words[at + 1].text
  local kind = paged[subcommand]
  parts[#parts + 1] = subcommand
  if subcommand == "stash" then kind = action == "list" and "count" or action == "show" and "lines" or nil end
  if subcommand == "reflog" and (action == "expire" or action == "delete" or action == "drop" or action == "exists" or action == "write") then return nil end
  if subcommand == "stash" or action == "show" and subcommand == "reflog" then at = at + 1; parts[#parts + 1] = action end
  if not kind then return nil end
  local limited = false
  for index = at + 1, #words do
    local text = words[index].text
    if text:match("^%-n") or text:match("^%-%d+$") or text:match("^%-%-max%-count") then limited = true end
    if kind == "list" then
      local reads = false
      for _, pattern in ipairs(listing) do reads = reads or text:match(pattern) ~= nil end
      if not reads or subcommand == "tag" and text == "-v" then return nil end
    end
  end
  if truncated then return nil, "No output was kept, and the command line is too long to read back. Run it again as git --no-pager …" end
  if not command.simple then return nil end
  if kind == "count" and not limited then parts[#parts + 1] = "-n 200" end
  for index = at + 1, #words do parts[#parts + 1] = words[index].raw end
  return table.concat(parts, " ") .. (kind == "count" and "" or " | head -n 5000")
end

return Git
