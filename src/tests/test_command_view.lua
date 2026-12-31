local Assert = require("tests.assert")
local CommandLine = require("kiwi.app.command_line")
local CommandView = require("kiwi.app.command_view")
local Filesystem = require("kiwi.platform.filesystem")
local Items = require("kiwi.app.output_items")
local Panel = require("kiwi.app.command_panel")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local keys = { key_escape = 256, key_enter = 257, key_right = 262, key_left = 263, key_down = 264, key_up = 265,
  key_page_up = 266, key_page_down = 267, key_home = 268, key_end = 269, mod_control = 2, mod_super = 8, mod_shift = 1 }

local function marker(value) return "\27]133;" .. value .. "\7" end
local function folder(path) return "\27]7;file://" .. path:gsub("[^%w/._-]", function(c) return ("%%%02X"):format(c:byte()) end) .. "\7" end

-- A pane where `command` printed `output` in `directory`, back at an empty prompt.
local function pane(command, output, options)
  options = options or {}
  local directory, prompt = options.directory or "/work", options.prompt or "me@mac src % "
  local state = State.new(options.columns or 160, 30, { scrollback_limit = 4000 })
  local parser = Parser.new(state)
  parser:feed("\27[?2004h" .. folder(directory) .. marker("A") .. prompt .. command .. "\r\n" .. marker("B") .. marker("C")
    .. output:gsub("\n", "\r\n") .. marker("D;" .. (options.exit or 0)) .. folder(options.now or directory) .. marker("A") .. (options.next_prompt or prompt))
  return state, parser
end

local function none() return nil end
local function view(command, output, options)
  options = options or {}
  local state, parser = pane(command, output, options)
  return CommandView.open(state, nil, { exists = options.exists or none, scripting = options.scripting }), state, parser
end

local function only(names)
  return function(path) return names[path] end
end

local function row_of(model, pattern)
  for index, row in ipairs(model.rows) do if row.text:find(pattern, 1, true) then return index end end
  error("no row with " .. pattern, 2)
end

local function command(model, key, pattern)
  local text, reason, _, confirm = CommandView.command(model, key, type(pattern) == "number" and pattern or row_of(model, pattern))
  return text, text and (confirm and "prompt" or "run") or reason
end

local function send(model, state, key, pattern, more)
  local context = { state = state, prompt = state.command_regions.open, foreground = true, clipboard = { copy_text = function(_, text) return text end },
    hyperlink = { activate = function(_, link) return link.uri end, activate_path = function(_, path) return path end } }
  for name, value in pairs(more or {}) do context[name] = value end
  return CommandView.perform(model, key, type(pattern) == "number" and pattern or row_of(model, pattern), context)
end

local function shell(line)
  local process = assert(io.popen(line .. " 2>&1"))
  local output = process:read("*a")
  process:close()
  return output
end

-- Everything below that reads git reads what the git installed here prints.
local quiet = "export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=Ada GIT_COMMITTER_NAME=Ada GIT_AUTHOR_EMAIL=a@example.com GIT_COMMITTER_EMAIL=a@example.com LC_ALL=en_US.UTF-8 TERM=dumb; "
local odd = { "with space.txt", 'q"uote.txt', "it's.txt", "-dash", "*.txt", "ünï.txt", "$(touch pwned).txt", "back\\slash.txt", "semi;colon.txt" }
local function repository(callback)
  local directory = shell("mktemp -d /tmp/kiwi-view.XXXXXX"):match("^[^\n]+")
  directory = assert(Filesystem.realpath(directory))
  local function git(line) return shell("cd " .. CommandLine.quote(directory) .. " && { " .. quiet .. line .. "\n}") end
  local function write(name, text)
    local file = assert(io.open(directory .. "/" .. name, "wb"))
    file:write(text)
    file:close()
  end
  local ok, problem = xpcall(function() callback(directory, git, write) end, debug.traceback)
  os.execute("rm -rf -- " .. CommandLine.quote(directory))
  if not ok then error(problem, 0) end
end
local function git_view(directory, git, line, options)
  options = options or {}
  options.directory, options.exists = directory, Filesystem.kind
  return view(line, options.output or git(line), options)
end

return {
  quotes_so_every_shell_reads_one_unchanged_word = function()
    Assert.equal(CommandView.quote("src/a.lua"), "src/a.lua")
    Assert.equal(CommandView.quote("a b"), "'a b'")
    Assert.equal(CommandView.quote("it's"), "'it'\\''s'")
    Assert.equal(CommandView.quote(""), "''")
    local shells = { "/bin/sh", "/bin/bash", "/bin/zsh" }
    for _, path in ipairs({ "/opt/homebrew/bin/fish", "/usr/local/bin/fish" }) do if Filesystem.kind(path) then shells[#shells + 1] = path end end
    for _, name in ipairs({ "a b", "it's", "a\\b", "ends\\", "$HOME `id` $(id)", "a;b|c&d", "-n", "*", "~", "=ls", "{a,b}", "stash@{0}", "ü", "!!", "#x", '"' }) do
      for _, path in ipairs(shells) do
        Assert.equal(shell(path .. " -c " .. "'" .. ("/usr/bin/printf %s " .. CommandView.quote("." .. name)):gsub("'", "'\\''") .. "'"), "." .. name, path .. " " .. name)
      end
    end
  end,
  finds_the_command_behind_common_prompts_and_not_in_its_arguments = function()
    local function name(label, prompt)
      for _, candidate in ipairs(CommandLine.starts(label, prompt)) do
        local parsed = CommandLine.parse(candidate)
        local found = parsed and CommandView.select(nil, parsed)
        if found then return found.name end
      end
    end
    for _, label in ipairs({ "git status", "KIWI> git status", "me@mac src % git status", "bash-5.2$ git status", "❯ git status", "~/src main* ❯ git status",
      "➜  kiwi git:(main) ✗ git status", "[me@box dir]$ git status", "(venv) me@mac src % git status --short", "~ % git -C 'a b' status", "$ GIT_PAGER=cat git status",
      "$ sudo git status", "$ cd x && git status", "$ git status | grep src", "$ git add a; git status", "$ /usr/bin/git status", "$ git status           main 12:03" }) do
      Assert.equal(name(label), "git-status", label)
    end
    for _, label in ipairs({ "$ echo git status", "$ echo 'git status'", "$ grep 'git status' notes", "$ man git status", "$ git commit -m status", "$ git -C $dir status",
      "$ git stash", "$ git statusx", "$ mygit status", "$ git status | wc -l", "$ git status && make", "$ echo \"git", "$ (git status)" }) do
      Assert.truthy(name(label) ~= "git-status", label)
    end
    Assert.equal(name("12:01 api git status", "12:01 api "), "git-status") -- a prompt with nothing to recognise it by, still on screen
    Assert.equal(name("12:01 api git status", nil), nil)
    Assert.equal(name("git status", ""), "git-status")
    Assert.equal(name("$ git stash list"), "git-stash")
    Assert.equal(name("$ docker --context far ps -a"), "containers")
    Assert.equal(name("$ kubectl -n web get pods"), "kubernetes")
  end,
  keeps_options_that_choose_the_repository_or_cluster = function()
    local model = view("git -C '../other repo' status", "On branch main\n\nUntracked files:\n        a b\n")
    Assert.equal(command(model, "s", 1), "git -C '../other repo' add -- 'a b' && git -C '../other repo' status")
    model = view("kubectl get pods -n web --context=far", "NAME    READY   STATUS\napi-1   1/1     Running\n")
    Assert.equal(command(model, "enter", 1), "kubectl -n web '--context=far' describe pods api-1")
    model = view("sudo docker ps", "CONTAINER ID   IMAGE   NAMES\n3f4e1a2b5c6d   nginx   web\n")
    Assert.equal(command(model, "enter", 1), "sudo docker logs --tail 200 3f4e1a2b5c6d")
    model = view("podman ps", "CONTAINER ID   IMAGE   NAMES\n3f4e1a2b5c6d   nginx   web\n")
    Assert.equal(command(model, "enter", 1), "podman logs --tail 200 3f4e1a2b5c6d")
  end,
  status_reads_both_forms_and_odd_names_from_real_git = function()
    repository(function(directory, git, write)
      for _, name in ipairs(odd) do write(name, "1\n") end
      for _, name in ipairs({ "old.txt", "old two.txt", "gone.txt", "both.txt" }) do write(name, name .. "\n") end
      git("git init -q -b main && git add -A && git commit -qm first")
      for _, name in ipairs(odd) do write(name, "2\n") end
      write("both.txt", "staged\n")
      git("git add both.txt && git mv old.txt new.txt && git mv 'old two.txt' 'new two.txt' && rm gone.txt")
      write("both.txt", "changed\n")
      write("line\nbreak.txt", "1\n")
      for _, line in ipairs({ "git status", "git status --short", "git status -sb" }) do
        local model = git_view(directory, git, line)
        Assert.equal(model.title, "Git status")
        Assert.equal(#model.rows, #odd + 6, line)
        local seen = {}
        for index = 1, #model.rows do
          local data = model:data(index)
          seen[data.path or data.item or "?"] = data
          for _, key in ipairs(model:keys(index)) do
            local text, how = command(model, key.key, index)
            if text and text:find("restore -- ", 1, true) or text and text:find("clean", 1, true) then Assert.equal(how, "prompt", text) end
          end
        end
        for _, name in ipairs(odd) do Assert.truthy(seen[name], line .. ": " .. name) end
        Assert.equal(command(model, "u", "old.txt -> new.txt"):match("^(.-) &&"), "git restore --staged -- old.txt new.txt")
        Assert.truthy(command(model, "u", line == "git status" and "old two.txt -> new two.txt" or '"old two.txt" -> "new two.txt"'):find("'old two.txt' 'new two.txt'", 1, true))
        Assert.equal(command(model, "s", "gone.txt"):match("^(.-) &&"), "git add -- gone.txt")
        Assert.equal(select(2, command(model, "s", "break.txt")), "That name has characters Kiwi will not type")
      end
      -- Run each stage command for real: exactly the named file may change.
      for _, name in ipairs(odd) do
        local model = git_view(directory, git, "git status --short")
        for index = 1, #model.rows do
          if model:data(index).path == name and model:data(index).changed then
            git((command(model, "s", index):gsub(" && .*", "")))
            Assert.equal(git("git -c core.quotepath=false diff --cached --name-only -z --diff-filter=M | tr '\\0' '\\n'"), name == "both.txt" and "" or (function()
              local staged = { "both.txt", name }
              table.sort(staged)
              return table.concat(staged, "\n") .. "\n"
            end)(), name)
            model = git_view(directory, git, "git status --short")
            git((command(model, "u", assert(model:find(name))):gsub(" && .*", "")))
            break
          end
        end
      end
      Assert.equal(Filesystem.kind(directory .. "/pwned"), nil)
    end)
  end,
  status_handles_a_new_repository_conflicts_and_subfolders = function()
    repository(function(directory, git, write)
      git("git init -q -b main && mkdir sub")
      write("sub/a.txt", "1\n")
      git("git add sub/a.txt")
      local model = git_view(directory, git, "git status")
      local text, how = command(model, "u", "sub/a.txt")
      Assert.equal(text, "git rm --cached -- sub/a.txt")
      Assert.equal(how, "prompt")
      git("git commit -qm one && git switch -qc side")
      write("sub/a.txt", "side\n")
      git("git commit -qam side && git switch -q main")
      write("sub/a.txt", "main\n")
      git("git commit -qam main && git merge side")
      for _, line in ipairs({ "git status", "git status -s" }) do
        model = git_view(directory, git, line)
        text, how = command(model, "s", "sub/a.txt")
        Assert.equal(text, "git add -- sub/a.txt")
        Assert.equal(how, "prompt")
      end
      Assert.equal(model:data(1).conflict, true)
      model = view("git status --short", git("cd sub && git status --short"), { directory = directory .. "/sub", exists = Filesystem.kind })
      Assert.equal(command(model, "enter", "a.txt"), "git diff -- a.txt")
    end)
  end,
  history_views_read_real_git = function()
    repository(function(directory, git, write)
      write("a.txt", "one\n")
      write("two words.txt", "one\n")
      git("git init -q -b main && git add -A && git commit -qm 'first change' && git tag v1 && git tag -a v2 -m 'second tag' && git branch topic && git remote add origin git@example.com:me/repo.git && git remote add web https://example.com/r.git")
      write("a.txt", "one\ntwo\n")
      git("git commit -qam '- a subject that starts like a list' && git switch -q topic")
      write("b.txt", "b\n")
      git("git add b.txt && git commit -qm side && git switch -q main && git merge -q -m 'merge topic' topic && git update-ref refs/remotes/origin/main HEAD && git update-ref refs/remotes/origin/feature/x HEAD")
      local head = git("git rev-parse --short HEAD"):match("%x+")
      for _, line in ipairs({ "git log", "git log --graph", "git log --oneline", "git log --oneline --graph --decorate --all" }) do
        local model = git_view(directory, git, line)
        Assert.equal(model.title, "Git log")
        Assert.equal(#model.rows, 4, line)
        row_of(model, "- a subject that starts like a list")
        local index = row_of(model, "merge topic")
        Assert.equal(model:data(index).hash:sub(1, #head), head)
        Assert.truthy(command(model, "enter", index):match("^git show %x+ %-%-$"))
        for _, key in ipairs({ "c", "p", "x" }) do Assert.equal(select(2, command(model, key, index)), "prompt", key) end
      end
      local model = git_view(directory, git, "git reflog")
      Assert.truthy(#model.rows >= 5)
      Assert.equal(select(2, command(model, "x", 1)), "prompt")

      for _, line in ipairs({ "git branch", "git branch -v", "git branch --column=always" }) do
        model = git_view(directory, git, line)
        Assert.equal(#model.rows, 2, line)
        Assert.equal(command(model, "enter", model:find("topic")), "git switch topic")
        Assert.equal(command(model, "x", model:find("topic")), "git branch -d topic")
        Assert.equal(select(2, command(model, "x", model:find("topic"))), "prompt")
      end
      model = git_view(directory, git, "git branch -avv")
      Assert.equal(#model.rows, 4)
      Assert.equal(command(model, "enter", "origin/feature/x"), "git switch feature/x")
      Assert.equal(command(model, "l", "origin/feature/x"), "git log --oneline -n 50 origin/feature/x --")
      Assert.equal(command(model, "x", "origin/feature/x"), nil)
      Assert.equal(command(git_view(directory, git, "git branch -r"), "enter", "origin/feature/x"), "git switch feature/x")
      model = git_view(directory, git, "git branch -d topic")
      Assert.truthy(model.title ~= "Git branches", "a branch command that changes something is not a list")

      model = git_view(directory, git, "git tag")
      Assert.equal(#model.rows, 2)
      Assert.equal(command(model, "enter", "v1"), "git show v1 --")
      Assert.equal(select(2, command(model, "x", "v1")), "prompt")
      Assert.equal(command(git_view(directory, git, "git tag -n"), "enter", "second tag"), "git show v2 --")
      Assert.truthy(git_view(directory, git, "git tag -d v1").title ~= "Git tags")

      model = git_view(directory, git, "git remote -v")
      Assert.equal(#model.rows, 2)
      Assert.equal(command(model, "f", "origin"), "git fetch origin")
      Assert.equal(model:data(row_of(model, "origin")).url, "https://example.com/me/repo")
      Assert.equal(select(2, command(model, "x", "origin")), "prompt")

      git("git worktree add -q '../" .. directory:match("[^/]*$") .. " tree' topic 2>/dev/null || git worktree add -q -b other '../" .. directory:match("[^/]*$") .. " tree'")
      model = git_view(directory, git, "git worktree list")
      Assert.equal(#model.rows, 2)
      Assert.equal(command(model, "enter", " tree"), "cd '" .. directory .. " tree'")
      Assert.equal(command(model, "x", 1), nil)
      Assert.equal(select(2, command(model, "x", " tree")), "prompt")
      os.execute("rm -rf -- " .. CommandLine.quote(directory .. " tree"))

      model = git_view(directory, git, "git blame a.txt")
      Assert.equal(#model.rows, 2)
      Assert.truthy(command(model, "enter", ") two"):match("^git show %x+ %-%-$"))
      Assert.equal(model:data(2).file, "a.txt")
      Assert.equal(model:data(2).line, "2")

      write("a.txt", "stash me\n")
      git("git stash -q")
      model = git_view(directory, git, "git stash list")
      Assert.equal(command(model, "enter", 1), "git stash show -p 'stash@{0}'")
      for _, key in ipairs({ "a", "p", "x" }) do Assert.equal(select(2, command(model, key, 1)), "prompt") end
    end)
  end,
  diffs_list_files_and_hunks_and_ignore_lookalike_content = function()
    repository(function(directory, git, write)
      local body = {}
      for index = 1, 60 do body[index] = "line " .. index end
      write("a.txt", table.concat(body, "\n") .. "\n")
      write("two words.txt", "-- a/evil.txt\n++ b/evil.txt\n")
      write("moved.txt", table.concat(body, "\n") .. "\n")
      git("git init -q -b main && mkdir sub && git add -A && git commit -qm first && git mv moved.txt 'moved to.txt'")
      body[2], body[50] = "two", "fifty"
      write("a.txt", table.concat(body, "\n") .. "\n")
      write("two words.txt", "x\n")
      local model = git_view(directory, git, "git diff")
      Assert.equal(#model.rows, 5)
      Assert.equal(command(model, "enter", 2), "less -N +1 a.txt")
      Assert.equal(command(model, "enter", 3), "less -N +47 a.txt")
      Assert.equal(command(model, "s", 3), "git add -- ':(top,literal)a.txt' && git status --short")
      Assert.equal(command(model, "x", "two words.txt"), "git restore -- ':(top,literal)two words.txt'")
      Assert.equal(select(2, command(model, "x", "two words.txt")), "prompt")
      model = git_view(directory, git, "git diff --staged")
      Assert.equal(command(model, "u", "moved to.txt"), "git restore --staged -- ':(top,literal)moved.txt' ':(top,literal)moved to.txt' && git status --short")
      Assert.equal(command(model, "s", "moved to.txt"), nil)
      model = view("git diff", git("cd sub && git diff"), { directory = directory .. "/sub", exists = Filesystem.kind }) -- git prints these from the top
      Assert.equal(command(model, "enter", "a.txt"), "less -N +1 " .. directory .. "/a.txt")
      for _, line in ipairs({ "git -c diff.noprefix=true diff", "git -c diff.mnemonicPrefix=true diff" }) do
        Assert.equal(command(git_view(directory, git, line), "enter", "two words.txt"), "less -N +1 'two words.txt'", line)
      end
      for _, line in ipairs({ "git diff --stat", "git diff --name-only", "git diff --name-status" }) do
        model = git_view(directory, git, line)
        Assert.equal(#model.rows, 2, line)
        Assert.equal(command(model, "enter", "two words.txt"), "less 'two words.txt'")
      end
      Assert.equal(command(git_view(directory, git, "git diff HEAD"), "s", "a.txt"), nil, "a diff against a commit is not what `git add` stages")
      model = git_view(directory, git, "git show")
      Assert.truthy(command(model, "enter", "first"):match("^git show %x+ %-%-$"))
      Assert.truthy(command(model, "d", "two words.txt"):match("^git show %x+ %-%- ':%(top,literal%)two words.txt'$"))
    end)
  end,
  offers_to_run_paged_commands_again_without_the_pager = function()
    for line, expected in pairs({
      ["git log"] = "git --no-pager log -n 200", ["git log -5 -- 'a b'"] = "git --no-pager log -5 -- 'a b'",
      ["git log --graph main"] = "git --no-pager log -n 200 --graph main",
      ["git -C ../x -c core.pager=less diff HEAD~2"] = "git --no-pager -C ../x -c core.pager=less diff HEAD~2 | head -n 5000",
      ["git show v1"] = "git --no-pager show v1 | head -n 5000", ["git stash list"] = "git --no-pager stash list -n 200",
      ["git reflog show main"] = "git --no-pager reflog show -n 200 main", ["git branch -a"] = "git --no-pager branch -a | head -n 5000",
      ["git blame a.lua"] = "git --no-pager blame a.lua | head -n 5000", ["git tag"] = "git --no-pager tag | head -n 5000",
    }) do
      local model, state = view(line, "")
      Assert.equal(model.status, "No output was kept. Git may have shown it in a pager.", line)
      Assert.equal(command(model, "enter", 1), expected)
      local bytes, _, follow = send(model, state, "enter", 1)
      Assert.equal(bytes, "\27[200~" .. expected .. "\27[201~\r")
      Assert.equal(follow.command, expected)
    end
    for _, line in ipairs({ "git branch -D old", "git branch new", "git tag -d v1", "git tag v2", "git reflog expire --all", "git stash drop", "git commit", "git --no-pager log", "git log | less", "make" }) do
      Assert.equal(view(line, "").rerun, nil, line)
    end
    local model = view("git log -- $(pick)", "")
    Assert.equal(select(2, command(model, "enter", 1)), "prompt")
    model = view("git log -- " .. ("long/"):rep(30), "")
    Assert.equal(#model.rows, 0)
    Assert.truthy(model.status:find("too long to read back", 1, true))
    model = view("git log --oneline", "abc1234 kept by the pager\n:")
    Assert.equal(#model.rows, 1)
    Assert.equal(command(model, "r", 1), "git --no-pager log -n 200 --oneline")
  end,
  generic_rows_offer_only_paths_that_exist = function()
    local exists = only({ ["/work"] = "dir", ["/work/src/a.lua"] = "file", ["/work/my file.c"] = "file", ["/work/src"] = "dir", ["/abs/t.py"] = "file", ["/work/-n"] = "file", ["/work/.git"] = "dir" })
    local model = view("make", table.concat({
      "src/a.lua:12:5: error: no", "gone.lua:3: error", "my file.c:7:1: warning", "  File \"/abs/t.py\", line 9, in f", "src/a.lua(4,2): error TS1",
      "    at run (src/a.lua:30:7)", "nothing here at all", "see https://example.com/a(b). Then", "src", "-n", "fixed in 1a2b3c4d", "pid 4242 on port 8080" }, "\n") .. "\n", { exists = exists })
    Assert.equal(model.title, "Output")
    Assert.equal(command(model, "enter", "error: no"), "less -N +12 src/a.lua")
    Assert.equal(command(model, "enter", "my file.c"), "less -N +7 'my file.c'")
    Assert.equal(command(model, "enter", "t.py"), "less -N +9 /abs/t.py")
    Assert.equal(command(model, "enter", "TS1"), "less -N +4 src/a.lua")
    Assert.equal(command(model, "enter", "at run"), "less -N +30 src/a.lua")
    Assert.equal(command(model, "enter", "-n"), "less ./-n")
    Assert.equal(command(model, "enter", "fixed"), "git show 1a2b3c4d --")
    Assert.equal(select(2, command(model, "x", "pid 4242")), "prompt")
    Assert.equal(model:data(row_of(model, "example.com")).url, "https://example.com/a(b)")
    Assert.equal(command(model, "enter", 7), "cd ./src")
    Assert.equal(#model.rows, 10)
    for _, row in ipairs(model.rows) do Assert.truthy(not row.text:find("gone.lua", 1, true)) end
    local index = row_of(model, "pid 4242")
    Assert.truthy(model:move_part(index, 1))
    Assert.equal(command(model, "enter", index), "lsof -nP -i :8080")
    model = view("make", "all good\n", { exists = exists })
    Assert.equal(#model.rows, 1)
    Assert.equal(model.status, "Nothing in this output was recognised. Lines can still be copied.")
    Assert.equal(view("true", "").status, "This command printed nothing.")
  end,
  paths_are_not_offered_for_another_computer = function()
    local state = State.new(100, 10)
    Parser.new(state):feed("\27]7;file://far-away/etc\7" .. marker("A") .. "$ ls\r\n" .. marker("B") .. marker("C") .. "hosts\r\n" .. marker("D;0") .. marker("A") .. "$ ")
    local model = CommandView.open(state, nil, { exists = Filesystem.kind, hostname = "here" })
    Assert.equal(#model.rows, 1)
    Assert.equal(command(model, "enter", 1), nil)
  end,
  aligned_tables_become_cells = function()
    local model = view("tool list", "ID     NAME           PORT\n12ab   日本 one       8080\n77cd   plain          9090\n")
    Assert.equal(model:data(1).item, "12ab")
    model:move_part(1, 1)
    Assert.equal(model:data(1).item, "日本 one")
    model:move_part(1, 1)
    Assert.equal(command(model, "enter", 1), "lsof -nP -i :8080")
    -- One cell out of place must not become the target of a command.
    model = view("docker ps", "CONTAINER ID   IMAGE   NAMES\n3f4e1a2b5c6d nginx web\n")
    Assert.equal(command(model, "x", 1), nil)
    model = view("ps", "  PID TTY           TIME CMD\n 4623 ttys001    0:00.02 /bin/zsh -i\n12341 ttys002    0:00.01 caffeinate -i\n")
    Assert.equal(command(model, "enter", 2), "ps -o pid,ppid,user,%cpu,%mem,lstart,command -p 12341")
    Assert.equal(command(model, "x", 2), "kill 12341")
    Assert.equal(select(2, command(model, "x", 2)), "prompt")
  end,
  tool_views_read_captured_output = function()
    -- docker, kubectl and npm samples follow those tools' documented layout; the rest was copied from this Mac.
    local model = view("docker ps -a", 'CONTAINER ID   IMAGE          COMMAND                  CREATED       STATUS                    PORTS                  NAMES\n'
      .. '3f4e1a2b5c6d   nginx:latest   "/docker-entrypoint.…"   2 hours ago   Up 2 hours                0.0.0.0:8080->80/tcp   web\n'
      .. 'abcdef123456   redis:7        "docker-entrypoint.s…"   3 days ago    Exited (0) 2 days ago                            cache-one\n')
    Assert.equal(command(model, "enter", "redis"), "docker logs --tail 200 abcdef123456")
    for _, key in ipairs({ "s", "t", "x" }) do Assert.equal(select(2, command(model, key, "redis")), "prompt") end
    Assert.equal(model:data(2).names, "cache-one")
    model = view("docker images", "REPOSITORY   TAG       IMAGE ID       CREATED       SIZE\nnginx        latest    605c77e624dd   3 years ago   141MB\n")
    Assert.equal(command(model, "x", 1), "docker rmi 605c77e624dd")
    model = view("kubectl get pods -A", "NAMESPACE     NAME                       READY   STATUS    RESTARTS      AGE\nkube-system   coredns-5dd5756b68-abcde   1/1     Running   3 (5h ago)    12d\n")
    Assert.equal(command(model, "l", 1), "kubectl logs --tail=200 -n kube-system coredns-5dd5756b68-abcde")
    Assert.equal(select(2, command(model, "x", 1)), "prompt")
    model = view("kubectl get all", "NAME          READY   STATUS\npod/web-1     1/1     Running\n\nNAME          TYPE    PORT(S)\nservice/web   ClusterIP   80/TCP\n")
    Assert.equal(command(model, "enter", 1), "kubectl describe pod/web-1")
    model = view("brew services list", "Name          Status User File\ncloudflared   none                 \npostgresql@16 started me   ~/Library/LaunchAgents/homebrew.mxcl.postgresql@16.plist\n")
    Assert.equal(command(model, "x", "postgresql"), "brew services stop postgresql@16")
    model = view("brew outdated", "eza (0.23.5) < 0.23.5_1\nfastfetch (2.73.1) < 2.74.0\n")
    Assert.equal(command(model, "u", 1), "brew upgrade eza")
    Assert.equal(#view("brew list", "==> Formulae\nagg             eza     ruby@4.0\nbat     git\n\n==> Casks\nkiwi\n").rows, 6)
    model = view("npm outdated", "Package      Current  Wanted  Latest  Location                  Depended by\n@types/node   18.0.0  18.1.0  20.0.0  node_modules/@types/node  demo\n")
    Assert.equal(command(model, "u", 1), "npm install @types/node@20.0.0")
    model = view("lsof -i", "COMMAND    PID      USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME\nrapportd   648 gongahkia   10u  IPv4 0x8c9a8c8badbe24b9      0t0  TCP *:56685 (LISTEN)\n")
    Assert.equal(command(model, "x", 1), "kill 648")
  end,
  file_views_use_names_that_exist = function()
    repository(function(directory, git, write)
      for _, name in ipairs(odd) do write(name, "needle\n") end
      git("mkdir 'a folder' && ln -s 'with space.txt' link")
      for _, line in ipairs({ "/bin/ls", "/bin/ls -la", "/bin/ls -C", "/bin/ls -F", "/bin/ls " .. directory }) do
        local model = git_view(directory, git, line)
        Assert.equal(model.title, "Files")
        local found = {}
        for index = 1, #model.rows do found[model:data(index).item] = index end
        for _, name in ipairs(odd) do Assert.truthy(found[name], line .. ": " .. name) end
        local text, how = command(model, "x", found["with space.txt"])
        Assert.equal(text, line:find(directory, 1, true) and "rm '" .. directory .. "/with space.txt'" or "rm 'with space.txt'")
        Assert.equal(how, "prompt")
        Assert.truthy(command(model, "enter", found["a folder"]):match("^cd "))
      end
      local model = git_view(directory, git, "grep -rn needle .")
      Assert.equal(#model.rows, #odd)
      Assert.equal(command(model, "enter", "with space.txt"), "less -N +1 './with space.txt'")
      Assert.equal(command(git_view(directory, git, "grep -n needle 'with space.txt'"), "enter", 1), "less -N +1 'with space.txt'")
      model = git_view(directory, git, "rg -n needle", { output = "with space.txt\n1:needle\n\n./-dash\n1:needle\n" })
      Assert.equal(command(model, "enter", 2), "less -N +1 'with space.txt'")
      Assert.equal(command(model, "enter", 4), "less -N +1 ./-dash")
    end)
  end,
  nothing_that_can_lose_work_runs_on_one_key = function()
    local reads = { "^git show ", "^git diff ", "^git log ", "^git stash show ", "^git branch %-r %-%-list ", "^less ", "^cd ", "^ls %-la ", "^ps ", "^lsof ", "^sh %-c '%${EDITOR:%-vi} ",
      "^docker logs ", "^docker inspect ", "^docker history ", "^kubectl describe ", "^kubectl logs ", "^brew info ", "^brew services info ", "^npm view " }
    local reversible = { ["git add -- {specs}"] = true, ["git restore --staged -- {specs}"] = true, ["git switch {switch}"] = true, ["git fetch {remote}"] = true }
    local all = { { name = "shared", keys = Items.keys } }
    for _, entry in ipairs(CommandView.builtins()) do all[#all + 1] = entry end
    for _, entry in ipairs(all) do
      for _, key in ipairs(entry.keys) do
        if key.command and not key.confirm then
          local allowed = reversible[key.command]
          for _, pattern in ipairs(reads) do allowed = allowed or key.command:match(pattern) end
          Assert.truthy(allowed, entry.name .. " runs without asking: " .. key.command)
        end
        Assert.truthy(not key.run, "built-in commands are templates, so this test can read them")
      end
    end
  end,
  a_destructive_key_only_fills_in_the_prompt = function()
    local model, state = view("git status -s", " M a b.txt\n?? new.txt\n")
    Assert.equal(send(model, state, "x", "a b.txt"), "\27[200~git restore -- 'a b.txt'\27[201~")
    Assert.equal(send(model, state, "x", "new.txt"), "\27[200~git clean -fd -- new.txt\27[201~")
    local bytes, _, follow = send(model, state, "s", "a b.txt")
    Assert.equal(bytes, "\27[200~git add -- 'a b.txt' && git status --short\27[201~\r")
    Assert.equal(follow.item, "a b.txt")
    Assert.equal(send(model, state, "i", "a b.txt"), "\27[200~'a b.txt'\27[201~")
  end,
  refuses_when_the_shell_moved_or_the_prompt_is_not_empty = function()
    local model, state = view("git status -s", " M a.txt\n", { now = "/work" }) -- the same folder reported again gets a new id
    Assert.truthy(send(model, state, "s", 1))
    model, state = view("git status -s", " M a.txt\n", { now = "/elsewhere" })
    local bytes, reason = send(model, state, "s", 1)
    Assert.equal(bytes, nil)
    Assert.truthy(reason:find("another folder", 1, true))
    Assert.equal(select(2, send(model, state, "y", 1)), "Copied a.txt")

    local parser
    model, state, parser = view("git status -s", " M a.txt\n")
    require("kiwi.input.prompt_click").note_input(state)
    Assert.truthy(send(model, state, "s", 1))
    parser:feed("rm -rf ")
    Assert.equal(select(2, send(model, state, "s", 1)), "Clear what is typed at the prompt first")
    Assert.equal(send(model, state, "i", 1), "\27[200~a.txt\27[201~", "one item can join a typed command")
    parser:feed("\r" .. ("\27[C"):rep(#"me@mac src % ")) -- the cursor moved back before the typed text
    Assert.equal(select(2, send(model, state, "s", 1)), "Clear what is typed at the prompt first")

    model, state, parser = view("git status -s", " M a.txt\n")
    local prompt = state.command_regions.open
    parser:feed(marker("C"))
    Assert.equal(send(model, state, "s", 1, { prompt = prompt }), nil)
    Assert.equal(send(model, state, "s", 1, { foreground = false }), nil)
  end,
  only_fills_in_the_prompt_when_the_folder_is_uncertain = function()
    local state = State.new(100, 10)
    Parser.new(state):feed("\27[?2004h" .. marker("A") .. "$ git status -s\r\n" .. marker("B") .. marker("C") .. " M a.txt\r\n" .. marker("D;0") .. marker("A") .. "$ ")
    local model = CommandView.open(state)
    Assert.equal(send(model, state, "s", 1), "\27[200~git add -- a.txt\27[201~")
    model = view("(cd x; git status -s)", " M a.txt\n")
    Assert.truthy(model.unsure)
    model = view("cd sub && git status -s", " M a.txt\n", { now = "/work/sub" })
    Assert.equal(model.unsure, nil)
    Assert.equal(command(model, "s", 1), "git add -- a.txt && git status --short")
    Assert.truthy(view("cd sub && git status -s", " M a.txt\n", { now = "/other" }).unsure)
    model = view("git status -s -- " .. ("x"):rep(90), " M a.txt\n") -- cut off at the end of the label
    Assert.equal(select(2, command(model, "s", 1)), "prompt")
  end,
  field_values_cannot_become_options_or_pager_commands = function()
    local spec = { match = "tool", parse = function() return { { text = "row", name = "--force", line = "!rm", pid = "1 2", hash = "--output=x", path = "src/a.lua" } } end,
      keys = { { key = "x", title = "X", command = "tool stop {name}" }, { key = "s", title = "S", command = "tool stop -- {name}" } } }
    local scripting = { views = { CommandView.validate("tool", spec, true) }, call_view = function(_, _, fn, ...) return pcall(fn, ...) end }
    local model = view("tool", "x\n", { scripting = scripting, exists = only({ ["/work/src/a.lua"] = "file" }) })
    Assert.equal(command(model, "x", 1), nil)
    Assert.equal(command(model, "s", 1), "tool stop -- --force")
    Assert.equal(command(model, "enter", 1), "less src/a.lua")
    local data = model:data(1)
    Assert.equal(data.line, nil); Assert.equal(data.pid, nil); Assert.equal(data.hash, nil)
  end,
  rows_are_bounded_and_cleaned = function()
    local entry = CommandView.validate("tool", { match = "tool", parse = function(text)
      if text == "many" then local rows = {}; for index = 1, 5000 do rows[index] = { text = "row" } end; return rows end
      if text == "wide" then return { { text = "a\27[31m\tb\226\128\174" .. ("é"):rep(400) } } end
      if text == "text" then return "no" end
      return { { text = 3 } }
    end })
    local info = { args = {}, locator = Items.locator() }
    local rows, partial = CommandView.build(entry, "many", info)
    Assert.equal(#rows, CommandView.maximum_rows)
    Assert.equal(partial, true)
    rows = CommandView.build(entry, "wide", info)
    Assert.truthy(#rows[1].text <= 512 and not rows[1].text:find("%c") and not rows[1].text:find("\226\128\174", 1, true))
    Assert.truthy(require("kiwi.input.clipboard").valid_utf8(rows[1].text))
    Assert.equal(CommandView.build(entry, "text", info), nil)
    Assert.equal(CommandView.build(entry, "bad", info), nil)
  end,
  the_panel_moves_selects_and_asks_for_actions = function()
    local model, state = view("git status -s", " M a.txt\n M b.txt\n?? new.txt\n")
    local panel = Panel.new("view", model)
    local drawn = panel:draw(state, {}, "OSX")
    local function line(row)
      local glyphs = {}
      for column = 0, 79 do glyphs[#glyphs + 1] = drawn:get(column, row).glyph end
      return table.concat(glyphs)
    end
    Assert.truthy(line(0):find("Git status  1/3", 1, true))
    Assert.truthy(line(1):find("↩ Diff   s Stage", 1, true))
    Assert.truthy(line(1):find("x Discard…", 1, true), "keys that only fill in the prompt are marked")
    Assert.truthy(line(2):find("a.txt", 1, true))
    Assert.truthy(drawn:get(40, 2).bg ~= drawn:get(40, 3).bg, "the selected row stands out")
    Assert.equal(panel:insert("s"), false)
    Assert.equal(panel:key(string.byte("S"), 0, keys), "act")
    Assert.equal(select(2, panel:key(string.byte("S"), 0, keys)), "s")
    Assert.equal(panel:key(string.byte("S"), keys.mod_super, keys), nil)
    Assert.equal(select(2, panel:view_text("s")), "s")
    for _, text in ipairs({ "S", "ss", "\13", "日", "" }) do Assert.equal(panel:view_text(text), nil) end
    Assert.equal(select(2, panel:key(keys.key_enter, 0, keys)), "enter")
    panel:key(keys.key_down, 0, keys)
    Assert.equal(panel.index, 2)
    Assert.equal(panel:pointer(4, 5, { time = 1, x = 5, y = 40 }), nil)
    Assert.equal(panel.index, 3)
    Assert.equal(panel:pointer(4, 5, { time = 1.2, x = 5, y = 40 }), "enter")
    Assert.equal(panel:pointer(2, 5, { time = 1.3, x = 5, y = 20 }), nil)
    Assert.equal(panel:pointer(1, 5, { time = 1.4, x = 5, y = 10 }), nil)
    Assert.equal(panel.index, 1)
    local copied
    panel:key(string.byte("C"), keys.mod_super, keys, { copy_text = function(_, text) copied = text; return true end })
    Assert.equal(copied, model.rows[1].text)
    Assert.equal(panel:key(keys.key_escape, 0, keys), "close")
    panel = Panel.new("view", (view("true", "")))
    panel:draw(state, {}, "OSX")
    Assert.equal(panel:key(keys.key_down, 0, keys), nil)
  end,
}
