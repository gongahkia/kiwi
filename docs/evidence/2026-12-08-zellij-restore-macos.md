# Zellij saved-layout restore on Intel macOS

Host: MacBookPro15,2, Intel Core i5-8279U, macOS 15.8.3 (24H241), Zellij
0.45.1 (Homebrew), LuaJIT. Every run used a private `HOME`, socket
directory, cache and configuration. No graphical session was used.

## Result

Kiwi restores a saved two-pane Zellij layout through
`kiwi --session-backend zellij --restore-session NAME`. The real PTY test
starts a session, detaches and reattaches to the same shell, then adds a
`Recovery fixture` command pane and saves the session. It kills the server and
restores the layout through Kiwi's normal launch arguments. Zellij then lists
both terminal panes. Neither the default shell nor the fixture command starts
again because both remain suspended. The focused test passed 12 of 12
consecutive runs:

```sh
make native terminfo
LUA_PATH='src/?.lua;src/?/init.lua;;' KIWI_ROOT="$PWD" \
  KIWI_PTY_TESTS=zellij luajit src/kiwi/test_pty.lua
```

## Cause of the earlier single-shell restore

Kiwi's restore path was correct. The earlier result came from the test
fixture, which passed its Zellij configuration through `ZELLIJ_CONFIG_FILE`.
Zellij 0.45.1 ignores session layouts when the configuration comes from an
explicit path through `ZELLIJ_CONFIG_FILE` or `--config`. This also
applies to resurrection, and the session falls back to one default pane. A
configuration found through `ZELLIJ_CONFIG_DIR` or the normal user
location restores the saved layout. Each case ran in an isolated directory
using direct `zellij` commands without Kiwi:

| Configuration source | Restored terminal panes |
| --- | ---: |
| None | 2 of 2 |
| `~/.config/zellij/config.kdl` | 2 of 2 |
| `ZELLIJ_CONFIG_DIR` | 2 of 2, three runs, also with Kiwi's exact argv |
| `ZELLIJ_CONFIG_FILE` containing only `show_startup_tips false` | 1 of 2 |
| `ZELLIJ_CONFIG_FILE` that is empty | 1 of 2 |
| `--config FILE` | 1 of 2 |
| `ZELLIJ_CONFIG_FILE`, then `--new-session-with-layout` of the saved file | 1 of 2 |

Smallest reproduction, with the environment isolated as above:

```sh
printf 'show_startup_tips false\n' > "$HOME/config.kdl"
export ZELLIJ_CONFIG_FILE="$HOME/config.kdl"
printf 'layout {\n    pane\n    pane\n}\n' > two.kdl
zellij --new-session-with-layout two.kdl --session repro   # in a terminal
zellij --session repro action list-panes                   # one terminal pane
```

Without `ZELLIJ_CONFIG_FILE`, the same commands list two terminal panes.

## Second Zellij issue found while testing

When the test polled `zellij --session NAME action list-panes` while the
resurrected server was still initializing, the server sometimes panicked at
`zellij-server/src/lib.rs:1462` (`Option::unwrap()` on `None`). That code
removes a client before the session data exists. The panic left a session
with one pane, so the restore appeared to fail intermittently. The test now
waits for Kiwi's terminal to show the restored `Recovery fixture` frame before
sending any CLI query. It also polls `dump-layout` instead of assuming that
the first reply after `new-pane` contains the new command.

Neither issue requires a Kiwi product change. Users who choose a config with
`ZELLIJ_CONFIG_FILE` or `--config` should expect Zellij 0.45.1 to ignore
layouts. Upstream may have already fixed the issue in a later release, since
the Linux run on Zellij 0.46.1 restored layouts. That was not verified here.
