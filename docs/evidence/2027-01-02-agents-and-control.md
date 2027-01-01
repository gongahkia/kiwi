# Coding agents, the control socket and scripts, 2027-01-02

## Two real agents

Claude Code 2.1.353 and codex-cli 0.180.0, both in print mode, each with only Kiwi's MCP server, in
a throwaway folder and a Kiwi without a window (`script/agent-trial`). Codex kept its own
read-only sandbox with its shell tool off. One run per task, so times are only a rough guide.
Every task succeeded before and after.

| Task | Claude Code before | after | Codex before | after |
| --- | --- | --- | --- | --- |
| Which command failed, and why (read-only) | 7 s, 3 calls | 7 s, 3 calls | 18 s, 3 calls | 15 s, 3 calls |
| Find settings (read-only) | 6 s, 1 call, 22 KB | 9 s, 4 calls, 0.7 KB | 21 s, 4 calls, 67 KB | 21 s, 5 calls, 8 KB |
| Run a command, read 400 lines | 95 s, 16 calls, 2 refused | 18 s, 5 calls | 28 s, 6 calls, 59 KB | 18 s, 2 calls, 30 KB |
| Change a setting and put it back | 15 s, 8 calls | 11 s, 5 calls | 18 s, 11 calls, 45 KB | 20 s, 7 calls, 1 KB |
| A server and a client in two panes | 107 s, 32 calls, 4 refused | 19 s, 8 calls | 44 s, 35 calls, 1 refused | 20 s, 8 calls |

What made them stumble, and the change:

| Stumble | Change |
| --- | --- |
| A Return at the end of `send_text` did not run the command, because text arrives as a paste. Claude tried several spellings of it | `run_command`; `enter` in `send_text` |
| Claude's control characters were lost before they reached Kiwi, so it could not press Control-C and used `pkill` | `send_keys` with names |
| `wait` for a text found the old text on the screen | `until` in `run_command` looks at new output only |
| A setting change needed the event list to confirm | `settings_set` answers when it applies |
| 22 KB of settings and 29 KB of output per call; Codex cuts long replies and read them again | `query`, `brief`, line ranges, and output shortened to its start and end |
| A timeout did not say what the shell was doing | It names the running command, or says that none runs |

After these runs `query` learned to look for several words (`error|fail`), because Claude looked for
`not ok`, found nothing and then read everything.

## Broken, huge, slow and abandoned requests

`make test-control-api` now also runs `src/tests/fixtures/control_abuse_transport.py`. It found these, all fixed:

| Found | Effect before |
| --- | --- |
| A request that was only a number or a text | Kiwi ended, with every pane |
| An error that quoted invalid UTF-8 | The reply was not valid JSON |
| A client that left while it waited | Kept one of 8 waiting places for up to a minute |
| More than 16 clients at once | Dropped without an answer. They now wait their turn |
| A line without an end to the MCP server | Was kept in memory whole |
| MCP messages in an array, or with an unusable `id` | No answer, or a wrong one |

Each permission was given alone to a Kiwi and every action tried: only its own were allowed.

## Not checked

- No window was opened. AppKit and the window controller are stand-ins, as in
  [the earlier note](2027-01-01-programmable.md).
- Neither agent was used in its interactive form, and neither was added with `mcp add`.
- A hostile program printing instructions at an agent was not tried.
