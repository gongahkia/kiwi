local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Log = require("kiwi.session.command_log")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Status = require("kiwi.terminal.command_status")

local function with_folder(run)
  local path = os.tmpname(); os.remove(path); assert(os.execute("/bin/mkdir -p '" .. path .. "'") == 0)
  local ok, reason = xpcall(run, debug.traceback, path)
  os.execute("/bin/rm -rf '" .. path .. "'")
  if not ok then error(reason, 0) end
end
local function read(path) local file = io.open(path, "rb"); if not file then return nil end; local text = file:read("*a"); file:close(); return text end
local function output(command) local pipe = assert(io.popen(command)); local text = pipe:read("*a"); pipe:close(); return text end
local function names(entries) local found = {}; for index, entry in ipairs(entries) do found[index] = entry.command end; return table.concat(found, "|") end
local function add(log, command, more)
  local entry = { command = command, directory = "/work", seconds = 1, status = 0 }
  for key, value in pairs(more or {}) do entry[key] = value end
  return log:add(entry)
end

return {
  command_log_is_kept_only_until_kiwi_quits_by_default = function()
    local config = Config.parse("", "test")
    Assert.equal(config.command_history, "session"); Assert.equal(config.command_history_days, 90)
    Assert.equal(config.palette_recent_commands, 8); Assert.equal(config.palette_show.projects, true)
    config = Config.parse("command-history = saved\ncommand-history-days = 0\npalette-show = settings , tabs\npalette-recent-commands = 0", "test")
    Assert.equal(config.command_history, "saved"); Assert.equal(config.palette_show.projects, false); Assert.equal(config.palette_show.tabs, true)
    for _, text in ipairs({ "command-history = yes", "palette-show = everything", "palette-recent-commands = 51" }) do Assert.equal(pcall(Config.parse, text, "test"), false, text) end
    with_folder(function(folder)
      local log = Log.new({ path = folder .. "/history" })
      log:configure("session", 90)
      Assert.truthy(add(log, "make")); Assert.equal(names(log:list()), "make")
      Assert.equal(output("/bin/ls -A '" .. folder .. "'"), "", "nothing is written")
      log:configure("off", 90)
      Assert.equal(#log:list(), 0); Assert.equal(add(log, "make"), false)
    end)
  end,

  command_log_leaves_out_secrets_and_commands_after_a_space = function()
    local log = Log.new({ path = "/nonexistent/history" })
    Assert.equal(add(log, " ls"), false); Assert.equal(add(log, "\tls"), false)
    for _, command in ipairs({ "export GITHUB_TOKEN=abc", "API_KEY='x' ./run", "deploy --token abc", "deploy --password=hunter2", "vault login -token abc", "curl -H 'Authorization: Bearer abc' x",
        "curl -u me:hunter2 https://x", "git clone https://me:hunter2@github.com/a/b", "mysql -u root -phunter2", "sshpass -p hunter2 ssh x", "echo hunter2 | sudo -S ls",
        "echo hunter2 | docker login --password-stdin", "gh auth login ghp_abcdefghijkl", "aws configure set x AKIAABCDEFGHIJKLMNOP", "x sk-ant-REDACTED", "PGPASSWORD=x psql",
        'curl -d \'{"password": "hunter2"}\' x', "x Zx81abcdEFGHijklMNOP4567qrstUVWX", "export MY_SECRET=\"abc\"", "openssl x -passphrase abc", "redis://default:abc@host" }) do
      Assert.truthy(Log.secret(command), command)
    end
    for _, command in ipairs({ "ls -la", "git log --oneline -5", "kubectl get secret web", "curl https://x.dev:8080/a", "deploy --token $TOKEN", 'docker login --password "$PW"', "API_KEY=$(pass show x) ./run",
        "git show 748ac3610f2b4c5d6e7f8a9b0c1d2e3f4a5b6c7d", "vim token.lua", "cat password.txt", "ssh git@github.com", "make test KIWI_PTY_TESTS=paste", "curl -u me https://x", "deploy --token-file x",
        "mysql -u root -p", "tokenize --help", "cd /Users/me/Library/Application\\ Support/2026", "bypass=1 make" }) do
      Assert.equal(Log.secret(command), false, command)
    end
  end,

  command_log_saves_privately_and_reads_back_what_it_wrote = function()
    with_folder(function(folder)
      local path, now = folder .. "/a/b/history", 1000000000
      local function new() local log = Log.new({ path = path, now = function() return now end }); log:configure("saved", 90); return log end
      local log = new()
      add(log, "printf 'a\\tb'\n\techo two", { directory = "/w\tx\\n", seconds = 2.5, status = 3 })
      add(log, "vim x", { full_screen = true, status = false })
      Assert.equal(output("/usr/bin/stat -f '%Lp' '" .. path .. "' '" .. folder .. "/a/b'"), "600\n700\n")
      local other = new()
      Assert.equal(#other:list(), 2)
      local first, second = other:list()[1], other:list()[2]
      Assert.equal(first.command, "printf 'a\\tb'\n\techo two"); Assert.equal(first.directory, "/w\tx\\n")
      Assert.equal(first.seconds, 2.5); Assert.equal(first.status, 3); Assert.equal(first.at, now - 3)
      Assert.equal(second.status, nil); Assert.equal(second.full_screen, true)
      add(other, "from another Kiwi"); add(log, "here")
      Assert.equal(names(new():list()), "printf 'a\\tb'\n\techo two|vim x|from another Kiwi|here")
      now = now + 91 * 86400
      add(log, "later")
      Assert.equal(names(new():list()), "later", "old commands go")
      Assert.equal(select(2, read(path):gsub("\n", "")), 2, "from the file too")
      Assert.truthy(log:clear()); Assert.equal(#log:list(), 0); Assert.equal(read(path), nil)
      add(log, "again"); Assert.equal(names(new():list()), "again")
    end)
  end,

  command_log_turned_on_keeps_this_launch_and_turned_off_leaves_the_file = function()
    with_folder(function(folder)
      local path = folder .. "/history"
      local log = Log.new({ path = path })
      add(log, "before"); log:configure("saved", 90)
      Assert.equal(names(log:list()), "before"); Assert.truthy(read(path):find("before", 1, true))
      log:configure("session", 90); add(log, "private")
      Assert.equal(read(path):find("private", 1, true), nil); Assert.truthy(log:saved())
      log:configure("off", 90); Assert.truthy(log:clear()); Assert.equal(log:saved(), false)
    end)
  end,

  command_log_is_bounded_and_leaves_a_damaged_file_alone = function()
    with_folder(function(folder)
      local path, maximum, slack = folder .. "/history", Log.maximum_entries, Log.slack
      Log.maximum_entries, Log.slack = 20, 5
      local ok, reason = pcall(function()
        local log = Log.new({ path = path }); log:configure("saved", 0)
        for index = 1, 60 do add(log, "run " .. index) end
        Assert.truthy(#log:list() <= 25); Assert.equal(log:list()[#log:list()].command, "run 60")
        Assert.truthy(select(2, read(path):gsub("\n", "")) <= 26)
      end)
      Log.maximum_entries, Log.slack = maximum, slack
      assert(ok, reason)
      local file = assert(io.open(path, "wb")); file:write("something else\n"); file:close()
      local log = Log.new({ path = path }); log:configure("saved", 90)
      local stderr = io.stderr; io.stderr = { write = function() end }
      local added = pcall(add, log, "ls")
      io.stderr = stderr
      Assert.truthy(added); Assert.equal(read(path), "something else\n"); Assert.truthy(log.problem)
      Assert.equal(names(log:list()), "ls"); Assert.truthy(log:clear()); add(log, "pwd"); Assert.truthy(read(path):find("pwd", 1, true))
    end)
  end,

  command_log_recent_commands_are_different_and_newest_first = function()
    local log = Log.new({ path = "/nonexistent/history" })
    for _, command in ipairs({ "a", "b", "a", "c", "b" }) do add(log, command) end
    Assert.equal(names(log:recent(2)), "b|c"); Assert.equal(log:recent(2)[1].count, 2)
    Assert.equal(names(log:recent(9, function(entry) return entry.command ~= "b" end)), "c|a")
  end,

  command_log_hears_of_each_finished_command_once = function()
    local now, log = 10, Log.new({ path = "/nonexistent/history" })
    local state, history = State.new(80, 5, { command_regions = { clock = function() return now end } }), Status.new_history()
    local parser = Parser.new(state)
    local function feed(text) parser:feed(text); Status.observe(state, history, function(region) log:observe(region, state) end) end
    feed("\27]7;file://localhost/work%20here\a\27]133;A\a$ \27]133;B\amake\r\n\27]133;C;cmdline_url=make%20test\a")
    Assert.equal(#log:list(), 0)
    now = 14; feed("out\r\n\27]133;D;2\a\27]133;A\a$ \27]133;B\a")
    feed("\27]133;C;cmdline_url=%20secret\a\27]133;D;0\a\27]133;A\a$ \27]133;B\a")
    feed("seen on screen only\r\n\27]133;C\a\27]133;D;0\a")
    Assert.equal(names(log:list()), "make test")
    local entry = log:list()[1]
    Assert.equal(entry.seconds, 4); Assert.equal(entry.status, 2); Assert.equal(entry.directory, "/work here")
  end,

  command_log_keeps_a_file_it_cannot_read_and_remakes_a_deleted_folder = function()
    with_folder(function(folder)
      local path = folder .. "/state/history"
      local function saved() local log = Log.new({ path = path, now = function() return 100 end }); log:configure("saved", 0); return log end
      local log, stderr = saved(), io.stderr
      add(log, "first")
      os.execute("/bin/rm -rf '" .. folder .. "/state'")
      add(log, "second")
      Assert.equal(names(saved():list()), "second")
      os.execute("/bin/chmod 000 '" .. path .. "'")
      io.stderr = { write = function() end }
      local blind = saved()
      local ok, reason = pcall(function()
        add(blind, "third")
        Assert.equal(names(blind:list()), "third"); Assert.equal(blind.problem, "the command history cannot be read")
      end)
      io.stderr = stderr
      os.execute("/bin/chmod 600 '" .. path .. "'")
      assert(ok, reason)
      Assert.equal(names(saved():list()), "second")
    end)
  end,
}
