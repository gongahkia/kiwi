local Assert = require("tests.assert")
local root = os.getenv("KIWI_ROOT") or "."
if root:sub(1, 1) ~= "/" then
  local pipe = assert(io.popen("pwd -P", "r"))
  local directory = assert(pipe:read("*l")); pipe:close()
  root = directory .. "/" .. root
end

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function temporary_directory()
  local handle = assert(io.popen("mktemp -d", "r"))
  local directory = assert(handle:read("*l"))
  assert(handle:close())
  return directory
end

local function execute(command)
  local pipe = assert(io.popen("(" .. command .. "); kiwi_exit=$?; printf '\\n__KIWI_EXIT_STATUS:%s' \"$kiwi_exit\"", "r"))
  local output = pipe:read("*a")
  pipe:close()
  local status = output:match("\n__KIWI_EXIT_STATUS:(%d+)$")
  assert(status ~= nil, "command did not report an exit status")
  return status == "0"
end

-- Like execute, but also returns a description of the exit status and
-- combined output, so a CI-only failure explains itself.
local function execute_explained(command)
  local pipe = assert(io.popen("(" .. command .. ") 2>&1; kiwi_exit=$?; printf '\\n__KIWI_EXIT_STATUS:%s' \"$kiwi_exit\"", "r"))
  local output = pipe:read("*a")
  pipe:close()
  local body, status = output:match("^(.-)\n__KIWI_EXIT_STATUS:(%d+)$")
  assert(status ~= nil, "command did not report an exit status")
  return status == "0", string.format("exit %s from %s\n%s", status, command, body)
end

return {
  kiwi_ssh_uploads_the_compiled_terminfo_then_starts_a_kiwi_remote_shell = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    local setup = "ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh") .. " && ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/scp")
    assert(execute(setup), "could not prepare SSH client stubs")

    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/scp") .. " PATH=" .. shell_quote(temporary) .. ":$PATH KIWI_SSH_TEST_LOG=" .. shell_quote(log) .. " KIWI_TERMINFO=" .. shell_quote(root .. "/src/tests/fixtures/terminfo") .. " " .. shell_quote(root .. "/script/kiwi-ssh") .. " -- user@example.test"
    local ok = execute(command)
    local handle = assert(io.open(log, "rb"))
    local calls = handle:read("*a")
    handle:close()
    os.remove(temporary .. "/ssh")
    os.remove(temporary .. "/scp")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)), "could not remove SSH test directory")

    Assert.truthy(ok)
    Assert.truthy(calls:find("ssh|user@example.test|mkdir -p \"$HOME/.cache/kiwi/terminfo/78\"", 1, true) ~= nil)
    Assert.truthy(calls:find("scp|" .. root .. "/src/tests/fixtures/terminfo/78/xterm-kiwi|user@example.test:.cache/kiwi/terminfo/78/xterm-kiwi", 1, true) ~= nil)
    Assert.truthy(calls:find("ssh|-tt|user@example.test|TERM=xterm-kiwi TERMINFO=\"$HOME/.cache/kiwi/terminfo\" COLORTERM=truecolor exec \"${SHELL:-/bin/sh}\" -l", 1, true) ~= nil)
  end,
  kiwi_ssh_preserves_an_alphabetic_terminfo_directory_name = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    local setup = "ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh") .. " && ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/scp")
    assert(execute(setup), "could not prepare SSH client stubs")

    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/scp") .. " PATH=" .. shell_quote(temporary) .. ":$PATH KIWI_SSH_TEST_LOG=" .. shell_quote(log) .. " KIWI_TERMINFO=" .. shell_quote(root .. "/src/tests/fixtures/terminfo-x") .. " " .. shell_quote(root .. "/script/kiwi-ssh") .. " -- user@example.test"
    local ok = execute(command)
    local handle = assert(io.open(log, "rb"))
    local calls = handle:read("*a")
    handle:close()
    os.remove(temporary .. "/ssh")
    os.remove(temporary .. "/scp")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)), "could not remove SSH test directory")

    Assert.truthy(ok)
    Assert.truthy(calls:find("ssh|user@example.test|mkdir -p \"$HOME/.cache/kiwi/terminfo/x\"", 1, true) ~= nil)
    Assert.truthy(calls:find("scp|" .. root .. "/src/tests/fixtures/terminfo-x/x/xterm-kiwi|user@example.test:.cache/kiwi/terminfo/x/xterm-kiwi", 1, true) ~= nil)
  end,
  kiwi_ssh_rejects_option_like_destinations_before_spawning_a_client = function()
    Assert.truthy(not execute("./script/kiwi-ssh -- -unsafe >/dev/null 2>&1"))
  end,
  kiwi_ssh_forwards_normalized_connection_options_to_setup_transfer_and_login = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    local setup = "ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh") .. " && ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/scp")
    assert(execute(setup), "could not prepare SSH client stubs")

    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/scp") .. " PATH=" .. shell_quote(temporary) .. ":$PATH KIWI_SSH_TEST_LOG=" .. shell_quote(log) .. " KIWI_TERMINFO=" .. shell_quote(root .. "/src/tests/fixtures/terminfo") .. " " .. shell_quote(root .. "/script/kiwi-ssh") .. " --ssh-option Port=2201 -- user@example.test"
    local ok = execute(command)
    local handle = assert(io.open(log, "rb"))
    local calls = handle:read("*a")
    handle:close()
    os.remove(temporary .. "/ssh")
    os.remove(temporary .. "/scp")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)), "could not remove SSH test directory")

    Assert.truthy(ok)
    Assert.truthy(calls:find("ssh|-o|Port=2201|user@example.test|mkdir -p \"$HOME/.cache/kiwi/terminfo/78\"", 1, true) ~= nil)
    Assert.truthy(calls:find("scp|-o|Port=2201|" .. root .. "/src/tests/fixtures/terminfo/78/xterm-kiwi|user@example.test:.cache/kiwi/terminfo/78/xterm-kiwi", 1, true) ~= nil)
    Assert.truthy(calls:find("ssh|-o|Port=2201|-tt|user@example.test|TERM=xterm-kiwi TERMINFO=\"$HOME/.cache/kiwi/terminfo\" COLORTERM=truecolor exec \"${SHELL:-/bin/sh}\" -l", 1, true) ~= nil)
  end,
  kiwi_ssh_rejects_ambiguous_binary_specific_connection_options = function()
    Assert.truthy(not execute("./script/kiwi-ssh --ssh-option -p -- user@example.test >/dev/null 2>&1"))
    Assert.truthy(not execute("./script/kiwi-ssh --ssh-option Port= -- user@example.test >/dev/null 2>&1"))
  end,
  kiwi_ssh_probe_verifies_the_uploaded_private_terminfo_entry = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    local setup = "ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh") .. " && ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/scp")
    assert(execute(setup), "could not prepare SSH client stubs")

    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/scp") .. " PATH=" .. shell_quote(temporary) .. ":$PATH KIWI_SSH_TEST_LOG=" .. shell_quote(log) .. " KIWI_TERMINFO=" .. shell_quote(root .. "/src/tests/fixtures/terminfo") .. " " .. shell_quote(root .. "/script/kiwi-ssh") .. " --probe -- user@example.test"
    local ok = execute(command)
    local handle = assert(io.open(log, "rb"))
    local calls = handle:read("*a")
    handle:close()
    os.remove(temporary .. "/ssh")
    os.remove(temporary .. "/scp")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)), "could not remove SSH test directory")

    Assert.truthy(ok)
    Assert.truthy(calls:find("ssh|-tt|user@example.test|TERM=xterm-kiwi TERMINFO=\"$HOME/.cache/kiwi/terminfo\" COLORTERM=truecolor; export TERM TERMINFO COLORTERM; infocmp -x xterm-kiwi >/dev/null && [ \"$(tput colors)\" = 256 ] && tput setrgbf 1 2 3 >/dev/null && printf \"%s\\n\" \"kiwi-ssh probe: terminfo=xterm-kiwi colors=256 truecolor=true\"", 1, true) ~= nil)
  end,
  kiwi_ssh_rejects_a_probe_without_the_private_terminfo_setup = function()
    Assert.truthy(not execute("./script/kiwi-ssh --no-terminfo --probe -- user@example.test >/dev/null 2>&1"))
  end,
  kiwi_ssh_attaches_to_named_remote_sessions_with_or_without_terminfo_setup = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    local setup = "ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh") .. " && ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/scp")
    assert(execute(setup), "could not prepare SSH client stubs")
    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SSH_TEST_LOG=" .. shell_quote(log)
      .. " KIWI_TERMINFO=" .. shell_quote(root .. "/src/tests/fixtures/terminfo")
    local script = shell_quote(root .. "/script/kiwi-ssh")
    local arguments = " --session project-2_dev -- user@example.test"
    local ok, message = xpcall(function()
      Assert.truthy(execute(command .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/scp") .. " " .. script .. arguments))
      Assert.truthy(execute(command .. " KIWI_SCP_BIN=" .. shell_quote(temporary .. "/missing-scp") .. " " .. script .. " --no-terminfo" .. arguments))
      local handle = assert(io.open(log, "rb"))
      local calls = handle:read("*a")
      handle:close()
      local remote = "unset TMUX; exec tmux -L kiwi new-session -A -s 'project-2_dev'"
      Assert.truthy(calls:find('TERM=xterm-kiwi TERMINFO="$HOME/.cache/kiwi/terminfo" COLORTERM=truecolor; export TERM TERMINFO COLORTERM; ' .. remote, 1, true))
      Assert.truthy(calls:find("ssh|-tt|user@example.test|" .. remote, 1, true))
    end, debug.traceback)
    os.remove(temporary .. "/ssh")
    os.remove(temporary .. "/scp")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)))
    assert(ok, message)
  end,
  kiwi_ssh_rejects_unsafe_or_conflicting_remote_session_arguments = function()
    for _, arguments in ipairs({ "--session", "--session '-name' -- host", "--session 'a;echo' -- host",
      "--session 'a.b' -- host", "--session 'á' -- host", "--session a --session b -- host",
      "--probe --session name -- host", "--session " .. string.rep("a", 65) .. " -- host" }) do
      Assert.truthy(not execute("./script/kiwi-ssh " .. arguments .. " >/dev/null 2>&1"))
    end
  end,
  kiwi_ssh_checks_the_tmux_server_generation_for_picker_attachments = function()
    local temporary = temporary_directory()
    local log = temporary .. "/calls"
    local stub = root .. "/src/tests/fixtures/ssh-client-stub.sh"
    assert(execute("ln -s " .. shell_quote(stub) .. " " .. shell_quote(temporary .. "/ssh")))
    -- --no-terminfo must work before `make terminfo` has built any entry.
    local command = "KIWI_SSH_BIN=" .. shell_quote(temporary .. "/ssh") .. " KIWI_SSH_TEST_LOG=" .. shell_quote(log)
      .. " KIWI_TERMINFO=" .. shell_quote(temporary .. "/no-terminfo")
      .. " " .. shell_quote(root .. "/script/kiwi-ssh") .. " --no-terminfo --attach-existing "
    local ok, message = xpcall(function()
      Assert.truthy(execute_explained(command .. "25:1700000000:2 -- user@example.test"))
      Assert.truthy(execute_explained(command .. "25:2 -- user@example.test"))
      for _, invalid in ipairs({ "25::2", "25:1700000000:2:3", "25:1234567890123:2", "25:a:2" }) do
        Assert.truthy(not execute(command .. invalid .. " -- user@example.test >/dev/null 2>&1"))
      end
      local handle = assert(io.open(log, "rb"))
      local calls = handle:read("*a")
      handle:close()
      Assert.truthy(calls:find("'#{&&:#{==:#{pid},25},#{==:#{start_time},1700000000}}'", 1, true))
      Assert.truthy(calls:find("'#{==:#{pid},25}'", 1, true))
      Assert.truthy(calls:find("attach-session -t '\\$2'", 1, true))
    end, debug.traceback)
    os.remove(temporary .. "/ssh")
    os.remove(log)
    assert(execute("rmdir " .. shell_quote(temporary)))
    assert(ok, message)
  end,
}
