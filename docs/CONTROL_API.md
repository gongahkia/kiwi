# Control API reference

Written by `script/control-api-docs` from `src/kiwi/app/control_schema.lua`; do not edit.
[The User Guide](USER_GUIDE.md#local-workspace-automation) explains how to turn it on and use it.

## Permissions

| Permission | Lets a client |
| --- | --- |
| `state` | Read windows, tabs, titles, folders, settings and events. |
| `content` | Read screens, history, commands, notes and what waits for the user. |
| `control` | Open, close, arrange and show things, and send notifications. |
| `input` | Type into a shell, answer a program, or start commands. |
| `settings` | Change the configuration file. |

## Error codes

| Code | Meaning |
| --- | --- |
| `invalid-request` | The request does not match the schema. |
| `unknown-action` | There is no such action. |
| `unsupported-version` | The protocol version is another. |
| `not-found` | The window, tab, pane, setting or other thing does not exist. |
| `denied` | This Kiwi was started without the permission. |
| `unavailable` | This build, window or configuration cannot do it. |
| `refused` | It exists, but could not be done now. |
| `timeout` | `wait` ended without what it waited for. |
| `too-large` | The reply would be over the size limit. |
| `busy` | Too many clients are waiting. |
| `internal` | Kiwi failed; its error output says more. |

## Actions

### With `state`

#### `describe`

Describe this API: every action and event, or one of them as JSON Schema.

- `name` (string): An action or event name. Omit to list everything.

Returns Without name: `version`, `actions` (name, permission and summary), `events` (name and summary), `permissions` and `errors` (the codes). With name: `kind` (action or event), `name`, `summary` and its JSON Schema (`params` and `result` for actions, `payload` for events).

```sh
kiwi ctl NAME describe [--name NAME]
```

#### `list`

List windows, their tabs and each tab's panes.

- `window_id` (integer): Only this window.
- `profile` (string): Only panes launched from this profile.

Returns `windows`: each with `id`, `tabs` and, for AppKit tab groups, `native_tab`. Each tab has `id`, `active`, `zoomed` and `panes`; each pane has `id`, `active`, `pid`, `title`, `cwd`, `profile`, and, when its program reports them, `progress` (OSC 9;4: `state` and `progress`) and `status` (its most important OSC 7501 record, as in `program-status`). `metadata_omitted` is true when titles and directories were dropped to fit the reply.

#### `profiles`

List the configured launch profiles.

- `window_id` (integer): Read profiles from this window's configuration.

Returns `profiles` (name, label, directory, theme) and the `window_id` they came from.

#### `events`

Read events after a cursor, optionally waiting for the next one.

- `after` (integer): Return events after this sequence number. Omit to get the current cursor only.
- `wait` (number): Seconds to wait for a matching event when none is ready. Needs `after`. The reply comes as soon as one arrives.
- `kinds` (array): Only return these event kinds. The cursor still advances past other events.

Returns `cursor` (pass it as `after` next time), `events` (oldest first) and `missed` (events lost because more than 1024 arrived since `after`).

#### `user-vars`

Read a pane's user variables, set by programs with OSC 1337 SetUserVar.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.

Returns `pane_id` and `vars`, an object of names to values.

#### `program-status`

Read the work a pane's programs report with OSC 7501.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.

Returns `pane_id` and `records`, root first. Each has `state` (idle, working, done, blocked or error), and when reported `id`, `kind` (permission, question or auth, for blocked), `progress` (0 to 100), `app`, `title` and `message`. `seen` is true once a done or error record has been in front of the user.

#### `settings-list`

List settings with their values, defaults and how a change applies.

- `query` (string): Only settings with this word in their name or description, such as cursor or font.
- `changed` (boolean): True for only those the settings file sets.
- `brief` (boolean): True for only `name`, `value` and `line`. Use settings-get for the rest.

Returns `path` of the settings file and `settings`: each with `name`, `value`, `default`, `applies` (now, new shells or never), and where known `line` (what the file says), `many` and `lines` for a setting with one line per entry, `title`, `detail`, `options`, `minimum` and `maximum`. `list` is true when the value is a comma-separated list of `options`.

```sh
kiwi ctl NAME settings-list [--query QUERY] [--changed | --no-changed] [--brief | --no-brief]
```

#### `settings-get`

Read one setting.

- `name` (string, required): Setting name, as in the configuration file.

Returns The setting as `settings-list` describes it.

```sh
kiwi ctl NAME settings-get NAME
```

#### `themes`

List the built-in themes.

Returns `themes`: names for the `theme` setting, and `current`.

```sh
kiwi ctl NAME themes
```

#### `actions`

List what `run-action` can do: everything a key, the menus or the palette can, and the script's own actions.

- `query` (string): Only actions with this word in their name, title or description.

Returns `actions`: each with `name`, `permission` and, where the palette has them, `title` and `description`. `refused`: names that are not offered, each with the reason.

```sh
kiwi ctl NAME actions [--query QUERY]
```

#### `compare-texts`

Compare two texts line by line.

- `old` (string, required): The first text.
- `new` (string, required): The second text.
- `context` (integer): Unchanged lines to keep around each change (default 3).

Returns `added`, `removed` and `lines`, each starting with `+ `, `- ` or two spaces.

```sh
kiwi ctl NAME compare-texts OLD NEW [--context CONTEXT]
```

#### `projects`

List the saved projects, the last opened first.

Returns `projects`: `folder`, `tabs`, `panes` and whether it is `open`.

```sh
kiwi ctl NAME projects
```

### With `content`

#### `get-text`

Read a pane's text. Line 0 is the top of the screen; negative lines are scrollback.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `start_line` (integer): First line (default 0).
- `end_line` (integer): Last line, inclusive (default: the bottom of the screen).

Returns `pane_id`, `text`, `screen` (primary or alternate) and the line range read. At most 128 KiB.

#### `commands`

List a pane's commands that shell integration marked, newest first.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `limit` (integer): At most this many (default 50).

Returns `commands`: each with `id`, `state` (running, succeeded, failed or unknown), and when known `command`, `cwd`, `exit_status`, `seconds`, `folded` and `output` (false once it has left the history).

```sh
kiwi ctl NAME commands PANE_ID [--limit LIMIT]
```

#### `command-output`

Read what a finished command printed, all of it, some lines, or the lines with a word.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `command` (integer): Command ID from `commands`. Omit for the last one.
- `first_line` (integer): From this line of the output; 1 is the first, -20 the 20th from the end.
- `last_line` (integer): To this line, inclusive. -1 is the last.
- `query` (string): Only lines with this text, each after its number. Put | between several, as in error|fail. Without capitals it also finds capitals.
- `maximum` (integer): At most this many bytes of output: its start and its end, with a line between that says how much is missing.

Returns `output`, `lines` (how many the whole output has), and when they apply `label`, `exit_status`, `matches` and `truncated`. At most 128 KiB.

```sh
kiwi ctl NAME command-output PANE_ID [--command COMMAND] [--first-line FIRST_LINE] [--last-line LAST_LINE] [--query QUERY] [--maximum MAXIMUM]
```

#### `compare-runs`

Compare a command's output with the run before it in the same pane.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `command` (integer): Command ID from `commands`. Omit for the last one.

Returns `text` as Kiwi shows it, and when the two could be compared `added`, `removed`, `exit_status` and `previous_exit_status`.

```sh
kiwi ctl NAME compare-runs PANE_ID [--command COMMAND]
```

#### `command-history`

List the commands that finished in any pane, newest first, each once. Commands that look like they hold a secret are never kept.

- `query` (string): Only commands with this text in them.
- `limit` (integer): At most this many (default 50).

Returns `mode` (off, session or saved) and `commands`: `command`, `cwd`, `at` (Unix time), `count` and, when known, `exit_status`.

```sh
kiwi ctl NAME command-history [--query QUERY] [--limit LIMIT]
```

#### `command-stats`

Add up the command history, as the Command Stats window does.

- `period` (string): How far back (default week). One of day, week, month, all.
- `sort` (string): What comes first (default used). One of used, slow, failed, time.
- `by` (string): Whole commands or programs (default command). One of command, program.
- `folder` (string): Only commands run in or below this folder.

Returns `totals` and `rows`: `name`, `count`, `failed`, `seconds` and `typical` (the median).

```sh
kiwi ctl NAME command-stats [--period day|week|month|all] [--sort used|slow|failed|time] [--by command|program] [--folder FOLDER]
```

#### `search`

Find text on the screens and in the history of every pane, or of one.

- `text` (string, required): What to find. Without capitals it also finds capitals.
- `pane_id` (integer): Only this pane.

Returns `panes`: each with `pane_id`, `window_id`, `total` and the newest `matches`: `text` (the line), `start` and `length` in bytes.

```sh
kiwi ctl NAME search TEXT [--pane-id PANE_ID]
```

#### `rewind`

Read a pane's screen as it was some seconds ago. Nothing changes on screen.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `ago` (number): Seconds back from now. Omit to learn how far back it goes.

Returns `oldest`, in seconds ago. With `ago` also `text`, `columns`, `rows` and the `ago` of the last change before it.

```sh
kiwi ctl NAME rewind PANE_ID [--ago AGO]
```

#### `widgets`

List the widgets programs drew in a pane with `kiwi widget`.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.

Returns `widgets`: each with `type` and, when given, `id`, `label`, `text`, `unit`, `value`, `min`, `max` and `items`.

```sh
kiwi ctl NAME widgets PANE_ID
```

#### `inbox`

List what waits for the user, what works and what has settled: questions, failures, results. The sidebar need not be open.

Returns `needs`, `working` and `settled`: each item has `id`, `pane_id`, `state`, `title` and, when known, `note`, `place`, `progress`, and for a question that can be answered here its `token` and `options`.

```sh
kiwi ctl NAME inbox
```

#### `notch`

Read what the notch panel shows.

Returns `shown`, `lead` (the `id` of the item beside the notch) and `items` as in `inbox`.

```sh
kiwi ctl NAME notch
```

#### `menu-bar`

Read what the menu bar item shows.

Returns `shown`, `icon` (idle, running, failed or waiting), `summary` and `items` as in `inbox`.

```sh
kiwi ctl NAME menu-bar
```

#### `notes-read`

Read the notes.

- `window_id` (integer, required): The window whose project counts.
- `scope` (string): The project's notes or the shared ones. Omit for the ones Kiwi shows. One of project, shared.

Returns `path` and `text`, at most 128 KiB.

```sh
kiwi ctl NAME notes-read WINDOW_ID [--scope project|shared]
```

#### `pins`

List the pinned, watched and followed commands.

Returns `pins`: each with `pane_id`, `command`, `cwd`, `paused`, and when they apply `every` (seconds), `file` and `exit_status`.

```sh
kiwi ctl NAME pins
```

#### `wait`

Wait until something happens in a pane: its shell is at the prompt, a command ends, text appears or the program exits.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `for` (string, required): What to wait for. One of prompt, command, text, exit.
- `text` (string): The text, for `text`. It also counts when it is there already, or was typed; `run-command` with `until` looks at new output only.
- `after` (integer): For `command`: an event cursor from before you started it, so that a quick command is not missed.
- `timeout` (number): Seconds to wait (default 30).

Returns `pane_id`, and `exit_status` for `command` and `exit` when known, or the `line` for `text`. Error code `timeout` when it did not happen.

```sh
kiwi ctl NAME wait PANE_ID prompt|command|text|exit [--text TEXT] [--after AFTER] [--timeout TIMEOUT]
```

#### `browser-state`

Tell what a window's preview shows.

- `window_id` (integer, required): Window ID from `list`.

Returns `open`, and when it is: `kind` (web, file, stream or empty), `url`, `title`, `loading`, `status` (HTTP), `problem` (why the page cannot be shown), `errors` (how many), `page_width`, `place` (sidebar or window), `private` (without the kept logins), `network`, `popup` (whether a window it asked for is open) and `focused`. Untrusted text from the page.

```sh
kiwi ctl NAME browser-state WINDOW_ID
```

#### `browser-text`

Read the text of the page in a window's preview.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`, `text` and `truncated`. At most 96 KiB. Untrusted text from the page.

```sh
kiwi ctl NAME browser-text WINDOW_ID
```

#### `browser-errors`

Read the errors and warnings the page wrote to its console.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`, `errors` (the last 200: `kind`, error or warn, `text`, and `file` and `line` when the page tells) and `total`. Untrusted text from the page.

```sh
kiwi ctl NAME browser-errors WINDOW_ID
```

#### `browser-screenshot`

Save a picture of the visible part of the page. Also needs `control`, as it writes a file.

- `window_id` (integer, required): Window ID from `list`.
- `path` (string, required): A file ending in .png. An existing one is replaced.

Returns `window_id`, `path`, `width` and `height` in pixels.

```sh
kiwi ctl NAME browser-screenshot WINDOW_ID PATH
```

#### `browser-compare`

Compare the page now with the kept picture, at the same width and scroll position. Also needs `control` with `path`, as it writes a file.

- `window_id` (integer, required): Window ID from `list`.
- `path` (string): A file ending in .png for both pictures side by side, with the changes marked. An existing one is replaced.

Returns `window_id`, `changed` (the share of the picture, 0 to 1), `areas` (at most 100: `x`, `y`, `width` and `height` in points from the top left of the picture), `total`, `width`, `height`, `same_address`, `note` when the comparison is not quite fair, and `path`.

```sh
kiwi ctl NAME browser-compare WINDOW_ID [--path PATH]
```

### With `control`

#### `new-window`

Open a window.

- `cwd` (string): Absolute working directory for the new shell.
- `profile` (string): Name of a configured launch profile.

Returns `window_id`.

#### `new-tab`

Open a tab in a window.

- `window_id` (integer, required): Window ID from `list`.
- `cwd` (string): Absolute working directory for the new shell.
- `profile` (string): Name of a configured launch profile.

Returns `tab_id` and `pane_id`, or `window_id` when the tab is a native AppKit tab window.

#### `focus`

Focus a pane and raise its window.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.

Returns `pane_id`.

#### `rename`

Set a pane's title for this session. An empty title restores the program's title.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `title` (string, required): The new title.

Returns `pane_id`.

#### `split`

Split a pane, starting a new shell beside or below it.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `direction` (string, required): Where the new pane goes. One of right, down.
- `cwd` (string): Absolute working directory for the new shell.
- `profile` (string): Name of a configured launch profile.

Returns `pane_id` of the new pane.

#### `close`

Close a pane.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.

Returns `pane_id`.

#### `zoom-pane`

Zoom a pane to fill its tab, or restore the split layout. Focuses the pane.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `zoomed` (boolean): True to zoom, false to restore. Omit to toggle.

Returns `pane_id` and `zoomed`, the tab's zoom state afterwards. A tab with one pane never zooms.

#### `focus-direction`

Focus the nearest pane in a direction from a pane.

- `pane_id` (integer, required): The pane to start from.
- `direction` (string, required): Which way to look. One of left, right, up, down.

Returns `pane_id` of the pane focused afterwards and `moved`, false when no pane lies that way.

#### `swap-pane`

Swap a pane with the nearest pane in a direction. Focuses the pane.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `direction` (string, required): Which neighbor to swap with. One of left, right, up, down.

Returns `pane_id` and `swapped`, false when no pane lies that way or the tab is zoomed.

#### `resize-pane`

Move the divider nearest a pane, in cells. Focuses the pane.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `direction` (string, required): Which way to move the divider. One of left, right, up, down.
- `cells` (integer): How far, in cells (default 2).

Returns `pane_id` and `resized`, false when no divider lies that way or the tab is zoomed.

#### `focus-tab`

Select a tab.

- `window_id` (integer, required): Window ID from `list`.
- `tab_id` (integer, required): Tab ID from `list`.

Returns `window_id` and `tab_id`.

#### `close-tab`

Close a tab and all its panes.

- `window_id` (integer, required): Window ID from `list`.
- `tab_id` (integer, required): Tab ID from `list`.

Returns `window_id` and `tab_id`.

#### `move-tab`

Move a tab within a window or to another window.

- `window_id` (integer, required): Window ID from `list`.
- `tab_id` (integer, required): The tab to move.
- `target_window_id` (integer, required): The window to move it to.
- `target_tab_id` (integer): Place it next to this tab in the target window. Omit to place it last.
- `before` (boolean): Place it before `target_tab_id` rather than after. Needs `target_tab_id`.

Returns `window_id` and `tab_id` where the tab ended up.

#### `close-window`

Close a window.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`.

#### `undo-close`

Bring back the pane or tab most recently closed in a window by a key, menu or tab button, while `undo-close-seconds` has not passed. Panes closed through this API are not kept.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`, `tab_id` and `pane_id` of the restored pane; only the new `window_id` for an AppKit tab.

#### `run-action`

Run any action that a key can have, on a window's active pane.

- `window_id` (integer, required): Window ID from `list`.
- `name` (string, required): An action from `actions`, such as scroll-to-top, `lua:NAME` or `enter-mode:NAME`.

Returns `name`. Actions marked `input` need that permission too. A `lua:` action runs after the reply.

```sh
kiwi ctl NAME run-action WINDOW_ID NAME
```

#### `fold`

Fold or open a finished command's output.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `command` (integer): Command ID from `commands`. Omit for the last one.
- `folded` (boolean): True to fold, false to open. Omit to toggle.

Returns `folded` afterwards.

```sh
kiwi ctl NAME fold PANE_ID [--command COMMAND] [--folded | --no-folded]
```

#### `settle`

Mark a finished or failed item of the inbox as seen.

- `id` (integer, required): The item's `id` from `inbox`.

Returns `id`.

```sh
kiwi ctl NAME settle ID
```

#### `show`

Show, hide or toggle one of Kiwi's surfaces.

- `name` (string, required): Which one. One of overview, notch, menu-bar, quick-terminal, inbox, notes, settings.
- `shown` (boolean): True to show, false to hide. Omit to toggle.
- `window_id` (integer): The window for `overview`, `inbox` and `notes`. Omit for the one used last.

Returns `name` and `shown`. The quick terminal slides, so `shown` says what was asked for. Settings can only be shown.

```sh
kiwi ctl NAME show overview|notch|menu-bar|quick-terminal|inbox|notes|settings [--shown | --no-shown] [--window-id WINDOW_ID]
```

#### `notify`

Show a macOS notification. Clicking it brings the pane's window forward.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `text` (string, required): What it says.
- `title` (string): Its title (default Kiwi).

Returns `pane_id`. macOS decides whether it appears.

```sh
kiwi ctl NAME notify PANE_ID TEXT [--title TITLE]
```

#### `notes-add`

Add text at the end of the notes.

- `window_id` (integer, required): The window whose project counts.
- `scope` (string): The project's notes or the shared ones. Omit for the ones Kiwi shows. One of project, shared.
- `text` (string, required): The text.

Returns `path`.

```sh
kiwi ctl NAME notes-add WINDOW_ID TEXT [--scope project|shared]
```

#### `browser-open`

Open a page or a file in a window's preview.

- `window_id` (integer, required): Window ID from `list`.
- `url` (string, required): A web address, a port on this Mac such as 3000, or an absolute path.
- `place` (string): Where to show it. Omit to leave an open preview where it is and to follow `browser-place` for a new one. One of sidebar, window.
- `private` (boolean): True to open a web page without the kept cookies and logins, and to forget its own.
- `wait` (number): Seconds to wait until the page has loaded or failed. Error code `timeout` when it has not; the page stays open.

Returns `window_id`, and with `wait`: `status` (HTTP) and `failed`, whether the page could not be shown.

```sh
kiwi ctl NAME browser-open WINDOW_ID URL [--place sidebar|window] [--private | --no-private] [--wait WAIT]
```

#### `browser-keep`

Keep a picture of the page in memory, to compare it with later. It replaces the one before.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`, `width` and `height` in points.

```sh
kiwi ctl NAME browser-keep WINDOW_ID
```

#### `browser-move`

Move a window's preview to a window of its own, or back into the sidebar. The page does not load again.

- `window_id` (integer, required): Window ID from `list`.
- `place` (string, required): Where it goes. One of sidebar, window.

Returns `window_id` and `place`.

```sh
kiwi ctl NAME browser-move WINDOW_ID sidebar|window
```

#### `browser-reload`

Load the page in a window's preview again.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`.

```sh
kiwi ctl NAME browser-reload WINDOW_ID
```

#### `browser-close`

Close a window's preview and end its page.

- `window_id` (integer, required): Window ID from `list`.

Returns `window_id`.

```sh
kiwi ctl NAME browser-close WINDOW_ID
```

### With `input`

#### `send-text`

Type text into a pane. To run a command use run-command, for keys send-keys.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `text` (string, required): UTF-8 text.
- `enter` (boolean): True to press Return after it.
- `paste` (boolean): As a paste, in which a Return only starts a new line, when the program asks for it (default true). False sends the bytes as typed.

Returns `pane_id` and the number of `bytes` queued.

#### `run-command`

Run a command at a pane's prompt and wait for it. The best way to run something: it returns the output and the exit status.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `command` (string, required): The command, as you would type it. No Return at the end. May have several lines.
- `timeout` (number): Seconds to wait for its end (default 30). It is not stopped when they pass.
- `until` (string): Return as soon as the new output has this text, with the command still running, as for a server.
- `maximum` (integer): At most this many bytes of output: its start and its end, with a line between that says how much is missing.

Returns `pane_id`, `command` (its ID), `finished`, `output`, `lines` (how many there are), `seconds`, and when known `exit_status`, `truncated`, and with `until` the `line` that matched. When not `finished` it is still running: use `wait` with `for` command and `after` the returned `cursor`, or `send-keys` ctrl+c.

```sh
kiwi ctl NAME run-command PANE_ID COMMAND [--timeout TIMEOUT] [--until UNTIL] [--maximum MAXIMUM]
```

#### `send-keys`

Press keys in a pane, such as enter, ctrl+c or up, as its program expects them.

- `pane_id` (integer, required): Pane ID from `list`. IDs are stable while the pane exists, even across windows.
- `keys` (array, required): Keys in order: enter, tab, escape, space, backspace, delete, up, down, left, right, home, end, page_up, page_down, f1 to f12 or one character, each after ctrl+, alt+ or shift+ if wanted.

Returns `pane_id` and the number of `bytes` sent.

```sh
kiwi ctl NAME send-keys PANE_ID KEY...
```

#### `answer`

Answer a program's question, as the inbox and the notification buttons do. Kiwi types it only while that question is still open and no shell would run it.

- `token` (integer, required): The question's `token` from `inbox`.
- `text` (string, required): The answer, or the number of one of its options.

Returns `token`.

```sh
kiwi ctl NAME answer TOKEN TEXT
```

#### `pin`

Pin a command in a pane beside this one. It runs at once, and again when files in its folder change, or every so many seconds. With `file`, follow a file instead.

- `pane_id` (integer, required): The pane to open it beside.
- `command` (string): The command.
- `cwd` (string): Its folder. Omit for the pane's.
- `every` (integer): Seconds between runs, instead of watching files.
- `file` (string): A file to follow, instead of a command.

Returns `pane_id` of the new pane.

```sh
kiwi ctl NAME pin PANE_ID [--command COMMAND] [--cwd CWD] [--every EVERY] [--file FILE]
```

#### `pin-control`

Run a pinned command now, pause or resume it, or stop it and close its pane.

- `pane_id` (integer, required): The pinned command's pane.
- `operation` (string, required): What to do. One of run, pause, resume, stop.

Returns `pane_id`.

```sh
kiwi ctl NAME pin-control PANE_ID run|pause|resume|stop
```

#### `open-project`

Open a project, or bring it forward when it is open. It may start the commands saved with it.

- `window_id` (integer, required): The window that shows a message when it cannot be opened.
- `folder` (string, required): The project's folder.

Returns `folder`. It opens after the reply.

```sh
kiwi ctl NAME open-project WINDOW_ID FOLDER
```

#### `browser-run`

Run JavaScript in the page, as the person signed in to it. Needs `browser-scripts = true`, and `content` as well.

- `window_id` (integer, required): Window ID from `list`.
- `script` (string, required): The body of an async function; `return` gives the result.

Returns `window_id` and `value`. Untrusted data from the page.

```sh
kiwi ctl NAME browser-run WINDOW_ID SCRIPT
```

### With `settings`

#### `settings-set`

Change a setting in the configuration file, as the Settings window does. To put it back, set what settings-get gave as `line`, or use settings-reset when it gave none.

- `name` (string, required): Setting name, as in the configuration file.
- `value` (string, required): The value as it stands after the = in the file.
- `add` (boolean): Add a line instead of changing the last one, for settings such as keybind that take many.

Returns `name`, `value` and `applied`, true once Kiwi uses it. Changing `script`, `import`, `profile` or `macos-applescript-access` also needs the `input` permission.

```sh
kiwi ctl NAME settings-set NAME VALUE [--add | --no-add]
```

#### `settings-reset`

Take a setting out of the configuration file, so that its default counts again.

- `name` (string, required): Setting name, as in the configuration file.

Returns `name` and `applied`. All lines go for a setting that takes many.

```sh
kiwi ctl NAME settings-reset NAME
```

#### `reload`

Read the configuration file and its Lua script again.

Returns `reloading` is true; a settings-changed, script-loaded or settings-rejected event follows.

```sh
kiwi ctl NAME reload
```

## Events

Every event has `sequence` and `kind`.

#### `window-opened`

A window opened.

- `window_id` (integer): The window.

#### `window-closed`

A window closed.

- `window_id` (integer): The window.

#### `window-focused`

A window gained keyboard focus.

- `window_id` (integer): The window.

#### `window-blurred`

A window lost keyboard focus.

- `window_id` (integer): The window.

#### `tab-opened`

A tab opened.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `tab-closed`

A tab closed.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `tab-activated`

A tab became the selected tab of its window.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `pane-opened`

A pane opened in a new tab or split.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `pane-moved`

A live pane moved to another tab or window.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.
- `from_window_id` (integer): The window it left.
- `from_tab_id` (integer): The tab it left.

#### `pane-focused`

A pane became the active pane of its window.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `pane-closed`

A pane closed.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.

#### `process-exited`

A pane's program exited. The pane may stay open.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `exit_status` (integer, optional): Exit status, absent when the program was killed by a signal.

#### `title-changed`

A program set the pane's title (OSC 0 or 2).

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `title` (string): The new title, at most 256 bytes.

#### `cwd-changed`

The pane's working directory changed (OSC 7).

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `cwd` (string, optional): The directory path. Absent when it was cleared.
- `host` (string, optional): The host the shell reported, when not local.

#### `bell`

A program rang the bell. Bursts within 250 ms report once.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.

#### `user-var-changed`

A program set a user variable with OSC 1337 SetUserVar.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `name` (string): Variable name.
- `value` (string): New value, at most 1024 bytes.

#### `progress-changed`

A program reported progress with OSC 9;4, or it ended.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `state` (string): normal, error, indeterminate or paused; none once cleared or the program exited.
- `progress` (integer, optional): Percent done, 0 to 100, when reported.

#### `program-status-changed`

The work a pane's programs report with OSC 7501 changed. Fields describe its most important record: blocked first, then error, working, done and idle.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `state` (string): idle, working, done, blocked or error; none once no records are left.
- `id` (string, optional): The record's id; absent for the root record.
- `blocked_kind` (string, optional): For blocked: permission, question or auth.
- `progress` (integer, optional): Percent done, 0 to 100.
- `app` (string, optional): The reporting program's name, its own or its nearest ancestor record's.
- `title` (string, optional): The record's label, at most 192 bytes.
- `message` (string, optional): Why, at most 2048 bytes. Untrusted text from the program.
- `seen` (boolean, optional): True once a done or error record has been in front of the user.

#### `command-started`

Shell integration reported that a command started (OSC 133 C).

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.

#### `command-finished`

Shell integration reported that a command finished (OSC 133 D).

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `exit_status` (integer, optional): The command's exit status, when the shell reported one.

#### `browser-loaded`

A page in the preview loaded or failed. `browser-state` tells which.

- `window_id` (integer): The window.
- `status` (integer, optional): The HTTP status.
- `failed` (boolean): Whether it could not be shown.

#### `browser-closed`

A preview closed.

- `window_id` (integer): The window.

#### `settings-changed`

Settings changed and apply now.

- `names` (array): The settings that changed.

#### `settings-rejected`

The configuration was not applied; the old one still counts.

- `message` (string): Why, with the line.

#### `script-loaded`

The Lua script was loaded or reloaded.

#### `script-rejected`

The Lua script has a mistake; the earlier one still runs.

- `message` (string): Why, with the line.

#### `pane-renamed`

A pane's own title was set or removed by the user or this API.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.

#### `pane-zoomed`

A tab was zoomed on a pane, or its splits came back.

- `window_id` (integer): The window.
- `tab_id` (integer): The tab.
- `pane_id` (integer): The pane.
- `zoomed` (boolean): Whether it is zoomed now.

#### `folds-changed`

A command's output was folded or opened.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.

#### `widgets-changed`

A program added or removed a widget.

- `window_id` (integer): The window.
- `pane_id` (integer): The pane.
- `count` (integer): How many there are now.

#### `notes-added`

Text was added to the notes through this API.

- `window_id` (integer): The window.

#### `surface-changed`

One of Kiwi's surfaces was shown or hidden.

- `name` (string): overview, notch, menu-bar, quick-terminal, inbox or notes.
- `shown` (boolean): Whether it is shown now.

#### `waiting-changed`

How many panes wait for the user or have failed changed. `inbox` has the list.

- `waiting` (integer): Programs that ask for something or have finished unseen.
- `failed` (integer): Failures not yet seen.
