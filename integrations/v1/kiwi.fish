# Kiwi shell integration v1 for fish.
# Source this only from an interactive shell configuration; it activates only
# when TERM=xterm-kiwi and KIWI_SHELL_INTEGRATION=1.

if not status is-interactive
    return
end
if test "$TERM" != xterm-kiwi; or test "$KIWI_SHELL_INTEGRATION" != 1
    return
end

# Fish 4.0 added built-in markers. Releases before 4.0.6 had no toggle.
status test-feature mark-prompt 2>/dev/null
set -l mark_prompt $status
if test $mark_prompt -eq 0; or begin
    test $mark_prompt -eq 2; and string match -qr '^[4-9][0-9]*\.' -- "$version"
end
    function kiwi_shell_integration_uninstall
        functions -e kiwi_shell_integration_uninstall
    end
    return
end

functions -q __kiwi_fish_prompt; and return

function __kiwi_fish_marker
    printf '\e]133;%s\a' $argv[1]
end

function __kiwi_fish_cwd
    if not string match -q '/*' -- "$PWD"
        return
    end
    if test (string length -- "$PWD") -gt 2048
        return
    end
    set -l path (string escape --style=url -- "$PWD")
    set -l host ""
    if set -q HOSTNAME; and string match -rq '^[A-Za-z0-9._-]+$' -- "$HOSTNAME"
        set host "$HOSTNAME"
    end
    set -l uri "file://$host$path"
    # URL encoding makes the path ASCII, so the URI character count is its byte count.
    if test (string length -- "$host") -gt 255; or test (string length -- "$uri") -gt 2048
        return
    end
    printf '\e]7;%s\a' "$uri"
end

function __kiwi_fish_prompt --on-event fish_prompt
    set -l exit_status $status
    __kiwi_fish_cwd
    __kiwi_fish_marker A
    return $exit_status
end

function __kiwi_fish_preexec --on-event fish_preexec
    set -l exit_status $status
    __kiwi_fish_marker B
    # name the command, so the terminal need not read it off the screen.
    if test -n "$argv[1]"; and test (string length -- "$argv[1]") -le 1024
        __kiwi_fish_marker "C;cmdline_url="(string escape --style=url -- "$argv[1]" | string collect)
    else
        __kiwi_fish_marker C
    end
    return $exit_status
end

function __kiwi_fish_postexec --on-event fish_postexec
    set -l exit_status $status
    __kiwi_fish_marker "D;$exit_status"
    return $exit_status
end

function kiwi_shell_integration_uninstall
    functions -e __kiwi_fish_marker __kiwi_fish_cwd __kiwi_fish_prompt __kiwi_fish_preexec __kiwi_fish_postexec kiwi_shell_integration_uninstall
end
