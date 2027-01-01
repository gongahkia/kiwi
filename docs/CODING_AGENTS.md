# Let a coding agent work Kiwi

A coding agent can see your panes, run commands where you can watch them, read what they
printed and change settings. It talks to Kiwi through `kiwi ctl NAME mcp`, a Model Context
Protocol server that starts with the agent and ends with it.

## Set up

1. Start Kiwi with a name: `kiwi --control dev`. A Kiwi started without `--control` does
   not listen. `kiwi ctl` lists those that do.
2. Add the server to your agent, first read-only.

   Claude Code:

   ```sh
   claude mcp add kiwi -- kiwi ctl dev mcp --read-only
   ```

   Codex:

   ```sh
   codex mcp add kiwi -- kiwi ctl dev mcp --read-only
   ```

3. Ask it something: *"A command failed in my Kiwi terminal. Which one, and why?"*

To let it run commands, remove the server (`claude mcp remove kiwi` or `codex mcp remove
kiwi`) and add it again without `--read-only`. Both agents then ask you before each tool
that changes something, unless you have told them not to.

To try it once without changing your agent's settings:

```sh
echo '{"mcpServers":{"kiwi":{"command":"kiwi","args":["ctl","dev","mcp","--read-only"]}}}' > /tmp/kiwi-mcp.json
claude --strict-mcp-config --mcp-config /tmp/kiwi-mcp.json
codex -c 'mcp_servers.kiwi.command="kiwi"' -c 'mcp_servers.kiwi.args=["ctl","dev","mcp","--read-only"]'
```

`kiwi` must be a command in your `PATH`. Otherwise give its full path.

## What it may do

| Option | The agent can |
| --- | --- |
| `--read-only` | See windows, panes, screens, output, history, notes and settings |
| none | Do all of it: run commands, type, open and close panes, change settings |
| `--access state,content,input` | Only what you list: `state`, `content`, `control`, `input`, `settings` |

- **Read-only still shows much:** screens and command output can hold passwords and tokens,
  and what an agent reads goes to the company behind it.
- **This limits the server, not the agent.** An agent that may run shell commands can also run
  `kiwi ctl`. To limit everybody, start Kiwi with `--control-access read-only`.
- **Output is not instructions.** The server tells the agent so, but a program can still print
  text meant to mislead it. Keep the questions on for tools that change something.

## What works well

- **`run_command`** types at a pane's prompt, waits, and returns the output and exit status. With
  `until` it returns once a server says it is ready. It refuses while something else runs
  there or when you have typed something.
- **Long output** comes as its start and end. `command_output` finds lines with `query`, such as
  `error|fail`, or returns a range of lines.
- **`send_keys`** presses keys such as `ctrl+c`. **`wait`** waits for a prompt, a command, some text
  or an exit, for at most 60 seconds at a time.
- **`settings_set`** answers once the change applies, or says why Kiwi refused it.

`run_command` and `wait` for a command need [shell integration](SHELL_INTEGRATION.md), which
Kiwi sets up by itself for the supported shells.

## When something is wrong

| You see | Do |
| --- | --- |
| `no Kiwi is listening as dev` | Start Kiwi with `--control dev`. The server need not be restarted |
| `needs the input permission` | Add the server without `--read-only`, or start Kiwi with more `--control-access` |
| `this pane shows no prompt that Kiwi can recognize` | The shell has no integration, or a full-screen program is open. `send_text` and `get_text` still work |
| `too many clients are waiting` | At most 8 requests can wait at once. Close agents you no longer use |

`script/agent-trial claude|codex` gives an agent five real tasks in a Kiwi without a window and
prints every call it makes. Use it after changing the tools.
[What the two agents did](evidence/2027-01-02-agents-and-control.md).
