local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local function shell_available(name)
  local pipe = assert(io.popen("command -v " .. name .. " 2>/dev/null", "r"))
  local path = pipe:read("*a")
  pipe:close()
  return #path > 0
end

local available = {}
for _, shell in ipairs({ "bash", "zsh", "fish", "nu" }) do
  available[shell] = shell_available(shell)
  if not available[shell] then io.stdout:write("SKIP shell integration: ", shell, " is not installed\n") end
end
for shell in (os.getenv("KIWI_REQUIRE_SHELLS") or ""):gmatch("[^,]+") do
  assert(available[shell], "required shell is unavailable: " .. shell)
end
local has_nushell = available.nu

local scripts = {
  bash = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 HOSTNAME=host.example bash --noprofile --norc -ic 'source integrations/v1/kiwi.bash; PWD=\"/tmp/kiwi work\"; __kiwi_bash_prompt; printf prompt; __kiwi_bash_marker B; __kiwi_bash_marker C; printf run; __kiwi_bash_prompt; [[ -n $PS0 ]]'",
  zsh = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 HOSTNAME=host.example zsh -dfic 'source integrations/v1/kiwi.zsh; PWD=\"/tmp/kiwi work\"; __kiwi_zsh_precmd; printf prompt; __kiwi_zsh_preexec; printf run; __kiwi_zsh_precmd'",
  fish = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 HOSTNAME=host.example fish_features=no-mark-prompt fish --no-config -ic 'source integrations/v1/kiwi.fish; cd /tmp; emit fish_prompt; printf prompt; emit fish_preexec; printf run; emit fish_postexec; emit fish_prompt'",
}
if has_nushell then
  scripts.nu = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 HOSTNAME=host.example nu --no-config-file -i -c '$env.config.shell_integration.osc133 = false; source integrations/v1/kiwi.nu; cd /tmp; __kiwi_nu_prompt; print -n prompt; __kiwi_nu_preexec; print -n run; $env.LAST_EXIT_CODE = 0; __kiwi_nu_prompt'"
end

local disabled = {
  "TERM=xterm KIWI_SHELL_INTEGRATION=1 bash --noprofile --norc -ic 'source integrations/v1/kiwi.bash; true'",
  "TERM=xterm KIWI_SHELL_INTEGRATION=1 zsh -dfic 'source integrations/v1/kiwi.zsh; true'",
  "TERM=xterm KIWI_SHELL_INTEGRATION=1 fish --no-config -ic 'source integrations/v1/kiwi.fish; true'",
}
if has_nushell then disabled[#disabled + 1] = "TERM=xterm KIWI_SHELL_INTEGRATION=1 nu --no-config-file -i -c 'source integrations/v1/kiwi.nu'" end

local uninstall = {
  "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 bash --noprofile --norc -ic 'source integrations/v1/kiwi.bash; kiwi_shell_integration_uninstall; [[ -z ${PROMPT_COMMAND-} && -z ${PS0-} ]]'",
  "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 zsh -dfic 'source integrations/v1/kiwi.zsh; kiwi_shell_integration_uninstall; (( ! $+functions[__kiwi_zsh_precmd] ))'",
  "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 fish_features=no-mark-prompt fish --no-config -ic 'source integrations/v1/kiwi.fish; kiwi_shell_integration_uninstall; not functions -q __kiwi_fish_prompt'",
}
if has_nushell then uninstall[#uninstall + 1] = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 nu --no-config-file -i -c '$env.config.shell_integration.osc133 = false; source integrations/v1/kiwi.nu; kiwi_shell_integration_uninstall; if ($env.__kiwi_nu_active? | default false) { error make {msg: \"integration still active\"} }'" end

local function capture(command)
  local pipe = assert(io.popen("(" .. command .. ") 2>/dev/null; printf '\\nKIWI_TEST_EXIT=%s' \"$?\"", "r"))
  local output = pipe:read("*a")
  pipe:close()
  local status = output:match("\nKIWI_TEST_EXIT=(%d+)$")
  assert(status == "0", "shell integration command failed with status " .. tostring(status))
  return (output:gsub("\nKIWI_TEST_EXIT=%d+$", ""))
end

local function assert_capture(output, expected_path)
  Assert.truthy(output:find("\27]7;file://host.example" .. expected_path .. "\7", 1, true) ~= nil)
  local state = State.new(32, 2)
  Parser.new(state):feed(output)
  local shell = state.shell:view()
  Assert.equal(shell.current_directory.uri, "file://host.example" .. expected_path)
  Assert.equal(#shell.events, 7)
  Assert.equal(shell.events[2].kind, "prompt")
  Assert.equal(shell.events[3].kind, "command_start")
  Assert.equal(shell.events[4].kind, "command_executed")
  Assert.equal(shell.events[5].exit_status, 0)
  local regions = state.command_regions:view()
  Assert.equal(regions.regions[1].state, "completed")
  Assert.equal(regions.regions[2].state, "prompt")
end

local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function capture_bash(script)
  return capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 bash --noprofile --norc -ic " .. quote(script))
end

return {
  shell_integration_zsh_and_fish_report_the_command_line = function()
    local setups = {
      zsh = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 LC_ALL=en_US.UTF-8 zsh -dfic %s",
      fish = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 fish_features=no-mark-prompt fish --no-config -ic %s",
    }
    local line = 'echo "日本"; true | cat -- 100%'
    for shell, setup in pairs(setups) do
      if available[shell] then
        local state = State.new(32, 2)
        Parser.new(state):feed(capture(setup:format(quote("source integrations/v1/kiwi." .. shell .. "; __kiwi_" .. shell .. "_preexec " .. quote(line)))))
        Assert.equal(state:command_text(state.command_regions.open), line)
      end
    end
  end,

  shell_integration_bash_restores_scalar_array_empty_unset_and_exported_prompts = function()
    if not available.bash then return end
    for _, setup in ipairs({
      "unset PROMPT_COMMAND PS0",
      "unset PROMPT_COMMAND; declare PROMPT_COMMAND; unset PS0",
      "unset PROMPT_COMMAND; export PROMPT_COMMAND; unset PS0",
      "unset PROMPT_COMMAND; PROMPT_COMMAND=; PS0=",
      "unset PROMPT_COMMAND; PROMPT_COMMAND=\"printf 'original:%s' \\\"\\$?\\\"\"; PS0='original preexec'",
      "unset PROMPT_COMMAND; PROMPT_COMMAND=(); PS0=",
      "unset PROMPT_COMMAND; PROMPT_COMMAND[2]='printf first'; PROMPT_COMMAND[9]='printf second'; PS0='preexec'",
      "unset PROMPT_COMMAND; export PROMPT_COMMAND='printf exported'; PS0=",
      "unset PROMPT_COMMAND; PROMPT_COMMAND=('printf first' 'printf second'); export PROMPT_COMMAND; PS0=",
      "unset PROMPT_COMMAND; PROMPT_COMMAND=('printf \"%s\" \"literal \\$(exit 91)\"' 'printf \"quoted\\ntext\"'); PS0=",
    }) do
      capture_bash(setup .. "; " .. [=[
        before=$(declare -p PROMPT_COMMAND 2>/dev/null) || before=
        preexec=$(declare -p PS0 2>/dev/null) || preexec=
        source integrations/v1/kiwi.bash
        [[ $__kiwi_bash_active == 1 ]] || exit 10
        installed=$(declare -p PROMPT_COMMAND)
        source integrations/v1/kiwi.bash
        [[ $(declare -p PROMPT_COMMAND) == "$installed" ]] || exit 11
        kiwi_shell_integration_uninstall
        after=$(declare -p PROMPT_COMMAND 2>/dev/null) || after=
        postexec=$(declare -p PS0 2>/dev/null) || postexec=
        [[ $before == "$after" && $preexec == "$postexec" ]] || exit 12
        [[ -z ${__kiwi_bash_active+x} && -z $(type -t __kiwi_bash_prompt) ]] || exit 13
        source integrations/v1/kiwi.bash
        [[ $__kiwi_bash_active == 1 ]] || exit 14
        kiwi_shell_integration_uninstall
      ]=])
    end
  end,

  shell_integration_bash_restores_a_declared_unassigned_array_without_running_a_command = function()
    if not available.bash then return end
    capture_bash([=[
      unset PROMPT_COMMAND
      declare -a PROMPT_COMMAND
      source integrations/v1/kiwi.bash
      kiwi_shell_integration_uninstall
      [[ $(declare -p PROMPT_COMMAND) == 'declare -a '* && ${#PROMPT_COMMAND[@]} == 0 && -z ${PROMPT_COMMAND+x} ]]
    ]=])
  end,

  shell_integration_bash_preserves_array_hook_order_and_failed_command_status = function()
    if not available.bash then return end
    local commands = [=[
      printf 'bash-version:%s.%s|' "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}"
      PROMPT_COMMAND=('printf "first:%s|" "$?"' 'printf "second|"')
      source integrations/v1/kiwi.bash
    ]=]
    local output = capture("printf '%s\\n' " .. quote(commands) .. " false 'exit 0' | TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 bash --noprofile --norc -i")
    local major, minor = output:match("bash%-version:(%d+)%.(%d+)|")
    major, minor = assert(tonumber(major)), assert(tonumber(minor))
    local native_array = major > 5 or (major == 5 and minor >= 1)
    local last_hook = native_array and "second|" or ""
    Assert.truthy(output:find("\27]133;A\7first:0|" .. last_hook, 1, true) ~= nil)
    Assert.truthy(output:find("\27]133;D;1\7", 1, true) ~= nil)
    Assert.truthy(output:find("\27]133;A\7first:1|" .. last_hook, 1, true) ~= nil)
    if not native_array then Assert.equal(output:find("second|", 1, true), nil) end
  end,

  shell_integration_bash_leaves_readonly_prompt_commands_untouched = function()
    if not available.bash then return end
    capture_bash([=[
      unset PROMPT_COMMAND
      readonly PROMPT_COMMAND='printf original'
      before=$(declare -p PROMPT_COMMAND)
      source integrations/v1/kiwi.bash
      [[ $(declare -p PROMPT_COMMAND) == "$before" && -z ${__kiwi_bash_active+x} ]]
    ]=])
  end,

  shell_integration_scripts_emit_the_documented_bounded_event_shape = function()
    if available.bash then assert_capture(capture(scripts.bash), "/tmp/kiwi%20work") end
    if available.zsh then assert_capture(capture(scripts.zsh), "/tmp/kiwi%20work") end
    if available.fish then assert_capture(capture(scripts.fish), "/tmp") end
    if has_nushell then assert_capture(capture(scripts.nu), "/tmp") end
  end,

  shell_integration_scripts_report_the_command_line_percent_encoded = function()
    local command = 'echo "a b; é%"\nls'
    local function check(shell, output, expected)
      local state = State.new(60, 4)
      Parser.new(state):feed(output)
      local region = assert(state.command_regions.open, shell)
      Assert.equal(region.state, "output")
      Assert.equal(region.command_text, expected)
    end
    local prefix = "TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 "
    for _, case in ipairs({ { command, command }, { ("x"):rep(1024), ("x"):rep(1024) }, { ("x"):rep(2049), nil }, { "", nil } }) do
      if available.zsh then
        check("zsh", capture(prefix .. "zsh -dfic " .. quote("source integrations/v1/kiwi.zsh; __kiwi_zsh_precmd; __kiwi_zsh_preexec " .. quote(case[1]))), case[2])
      end
      if available.fish then
        check("fish", capture(prefix .. "fish_features=no-mark-prompt fish --no-config -ic "
          .. quote("source integrations/v1/kiwi.fish; emit fish_prompt; emit fish_preexec " .. quote(case[1]))), case[2])
      end
    end
  end,

  shell_integration_scripts_are_silent_outside_kiwi = function()
    for index, command in ipairs(disabled) do if available[({ "bash", "zsh", "fish", "nu" })[index]] then Assert.equal(capture(command), "") end end
  end,

  shell_integration_scripts_are_reversible_and_preserve_bash_prompt_status = function()
    for index, command in ipairs(uninstall) do if available[({ "bash", "zsh", "fish", "nu" })[index]] then capture(command) end end
    local output = capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 bash --noprofile --norc -ic 'PROMPT_COMMAND=\"printf original:\\$?\"; source integrations/v1/kiwi.bash; false; eval \"$PROMPT_COMMAND\"'")
    Assert.truthy(output:find("original:1", 1, true) ~= nil)
  end,

  shell_integration_launchers_source_the_supported_initial_shells = function()
    if available.bash then
    local bash = capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 KIWI_SHELL_INTEGRATION_SCRIPT=integrations/v1/kiwi.bash KIWI_SHELL_INTEGRATION_ORIGINAL_BASHRC=/dev/null bash --noprofile --rcfile integrations/v1/inject/kiwi.bashrc -ic '__kiwi_bash_prompt'")
    Assert.truthy(bash:find("\27]133;A\7", 1, true) ~= nil)
    end

    if available.zsh then
    local zsh = capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 KIWI_SHELL_INTEGRATION_SCRIPT=integrations/v1/kiwi.zsh KIWI_SHELL_INTEGRATION_ORIGINAL_ZDOTDIR=/dev/null KIWI_SHELL_INTEGRATION_INJECT_DIR=integrations/v1/inject/zsh ZDOTDIR=integrations/v1/inject/zsh zsh -i -c 'unset HISTFILE; __kiwi_zsh_precmd'")
    Assert.truthy(zsh:find("\27]133;A\7", 1, true) ~= nil)
    end

    if available.fish then
    local fish = capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 KIWI_SHELL_INTEGRATION_SCRIPT=integrations/v1/kiwi.fish fish_features=no-mark-prompt fish --no-config --init-command 'source $KIWI_SHELL_INTEGRATION_SCRIPT' -ic 'emit fish_prompt'")
    Assert.truthy(fish:find("\27]133;A\7", 1, true) ~= nil)
    end

    if has_nushell then
      local nu = capture("TERM=xterm-kiwi KIWI_SHELL_INTEGRATION=1 nu --no-config-file -i -c '$env.config.shell_integration.osc133 = false; source integrations/v1/kiwi.nu; __kiwi_nu_prompt'")
      Assert.truthy(nu:find("\27]133;A\7", 1, true) ~= nil)
    end
  end,
}
