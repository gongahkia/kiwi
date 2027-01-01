# Kiwi user guide

Kiwi is an experimental GPU-accelerated terminal application for macOS.
It runs local shells and programs with tabs, splits, Unicode text,
scrollback, search and shell integration. The [product parity assessment](PRODUCT_PARITY.md)
distinguishes implemented behavior from desktop qualification and remaining work.

## Install and start

### macOS source checkout

The build supports Intel and Apple Silicon and presents through GLFW Cocoa,
`CAMetalLayer`, and Metal. From a clean checkout, install the native
prerequisites, bootstrap the pinned native dependency, run the deterministic
checks, and start Kiwi:

```sh
git clone https://github.com/gongahkia/kiwi.git
cd kiwi
brew install luajit glfw freetype harfbuzz fontconfig giflib libpng pkgconf ncurses
make bootstrap
make check
make run
```

`make run` builds the native bridge and the `kiwi` terminfo entry, then starts
an absolute `$SHELL`, or `/bin/sh` when `$SHELL` is not absolute. To start a
specific child, put it after `--`:

```sh
make run ARGS='-- /usr/bin/printf "Kiwi\n"'
```

The source workflow is not a system installation: the checkout is the launch
location and `make run` sets the project-local terminfo path for its child.

The current Intel macOS source build, deterministic checks and bounded native
interactions have [recorded evidence](TESTING.md). See [MACOS.md](MACOS.md) for
the support boundary, runtime dependencies, and unverified areas.

To display a remote PNG, APNG, or GIF, run the explicit URL helper from inside
that Kiwi shell. It fetches only a user-supplied HTTPS URL and then sends
Kiwi's bounded direct-image graphics stream; it does not make automatic network
requests and does not support video:

```sh
./script/kiwi-image https://images.example/kiwi.png
```

The helper waits for the placement acknowledgement and moves the cursor below
the selected image rectangle before returning, so the next prompt does not
overlap it. `--no-cursor-advance` is available for deliberate layered fixtures.

### Local release artifact

For a relocatable, release-mode artifact for the current supported target, use
a clean checkout:

```sh
make release
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) target=macos-arm64 ;;
  Darwin-x86_64) target=macos-x86_64 ;;
  *) print -u2 "unsupported Kiwi release target"; exit 1 ;;
esac
release="kiwi-$(< VERSION)-$target"
(cd dist && shasum -a 256 -c "$release.tar.gz.sha256")
tar -xzf "dist/$release.tar.gz"
./"$release"/bin/kiwi --version
./"$release"/bin/kiwi -- /bin/sh
```

Inside the release terminal, use the installed helper for the same explicit
HTTPS PNG, APNG, or GIF path:

```sh
kiwi-image https://images.example/kiwi.png
```

Keep the extracted directory intact. Its launcher finds its own Lua source,
terminfo, WGPU library, and native surface bridge relative to `bin/kiwi`; it
does not install files into `/usr` or modify shell configuration. It still
requires the native runtime dependencies: the Homebrew
LuaJIT, GLFW, FreeType, HarfBuzz, Fontconfig, giflib, and libpng libraries. The
archive also contains a deterministically ad-hoc-signed, unnotarized
`Kiwi.app` launcher. It has no Developer ID signature. The
adjacent checksum and `metadata.json` describe the artifact that was built.
The optional `kiwi-image` helper also requires `curl`, `zsh`, and standard GNU
core utilities from the host.

## Configuration

Kiwi reads `$XDG_CONFIG_HOME/kiwi/config`, or
`$HOME/.config/kiwi/config` when XDG is unset. On macOS it then reads
`$HOME/Library/Application Support/io.github.gongahkia.kiwi/config`; values in
that platform-specific file override XDG values. Kiwi never creates either
path during startup. Use `--config PATH` to select one explicit file; an
explicit missing file is an error. Each file is bounded to 64 KiB and 512
lines, has `key = value` syntax, and rejects unknown keys. Environment
variables remain supported and override file values for compatibility with
existing wrappers.

Use a line such as `import = "common.conf"` to share settings. Paths are
relative to the file containing the import unless they start with `/`.
Later imports override earlier imports. Settings in the importing file
override its imports regardless of where the import lines appear. Kiwi
watches the complete import tree. A missing file, invalid setting, or
cycle leaves the last accepted configuration active during reload.

**Kiwi > Open Settings File** and the `Open Configuration` palette action (Command+Option+,) open the effective configuration as text.
If no default source was loaded, that explicit action creates only the
highest-precedence default path (the macOS Application Support path), with a comment-only template. It creates missing
parents with user-only permissions and creates the file exclusively with
user-only permissions; it never overwrites an existing file. macOS asks the
system text editor to open the path. The [Settings window](#settings-window)
changes the same file. Launching Kiwi never does.

```ini
# ~/.config/kiwi/config; see the named themes below
theme = catppuccin-mocha
font-family = "JetBrains Mono"
font-size = 18
ligatures = true
contextual-alternates = true
scrollback-limit = 4000
rewind-memory = 8
scrollbar = always
command-map = true
command-map-show = all
rewind-pause = 3
progress-bar = true
drag-to-merge = shift
overview-pinch = true
peek = true
peek-delay = 0.25
peek-show = files, images, colors, commits
command-timer = true
command-timer-after = 5
widgets = true
fold-long-output = 0
ambiguous-width = 1
foreground = #d8dee9
background = #2e3440
palette-1 = #bf616a
selection-color = #5e81ac
search-color = #ebcb8b
hyperlink-color = #88c0d0
command-regions = true
command-region-color = #88c0d0
mouse-shift-capture = false
osc52-read = deny
osc52-write = false
osc9-notifications = off
osc9-progress = off
activity-indicators = true
dock-badge = true
notify-on-program-status = never
program-status-sound = false
undo-close-seconds = 10
undo-close-count = 8
pin-delay = 0.3
key-sequence-timeout = 1
search-all-length = 20
quick-terminal-position = top
quick-terminal-size = 50%
quick-terminal-autohide = true
quick-terminal-animation-duration = 0.2
menu-bar-item = false
menu-bar-commands = true
menu-bar-after = 2
menu-bar-icon = filled
menu-bar-badge = color
menu-bar-animation = true
menu-bar-states = waiting, failed, running
menu-bar-text = none
menu-bar-hide-when-idle = false
menu-bar-show = waiting, running, failed, show-kiwi, new-window, quick-terminal, overview, about
menu-bar-list-length = 8
menu-bar-failed-minutes = 10
notch-panel = false
notch-show = commands, results, pins, passwords
notch-when = away
notch-after = 10
notch-stay = 4
notch-beside = mark, time
notch-progress = percent
notch-open = hover
notch-hover-delay = 0.15
notch-haptics = true
notch-animation = true
notch-width = 420
notch-buttons = new-window, quick-terminal, overview
notch-display = notch
notch-in-full-screen = true
palette-show = tabs, projects, settings
palette-recent-commands = 8
command-history = session
command-history-days = 90
inbox = false
inbox-after = 10
inbox-width = 272
inbox-show = waiting, working, settled
notes-sidebar = false
notes-scope = project
notes-width = 320
notes-font = mono
notes-font-size = 13
notes-spelling = true
browser = true
browser-width = 480
browser-page-width = fit
browser-links = never
browser-live-reload = true
browser-from-shell = true
browser-stream-network = false
browser-keep-data = false
browser-popups = true
browser-in-projects = true
browser-inspector = true
browser-scripts = false
compare-view = side
compare-whitespace = exact
compare-words = true
compare-context = 3
compare-font-size = 12
agent-changes = true
keep-awake-while-working = true
keep-awake-quiet-minutes = 10
macos-option-as-alt = false
macos-applescript-access = state, control
macos-auto-secure-input = true
clipboard-paste-protection = careful
watch-interval = 2
cursor-style = block
cursor-style-blink = true
cursor-blink-interval = 0.5
minimum-contrast = 1
window-padding-x = 6
window-padding-y = 6
mouse-hide-while-typing = false
mouse-scroll-multiplier = 1
word-separators = paths
copy-on-select = false
copy-format = rich
cursor-click-to-move = true
copy-animation = true
window-theme = auto
clipboard-trim-trailing-spaces = true
notify-on-command-finish = never
notify-on-command-finish-after = 5
# quick-terminal-key = ctrl+grave
# keybind = ctrl+alt+t = new-tab
# keybind = ctrl+a > n = new-window
# command-palette-entry = title:"Reload, safely", description:"Reload the trusted \"theme\".", action:reload-config
```

**Command+Shift+comma** is the default binding for `reload-config`; it can be
remapped or removed.
Saving a configuration or referenced theme file
also reloads it after 200 ms without another observed edit. Native kqueue
events wake the existing host readiness worker;
there is no periodic configuration-file scan. Atomic editor saves and later
creation of missing files are watched too. `live-config-reload = false`
disables automatic reload; the shortcut still works and can re-enable it. An invalid
save leaves a bounded error in the window title until a successful reload;
the full diagnostic is also written to stderr. Saving comments alone does not
rebuild resources.
Kiwi validates the full replacement, including its action map and theme, before
changing live resources; an invalid file leaves the current configuration
active. Theme, renderer colors, font settings, host-effect policy, local
actions, history limits and everything else in the file reload in the same session.
Kiwi stages every WGPU pane's state, font and renderer before replacing live
resources. A failure constructing a later pane aborts all staged panes. Terminal replies, child resize and disposal of old resources
follow activation. Staging temporarily
duplicates retained state and resources, so large histories can increase reload
time and peak memory.
Every setting applies to open windows, with these limits:

- `shell-integration` applies to new tabs and panes: a running shell has already
  loaded it, or not.
- A lower `scrollback-limit` or `scrollback-memory` drops the oldest lines at
  once. A higher one keeps more from then on.
- `ambiguous-width` counts for text written afterwards. Lines already shown keep
  their columns.
- After `live-config-reload = false`, a later save is seen only with Reload
  Configuration.
- An environment variable or a command-line option still wins over the file.

A setting in a file that cannot be used is reported with its line, and with the
file when an `import` brought it in. The [Lua script](#lua-hooks) reloads with the
file, or when it is saved itself: its handlers and actions are replaced as a
whole, never added twice, and a script with a mistake leaves the earlier one
running.

`font-family-bold`, `font-family-italic` and `font-family-bold-italic` use another
monospace family for that style. Without one, or if it is not installed, Kiwi
uses the main family's own. `font-features` lists OpenType features, for example
`font-features = "zero, ss01, -dlig, cv02=3"`: a name turns a feature on, `-`
turns it off, and `=` picks a variant.

`cursor-style` is `block`, `bar`, or `underline`, and `cursor-style-blink` sets
whether it blinks. It is on for `cursor-blink-interval` seconds and off for as many, and
always shown while it moves; **Prefer non-blinking cursor** in macOS keeps it still. A program such as vim can still choose its own, and gives
yours back when it resets the cursor.

`minimum-contrast` keeps text readable against its background. It is a ratio
from `1`, which changes nothing, to `21`, black on white; `3` fixes hard-to-read
colors and `4.5` suits most text. Text in exactly its background's color stays
hidden, and box drawing keeps its colors.

`window-padding-x` and `window-padding-y` are the space beside and above and
below the panes, in points. `mouse-hide-while-typing = true` hides the pointer
until the mouse moves. All of these apply on reload.

`mouse-scroll-multiplier` is how far the wheel or trackpad scrolls, here and in the programs
in the terminal: 1 is what macOS says, 0.1 to 10. A double click is as fast as macOS is set to.
It selects a word, and `word-separators` says what ends one: with `paths` a whole path, link or
flag is selected, with `words` only letters, digits and `_`, or list the characters yourself, as in
`word-separators = "/.:"`. Spaces always end a word.

`mouse-shift-capture` chooses what a primary-button Shift drag does while an
application has enabled DEC mouse tracking. The default `false` makes Shift a
local-selection override unless the application asks to capture it with
XTSHIFTESCAPE (`CSI > 1 s`). `true` reverses that default, allowing selection
only after the application explicitly permits it (`CSI > s` or `CSI > 0 s`).
`always` forces application capture and `never` forces local selection. Once a
local drag begins, its motion and release stay local. This is a host policy:
Kiwi does not infer whether Shift is meaningful to a particular application,
and non-Shift modifiers do not override mouse reporting. The setting reloads
with the rest of the local input policy. `KIWI_MOUSE_SHIFT_CAPTURE` accepts the
same four values.

Each pane keeps up to `scrollback-limit` lines (50,000 by default) in at most
`scrollback-memory` MiB (50 by default, 1 to 4096). The oldest lines go first
when either is reached. Ordinary shell output needs 3 to 8 MiB for 50,000
lines; only output that changes colour in almost every cell reaches the memory
limit first.

`rewind-memory` is how many MiB each pane keeps for [rewind](#rewind): 8 by
default, up to 1024, and 0 to record nothing.

`scrollbar = always|never` controls the primary-screen scrollback scrollbar
and defaults to `always`. It appears when the primary screen has retained
history. Clicking the track or dragging the thumb moves the local history
viewport even while an application has mouse tracking enabled. Normal pointer
events outside the scrollbar retain the application's mouse-mode ownership.
Each pane uses a native AppKit scrollbar. The alternate screen hides the control.
When macOS is set to keep scroll bars visible, each pane
leaves room for its bar beside the text; `never` gives those columns back.
`KIWI_SCROLLBAR` accepts the same two values.

The **command map** is a slim strip of marks beside the text, one for each
command, placed where it sits in the history. A failed command (any exit status
but 0) is wide and red, the running one is wide and blue, and the others are
small and gray. Click a mark to scroll to its command; hover it to see the
command, its exit status and how long it took. When several commands share a
place, a failure is the one shown. The strip keeps 8 points clear beside each
pane's text, part of which is the window's padding, so it covers neither text
nor the scroll bar. It is hidden on the alternate screen. The map covers the last
256 commands that are still in the history. `command-map-show = failed` marks
only failures, and `command-map = false` turns it off
and gives the room back.

The **command timer** shows how long the active pane's command has been running,
beside the window title, once it passes `command-timer-after` seconds (5 by
default). After three successful runs of the same command line in the same
directory it adds an estimate, the middle of the last eight: `1:12 of about
2:30`. When the command ends, the time stays as `Took 1:12` or `Failed after
1:12` until the next command starts, and afterwards in the map's tooltip. Editors,
pagers and other full-screen programs are not timed. Earlier times are kept
in memory only, for up to 256 command lines, and are gone when Kiwi quits.
`command-timer = false` turns it off. Both need [shell integration](SHELL_INTEGRATION.md),
and both settings apply on reload.

**Folding** shows a finished command's output as one quiet line under its
prompt, such as `▸ 1,284 lines · 3 errors · click to open`. Press `⇧⌘L`
(`Ctrl+Shift+L`), or right-click the output and choose **Fold Output**. That
folds the topmost command in view while you are scrolled up, or the last command
at the prompt. `⌥⇧⌘L` (`Ctrl+Shift+Alt+L`) folds every finished output of five
lines or more, and opens them all when all are folded. Click the line to open
it; click `▾ 1,284 lines` at the end of the command's line to close it again.
Errors are counted by looking for words such as `error:` in the first 5,000
lines, so the number is a hint.

- Only lines that have scrolled into the history fold. Programs can still
  write to the rows on screen, so those fold as they leave it.
- Folding changes the view and not the history. Find, vi mode and links reach
  text inside a fold, and going to a match opens it.
- **Copying across a fold copies everything in it**, not the line that stands
  for it. A selection that starts or ends on that line takes in the whole output.
- `fold-long-output = 200` also folds by itself: when a command finishes,
  earlier ones that succeeded with 200 lines or more. It never folds the
  running or last command, a failed one or one you have opened, and does
  nothing while you are scrolled up, selecting or searching. The default `0`
  folds only when you ask.
- Folds last as long as the pane. They need shell integration and cover the last
  256 commands.

**Pinned commands** keep a command's output beside your work and run it again
when files change. Run it once, then choose **Pin Command** from the command
palette or the right-click menu, or press `w` in a command view. A narrow pane
opens with the output you already have, and the keyboard stays where it was.
Below the output it shows the exit status, when it ran, what changed since the
last run, and what it will do next.

| Key in the pin | What it does |
| --- | --- |
| `r` | Run now; stops a run in progress first |
| `p` | Pause, or watch again |
| `y` | Agree to run a command that can change or delete things |
| `i` | After a loop: ignore the files the command itself writes |
| `q` | Close |

While the command runs, other keys go to it. The rules:

- It watches the command's folder and everything below it, and runs `pin-delay` seconds (0.3; 0.1 to 10)
  after the last change (2 s at most while files keep changing), one run at a time.
- Changes in `.git`, `node_modules` and editor swap files do not count, nor does
  whatever `.gitignore` covers. Outside a git repository Kiwi skips usual build and
  cache folders such as `build` and `target` instead.
- Only you can pin. Nothing in a project folder can.
- Commands that command views would only type for you (`rm`, `git push` and
  similar) ask once first. This is a list of known commands, not a guarantee:
  a script or an alias can still delete things, so read the line the pin shows.
- A command that keeps changing files it watches is paused after four runs, with
  the name of the file.
- It runs in your login shell, so aliases and functions work. What your startup
  files print is left out. Your home folder and `/` are not watched: there it
  runs only when you press `r`.
- Closing the pane stops the command, and Undo Close does not bring it back.

Pinning needs a shell that reports exactly what ran: zsh, fish or Nushell with
[shell integration](SHELL_INTEGRATION.md), and not Bash. A saved
[project](#project-spaces) brings its pins back, and they wait for a change or `r`.
Saved layouts and templates reopen that pane as a shell in the same folder.

**Watch Command**, beside Pin Command, runs the finished command again every
few seconds instead. Each run replaces the one before in the same place, with
the words that changed in reverse video. When a number in the output changes, a
chart above it shows its last 120 values.

| Key in the watch | What it does |
| --- | --- |
| `r` | Run now; stops a run in progress first |
| `p` | Pause, or go on |
| `+` `-` | Run less or more often |
| `n` | Chart the next number that has changed |
| `c` | Hide or show the chart |
| `y` | Agree to repeat a command that can change or delete things |
| `q` | Close |

One run ends before the next begins, and a command slower than the interval gets
a second of rest in between. Lines are cut to the pane's width, and output
beyond its height is counted. Full-screen programs such as `top` update
themselves, so give those a pane of their own.

**Follow File…** in the command palette shows a file's last 200 lines and then
each new one, such as a log. It takes the path you have selected, or asks for a
file. It goes on when the file is replaced, emptied, or removed and made again,
and says so. If more than 4 MB arrive at once it skips to the newest lines. Below
them it shows how many lines came in every 2 seconds. `p` pauses and `q` closes.
The file is only read, and codes in it that would move the cursor are left out.

Both start only when you ask. In a saved [project](#project-spaces) they come
back paused until you press `p`.

```
watch-interval = 2          # seconds between runs, for new ones
watch-highlight = last      # changes since the last run, since the start, or off
watch-chart = true
watch-pause-hidden = false  # true stops them while their pane is not in view
```

Kiwi shows a short confirmation after a successful
clipboard copy or paste. Set `clipboard-toast = false` to turn it off.
A copy or paste that fails says why either way. Kiwi applies the
setting on configuration reload. Clipboard operations issued by terminal
programs through OSC 52 or OSC 5522 do not show the confirmation.

On macOS, Kiwi asks before closing a pane or window, or quitting, would
terminate a running program. A program counts as running when it owns the
terminal instead of an idle shell. Set `confirm-close = false` to close
without asking. The bell plays the system alert sound, and bounces the Dock
icon when the window is not in front. Set `bell = attention` for the Dock
bounce alone, or `bell = off` to ignore it. See [macOS conventions](MACOS.md#mac-conventions).

At launch, these documented command-line settings use the same validation as
the file and take precedence over file and `KIWI_*` environment values:

```sh
kiwi --theme dracula --appearance dark --font-family "Noto Sans Mono" --font-size 18
kiwi --theme-file /absolute/path/to/colours.conf --scrollback-limit 4000 --scrollbar never --shell-integration none
```

The accepted flags are `--theme`, `--theme-file`, `--appearance`,
`--font-family`, `--font-size`, `--scrollback-limit`, `--scrollbar`, and
`--shell-integration`; each needs one non-empty, NUL-free, control-free value.
Later occurrences win, except that `--theme` and `--theme-file` cannot be
combined. The configuration file and environment are read first, then these
flags are reapplied after every successful reload. `--theme-file` remains an
absolute, colour-only trusted input: it cannot set arbitrary Kiwi options or
execute content.

The default local actions are `Ctrl+Tab` (next tab), `Ctrl+Shift+T` (new tab),
`Ctrl+Shift+N` (new window), `Ctrl+Shift+M` (move the active live session to a
new window), `Ctrl+Shift+Alt+M` (choose an existing window for that live
session), `Ctrl+Shift+D` and `Ctrl+Shift+Alt+D` (fresh-shell counterparts,
with the latter choosing an existing window),
`Ctrl+Shift+W` (close pane), `Ctrl+Shift+Alt+T` (undo close),
`Ctrl+Shift+Enter` (split right), and `Ctrl+Shift+J` (split down).
`Ctrl+Shift+P` opens the [command palette](#command-palette).

### Paste protection

Pasted text can run commands before you have read it, or hold something you
cannot see. Kiwi asks first when you paste:

- text with a line break into a program that does not mark pasted text
  (bracketed paste), where each line could run at once. Current versions of
  zsh, Bash and fish mark it at their prompts, so they do not ask. The Bash
  that comes with macOS does not;
- a hidden code that ends a marked paste, which could make the rest run;
- control characters, hidden text, or characters that turn the reading
  direction;
- at a shell prompt, invisible characters, or a word that mixes Latin letters
  with Cyrillic or Greek ones that look the same;
- more than 1 MB.

The sheet says what it found and shows the text with those parts marked.
**Paste:** offers other ways, each with a preview of what would be sent:

| Choice | What it does |
| --- | --- |
| As it is | Nothing is changed |
| Without hidden characters | Leaves out everything you cannot see |
| Only the commands | For text copied with its `$ ` prompts: leaves those and the output out |
| As one line | Joins commands with `&&`. Not offered when they cannot be joined simply, such as loops |
| Without the last Return | Puts one command at the prompt without running it |
| One command at a time | Puts the first at the prompt; each Return runs one and brings the next. Control-C ends it. Needs shell integration |
| As quoted text | One quoted argument for the command you are typing |

**Cancel** or Escape sends nothing, and Return does not press **Paste**. Output
waits while the question is open. Kiwi knows only these tricks: no question does
not mean that a text is harmless.

```
clipboard-paste-protection = careful   # or true, which asks less, or false
clipboard-paste-large = 1              # MB; 0 never asks about size
clipboard-paste-suggest = true         # choose the text without hidden characters first
clipboard-paste-strip-prompts = false  # at a prompt, leave out copied `$ ` without asking
```

`careful`, the default, also asks about `sudo`, commands that can delete files, downloads that
go straight into a shell, and no-break spaces. Text pasted into Find, programs
that read the clipboard themselves (mode 5522) and `kiwi ctl ... send-text`
never ask.

### Undo close

Closing a pane or tab whose shell is idle keeps it, out of sight, for
`undo-close-seconds` (default 10, at most 600), and up to `undo-close-count` of them (default 8, 1 to 32). Undo Close
(`Ctrl+Shift+Alt+T`, `⇧⌘T` on macOS, the command palette, or `kiwi ctl NAME undo-close
WINDOW`) brings back the most recent one with its scrollback and shell intact:
a pane returns beside the pane it was next to, or in a new tab when that pane
has gone or there is no room, and a tab returns at its place with its layout.
A macOS tab is its own window, so a closed one can be brought back from any tab
left in its group. Panes closed earlier inside that tab are not kept with it.
Each window keeps up to eight closed panes, and Kiwi up to eight closed tabs. A pane or tab running a program is still
terminated on close, as the close confirmation says, and so is one whose
program already exited. Closing a window's last tab closes the window, which is
not kept. Panes and tabs closed through the control API (`close`, `close-tab`) are
not kept either, so scripts get the result they ask for. `pane-closed` is
reported when the pane leaves view; an undone pane keeps its pane ID and is
reported again with `pane-opened`. Set `undo-close-seconds = 0` to terminate
on close.
On macOS, `Command+Shift+P` also opens it. `Command+1` through `Command+9`
select the corresponding tab in its current visible order, within the current
window group. A missing tab is a no-op; `Command+9` means the ninth tab.
`Command+0` still resets font size. Tabs beyond nine remain accessible through
next/previous-tab shortcuts or the tab bar. The `goto-tab-1` through `goto-tab-9`
actions can also be assigned custom shortcuts or palette entries on any host. Moves
preserve the live PTY, terminal state, and
scrollback; duplicates create a fresh default-shell session. A move or
duplicate to an existing window is rejected when there is no other Kiwi window,
and these operations are unavailable while `--record` is active.
The chooser exposes only the other registered windows in this application (at
most 15), never terminal titles, paths, contents, or remote targets. It
revalidates the selected window and its tab/pane capacity when the choice is
confirmed; a rejected live move restores its source exactly once.

On the primary screen, vertical wheel input moves local scrollback while an
application has not enabled terminal mouse tracking. Touchpad-style fractional
deltas accumulate separately for each terminal session; one host event moves at
most 16 rows. Wheel input over an inactive custom-workspace pane first makes
that pane active. Kiwi does not steal application mouse reports or alternate
screen alternate-scroll input.

On macOS, New Tab opens in the active window's AppKit tab group. New Window
starts a separate group. Drag an AppKit tab out of its tab bar to create an
independent Kiwi window, or use **Window → Move Tab to New Window**. To group
windows again, drag the tab into the destination's tab bar. Use
**Window → Show Tab Bar** if the destination has a single tab and the bar is
hidden. The tab keeps its split layout, running shells, and scrollback. Use
**Move Session to New Window** to move only the active pane. AppKit manages
window movement and transitions, and Kiwi follows the system Reduce Motion
setting when presenting a window.

To join two windows, hold **Shift** while you drag one by its title bar over the
other. Glass shows where it will land: near a side of a pane it becomes a split
there, anywhere else its tabs are added to that window. Let go of the mouse to
join, or of Shift, or press Escape, to keep them apart. Shells keep running
either way. Only a window with one pane can become a split.
`drag-to-merge = pause` joins after holding still for half a second instead of
Shift, and `never` turns it off.

Tabs are always at the top. The `tab-bar-position` setting was removed:
`tab-bar-position = top` still loads, and any other edge is a configuration
error.

Drag a divider to resize its two sides. Hold **Option+Command** and drag a pane onto another pane in the
current tab to exchange their positions. The highlighted outline marks the drop
target. Escape cancels the drag. Kiwi keeps the terminal text steady during the
gesture and applies the new geometry when you release the pointer.

The same gesture moves a pane into another window of the same Kiwi instance.
Drop near the left, right, top, or
bottom of a destination pane to split on that side. The shaded area previews
the drop. The moved pane keeps its shell, working directory, and scrollback.
Kiwi selects the moved pane and requests keyboard focus for its window. If
your desktop keeps focus in the source window, click the destination to
continue typing. Moving the last pane closes its former window.

On macOS, precise trackpad input moves WGPU scrollback by display pixels.
Reaching either end of history stops the movement. Clicking a partially
visible history row brings the row into the selection grid. Discrete mouse
wheels still move by rows, and mouse-enabled terminal programs receive their
normal wheel events.

Use up to 64 bounded `keybind` directives to replace that map. A directive has
the form `keybind = chord = action`, or a sequence such as
`keybind = ctrl+a > n = new-window`. A sequence has two or three chords;
`ctrl`/`control`, `cmd`/`super`, `shift`, and `alt` are accepted modifiers.
Keys are letters, digits, `F1` through `F12`, or `backslash`, `backspace`, `delete`, `down`,
`end`, `enter`, `escape`, `home`, `insert`, `left`, `page-down`, `page-up`,
`right`, `space`, `tab`, and `up`. The actions are `close-pane`,
`command-palette`, `new-tab`, `new-window`, `next-tab`, `reload-config`,
`open-configuration`,
`move-session-new-window`, `move-session-next-window`,
`move-session-select-window`, `duplicate-session-new-window`,
`duplicate-session-next-window`, `duplicate-session-select-window`,
`split-down`, and `split-right`. The two `*-next-window` actions preserve the
older deterministic target route for an explicitly configured binding; the
default bindings and native menus use `*-select-window`. Set a binding or
sequence to `none` to remove it, or use
`keybind = clear` before later directives to start from an empty local action
map. Kiwi rejects bindings where one sequence is a prefix of another, rather
than delay an action ambiguously. A prefix is consumed locally and must be
completed within `key-sequence-timeout` seconds (1; 0.2 to 5) of the one before; an unmatched later chord clears it and can begin a
new configured sequence. Pending input clears on focus loss, a successful
configuration reload, or Kitty keyboard flag 8. Product actions are not consumed while the
terminal has negotiated Kitty keyboard flag 8, so disambiguated application
input retains priority. `make key-sequence-smoke` checks a configured
press/release prefix and completion against the live host tab controller.

Key modes group bindings that only apply after you enter them, like tmux's
key tables. Prefix a binding with a mode name and `/`, and enter the mode with
an `enter-mode:NAME` action:

```text
keybind = ctrl+a > r = enter-mode:resize
keybind = resize/h = resize-pane-left
keybind = resize/l = resize-pane-right
keybind = resize/k = resize-pane-up
keybind = resize/j = resize-pane-down
keybind = resize/q = exit-mode
```

While a mode is active the window title starts with `[resize]`, only the
mode's bindings apply (held keys repeat), and every other key is swallowed
rather than typed into the terminal, even in programs that negotiated Kitty
keyboard flag 8. Escape leaves the mode unless the mode binds Escape itself;
so does `exit-mode`, focus leaving the window, or a configuration reload.
Mode names use lowercase letters, digits and `-`, up to 32 bytes; at most 16
modes, and their bindings count toward the 64 `keybind` directives. Entering a
mode that has no bindings is a configuration error. Command palette entries
can use `action:enter-mode:NAME` and `action:exit-mode` too.

Kiwi exposes these actions through its `File`
and `Window` menus, a unified titlebar toolbar (New Tab, Split Right, Split
Down, Commands, and Settings), and a searchable [command palette](#command-palette). It accepts up to 120
actions after configuration. Add an entry with
`command-palette-entry = title:<title>, action:<action>` and optionally
`description:<description>` in any field order. Commas, quotes, and backslashes
inside a field require a quoted value using `\"` and `\\`; title/description
are bounded NUL-free UTF-8 (128/256 bytes), and a directive is bounded to 512
bytes. Up to 128 directives are retained while the final catalogue is capped at
120 entries. An empty `command-palette-entry =` clears the accumulated default
and custom entries before later entries are applied. An entry may invoke only the
documented workspace actions except `command-palette` itself, so it cannot
recurse, execute a command, send text, or emit terminal control bytes. These
menus use the configured key map for terminal action shortcuts. Quit Kiwi also
supports the standard macOS Command+Q menu shortcut. Selecting a menu item is an explicit
host command and is therefore available even while Kitty keyboard flag 8
reserves physical keyboard input for the terminal. `make cocoa-palette-smoke`
opens the Cocoa palette and selects `New Tab` through the live host tab
controller. It does not
prove interactive filtering, keyboard navigation, or general product-chrome
behavior.

`Kiwi.app` can also be scripted with AppleScript and from the Shortcuts app: windows, tabs, panes
and settings are objects, and commands run something and return its output.
[AppleScript and Shortcuts](MACOS.md#applescript-and-shortcuts) has examples. By default scripts may
only look at and arrange windows; `macos-applescript-access = full` allows everything, and
`macos-applescript = false` nothing.

### Local workspace automation

Start the WGPU app with `kiwi --control dev`. The named instance accepts
workspace actions from your user account through a Unix socket in
`/tmp/kiwi-control-<uid>` with
mode `0700`. Run `kiwi ctl` to see which Kiwis listen, `kiwi ctl dev`
for its windows and panes, and `kiwi ctl dev list` for the same as JSON.

| Command after `kiwi ctl dev` | Effect |
| --- | --- |
| `list [WINDOW] [--profile NAME]` | List windows, tabs, pane IDs, active selections, child PIDs, profile names, and available titles and local directories |
| `profiles [WINDOW]` | Report the configured profile names, labels, starting directories, and themes from a running window |
| `new-window [DIR] [--profile NAME] [--cwd DIR]` | Request a new window and return its assigned ID |
| `new-tab WINDOW [--profile NAME] [--cwd DIR]` | Open and select a tab in the specified window |
| `split PANE right\|down [--profile NAME] [--cwd DIR]` | Split beside the specified pane and return the new pane ID |
| `focus PANE` | Select a pane and its tab. Also requests native window activation |
| `rename PANE TITLE` | Set the pane's title for this session. An empty title restores the terminal-provided title |
| `close PANE` | Close a pane using the normal workspace lifecycle |
| `zoom-pane PANE [on\|off]` | Focus a pane and zoom it to fill its tab, or restore the splits. Without a state it toggles. Prints the tab's `zoomed` state |
| `focus-direction PANE left\|right\|up\|down` | Focus the nearest pane that way from PANE. Prints the focused `pane_id` and whether focus `moved` |
| `swap-pane PANE left\|right\|up\|down` | Focus a pane and swap it with the nearest pane that way. Dividers stay where they are. Prints `swapped: false` when no pane lies that way or the tab is zoomed |
| `resize-pane PANE left\|right\|up\|down [CELLS]` | Focus a pane and move its nearest divider that way by CELLS (default 2, at most 1000). Prints `resized: false` when there is no divider that way or the tab is zoomed |
| `run-command PANE COMMAND [--timeout S] [--until TEXT] [--maximum BYTES]` | Run a command at a pane's prompt and wait for it. Prints its output and exit status as JSON. `--until` returns as soon as the output has TEXT, with the command still running |
| `send-keys PANE KEY...` | Press keys by name, such as `ctrl+c`, `up` or `enter` |
| `send-text PANE [TEXT] [--enter] [--no-paste]` | Type up to 24,576 bytes into a pane, read from standard input when TEXT is omitted. The text arrives like a paste, so a shell waits for Return, which `--enter` adds; `--no-paste` sends it raw |
| `get-text PANE [--start-line N] [--end-line N]` | Print a pane's text. Line 0 is the top of the screen and negative lines reach into scrollback; the default is the screen. At most 128 KiB per request |
| `events [CURSOR] [--wait S] [--kind K]...` | Get an event cursor or read the events that followed it. `--wait` (at most 60 seconds) holds the request until a matching event arrives, then answers at once; `--kind` keeps only those kinds |
| `subscribe [--kind K]... [--from CURSOR] [--count N]` | Print events as JSON lines as they happen, until interrupted or after N events. Reports on standard error how many events aged out if it falls behind |
| `user-vars PANE` | Print the user variables programs in a pane set with OSC 1337 SetUserVar |
| `program-status PANE` | Print the work the pane's programs report with OSC 7501: each record's state, and when reported its id, kind, progress, app, title and message |
| `focus-tab WINDOW TAB` | Select a tab in a window |
| `close-tab WINDOW TAB` | Close a tab and its panes using the normal workspace lifecycle |
| `move-tab WINDOW TAB TARGET [ANCHOR] [--before]` | Move a tab within a window or to window TARGET, after tab ANCHOR (or before it with `--before`), or last |
| `close-window WINDOW` | Close a window using the normal close lifecycle, including any confirmation |
| `undo-close WINDOW` | Bring back the pane or tab most recently closed in the window by a key, menu or tab button ([Undo close](#undo-close)) |
| `help [ACTION]` | List every action with its arguments, or explain one |
| `mcp [--read-only]` | Offer the actions to a coding agent as [MCP tools](#coding-agents-and-mcp) |
| `api list` | Describe every action and event: parameters, results and payloads as JSON Schema |
| `api describe NAME` | Describe one action or event |
| `api call ACTION [JSON]` | Send any action with a JSON object of parameters, for tools that read the description rather than the commands above |
| `lua FILE [ARGUMENTS]` | Run a local Lua script with a connected client as its first argument |

Window and pane IDs are scoped to a running Kiwi instance. A pane ID follows
its live session through window moves. Tab IDs are scoped to their owning
window. Directory reporting uses the shell's local OSC 7 metadata when
available. If titles and directories exceed the reply size limit, `list`
still returns all IDs and sets `metadata_omitted`. The compositor decides
whether to honor a window activation request.

The profile filter keeps matching panes with their owning tabs and windows.
The returned active flags still describe the current selection. `profiles`
without a window ID uses the first live window, which also supplies
the profile for `new-window`. A new tab or split uses the destination
window's loaded configuration. An absolute `--cwd` overrides the
profile's starting directory for that launch. Use `list WINDOW` to
confirm that an assigned window ID has started and registered.

On macOS with native tabs, each tab has its own window ID in the API. A
`new-tab` request returns that assigned `window_id`. Use `list WINDOW` to
discover the tab and pane IDs. Tabs in a group report `native_tab` with the
group's lowest live window ID, position, tab count, and selection. Closing a
window ID closes the addressed native tab and its panes.

```sh
kiwi ctl dev send-text 4 'make test'
kiwi ctl dev send-text 4 --no-paste $'\r'
kiwi ctl dev get-text 4 --start-line -50
kiwi ctl dev profiles
kiwi ctl dev new-tab 1 --profile build
kiwi ctl dev list --profile build
kiwi ctl dev split 4 right --profile local --cwd /tmp
```

Lua scripts can call `client:list(window_id, { profile = name })`,
`profiles(window_id)`, `new_window({ profile = name, cwd = dir })`,
`new_tab(window_id, { profile = name, cwd = dir })`, and
`split(pane_id, direction, { profile = name, cwd = dir })`.
The options tables are optional, and `new_window(cwd)` also accepts a
directory string. `send_text(pane_id, text, { paste = false })` and
`get_text(pane_id, { start_line = -50, end_line = 0 })` send input to and read
text from a pane; `get_text` returns `text`, `screen` (`primary` or
`alternate`) and the line range actually read. Other actions include
`focus(pane_id)`, `rename(pane_id, title)`,
`close(pane_id)`, and `events(after)`. Each request returns a result or
`nil, error`. Use `require("kiwi.control").connect("dev")` from another LuaJIT
process with Kiwi's modules on its Lua path.

Lua scripts can also target whole tabs and windows.

| Lua method | Effect |
| --- | --- |
| `client:focus_tab(window_id, tab_id)` | Select that tab and request native activation of its window |
| `client:close_tab(window_id, tab_id)` | Close the tab and its panes. Closing the last tab closes its window |
| `client:close_window(window_id)` | Request closure of the window and all its tabs |
| `client:move_tab(window_id, tab_id, target_window_id, {tab_id = anchor, before = true})` | Move a live tab to the target window, preserving its panes. Returns the destination window and tab IDs |

For `move_tab`, use the same window ID on both sides to reorder within a
window. Omit the options table to place the tab at the end, or supply a
tab anchor to place it after that tab. Set `before = true` with an anchor
to place it before that tab. Use another native tab's window ID as the
destination. The move retains the source window and tab IDs, and the pane IDs
and PTY processes follow it.

```lua
local client = ...
client:on("window-opened", function(event)
  print("opened window", event.window_id)
end)
client:on("tab-activated", function(event)
  print("selected tab", event.window_id, event.tab_id, event.pane_id)
end)
assert(client:poll(0))
```

The example polls from cursor zero to dispatch retained events. A first
`poll()` without a cursor starts at the current position. Later polls dispatch
handlers in event order and return `cursor`, `events`, and `missed`, the number of events
that aged out of the 1,024-event history. If events were missed, use `list()`
to resync to the current workspace.

Window events `window-opened`, `window-closed`, `window-focused` and
`window-blurred` carry `window_id`.
Tab events `tab-opened`, `tab-closed`, and `tab-activated` also carry
`tab_id` and the last observed selected `pane_id`. Activation refers to the
selected tab within its window. Kiwi reports changes when the workspace
settles after desktop input or a control request. Cross-window moves
retain their IDs and report any tab selection change. A `pane-closed` event
reports the session ending, and `process-exited` reports the program's
`exit_status` when it exited normally. `pane-opened`, `pane-focused` and
`pane-moved` (with `from_window_id` and `from_tab_id`) follow panes across
splits, focus changes and moves between tabs and windows. A `command-finished`
event comes from a paired OSC 133 shell-integration marker and may omit the
exit status; `command-started` marks the command's start.

Pane content events carry `window_id` and `pane_id`:

| Event | Extra fields | Source |
| --- | --- | --- |
| `title-changed` | `title` (at most 256 bytes) | OSC 0 and OSC 2 |
| `cwd-changed` | `cwd` (at most 4,096 bytes), `host` when reported | OSC 7 |
| `bell` | | BEL, at most one per pane every 250 ms |
| `user-var-changed` | `name`, `value` (at most 1,024 bytes) | OSC 1337 SetUserVar, only when the value changes |
| `progress-changed` | `state` (`normal`, `error`, `indeterminate`, `paused` or `none`), `progress` when reported | OSC 9;4, only when it changes; `none` when cleared or the program exits |
| `program-status-changed` | `state` (`idle`, `working`, `done`, `blocked`, `error` or `none`), and `id`, `blocked_kind`, `progress`, `app`, `title`, `message` (at most 2,048 bytes), `seen` when present | OSC 7501; the fields describe the pane's most important record |

Text in events is valid UTF-8: Kiwi replaces invalid bytes and cuts long
values at a character boundary. Programs set user variables with
`printf '\033]1337;SetUserVar=%s=%s\007' NAME "$(printf %s VALUE | base64)"`.
Names use letters, digits, `_`, `.` and `-` up to 64 bytes; a pane keeps at
most 64, and a terminal reset clears them.

### Window and tab titles

A title a program sets wins, then the name of a launch profile. Otherwise the title
is the running command, and at the prompt the last three parts of the folder; the
icon beside it holds the whole path. Tabs at the prompt show only the folder's name,
with as many parents as tell it from another tab of the same name.

### Program status and progress

A thin line runs along the top of a pane while its program reports work: filled
to its percentage, moving from side to side when there is none, red when it
failed, orange when it is paused or waits for you. macOS moves it, so it costs the
terminal nothing, and it stays still when macOS reduces motion. `progress-bar = false`
turns it off.

Programs can report what they are doing, and Kiwi marks their tab with it. Claude
Code does this by itself, so a turning ring shows which tabs are thinking. Rest
the pointer on a tab to see which program it is, and since when.

| On a tab | In the title, with one tab and no progress bar | Meaning |
| --- | --- | --- |
| Turning ring | `⋯` | Working. The ring stays still when macOS reduces motion |
| Ring that fills | `42%` | Working, with a percentage |
| Orange `!` | `⚠`, also beside the bar | Blocked: the program needs you (a permission, a question or a sign-in) |
| Green tick | `✓` | Done, and you have not looked at it yet |
| Red cross | `✕` | Failed |
| Gray pause | `‖` | Progress paused |

A tab shows its most urgent pane, in that order. A `✓` or `✕` from a program
status report clears once the pane has been in front of you in a focused
window. Set `activity-indicators = false` to remove the marks; reports still
reach `list`, `program-status` and the events above.

Program status reports (OSC 7501, below) can also reach you outside the window:

- **Dock badge.** The number of panes that are blocked, or that failed or
  finished and have not been looked at. `dock-badge = false` turns it off.
- **Notification.** `notify-on-program-status = unfocused` sends one when a
  pane you are not looking at becomes blocked, fails or finishes; `always`
  sends it for the focused pane too. The default is `never`, because macOS asks
  for permission when a notification setting is on. The text names the program
  and includes its message.
- **Sound.** `program-status-sound = true` plays the system alert sound and
  bounces the Dock icon for a pane you are not looking at, at most once a
  second. It is off by default, and separate from `bell`.

Each change alerts once: repeating a report does not, and a finished task
stays quiet while others in the same pane still run.

Two sequences feed this:

- **OSC 9;4 progress**, which many tools already send:
  `printf '\033]9;4;1;42\007'` for 42%, state `2` error, `3` indeterminate,
  `4` paused, `0` to clear. Kiwi clears it when the program exits.
  `osc9-progress = system` also shows it as a native progress bar (see
  below).
- **OSC 7501 program status**, from Superlogical's
  [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status),
  revision 0.4. A program reports `state=` `idle`, `working`, `done`,
  `blocked` or `error`, optionally with `kind=` (`permission`, `question` or
  `auth`), `progress=`, `app=`, `id=` for one of several tasks, and base64
  `title=` and `msg=`:

  ```sh
  status() { printf '\033]7501;state=%s:msg=%s\033\\' "$1" "$(printf %s "$2" | base64 | tr -d '\n')"; }
  status working "Syncing photos"
  rsync -a photos/ backup:photos/ && status done "Photos synced" || status error "rsync failed"
  ```

  `state=clear` removes a record and those beneath it. Kiwi answers
  `printf '\033]7501;?\033\\'` so a program can check for support. A new
  shell prompt (OSC 133 `A`) or the program exiting ends `working` and
  `blocked` records; `idle`, `done` and `error` stay until replaced or
  cleared. A pane keeps at most 64 records, replacing the one updated least
  recently. Reports are untrusted: Kiwi refuses text with control
  characters, removes invisible formatting and direction overrides, and
  never writes a report back to the program.

### Widgets

Programs can draw charts, progress and buttons between lines of text. From a
shell or a script:

```sh
kiwi widget progress 42 --label "Building"          # also 3/10
kiwi widget ring 68 --label "Context" --text "136k of 200k"
kiwi widget line 3 5 4 8 --label "Load"             # or spark, bar
kiwi widget card Branch main Tests "42 passed" --label Deploy

ping example.com | awk -F'time=' '/time=/ { print $2 + 0; fflush() }' |
  kiwi widget line --label Ping --unit ms           # draws numbers as they come

for i in $(seq 100); do kiwi widget progress $i --id build --label Build; sleep 0.1; done

if [ "$(kiwi widget buttons Yes No --label 'Deploy now?')" = Yes ]; then ./deploy; fi
```

A widget with a name (`--id`) is updated by the next command that uses that
name, wherever it is on screen. After a new prompt the name starts a new widget
and the old one stays as it was; `--new` does that at once. `append ID VALUE...`
adds to a chart and `remove ID` takes a widget away. `kiwi widget --help` lists
the options.

In another terminal, inside tmux, screen or Zellij, or when the output goes to a
file or a pipe, the same command prints text, such as `Building: 42%`.
`kiwi widget query` exits with 0 where widgets are drawn. Over SSH the command
asks the terminal, which needs Kiwi on the other machine; set `KIWI_WIDGETS=1`
there to skip the question or `KIWI_WIDGETS=0` for text.

`buttons` waits for a click or a number key, prints the label chosen and exits
with 0, or with 130 for Escape or Control-C. A button can be clicked only while the
program that drew it waits for keys in the foreground. Otherwise it is drawn
faint and does nothing. A click sends that program a number and nothing else, so
a file you print cannot make a button that types, runs, opens or copies anything.

Widgets use the theme's colors and scroll, resize and clear with the text around
them. Copying, searching and VoiceOver read them as text. When a program writes over part
of one, it turns into that text. `widgets = false` turns them off; open a
new pane after changing it, as `kiwi widget` in an open one goes by the old value. Programs can also
write [the sequence](REFERENCE.md#widgets) themselves.

A waiting `events` read lets a script react without polling:

```sh
cursor=$(kiwi ctl dev events | jq .cursor)
kiwi ctl dev events "$cursor" --wait 30 --kind bell --kind process-exited
kiwi ctl dev subscribe --kind title-changed --kind cwd-changed
```

Up to eight clients can wait at once; another gets an error until one
finishes. In Lua, `client:events(after, { wait = 30, kinds = { "bell" } })`
waits the same way, `client:run(30)` dispatches `client:on` handlers until a
handler returns `false`, and `client:on("*", fn)` receives every kind.

Every request is checked against the description that `api list` prints:
unknown fields, wrong types, values out of range and missing parameters are
refused with a message naming the field. The same description drives the CLI
and the Lua API, so `client:call(action, params)` and `client:describe(name)`
reach every action, including any added later. Scripts run
with `kiwi ctl NAME lua` execute in the CLI process and invoke only the
published workspace actions through protocol version 1. `send-text` and `get-text` give any process of
your user account the same access to pane input and output that you have;
only start `--control` when you want that. If a crash leaves a socket behind, remove it after
checking that the named instance has exited.

### Everything Kiwi does, from a script

The table above holds the window and pane actions. The rest of Kiwi is there too,
and [the reference](CONTROL_API.md) lists every action, parameter, event and error.

| To | Use |
| --- | --- |
| Read and change settings | `settings-list`, `settings-get`, `settings-set`, `settings-reset`, `themes`, `reload` |
| Press any key's action, including your own `lua:` ones | `actions`, `run-action` |
| Read commands and what they printed | `commands`, `command-output`, `command-history`, `command-stats` |
| Compare, fold, search, look back | `compare-runs`, `compare-texts`, `fold`, `search`, `rewind` |
| See and answer what waits for you | `inbox`, `answer`, `settle`, `menu-bar`, `notch` |
| Show or hide parts of Kiwi | `show overview\|notch\|menu-bar\|quick-terminal\|inbox\|notes\|settings` |
| Notes, pins, projects, notifications, widgets | `notes-read`, `notes-add`, `pins`, `pin`, `pin-control`, `projects`, `open-project`, `notify`, `widgets` |
| Wait | `wait PANE prompt\|command\|text\|exit` |

```sh
kiwi ctl dev settings-set theme nord                       # every open window changes at once
kiwi ctl dev settings-set keybind 'ctrl+shift+y = new-tab' --add
kiwi ctl dev wait 4 command --timeout 60                   # exits 1 when the time is over
kiwi ctl dev wait 4 text --text 'Listening on'
kiwi ctl dev search 'error:'
kiwi ctl dev run-action 1 fold-all
```

`settings-set` writes the configuration file, keeping its comments, and refuses a value
Kiwi would not accept. Events report `settings-changed` with the names, and
`settings-rejected` with the line when a file edited by hand is wrong.

`run-command` waits at most 60 seconds. For one that goes on longer, give `wait PANE command
--after CURSOR` the `cursor` it returned.
[`examples/automation`](../examples/automation) holds scripts to start from: run a command and
get its output and exit status, a tab laid out with a server and its tests, a command run until
it fails, a notification when anything fails, a warning in the title in production folders, a
menu of your own, and a key that runs the tests in a pane beside yours.

An error ends with a code that stays the same between versions, such as
`[not-found]` or `[denied]`. The command exits with 1 for `timeout` and with 2 for the others.

### What a script may do

The socket exists only with `--control`, and only your user account can use it. Every
action has one of five permissions: `state` (windows, titles, settings), `content`
(screens, history, notes), `control` (arrange and show things), `input` (type, answer,
start commands) and `settings`. `--control-access` limits them:

```sh
kiwi --control dev --control-access read-only              # state and content
kiwi --control dev --control-access state,control
```

Without the permission, a request is refused before anything happens. Setting `script`,
`import` or `profile` also needs `input`, because those can start commands. `settings`
can switch off protections such as paste protection, so give it with the same care.
Quitting Kiwi and turning secure keyboard entry on or off are not offered. Nothing reads
the clipboard. Programs in a pane gain nothing through escape sequences.

### Coding agents and MCP

[Let a coding agent work Kiwi](CODING_AGENTS.md) is the guide, for Claude Code and Codex.
`kiwi ctl NAME mcp` speaks the Model Context Protocol on standard input and output, with
one tool for each action. For an agent that only looks:

```sh
claude mcp add kiwi -- kiwi ctl dev mcp --read-only
```

`--access LIST` takes the same permissions as `--control-access`. This limits the tools
of that agent only. An agent that can run shell commands can also run `kiwi ctl`, so
limit Kiwi itself with `--control-access` when that matters.

### Lua hooks

`script = hooks.lua` in the configuration loads a Lua file into the running
Kiwi. A relative path is resolved beside the configuration file. Editing the
script reloads it with the configuration; a script that fails to load is
reported in the configuration status and the previous one keeps running.
`script = ""` turns hooks off. A reload replaces everything the script added, so nothing
runs twice, and panes and their programs carry on. Hooks do not need `--control`: they receive
the same events and call the same actions without opening a socket.

```lua
-- Rename a pane after its working directory.
kiwi.on("cwd-changed", function(event)
  kiwi.rename({ pane_id = event.pane_id, title = event.cwd:match("[^/]*$") })
end)

-- Run when a key binding or palette entry names lua:deploy.
kiwi.action("deploy", function(context)
  kiwi.send_text({ pane_id = context.pane_id, text = "make deploy\r", paste = false })
end)

kiwi.on("*", function(event) kiwi.log(event.kind, event.pane_id) end)
```

| Lua | Effect |
| --- | --- |
| `kiwi.on(KIND, fn)` | Call `fn(event)` for each event of that kind, or of every kind with `"*"`. The event is a copy with the fields listed above plus `kind` and `sequence` |
| `kiwi.action(NAME, fn)` | Define an action that `keybind = ctrl+shift+d = lua:NAME` and `command-palette-entry = ..., action:lua:NAME` reach. `fn(context)` gets the focused `window_id`, `tab_id` and `pane_id` |
| `kiwi.action(NAME, { run = fn, title =, description =, key =, menu =, palette = })` | The same, with its own palette entry, key and, with `menu = true`, a line in the right-click menu. `palette = false` keeps it out of the palette |
| `kiwi.bind(KEY, ACTION)` | Give a key to any action. A `keybind` in the configuration wins |
| `kiwi.menu(TITLE, items)` | Put a [menu in the menu bar](#menus-of-your-own), or add items to one of Kiwi's. `nil` takes it away |
| `kiwi.every(SECONDS, fn)` | Call `fn` every so often, from once a second to once a day. At most 16 |
| `kiwi.status(TEXT, { name =, pane_id = })` | Put up to 80 bytes before the window's title, always or while that pane is active. `nil` takes it away. At most 8, told apart by `name` |
| `kiwi.view(NAME, spec)` | Add a [command view](#command-views), or replace a built-in one of the same name |
| `kiwi.quote(text)` | `text` quoted as one shell word |
| `kiwi.list(params)`, `kiwi.split(params)`, `kiwi.send_text(params)`, ... | One function per control action, named with `_` for `-`, taking the parameters `api describe` reports. Each returns a result or `nil, error` |
| `kiwi.call(ACTION, params)` | The same, by action name |
| `kiwi.log(...)`, `print(...)` | Write to Kiwi's standard error |
| `kiwi.version`, `kiwi.platform`, `kiwi.events`, `kiwi.actions` | The protocol version, `OSX` (LuaJIT's `jit.os`), and the known event and action names |

#### Menus of your own

```lua
local vpn = false
local function show()
  kiwi.menu("Work", {
    { title = "Deploy to Staging", key = "cmd+shift+y", run = function(at)
        kiwi.send_text({ pane_id = at.pane_id, text = "make deploy\r", paste = false })
      end },
    { title = "VPN", checked = vpn, run = function() vpn = not vpn; show() end },
    "separator",
    { title = "More", items = { { title = "Zoom Pane", action = "toggle-pane-zoom" } } },
  })
end
show()
```

Each item has a `title` and one of `run` (a function that gets the focused `window_id`, `tab_id` and
`pane_id`), `action` (anything a `keybind` can name, such as `new-tab` or `lua:NAME`) or `items` (a submenu,
at most three levels). `key`, `enabled = false` and `checked = true` are optional. Calling `kiwi.menu` again
with the same title replaces the menu, which is how a tick or a title changes. With the title `File`, `Edit`,
`View`, `Window` or `Help` the items go into that menu of Kiwi's. A `keybind` in the configuration wins over
`key`. There can be 8 menus and 128 items. An item whose function fails five times in a row is greyed out, a
reload takes the old menus away, and a script with a mistake leaves them as they were.

Hooks run on Kiwi's main thread between frames, so the script runs in a
restricted environment: `string`, `table`, `math`, `bit` and `os.time`,
`os.clock`, `os.date` and `os.difftime`, without files, processes, module
loading, `load`, `debug` or the FFI. Library tables are read-only. Each
callback has 50 ms and at most 256 calls into Kiwi, and loading the script
has 250 ms; `pcall` cannot catch the budget error. A handler, timer or action that
fails five times in a row is disabled until the script reloads. Kiwi queues
at most 1,024 events for hooks and reports any it had to drop. An `events`
call cannot wait inside a hook; use `kiwi.on`.

The time budget is checked between Lua instructions. A single library call,
such as building a very large string with `string.rep`, is not interrupted
and can use as much memory as it asks for. The script is your own
configuration, so this guards against mistakes, not against a hostile script.

Kiwi persists bounded window geometry, split topology, AppKit tab order and
selection, and the active pane on normal live-session changes. Quit Kiwi saves
the complete window arrangement before closing the windows. Kiwi reports I/O failures to
stderr. Successful updates use a temporary file and same-directory rename. It
restores that topology with one fresh default shell per pane at the next launch.
The default snapshot excludes terminal text, command arguments, clipboard data,
and environment values. The default schema is v3 and
the default path is `~/Library/Application Support/io.github.gongahkia.kiwi/workspace-v2.json`.
On the default path, Kiwi
also reads valid v1 and v2 content and upgrades it on the next persistence
update. An explicit `KIWI_LAYOUT_PATH` also supports these migrations. Set
`KIWI_LAYOUT_PERSISTENCE=0` or
`KIWI_LAYOUT_RESTORE=0` to disable one direction, or pass
`--no-restore-layout` to disable both. Malformed, oversized, and future-schema
files are rejected with a diagnostic and never evaluated as code.

When the active shell has emitted a valid OSC 7 `file:` directory, a fresh tab,
split, duplicate, or window starts there only if the URI authority is empty,
`localhost`, or the current machine name (including its short name). Kiwi
percent-decodes the bounded path and lets the child fall back to the process
launch directory if it cannot enter it. Remote or malformed OSC 7 metadata is
never used as a local working directory.

The built-in themes are `kiwi`, `nord`, `light`, `dracula`, `gruvbox-dark`,
`solarized-dark`, `solarized-light`, `tokyo-night`, and `catppuccin-mocha`.
Set `theme = system` to select `theme-dark` (default `kiwi`) or `theme-light`
(default `light`) from the host appearance. `appearance = dark` or `light`
forces that selection; `appearance = system` follows the system
when it reports a change. Explicit `foreground`, `background`, and
`palette-N` values remain in effect across a system-appearance change.

### Ambient mode

With `ambient-mode = true` the colors drift between a day and a night theme as the
day goes by. It is off by default, and takes the place of `theme`, `theme = system`
and `theme-file` while it is on.

| Setting | Default | What it does |
| --- | --- | --- |
| `ambient-schedule` | `sun` | `sun` follows sunrise and sunset, `times` two fixed times, `macos` the light and dark mode of macOS |
| `ambient-place` | `auto` | Where the sun is looked up: `auto` (the main city of the Mac's time zone), a time zone city such as `Berlin`, or a latitude and longitude such as `52.5, 13.4` |
| `ambient-day-at`, `ambient-night-at` | `07:00`, `19:00` | For `times`, and for `sun` if the place cannot be found |
| `ambient-day-theme`, `ambient-night-theme` | `auto` | A built-in theme, or `auto` for `theme-light` and `theme-dark` |
| `ambient-dawn-theme`, `ambient-dusk-theme` | `none` | A built-in theme to pass through on the way |
| `ambient-transition` | `60` | Minutes the drift takes, around the turning point; `0` changes at once. With `macos` it starts when macOS changes and takes at most 5 |

- Sunrise and sunset are worked out on the Mac. Kiwi asks for no location and uses no
  network. Where the sun stays up or down all day, the colors stay with it.
- Text keeps the contrast its two themes give it, up to 4.5:1. Between a light and a
  dark theme the text has to change sides once: it goes from dark to light, or back, at the
  point where both read equally well. The background does not jump.
- `foreground`, `background` and `palette-N` lines stay as written, profiles with their
  own theme keep it, and so do colors that a program has set.
- Programs that ask for colors get those of the moment. Programs that follow light
  and dark mode hear of it once, when the background crosses over.
- Custom shaders run over the drifting picture and are not rebuilt.

`theme-file = /absolute/path/to/theme.conf` is an alternative to `theme` in
the same configuration layer. It loads only local, absolute, NUL-free files of
at most 32 KiB and 256 lines.
The file may contain `foreground`, `background`, `selection-color`,
`search-color`, `hyperlink-color`, `command-region-color`, and `palette-0`
through `palette-255`, all as colours; it cannot include another file, execute
code, or set general configuration. It must provide foreground and background.
An external theme replaces inherited colour overrides; values written after it
in the same configuration layer are explicit overrides.

`osc52-read` remains `deny` by default. Setting it to `allow` permits a
terminal to query the ordinary clipboard through one `c`, `p`, or `s` OSC 52
selector; Kiwi reads at most 65,536 valid UTF-8, NUL-free bytes and replies to
the PTY only after that validation. It is a static session-wide permission, not
a prompt or per-program grant. `osc52-write` remains `false` by default;
setting it to `true` permits only validated, bounded OSC 52 clipboard writes.
OSC 52 addresses the ordinary clipboard and denies clear requests.

Kiwi also uses these two settings for Kitty OSC 5522 MIME data. A program may list offered formats
with either permission setting. To read or write the actual bytes, enable the
corresponding setting in a configuration you use for trusted programs.
Programs can transfer several formats and alias data under another MIME name.
Kiwi stages writes
until completion, caps aggregate staging at 64 MiB, and caps a read at 16 MiB.
Replies carry terminal status codes and preserve request identifiers of up to
128 valid characters. Kiwi maps plain text, HTML, RTF, PNG, JPEG, GIF, TIFF and PDF to
standard pasteboard types. It preserves other MIME names as Kiwi pasteboard
types.
Direct data requests use Kiwi's static grants. A program can enable DEC private mode 5522 to receive the available MIME
types when you paste with Command+V. The program can use the event's token for one
read from the clipboard in the same pane within five seconds, including
when `osc52-read = deny`. Changing the clipboard owner, leaving the pane,
or resetting the mode invalidates the token. Programs that leave this
mode off receive normal text paste, with brackets when requested.
[Kitty clipboard protocol](https://sw.kovidgoyal.net/kitty/clipboard/)

On macOS, programs that support kitty's drag-and-drop protocol (OSC 72), such
as yazi, can accept drops. While such a program asks for drops, dragging files
or text over its pane reports the drag's position to the program, and dropping
gives it the dropped `text/uri-list` or `text/plain` data. Drops on other panes
keep pasting the dropped file paths. Kiwi does not yet let programs start
drags, and it does not transfer files from another machine.
[Kitty drag-and-drop protocol](https://sw.kovidgoyal.net/kitty/dnd-protocol/)

`osc9-notifications` and
`osc9-progress` are also `off` by default. Setting either to `system` allows a
validated typed request to reach macOS. Progress
states `0`/`1`/`2`/`3`/`4` mean clear/normal/error/indeterminate/paused, and
`osc9-progress = system` shows them in a per-window native titlebar indicator. When either notification policy is enabled, macOS asks for
alert permission from that trusted configuration choice, not from a terminal
escape sequence. Once granted, Cocoa sends one replaceable local notification
per window and removes it on teardown; system settings or Focus can still
suppress or delay delivery. Requests arriving before permission resolves, or
after it is denied, are rejected without retaining their terminal body. Kiwi
never logs the terminal-supplied notification text. Clicking a notification
brings its window to the front and focuses the pane that sent it. While that
window is in front, macOS lists the notification without showing a banner.

`notify-on-command-finish` is separate from OSC 9. It consumes only Kiwi's
observed OSC 133 `C` (command execution) and `D` (completion) lifecycle, never
the command or its output. `never` is the default; `unfocused` submits only
when the completing pane/tab is not focused; `always` also submits while it is
focused. `notify-on-command-finish-after` is an integer threshold from zero to
86,400 seconds and defaults to five. The elapsed time is measured between
host-observed `C` and `D` markers, so it is advisory rather than an audited
process-duration measurement. A qualifying completion submits a fixed local
message (with an optional numeric exit status) to the same host notification
bridge as configured OSC 9 notifications. System settings can still suppress
it, and a permission-pending or denied request reports its bounded rejected result once.
`KIWI_NOTIFY_ON_COMMAND_FINISH` and
`KIWI_NOTIFY_ON_COMMAND_FINISH_AFTER` accept the same values for a single
launch.

For example, a source checkout can still use environment-only configuration:

```sh
KIWI_FONT_FAMILY='Noto Sans Mono' \
KIWI_FONT_PX=18 \
KIWI_SCROLLBACK=4000 \
KIWI_AMBIGUOUS_WIDTH=2 \
make run
```

An extracted artifact accepts the same variables before its launcher:

```sh
KIWI_FONT_PX=18 ./kiwi-<version>-<target>/bin/kiwi -- /bin/sh
```

The documented settings are intentionally small:

| Variable | Default | Effect |
| --- | --- | --- |
| `KIWI_FONT` | unset | Readable `.ttf` font path, instead of Fontconfig family selection. |
| `KIWI_FONT_FAMILY` | `JetBrains Mono` | Bundled default, or an installed primary family resolved by Fontconfig. Use `monospace` for the system default. |
| `KIWI_FONT_PX` | `20` | Base font pixel size before GLFW content-scale adjustment. |
| `KIWI_LIGATURES`, `KIWI_CALT` | disabled | Set either to `1` to request standard ligatures or contextual alternates. |
| `KIWI_AMBIGUOUS_WIDTH` | `1` | Ambiguous-width policy: use the documented `1` or `2` setting. |
| `KIWI_SCROLLBACK` | `50000` | Primary-screen retained line limit. |
| `KIWI_SELECTION_COLOR` | `#5E81AC70` | Selection highlight, `#RRGGBB` or `#RRGGBBAA`. |
| `KIWI_SEARCH_COLOR` | `#EBCB8B70` | Current scrollback-search highlight, in the same format. |
| `KIWI_HYPERLINK_COLOR` | `#88C0D0FF` | OSC 8 hyperlink underline, in the same format. |
| `KIWI_COMMAND_REGIONS` | disabled | Set to `1` for the built-in visible command/output separator pass. |
| `KIWI_COMMAND_REGION_COLOR` | `#88C0D055` | Command-region separator color, in the same format. |
| `KIWI_SHELL_INJECTION` | `auto` | Set to `none` to disable automatic initial Bash/Zsh/fish/Nushell integration. |

Kiwi injects the versioned Bash, Zsh, fish, and Nushell snippets into its initial
default shell by default, without editing a dotfile. Set
`shell-integration = none` or `KIWI_SHELL_INJECTION=none` to disable it.
Switched shells and explicit commands remain manual; follow
[SHELL_INTEGRATION.md](SHELL_INTEGRATION.md) for source blocks, removal, and
the explicit `kiwi-ssh` remote-terminfo workflow.
The source checkout keeps those snippets in `integrations/v1/`; an extracted
artifact keeps the same versioned directory at `share/kiwi/integrations/v1/`.

### Release-mode defaults

The packaged launcher forces release mode. It ignores development shader reload
and keeps pass metrics/budgets, GPU timestamp instrumentation, renderer
inspector settings, and Command+F2 to F5 debug shortcuts off even if their corresponding
environment variables are inherited. `KIWI_DEVELOPMENT=1` is only a source
development route and requires an explicit `KIWI_DEV_SHADER_PATH`; it is not a
release customization mechanism. Trusted local render extensions remain an
explicit opt-in in either mode.

## Safe mode and support

To rule out every configured render extension, start with `--no-extensions`:

```sh
KIWI_RENDER_EXTENSIONS=local.example \
  make run ARGS='--no-extensions -- /bin/sh'
./kiwi-<version>-<target>/bin/kiwi --no-extensions -- /bin/sh
```

Safe mode bypasses the module list before any extension is loaded and also
bypasses extension-cap environment parsing. It does not disable built-in
terminal behavior, change the child command, or provide a sandbox for code
outside Kiwi. If the problem persists in safe mode, capture the smallest child
command that reproduces it.

`kiwi doctor` is the first support command. It is local and offline; its JSON
bundle is capped at 64 KiB and excludes terminal, clipboard, shell, and
arbitrary environment content. Review a bundle before sharing it:

```sh
make doctor ARGS='--json --bundle kiwi-support.json'
./kiwi-<version>-<target>/bin/kiwi doctor --json --bundle kiwi-support.json
```

The report is a fresh environment probe, not an attachment to a running
terminal session. It cannot recover terminal content or prior diagnostics.
[SUPPORT.md](SUPPORT.md) lists the report fields and the minimum useful issue
context.

### Opt-in diagnostics report

`kiwi doctor` checks the machine. The diagnostics report covers everyday use
over time instead: it records what Kiwi could not handle. It is off by default.
To turn it on, add this line to your configuration:

```
diagnostics-report = true
```

You can also launch Kiwi once with `KIWI_DIAGNOSTICS=1`.

While it is on, Kiwi records two things:

- **Unknown escape sequences.** Each sequence Kiwi ignored is recorded by name
  only, for example `CSI ?5522h` or `OSC 72`. A name keeps the sequence's
  family, its number parameters and its final character. Any text the sequence
  carried is dropped.
- **Crashes.** Only the first line of the error is kept, with your home folder
  shown as `~`.

When Kiwi exits, it adds the session to a single local file:

- `~/Library/Application Support/io.github.gongahkia.kiwi/diagnostics.json`

Nothing is sent anywhere. To see the totals, run:

```sh
make run ARGS='--report'
./kiwi-<version>-<target>/bin/kiwi --report
```

This prints the platform, the number of sessions, the Kiwi versions used, each
unknown sequence with how often it appeared, and any crashes. Read it, then
paste it into an issue or message if you choose. The report never holds
terminal contents, commands, window titles or clipboard data. Delete the file
to start over.

## Maintained render-extension examples

Kiwi discovers no extension by default, has no marketplace, and makes no
network request to install one. The maintained API v1 examples are limited to
the two modules below. They are trusted local Lua code, not a security sandbox,
and neither can draw or allocate GPU resources under API v1.

| Module | API | Reads | What it demonstrates | Constraints |
| --- | --- | --- | --- | --- |
| `kiwi.renderer.samples.damage_observer` | v1 | `terminal.damage`, `frame.timing` | A semantic observer that requests one 250 ms redraw only after terminal damage. | It owns no GPU state or overlay and must not schedule another idle redraw. |
| `kiwi.renderer.samples.command_region_observer` | v1 | `terminal.command_regions`, `frame.timing` | A semantic observer that retains the current visible boundary count. | It owns no GPU state or drawing capability; useful boundaries require terminal OSC 133 data, such as Kiwi's automatic initial-shell integration or a manual switched-shell setup. |

Enable exactly one sample from a source checkout with `KIWI_RENDER_EXTENSIONS`:

```sh
KIWI_RENDER_EXTENSIONS=kiwi.renderer.samples.damage_observer \
  make run ARGS='-- /usr/bin/printf "sample extension\n"'

KIWI_COMMAND_REGIONS=1 \
KIWI_RENDER_EXTENSIONS=kiwi.renderer.samples.command_region_observer \
  make run
```

Set `KIWI_RENDER_EXTENSIONS` to a comma-separated list to opt into multiple
trusted modules. Disable all of them with `--no-extensions` as shown above, or
remove a module from that variable before restarting. API v1 requires every
declaration to use `api_version = 1`; a new API version needs an explicit
compatibility review rather than an assumed fallback.

`KIWI_EXTENSION_MAX_PASSES` limits optional passes (default `32`) and
`KIWI_EXTENSION_MAX_ANIMATION_HZ` limits optional redraw cadence (default
`60`, valid from `1/60` through `60`). A failing optional callback is disabled
for the current renderer lifetime; built-in passes remain separate. See
[RENDERER_API.md](RENDERER_API.md) for validation, lifecycle, diagnostics, and
the complete API v1 capability boundary.

## Colour emoji and fallback fonts

Kiwi renders bitmap colour emoji with Apple Color Emoji. Flags, skin tones and joined emoji use the font's shaping support.
Emoji keep their artwork colours and fit within their terminal cells.

Font size changes work with bitmap-only strikes. Bold and italic do not distort
colour artwork. A missing character displays `?` without changing the text you
copy. Newer COLRv1 colour fonts, with gradients, are drawn in colour too.
OpenType SVG fonts are not implemented. Details
and limits are in [TEXT.md](TEXT.md).

## Current limits

Kiwi advertises 256 indexed colours and direct RGB SGR through its
`xterm-kiwi` terminfo entry and `COLORTERM=truecolor`; this is not full xterm
or VT certification. Its supported target is macOS, with a verified
arm64 source path. It has a bounded macOS
NSAccessibility element, but no validated end-to-end screen-reader result,
an OSC 52 prompt policy, full
text indexing, command execution UI, or controlled-remote SSH qualification. The
current, precise limits are maintained in the [conformance matrix](CONFORMANCE.md),
[text contract](TEXT.md), [accessibility contract](ACCESSIBILITY.md), and the
[technical reference](REFERENCE.md#deliberate-limits).

## Everyday pane and text controls

Function keys, Shift+Tab, and arrows, Home, End, Delete and Page keys held with
Shift, Control or Option reach programs in xterm's form. On a Mac keyboard,
hold **fn** for F1 to F12 unless System Settings makes them standard function
keys. Option+Left and Option+Right move by word in shells. Shift+Page Up and
Shift+Page Down scroll Kiwi instead.

Kiwi exposes these actions through the command palette,
configuration bindings, and native Edit/View/Window menus.

| Operation | Default shortcut | Config action |
| --- | --- | --- |
| Previous tab | Ctrl+Shift+Tab | `previous-tab` |
| Focus adjacent pane | Ctrl+Alt+Arrow | `focus-pane-left/right/up/down` |
| Move nearest divider by two cells | Ctrl+Alt+Shift+Arrow | `resize-pane-left/right/up/down` |
| Swap with adjacent pane, keeping focus | Command palette | `swap-pane-left/right/up/down` |
| Zoom active pane / restore splits | Ctrl+Shift+Z | `toggle-pane-zoom` |
| Undo close | Command+Shift+T or Ctrl+Shift+Alt+T | `undo-close` |
| Equalize all dividers | Command palette | `equalize-splits` |
| Cycle panes | Command palette | `next-pane`, `previous-pane` |
| Increase / decrease / reset font | Ctrl+Plus / Ctrl+Minus / Ctrl+0 | `increase-font-size`, `decrease-font-size`, `reset-font-size` |
| Oldest history / live output | Ctrl+Shift+Home / End | `scroll-to-top`, `scroll-to-bottom` |
| Clear saved history, preserve screen | Ctrl+Shift+K | `clear-scrollback` |
| Select retained text | Ctrl+Shift+A | `select-all` |
| Enter / leave vi navigation | Ctrl+Shift+Space | `toggle-vi-mode` |

### Selecting, copying and pasting

- Drag to select. Hold the pointer above or below the text to keep scrolling
  through history; the further away, the faster. New output does not move the
  start of the selection.
- Double-click selects a word, keeping paths, URLs and flags whole.
  Triple-click selects a whole line, even where it wrapped. Keep dragging to
  extend by words or lines.
- Shift-click extends the selection to that point. Option-drag selects a
  rectangle.
- In programs that use the mouse, hold Shift while dragging.
- Lines that wrapped on screen are copied as one line. Spaces at the ends of
  lines and blank lines at the end are left out; set
  `clipboard-trim-trailing-spaces = false` to keep them. Rectangles keep theirs.
- `copy-on-select = true` copies as soon as the mouse is released. It is off by
  default, since it replaces what is on the clipboard.
- Copies keep colours, bold, italics, underlines and web links when pasted into
  a document or mail, and stay plain text everywhere else. Default colours are
  left out, so text stays readable on a white page. Selections over 1 MiB copy
  as plain text. `copy-format = plain` always leaves the formatting out.
- Copying a selection sends a shine across it. `copy-animation = false` turns it
  off, and it is skipped when macOS is set to reduce motion.
- The title bar, find bar and sheets are dark or light to match the terminal's
  background. `window-theme = system` follows macOS instead, and `light` or
  `dark` fixes it.
- One copy or paste can hold up to 16 MiB.
- Typing or pasting while scrolled up returns to the prompt. Line breaks reach programs that do not mark
  pasted text as Return.

A plain click in the command you are typing moves the cursor there, including
across a wrapped line. It needs shell integration. Kiwi sends the shell arrow
keys, or the click itself to shells that ask for it, such as fish 4. Clicks on
another line of a multi-line command, or on a greyed-out suggestion, do nothing
unless the shell handles clicks itself. `cursor-click-to-move = false` turns it
off.

Command+C/V/A copy, paste, and select all; Command+F starts search;
Command+G and Command+Shift+G navigate results; Command+K clears history;
Command+Plus/Minus/0 controls font size; Command+Comma opens configuration.
Command+T/N/W creates a tab/window or closes the pane, Command+O opens a project, Command+D splits right,
Command+Shift+D splits down, and Command+Shift+Enter toggles pane zoom.
Hold Command and scroll up or down over the terminal to change font size. Each
native tab has its own zoom level.
Use Ctrl+0 or Command+0 to return to the configured font size.
Configuration bindings override these defaults, including `cmd+c=none`.
The `copy`, `paste`, `search`, `search-regex`, `search-next`, and `search-previous` actions can also
be assigned to custom bindings or palette entries.

Find starts with Command+F or Ctrl+Shift+F. Use the **Find Regular
Expression** palette action, Ctrl+Shift+Alt+F, or Command+Option+F to
start a regex query. Alt+R toggles literal/regex mode while editing and preserves
the query. Enter searches forward; Shift+Enter searches backward. Escape clears
Find and cancels pending work. Clipboard paste goes into the query while editing.
Find opens an AppKit search field over the active pane. Narrow panes use the
inline Find bar, and very small panes show Find status in the window title.
Restart Find
after output or resizing invalidates the results.

Matching is case-sensitive over Unicode scalars, without normalization or case
folding. Soft-wrapped rows form one logical line; hard newlines separate searches.
Results expand to whole grapheme cells. Regex supports `.`, anchors, classes,
groups, alternation, greedy repetition, ASCII `\d`/`\w`/`\s` and word boundaries.
It uses leftmost-longest matching; backreferences, lookaround, lazy quantifiers
and Unicode property escapes are rejected. Literal matches can overlap; regex
matches do not overlap. Erased trailing cells are excluded; printed spaces remain.

Limits are 1,024 query bytes, 512 compiled states, 32 group levels, repetition
counts through 128, 65,536 scalars per logical line, 256 retained matches, and
33,554,432 work units per search. A limit produces an explicit partial-result
status. Work yields between event-loop slices; Escape does not wait for the
whole history. These are bounded scans, without an index or live incremental
updates as new terminal output arrives. See [the search contract](CONFORMANCE.md#scrollback-search).

Vi mode uses a separate, nonblinking cursor over the current screen and retained
history. It never moves the application's cursor. Toggle it with
Ctrl+Shift+Space or **Toggle Vi Mode** in the palette. `i` or Ctrl+C exits and
returns to live output; Escape cancels a motion, selection, or Find query.
Applications requesting all keys through Kitty's keyboard protocol own the
activation shortcut; the palette remains available. Once vi is active, global
product shortcuts remain available and vi owns command text, repeats, releases,
and pointer events. Clipboard paste is disabled unless editing a Find query.

| Vi command | Effect |
| --- | --- |
| `h j k l` / arrows | Move by whole grapheme cells or physical rows |
| `w b e` / `W B E` | Next word, previous word, word end; uppercase uses whitespace-separated words |
| `0 ^ $` / Home / End | Row start, first nonspace cell, last occupied cell |
| `gg G` | Oldest / newest retained row; a numeric prefix chooses a row |
| `H M L`, `zz` | Top / middle / bottom of viewport; center cursor |
| Ctrl+B/F, Page Up/Down; Ctrl+U/D | Page; half page |
| Ctrl+Y/E | Scroll one row |
| `v V`, Ctrl+V, Alt+V | Character, logical-line, rectangular, word selection |
| `y` | Copy selection and clear it after a successful clipboard write |
| `f F t T`, `; ,` | Find a character forward/backward, stop on/before it, repeat/reverse |
| `%` | Find matching bracket, including nested brackets |
| `/ ?`, `n N` | Regex Find forward/backward from the cursor; repeat/reverse result navigation |
| Enter | Open the explicit OSC 8 hyperlink under the vi cursor |

Numeric prefixes are bounded at 9,999. Scanning motions yield after at most
4,096 work units per slice and stop at 8,388,608 total units with a visible limit
status. Line and word selections expand across soft wraps with the same limits;
incomplete selections cannot be copied. Output changes cancel pending scans; history eviction clamps the cursor
and clears selections whose anchor was removed. Resize remaps the cursor and
ordinary selection; rectangular selections clear because their geometry changes.
Rectangular copy includes spaces and separates physical rows with newlines.
Both copying and highlighting expand a cut wide character to its full cell span.
This is terminal navigation, without Vim editing, registers, or macros.

`make vi-smoke` checks live host input against a raw PTY receiver and a private
clipboard bridge. `make selection-smoke` checks rectangular and linear highlight
coverage through native GPU framebuffer readback; both require a graphical session.

**Open URL Hints** in the palette labels links in the current viewport.
Command+Shift+U opens links and Command+Shift+Option+U starts **Copy URL
Hints**. Type a displayed label to preview its destination in the
window title, then press Enter to open or copy it. Tab/Shift+Tab and Up/Down cycle
the remaining labels. Backspace removes a typed letter; Escape or Ctrl+C cancels;
Ctrl+R rescans. Ctrl+Shift+C or Command+C copies the selected destination in either
mode. Typing a label never opens a link by itself. With only one result, Enter
activates it directly. Press Escape to leave
Command Output before invoking URL Hints on the terminal viewport.
Labels stay on screen while new output arrives or scrolls their lines, as
long as those lines are unchanged; a link that scrolls out of view loses its
label without renumbering the others. If output rewrites a labeled line,
clears the screen, or the window resizes, the hints are cancelled. Press
Ctrl+R to rescan.

Discovery recognizes ASCII `http://`, `https://`, and `mailto:` text and eligible
OSC 8 links. An OSC 8 link's actual destination takes precedence over displayed
text. URLs can cross soft wraps and viewport edges; only intersecting links get
labels. Trailing sentence punctuation and unmatched closing brackets are trimmed
from plain-text URLs. The URL opener accepts HTTP, HTTPS and mailto.
Existing Ctrl+Shift+O opens the
explicit link under the application cursor without entering hints mode.

Hints retain at most 256 links with destinations up to 2,048 bytes. Discovery yields
after 4,096 work units and stops at 262,144 units with a visible partial-result
status. Most labels have one or two letters; densely packed one-cell links use
pages of single letters, navigated with Page Up/Down. Output, scrolling, resizing
or changing screens invalidates the targets; Ctrl+R restarts from the new view.
Applications requesting all Kitty keys own the activation shortcut; use the
palette in that case. Once active, hints capture text, repeats and releases before
child protocol encoding and preserve ordinary text selection and vi mode.

**Regex Hints** in the palette labels visible text using your own rules.
Configure up to eight rules in the Kiwi config and press Command+Shift+comma to reload.
The optional keybind below opens the same picker.

~~~text
hint-regex = copy | \bKIWI-[0-9]+\b
hint-regex = open-path | \./[A-Za-z0-9._/-]+\.md
hint-regex = open | https://example\.org/[^ ]+
keybind = ctrl+alt+h = regex-hints
~~~

Choose a label and press Enter. **copy** copies the matched text,
**open** passes a supported URL to the desktop, and **open-path** uses the
desktop file opener. Relative paths use the pane's locally reported OSC 7
working directory. Paths in a pane reporting a remote directory remain
available to copy. Patterns use Kiwi's bounded Find regex syntax and can
span soft wraps. Zero-width matches are skipped and the first configured
rule takes precedence where results overlap. URL Hints remains available
separately for ordinary links and OSC 8 destinations.

`make hints-smoke` checks native host input against a raw PTY receiver with private
opener/clipboard substitutes. `make hints-framebuffer-smoke` verifies badge pixels
even with a saturated glyph cache. `make bench-hints HINT_HISTORY=10000` measures
bounded model work with retained history and dense OSC 8 targets; it does not
measure input-to-display latency.

Font size changes apply to the current window without editing the configuration.
Reset restores the last successfully loaded configured size. Sizes that cannot fit
all existing panes are rejected. Zoom is temporary and is not saved in the layout;
opening or closing a split restores the split view. Divider ratios and focus are
saved when layout persistence is enabled. Directional focus stops at the edge;
cycling panes wraps within the current tab. Copying omits unused padding at line
ends while preserving printed spaces and Unicode grapheme text.

`make interaction-smoke` exercises live pane creation, focus, resizing, zoom,
font reset, and search through the native action bridge. It requires a graphical
session and always disables layout restore and persistence.

## Command tools

These actions are available through the command palette on the WGPU terminal.
Use Command in place of Ctrl for the default macOS shortcuts.

- **Compose Command** (`Ctrl+Shift+E`) opens a multiline editor for the current
  shell prompt. Type or paste a draft, use arrow keys, Home and End, or click
  to move the caret. Enter adds a new line. Ctrl+Enter inserts the draft into
  the shell's current input for review. Ctrl+Shift+Enter inserts it and sends
  Enter. Escape closes the editor. The same foreground prompt and bracketed
  paste mode are required at submission. Use a fresh prompt to run a draft by
  itself. The editor retains up to 8 KiB while open.
- **Copy Command Output** (`Ctrl+Shift+Y`) copies output from the most recent
  completed command or the command selected with the existing prompt/output
  navigation shortcuts. **Page Command Output** (`Ctrl+Shift+Alt+Y`) opens a
  read-only view. Page Up and Page Down move through the output, Left and Right
  reveal long lines, and Ctrl+C copies the complete output. The command header
  and any recorded exit status stay visible as you scroll. The header uses the
  retained input or its echoed prompt line, and falls back to the block number.
  Both actions read retained primary-screen text between OSC 133 markers. Copy
  allows 16 MiB and the pager allows 256 KiB.
- In **Command Output**, press Ctrl+F or click the Find field and type to search
  the open block. Find uses literal text with ASCII case folding. Enter moves
  to the next match, Shift+Enter goes back, and Ctrl+L toggles matching lines.
  Escape clears Find and returns to the previous scroll position. Press Escape
  again to close the pager.
- **Copy full output** always copies the entire block, even with a
  filter or selected query text. The inline pager in tight splits uses Shift+Left and Shift+Right to scroll while editing Find.
- **Browse Command Blocks** (`Ctrl+Shift+Alt+B`) lists completed commands with
  their exit status and a retained output preview. Type to filter, use Up and
  Down to select a block, and press Enter to open its output.
- **Compare With Previous Run** (no default key; bind `compare-command-output`)
  shows what changed since the last time you ran the selected or most recent
  command in this pane. Added lines are green and marked `+`, removed lines are
  red and marked `-`, and long unchanged stretches are folded. The first line
  counts the changes, and the next ones name tests that newly fail or newly
  pass when both runs printed a result for them (Go `-v`, Cargo, pytest `-v`,
  unittest `-v`, XCTest, TAP and Jest files). Durations, clock times, dates and
  `0x` addresses are ignored when matching lines, and the new text is shown. A
  bare `12:34` still counts as a change, because many tools print line and
  column that way. Zsh, fish and Nushell tell Kiwi the exact command line. In
  Bash the echoed prompt line has to match, so a clock in the prompt prevents a
  comparison. Both outputs must still be in scrollback, be at most 256 KiB,
  and differ by at most 500 lines.
- **Open Result Table** (`Ctrl+Shift+B`) inspects the latest table in the pane.
  Type to filter, use Up and Down to select a row, and use Left and Right or
  click to select a column. Ctrl+S sorts by that column as text. Ctrl+C copies
  its value and Ctrl+Shift+C copies the entire selected row as TSV.

Scrollback Find and Command Output use an AppKit
search field and controls over the Metal-rendered pane. Command+F opens
scrollback Find in the active pane, or focuses Find when Command Output is
open. Enter and Shift+Enter move through matches. The Regex button switches
scrollback Find to regular expressions. In Command Output, use the Matching
lines button or Command+L to filter, and Copy full output to copy the entire
block. Command+C copies selected query text in the search field. Escape clears
Command Output Find and returns focus to the output. Press Escape again to
close Command Output. Tight panes use Kiwi-drawn controls for Find and Command Output. Compose
Command opens an AppKit multiline editor. Command+Return inserts the draft
for review and Command+Shift+Return runs it. Browse Command Blocks
and Result Table use AppKit tables. Filter the list, select a command, and press
Return to open its output. In Result Table, choose a field to copy or sort
with Command+S, or click a column header to sort by that column. Command+C
copies the field, and Command+Shift+C copies the selected row as TSV.

Send an opt-in result from a program that produces TSV with a header row.
From an installed Kiwi shell, use `producer | kiwi --table`. From a checkout,
use `producer | make -s table` with Make pointed at the project directory.
For example, `printf 'File\tStatus\nREADME.md\tmodified\n' | make -s table`.
Results arrive as rows are produced and stay in the pane's memory. Each pane
keeps the latest result, up to 16 columns, 4,096 rows and 1 MiB. Fields are
UTF-8 text. For full detail on a truncated cell, copy the field. A direct
Kiwi terminal session is the supported route for the table control sequence.

### Command views

**View Command Output** (action `view-command-output`; no default shortcut)
turns the selected or most recent command's output into a list you can act on.
Bind it with, for example, `keybind = cmd+alt+v = view-command-output`.
It needs shell integration.

Up, Down, Page Up, Page Down, or a click select a row. The second line shows
what the keys do for that row. Enter or a double-click runs the main action.
Command+C copies the row and Escape closes the list.

Keys marked `…` can lose work or change something that is hard to undo. They
only put the command at the prompt. Read it, then press Return yourself.

| Key | Meaning |
| --- | --- |
| Enter | The main safe action: show, diff, switch, view a file at its line, go to a folder, open a link |
| `y`, `i` | Copy the item, or insert it at the prompt, quoted |
| `e`, `o` | Edit in `$EDITOR` at the line, or open in the default app |
| `d`, `l` | Diff or details; log or list |
| `s`, `u` | Stage, unstage (git). The list opens again with the new status |
| `x…` | Discard, delete, remove, stop or quit |
| `r` | Run a git command again without its pager |
| Left, Right | Choose between several items in one row |

Lists for particular commands:

| Command | Keys besides the shared ones |
| --- | --- |
| `git status` | Enter/`d` diff, `s` stage, `u` unstage, `x…` discard or delete |
| `git log`, `git reflog` | Enter show, `d` diff to now, `c…` check out, `p…` cherry-pick, `x…` reset |
| `git branch` | Enter/`c` switch, `l` log, `d` diff to now, `x…` delete |
| `git diff`, `git show`, `git stash show` | Enter view at the line, `d` diff the file, `s` stage, `u` unstage, `x…` discard |
| `git stash list` | Enter/`d` show, `a…` apply, `p…` pop, `x…` drop |
| `git tag` | Enter show, `l` log, `d` diff to now, `c…` check out, `x…` delete |
| `git remote -v` | Enter branches, `f` fetch, `o` open the web page, `x…` remove |
| `git worktree list` | Enter go there, `d` diff to now, `x…` remove |
| `git blame` | Enter show the commit, `e` edit at the line |
| `ls`, `eza` | Enter view or go there, `x…` delete a file |
| `grep`, `rg`, `ag`, `git grep` | Enter view at the line, `e` edit there |
| `ps`, `lsof` | Enter show the process, `x…` quit it |
| `docker ps`, `podman ps` | Enter logs, `d` inspect, `t…` shell, `s…` stop, `x…` remove |
| `docker images` | Enter history, `d` inspect, `x…` remove |
| `kubectl get` | Enter describe, `l` logs, `x…` delete |
| `brew list`, `brew leaves`, `brew outdated` | Enter info, `u…` upgrade, `x…` uninstall |
| `brew services` | Enter info, `s…` start, `a…` restart, `x…` stop |
| `npm outdated` | Enter info, `u…` update |

Any other command gets a general list: file names (with a line number, as
compilers and test runners print them), folders, links, commits, process
numbers, ports, and the cells of a table with a header in capitals. A file or
folder is offered only if it exists on this Mac, looked up from the folder the
command ran in. If nothing is recognised, Kiwi says so and the lines can still
be copied.

Git shows long output in a pager, which leaves little or nothing on the
screen. The list then offers to run the same command with `git --no-pager`,
limited to 200 commits or 5,000 lines. Your git settings are not changed.

Kiwi refuses to run a key's command when the shell has moved to another folder
or something is typed at the prompt. It only fills in the prompt when it is
not sure which folder the output belongs to, when the command line was too
long to read back whole, and when a name contains a quote or a backslash. It
does not type a name that contains a line break or other control character.
Views read the command from the screen, so `clear; git status` or an unusual
prompt can hide it; that output gets the general list. Commands are written
for zsh, Bash and fish. Nushell has no `&&`, so staging reports an error there.

Add your own in the [hooks file](#lua-hooks):

```lua
kiwi.view("deploys", {
  match = "deploy list",             -- or a list of commands
  title = "Deploys",
  table = true,                      -- read the header; its words name the fields
  item = "id",                       -- what y and i use
  keys = {
    { key = "enter", title = "Show", command = "deploy show {id}" },
    { key = "x", title = "Cancel", command = "deploy cancel {id}", confirm = true },
  },
})

kiwi.view("todo", {
  match = "todo", after = "todo",
  parse = function(text, info)       -- info: label, exit_status, directory, args
    local rows = {}
    for number, name in text:gmatch("(%d+) ([^\n]+)") do rows[#rows + 1] = { text = name, id = number } end
    return rows
  end,
  keys = { d = { title = "Done", command = "todo done {id}", refresh = true } },
})
```

- `match` compares whole words: the program, then its subcommands. Options in
  between and prompt text before it are ignored. Your views are tried first.
- `table = true` needs a header in capitals. For any other header, list its
  words: `table = { "Name", "Status" }`. `CONTAINER ID` becomes the field
  `container_id`, and `fields = { id = "container_id" }` adds another name.
- `parse` returns rows with a `text` and any fields. The fields `path` (with
  `line`), `url`, `hash`, `pid` and `port` get the shared keys by themselves.
- A key has one of `command`, `run` or `action`. In `command`, `{field}` is
  filled in and quoted; the key is hidden on rows without that field. `run` is
  a function that takes the row and returns a command; quote with
  `kiwi.quote`. `action` is `copy`, `insert`, `open-file` or `open-url`.
- **A key runs its command at once unless it has `confirm = true`.** Set it on
  anything you would not want to run by accident.
- `refresh = true` runs `after` once the command succeeds and opens the list
  again. `when = "field"` shows a key only on rows with that field.
- `parse` and `run` can use `kiwi.log` and `kiwi.quote` but not the rest of
  `kiwi`. Limits: 32 views, 16 keys each, 2,048 rows, 512 bytes per row, 3 KiB
  per command and 256 KiB of output.

## Command palette

Command+Shift+P on macOS opens it. Type a few letters of what you want, in order: `nt` finds
New Tab, `gst` finds `git status`, `split r` finds Split Right. Capitals and accents don't
matter. Starts of words and letters in a row count most, and the letters that matched are
marked. Words are also looked up in the grey text beside the title, so `contrast` finds the
Appearance page. Return or a click chooses; the line at the bottom says what that does.

Before you type, it lists your recent commands, then open tabs, actions with their shortcuts,
saved projects and the pages of Settings.

- **Recent commands** are typed at the prompt for you to check, and never run. They are
  searched as far back as the history goes. They are left out when the shell is not at its
  prompt, as while a program runs, and when it has no bracketed paste. A sign marks one that
  failed the last time. One with several lines is shown on one.
- `palette-recent-commands` (default 8, at most 50) is how many show before you type;
  `0` leaves commands out altogether.
- `palette-show` lists what else to offer besides actions: `tabs`, `projects` and
  `settings`, or `none`.

### Command history

Kiwi notes each command that finishes, for recent commands and [Command Stats](#command-stats):
the command, its folder, when it ran, how long it took and its exit status. Never its output.

| `command-history` | |
| --- | --- |
| `session` (default) | In memory. Gone when Kiwi quits. |
| `saved` | Also in `~/Library/Application Support/io.github.gongahkia.kiwi/command-history`, which only you can read. It stays on this Mac. |
| `off` | Nothing is noted, and recent commands and Command Stats stay empty. |

A saved history holds at most about 10,000 commands from the last `command-history-days`
(default 90, `0` for no limit). **Clear History…** in Command Stats empties it and deletes the
file. Changing the setting does not: the file stays until you clear it. Turning `saved` on
keeps what this launch has already noted.

Commands typed after a space are never noted. Neither are ones that look as if they hold a
secret, such as `--token abc`, `PASSWORD=abc`, a password in an address, or a known kind of
key. This is a guess from the text: it also leaves out some harmless commands, and it cannot
know every secret. Put a space in front of a command you want to keep out.

The shell has to report the command: zsh, fish and Nushell do so with Kiwi's
[shell integration](#configuration), Bash does not. A shell on another computer counts too
when it has the integration.

## Command stats

**Window > Command Stats**, or `Command Stats` in the palette (`show-command-stats`), shows
what you run most, what is slow, what fails and where the time goes: today, in the last 7 or
30 days, or in all. Choose a folder to count only what ran there and below it, and
**Programs** to count `git status` and `git diff` together.

- *Usually takes* is the middle value: half the runs took less.
- Editors, pagers and other full-screen programs count as commands but not as time.
- A command stopped with Control-C counts neither as failed nor as passed.
- Red in a bar is the part that failed. Point at it for the numbers.
- A double click or Return types the command at the prompt of the window you came from.

It covers what the [command history](#command-history) holds, so by default only since Kiwi
started. **Keep on This Mac** sets `command-history = saved`.

## Pane overview

Pinch two fingers together on the trackpad, press Shift+Command+\ or choose
**Window > Pane Overview** to see every pane of every Kiwi window at once, as
live pictures grouped by window. Panes that share a tab sit on one tray. The
command palette has it too, and `show-overview` is the action to bind.

Each card says what the pane is, how long its command has run, and where:

- An orange ring and **Waiting for you**: a program such as a coding agent
  reported that it needs you, with its own words below. See
  [program status](#program-status-and-progress).
- Red: the last command failed, with its exit status, or a program reported an
  error.
- Blue: running. Green: a program finished and you have not looked yet.

| Do this | To |
| --- | --- |
| Click a card, or press Return | Go to that pane |
| Arrow keys | Move the selection |
| Type | Show only panes whose title, folder, command or state match, such as `waiting` |
| Tab, Shift+Tab | Go through the panes that wait for you, or all of them if none does |
| Esc, a pinch out, a click beside the cards, or the shortcut again | Go back to where you were |

Pictures are refreshed up to four times a second while the overview is open and
only when a pane printed something. Closed, it does nothing. Inline images,
ligatures and custom shaders do not appear in the pictures. With Reduce Motion
on, it fades instead of moving. A quick terminal appears once you have shown it.
`overview-pinch = false` leaves the pinch alone and keeps the rest.

## Peek

Hold Command and rest the pointer on something in the terminal to look at it
without opening it:

- **A file:** its first lines, or the lines around `path:line` with that line
  marked. A file of another kind shows its type and size.
- **An image:** the picture and its size.
- **A folder:** what is in it.
- **A color** such as `#1e90ff`, `rgb(30 144 255)` or `hsl(210 100% 56%)`: a
  swatch and its values.
- **A short git commit hash:** the subject, author and changed files.

It leaves when the pointer moves off the item, and on any key, click or scroll,
when you let go of Command, or when that text changes. It never takes the
keyboard or a click, so Command-click works as before. In a
[command view](#command-views), Space shows the selected row's item and Space or
Esc puts it away.

Peek only reads this Mac. It fetches nothing, so web links show nothing, and it
leaves alone network volumes, iCloud files that are not downloaded, devices and
named pipes. For a commit it runs `git show --stat` and turns off hooks, pagers
and external diff programs. Large files are read only in part.

**Over SSH** and in containers, files and commits belong to the other machine,
so Peek shows only colors there. The same goes for text a remote command left
behind, and for tmux, screen and Zellij, which do not say where a pane's text
comes from. A program that uses the mouse itself, such as an editor, gets no
peeks.

`peek-delay` is how long to point first, 0 to 2 seconds. `peek-show` lists what is shown: `files` (and
folders), `images`, `colors` and `commits`. `peek = false` turns it off.

## Rewind

Kiwi keeps a recording of what each pane showed, so you can go back to a screen
that scrolled away, was cleared, or belonged to a full-screen program such as an
editor, a coding agent or `htop`. Press `Command+Shift+R`, or choose **View >
Rewind** or `Rewind` in the palette (action `rewind`). A timeline slides up from
the bottom of the pane, and the pane shows what was on screen at that moment.

| To | Do |
| --- | --- |
| Move freely | Drag the knob, or scroll over the pane or the timeline |
| Go to the previous or next change on screen | `Left`, `Right`; hold to go faster |
| Go to the previous or next command | `Option+Left`, `Option+Right`, or click a mark |
| Go to the oldest moment, or to now | `Home`, `End` |
| Play or pause | `Space`, or the play button |
| Play at 1×, 4× or 16× | `S`, or the button beside it |
| Return to the present | `Esc`, `Command+Shift+R`, or **Now** |

The label says how far back you are, for example "Viewing 2 minutes ago", with
the time and the command. Each mark is a command: red failed, blue is running,
gray is anything else, as in the command map. Marks need shell integration.

- **Your programs keep running** and their output keeps being recorded. While
  you look at the past, nothing you type, paste or drop reaches them.
- You can select, copy and find text in the past. Find looks at the moment
  shown, and keeps its query as you move.
- The text is drawn a little smaller, so the whole screen fits above the timeline.
- Pauses longer than 3 seconds are shortened to 3 seconds on the timeline and
  in playback. `rewind-pause` changes that for what is recorded afterwards; 0 keeps them whole. The times in the labels are the real ones.
- Choosing another pane, opening a command tool or reloading the configuration
  returns to the present.

**How far back.** 8 MiB usually covers 2 to 6 hours of a coding agent, an editor
or `htop`, and about 40 minutes of a build that prints 40 lines every second. The
oldest part goes first. When a program prints faster than anyone can read, Kiwi
keeps about 20 screens a second, falling to one a second, and not every line.

**Privacy.** The recording is only in memory. It is never written to disk, is not
part of a saved layout, and goes when its pane closes, or, if Undo Close can still
bring the pane back, when that ends. Kiwi records what programs print and not what you type, so
a password typed at a prompt that hides it is not recorded. Anything a program
prints on screen is, and **Clear Scrollback** does not remove it from the
recording. Set `rewind-memory = 0` and reload to drop every recording.

**Images are not kept.** Where a program drew a picture, the past shows
empty space of the same size. [Widgets](#widgets) are kept, and their buttons do
nothing there.

Going back never repeats what a program asked for: no replies, clipboard
access, notifications, sounds, title changes or file access.

## Quick terminal

A terminal that drops over whatever app is in front, on the screen with the
pointer and over full-screen apps. Choose a key that works everywhere:

```ini
quick-terminal-key = ctrl+grave
```

Press it to show the terminal, and again to hide it. Whatever had the keyboard
before gets it back. **Window > Quick Terminal** and the `toggle-quick-terminal`
action do the same from inside Kiwi, with or without a key.

| Setting | Meaning |
| --- | --- |
| `quick-terminal-key` | One key with Control, Option or Command, or F1 to F12, written as in `keybind`. `grave` is the key above Tab on a US keyboard; keys go by their place on that layout. Off by default; `none` turns it off again. |
| `quick-terminal-position` | `top` (default), `bottom`, `left`, `right` or `center`. |
| `quick-terminal-size` | How far it comes out from its edge, as `50%` of the screen (default) or `400px`. A second size after a comma sets the other side, which otherwise fills the screen. In the center the first is the height and both default to the same. |
| `quick-terminal-autohide` | Hide it when another window gets the keyboard. On by default. |
| `quick-terminal-animation-duration` | Seconds it takes to slide in or out, up to 1. The default is 0.2. At 0 it is instant, as is any value with Reduce Motion on. |

With a key set, Kiwi starts the quick terminal hidden shortly after launch, its
shell included, so the key only has to show it. While hidden it draws nothing,
and its programs keep running. Kiwi also stays open after its last window
closes, so the key keeps working; quit it with Command+Q or from the Dock.
Without a key, the quick terminal starts when you first ask for it, and Kiwi
quits with the last window unless the quick terminal is showing or running a job.

If macOS or another app already uses the key, the window title says so. A
second copy of Kiwi cannot take the same key. Kiwi leaves the key alone when
launched for one command, directory or session, and with `--record`.

Splits work; tabs do not, because the panel has no tab bar. New Tab beeps.
Move Session to New Window takes a session out. When its last shell ends, the
quick terminal closes and a fresh one takes its place. It is not part of the
saved layout, and `kiwi ctl list` shows it as a window, hidden or not.

The `--quick-terminal` options of earlier versions are rejected with a message
that names the setting.

## Menu bar item

```ini
menu-bar-item = true
```

This puts Kiwi in the menu bar. Its icon is a solid terminal that shows the most pressing
thing in any window: an orange badge when something waits for you, a red one for a failure
you have not looked at, and moving dots or a filling bar while something runs. **Kiwi >
Show in Menu Bar** and the `toggle-menu-bar-item` action show or hide it until you quit
or change the setting.

Its menu lists panes in three groups. Choose one to go to that pane.

- **Waiting for you:** programs that need an answer or have finished, as coding
  agents report with [program status](#program-status-and-progress).
- **Running:** commands that have run for two seconds or more, with the time so
  far and how long they usually take.
- **Recently failed:** the last command of a pane, if it failed. Ones you have
  looked at leave after ten minutes. Stopping a command with Control-C is not a
  failure.

Below them are Show Kiwi, which brings back the window you used last, New Window, Quick
Terminal, Pane Overview, About Kiwi, Settings and Quit Kiwi. Quit asks first when a
command still runs, as it does in the app menu.

| Setting | Default | What it does |
| --- | --- | --- |
| `menu-bar-hide-when-idle` | `false` | Take the item away while nothing waits, runs or failed unseen |
| `menu-bar-icon` | `filled` | `filled` or `outline` |
| `menu-bar-badge` | `color` | `color`, or `plain` for the color of the icon |
| `menu-bar-text` | `none` | Beside the icon: `none`, `count`, or `time` for the progress or time of the command that has run longest, up to an hour |
| `menu-bar-animation` | `true` | Move the dots. Reduce Motion stops them too |
| `menu-bar-states` | all | What changes the icon: `waiting`, `failed`, `running`, or `none` |
| `menu-bar-show` | all | What the menu has: `waiting`, `running`, `failed`, `show-kiwi`, `new-window`, `quick-terminal`, `overview`, `about`, or `none`. Settings and Quit always stay |
| `menu-bar-list-length` | `8` | Entries in each list, 1 to 30 |
| `menu-bar-after` | `2` | Seconds a command must run to be listed, here and under Working in the inbox; 1 to 3600 |
| `menu-bar-failed-minutes` | `10` | How long a failure you have looked at stays; 0 to 1440 |

Commands can contain secrets. They appear only in the opened menu, shortened,
and never in the icon's tooltip. `menu-bar-commands = false` keeps them and the
messages of programs out of the menu too.

Running and failed commands need shell integration, which is on by default. The
item is not shown for a launch with a command, directory or `--record` unless
you toggle it. Kiwi still quits with its last window.

## Notch panel

```ini
notch-panel = true
notch-show = commands, results, pins, passwords
notch-when = away
```

A black panel grows out of the MacBook's notch while something happens in a pane you are
not looking at. On a Mac without a notch it hangs from the top of the screen with the
menu bar. It never takes the keyboard, and with nothing to say it is invisible.

- **Beside the notch:** the most pressing thing, as an icon and a time. A ring shows the
  progress a program reports, or how far a command is compared with its usual time.
- **For a moment, by itself:** when a command of ten seconds or more ends, a pinned
  command starts to fail or passes again, or a pane asks for a password.
- **Point at it or click:** everything it knows, plus New Window, Quick Terminal and
  Overview. Click a row to go to its pane.

`notch-show` lists what it may show: `commands`, `results`, `pins`, `passwords`, `bells`
and `agents`, or `none`. Bells and coding agents are off unless you add them. `notch-when
= always` also shows the pane you are looking at. A command that has run for an hour, such
as a server, stays in the list but no longer stands beside the notch.

| Setting | Default | What it does |
| --- | --- | --- |
| `notch-after` | `10` | Seconds a command must take to be shown, 1 to 3600. One that reports progress shows at once |
| `notch-stay` | `4` | Seconds it stays open by itself, up to 60; `0` never opens it. With buttons to answer, at least 12 |
| `notch-beside` | `mark, time` | Beside the notch: `mark` (icon or ring), `time`, `name` (of the command), or `none` |
| `notch-progress` | `percent` | With known progress, show the `percent` or the `time` so far |
| `notch-open` | `hover` | Open when you point at it (`hover`) or only on a `click` |
| `notch-hover-delay` | `0.15` | Seconds of pointing before it opens, 0 to 2 |
| `notch-haptics` | `true` | A tap on the trackpad as it opens |
| `notch-animation` | `true` | Move between sizes. Reduce Motion stops it too |
| `notch-width` | `420` | Width when open, 360 to 600 points |
| `notch-buttons` | `new-window, quick-terminal, overview` | Buttons when open, also `settings`, or `none` |
| `notch-display` | `notch` | `notch` for the display with one, or else the main display; `menu-bar` for the main display; `active` for the one you are using |
| `notch-in-full-screen` | `true` | Also show it over full-screen apps |

There is no setting to hide the panel from screen recordings: macOS no longer lets an app
promise that.

Command text is visible in the opened panel, also on a shared screen.
`menu-bar-commands = false` hides it here too. Passwords are never typed in the panel.
**Kiwi > Show in the Notch** (`toggle-notch-panel`) shows or hides it until you quit.

**Kiwi > Focus Notch** (`focus-notch-panel`) opens it with the keyboard in it: arrows or Tab
choose, Return shows the pane or presses the button, a number gives that answer, and Escape
goes back to where you typed. Otherwise the panel never takes the keyboard.

## Mascot

With `mascot = true` a small kiwi lives in the window and reacts to what you run. It is
off by default; its page in the Settings window shows what it does.

| It | When |
| --- | --- |
| puts on a hard hat and watches | a command, or a coding agent, works |
| jumps, with confetti | one that took a while succeeds, or an agent finishes |
| sheds a tear | one fails |
| looks up with an exclamation mark | an agent asks for you, or a program rings the bell |
| sends a heart | you click it |
| sleeps | nothing new happened for a while |

| Setting | Default | What it does |
| --- | --- | --- |
| `mascot-place` | `pane` | `pane`, `title` (the title bar) or `notch` (beside the notch; needs `notch-panel = true`) |
| `mascot-corner` | `bottom-right` | Or `bottom-left`, `top-right`, `top-left`, of the active pane |
| `mascot-size` | `48` | 24 to 160 pixels; in the title bar and the notch as big as fits |
| `mascot-liveliness` | `normal` | `calm` only blinks, `lively` is rarely still |
| `mascot-reacts` | `running, results, agents, bells` | What it notices, or `none` |
| `mascot-after` | `3` | Seconds a command must take to be noticed |
| `mascot-sleep` | `300` | Seconds until it falls asleep; `0` for never |

In a pane it stands only on empty space: it steps aside when text or the cursor comes near,
while you scroll back or search, and in full-screen programs. It never takes the keyboard, and a
click on it also reaches the terminal. With Reduce Motion in macOS it changes its pose
without moving. Commands need shell integration, which is on by default. The quick terminal has
no mascot.

## Settings window

**Command+,** (**Kiwi > Settings…**, `show-settings`) opens a page for each area, with a
search field over all of them. The Appearance page shows the theme, font and cursor as you
choose them, the Notch page what the panel does, and the Menu Bar page the icon in each
of its states.

The window and the [settings file](#configuration) are two ways to the same lines:

- A change writes its own `key = value` line, or adds one. Comments, order and everything
  else in the file stay as they are, and so do its permissions or a link to it.
- The arrow beside a setting that is in the file takes its line out, so the default counts.
- Saving the file in an editor moves the controls. Point at a setting to see its name
  in the file; its context menu copies the line.
- A setting that a launch option or the environment decides says so.
- Kiwi does not write to a file it cannot read: the window names the line with the mistake.

The **Settings File** page opens the file and lists the lines that have no control, such as
key bindings, launch profiles, single colors, font features, imports and scripts. Choosing
a theme or a font takes out `theme-file` or `font-path`, which would decide it instead.

The window opens by itself once, when the app is first opened without a settings file.

## Inbox and search

**Command+I** opens a sidebar on the left of every window, in the style of T3 Code. It
has three parts, for ordinary commands as well as coding agents:

- **Needs You:** programs that ask for something, commands that failed and commands of
  ten seconds or more that finished while you were elsewhere. A permission question has
  **Decline** and **Approve**, other questions their choices or a field for your reply.
  The whole text of the question is shown. Answering does not switch tabs.
- **Working:** what runs now and for how long.
- **Settled:** failures you have seen and agents at their prompt.

Click a row to go to its pane. By keyboard: the arrows select, Return goes to the pane or
into the reply field, `A` approves, `D` declines, `M` shows more choices, a digit takes that choice, `S` settles
a finished one, `/` searches and Escape goes back to the terminal. Press Command+I
again there to close it. Windows under 560 points wide do not show it, and neither
does the quick terminal. `inbox = true` opens it when Kiwi starts.

**Command+Shift+F** searches the history of every pane, the tab in front first. Text
without capitals also finds capitals. Up to 20 of the latest matches are listed for each
pane; Return opens the first, and a click goes to the line and selects it. If a
full-screen program such as an editor is open, only its screen is searched. Accented
letters match only in the same case.

| Setting | Default | What it does |
| --- | --- | --- |
| `inbox-show` | all | The parts shown: `waiting` (Needs You), `working`, `settled` |
| `inbox-after` | `10` | Seconds a finished command must have taken to be listed; 1 to 3600 |
| `inbox-width` | `272` | 220 to 480 points |
| `search-all-length` | `20` | Matches listed for each pane, 5 to 100 |

The actions are `show-inbox` and `search-all-tabs`.

## Notes

**Command+Shift+N** opens a sidebar for notes on the right of every window, and gives it
the keyboard. Press it again there to close it; Escape goes back to the terminal. It is an
ordinary Mac text view: undo, spelling, find (Command+F), and dragging text or files in.

Each project has its own note, and **Shared** is one note for all. The project is the Git
repository around the pane's folder, or else the folder. In the home folder and on other
computers there is only the shared note. While you write, the note stays the same even if
the folder changes.

- **Add to Notes** in the Edit menu or after a right-click adds the selection. Without one
  it adds the last command and its output; `add-output-to-notes` always does that. It works
  with the sidebar closed.
- **Command+Return** in the notes puts the selection, or the line with the cursor, at the
  prompt. It is never run for you. Several lines only go to a program that marks pasted
  text, as zsh, fish and newer bash do, because the others would run each line at once.

Notes are plain text files, saved within about a second of typing, when you leave them and
when Kiwi quits. **Show in Finder** is in the sidebar's **…** menu. They are kept in
`~/Library/Application Support/io.github.gongahkia.kiwi/Notes`; `notes-folder = ~/Documents/Notes`
moves new ones elsewhere and leaves the old ones where they are. If another program changes
a note, Kiwi shows its version when you come back to the window. If both changed, yours is
kept and the other one is saved beside it as "other version".

| Setting | Values |
| --- | --- |
| `notes-sidebar` | `true` opens it when Kiwi starts |
| `notes-scope` | `project` or `shared`: which note opens first |
| `notes-folder` | a folder starting with `/` or `~/`; only in the file |
| `notes-width` | 220 to 800. Dragging the edge changes it until you quit |
| `notes-font`, `notes-font-size` | `mono` or `system`, 8 to 48 |
| `notes-spelling` | marks misspelt words; nothing is corrected for you |

Windows too narrow for both show the notes over the terminal. The quick terminal has no
sidebar, but Add to Notes works there. The actions are `show-notes`, `add-to-notes`,
`add-output-to-notes` and `insert-from-notes`.

## Comparing texts

Compares any two texts, in a window of its own. Right-click, or use **Edit > Compare**:

1. **Compare From Here** remembers the selection, or else the output of the command.
2. **Compare With This** compares it with another selection or output, in any tab. The first
   text stays remembered, so you can compare more with it.

**Compare With Clipboard** compares with what you copied last. Kiwi reads the clipboard only
when you choose this or pick Clipboard in the window. **Compare Texts…** opens the window
empty. At the top of each side you can pick the clipboard, a file or a note, or drop a file
or text. The notes have the same three commands in their own menu.

Texts are shown side by side or inline. Changed words are marked, unchanged stretches are
folded (click to open), and spaces can be ignored at line ends or everywhere. Command+G and
Shift+Command+G, or `n` and `p`, go to the next and previous change. The up and down arrows
choose a line, with Shift several, left and right change sides, and Return opens a fold. Drag over
lines or choose them and press Command+C to copy from that side; the buttons at the top copy a whole side. What you choose in
the window lasts until you quit or change the setting.

| Setting | Values |
| --- | --- |
| `compare-view` | `side` or `inline` |
| `compare-whitespace` | `exact`, `ends` (ignore at line ends) or `ignore` |
| `compare-words` | mark changed words inside lines |
| `compare-context` | lines shown around a change, 0 to 100; 0 folds nothing |
| `compare-font-size` | 8 to 48 |

Selections and output up to 16 MB and files up to 32 MB can be compared. In very large texts with
very many changes, a whole stretch may count as changed. The actions are `compare-from`, `compare-with`,
`compare-clipboard` and `compare-texts`. To see what changed since the last run of a command,
**Compare With Previous Run** is still the shorter way.

## Browser preview

A web page beside the terminal: a server you are working on, a report, an HTML file. It is a preview and
not a browser, so it has no bookmarks, extensions or downloads.

| To open | Do this |
| --- | --- |
| The preview | Command+Shift+O, or Window > Preview. Type an address, a port such as `3000`, or a file |
| A server on this Mac, in the output | Command+click its address. Other links open in your browser |
| Any link in the output | Command+Shift+click it, or right-click it and choose Open in Preview. Works for web addresses, `localhost:3000` and names of HTML, SVG and PDF files |
| The newest link in the output | Preview Last Link in the command palette (`preview-link`; no default shortcut) |
| From the shell | `kiwi browse 3000`, `kiwi browse report.html`, `kiwi browse https://example.com` |
| What a command prints | `make-report \| kiwi browse`. The page grows as the HTML arrives |

**Keyboard.** A page that opens leaves the keyboard with the shell. Command+Option+O moves it to the page
and back, and a blue line under the bar shows when the page has it. Command+Shift+O does the same and, when
the page already has the keyboard, closes it. In the page Command+R reloads, Command+[ and Command+] go back
and forward, Command+L edits the address, and Command+. stops.

**Find.** Command+F in the page finds words in it. Return or Command+G goes to the next match, with Shift to the
previous one, and Escape closes the bar and leaves the match selected. It does not look into frames.

**Its own window.** The button with the two windows, or Preview in Its Own Window or Back (`move-browser`),
moves the page out of the sidebar and back. It does not load again, so its history, scroll position and login stay.
The window is a normal Mac window: it goes full screen and to other displays, and opens where you last left it.
Command+W closes only the page. The page still belongs to the terminal window or tab it came from, and closes with
it; Undo Close brings back the terminal without the page. `browser-place = window` opens new pages that way, and
`kiwi browse --window` one page.

**Logins.** Kiwi keeps cookies and logins on this Mac between pages and launches, apart from those of your browser
and other apps. Logins that a site ends with the session still end when Kiwi quits.

- **One page without them:** Private Page in the page's ··· menu, or `kiwi browse --private`. It forgets its own
  when it closes. An eye in the bar marks it.
- **Remove them:** Clear Website Data in the same menu or in Settings > Preview. It asks first.
- **Keep none:** `browser-keep-data = false`. Each page then starts afresh.
- Files and piped HTML never use them.

**Signing in through a small window.** When you click something that opens one, it appears over the page with its
address, which the page cannot change. It has the page's logins, and closes with the page. A page never opens one by
itself, only one is open at a time, and a site that first waits for its server and then opens one is refused.
`browser-popups = false` blocks them all. An ordinary link to a new window opens in the preview itself.

**Errors.** A sign appears in the bar when the page reports one. Click it, or choose Errors of the Page
(`show-page-errors`), for a list with files and lines. Below the list is the exact text to hand over, of the errors
you chose or of all:

- **At the Prompt** puts it there in quotes. A shell would not run it, even if you press Return.
- **Give to Agent** puts it in the input of a coding agent's pane and shows that pane. You send it.
- **Add to Notes** and the copy button do as they say.

A page can write anything in an error, also orders for an agent, so read it first. Kiwi removes invisible characters
and says that the page wrote it. For a page opened as a file, WebKit hides the details of errors that nothing caught;
open it through a server to see them.

**Before and after.** Keep a Picture of the Page (`keep-page-picture`), change something, then Compare the Page with Its
Picture (`compare-page`). See both side by side, under a slider, or with the changes marked. The page takes the width
and scroll position it had in the picture for a moment; parts that scroll by themselves stay where they are. The
picture stays in memory until the preview closes. Save writes what you see to a file.

**Projects.** A saved [project](#project-spaces) opens the page of each tab again, in its place and width. Files and
servers on this Mac open by themselves. Other addresses wait for you to press Open, and are saved without what
follows a `?`. Private pages and piped HTML are not saved. `browser-in-projects = false` turns this off.

**Reloading.** A local page loads again when a web file in its folder is saved. A page from a server on this
Mac loads again when that server stops and starts; while it is down, the preview says so and waits. If the output
then names a server at another port, the preview offers to open it. A server that reloads its code without stopping,
as Vite does, is left to do its own refreshing. `browser-live-reload = false` turns
both off.

**Widths.** The button with the screens draws the page as on a phone (390), tablet (820), laptop (1280) or
desktop (1920), made smaller to fit. Only the width changes: the page still sees a Mac.

**What a page may do.** Pages are not trusted.

- A file may load what is in its own folder and below. A file directly in your home folder loads only itself.
- HTML piped from a command has no network. When it asks for some, Allow lets that page have it;
  `kiwi browse --network` and `browser-stream-network = true` allow it from the start.
- No camera, microphone, location, downloads, file uploads or other apps. Untrusted certificates are always
  refused; for a server of your own, make one that this Mac trusts, for example with `mkcert`.
- Output printed in the terminal cannot open a page. `kiwi browse` leaves a private one-time request, which
  also means that it works only on this Mac and not through SSH. In tmux it needs `allow-passthrough on`.
- A page cannot read the terminal or type into it.

Settings > Preview has all of it. `browser-links` decides what a plain Command+click opens here: `local` for
servers on this Mac (the default), `all`, or `never`.

Scripts and coding agents can use the preview through the [control socket](#local-workspace-automation):

```sh
kiwi ctl NAME browser-open 1 3000 --wait 10   # wait up to 10 s
kiwi ctl NAME browser-errors 1
kiwi ctl NAME browser-screenshot 1 /tmp/page.png
kiwi ctl NAME browser-move 1 window
kiwi ctl NAME browser-keep 1                  # then change something
kiwi ctl NAME browser-compare 1 --path /tmp/before-and-after.png
```

**A page can be one you are signed in to.** A script with the `content` permission can read the address, text and
errors of the open page; with `control` as well, it can take pictures and open other pages with your logins, so it
can read what you can see there. `browser-open … --private` leaves the logins out. Running code in a page is off
unless `browser-scripts = true`, and then acts as you. Give these permissions only to scripts you trust.

## Coding agents

These work with any program that reports its [status](#program-status-and-progress).
Claude Code does so by itself. All are in the **Window** menu and the command palette.

| | Shortcut | Action to bind |
| --- | --- | --- |
| Show Pane Waiting for You | Command+J | `show-waiting-pane` |
| Agent Timeline | Command+Shift+J | `show-agent-timeline` |
| Files Changed by Agent | Command+Shift+Option+J | `show-agent-changes` |

**Show Pane Waiting for You** goes to the pane that has waited longest, in any tab or
window: first those that need an answer, then failures, then finished work you have
not looked at. Press it again for the next one.

**Agent Timeline** shows when each agent worked, waited for you, failed or finished,
with totals, for up to twelve hours. Click a row to go to its pane. It starts empty
each time Kiwi opens.

**Answering from elsewhere.** In the [menu bar item](#menu-bar-item), a program that
waits has a submenu with the choices it shows, or **Reply…** for a line of text. With
`notify-on-program-status = unfocused`, its notification has **Yes**, **No** and
**Reply…** for a permission question, and **Reply…** for other questions and finished
work; they need an unlocked Mac. If the question has been answered meanwhile, or Kiwi
is not sure which choice you mean, it sends nothing and shows you the pane.

**Files Changed by Agent** lists what changed in the pane's Git repository since its
agent was last given a prompt. Return shows a file's changes, Escape goes back. Kiwi
cannot tell who changed a file, so your own edits are in the list too, and it says so
when another agent works in the same repository. Files that Git ignores are left out.
To compare, Kiwi keeps a copy of changed and new files in a private temporary folder
until it quits; the repository itself is not written to. `agent-changes = false` turns
this off.

**Staying awake.** While an agent works the Mac does not go to sleep by itself. The
display still turns off, and closing the lid still sleeps. It ends when the agent
finishes, asks something or prints nothing for ten minutes (`keep-awake-quiet-minutes`, 1 to 120).
`keep-awake-while-working = false` turns it off.

## Project spaces

A project space brings back a folder's tabs, splits and directories.

1. Arrange a window, then choose **File > Save Project…**. Kiwi suggests the
   Git repository around the current directory; **Choose…** picks another folder.
2. Later choose **File > Open Project…** (Command+O) and pick it from the list,
   or run `kiwi --project FOLDER`.

If the project is already open, its window comes forward instead. A folder that
was never saved opens with one shell. Relative paths and symlinks work.

**Commands.** Opening a project starts shells and does not rerun what was
running. To start something in a pane, enter it in the save sheet; it is typed at
that pane's first prompt every time the project opens. If a command is running,
a button copies it into the field.

**Save again when the window closes** keeps the tabs, splits and directories as
you leave them. Without it, use **Save Project…** again to update them.

**Where it is kept.** In
`~/Library/Application Support/io.github.gongahkia.kiwi/projects`, readable only
by you. Kiwi never reads settings or commands from the project folder and
writes nothing there. A file it cannot read is renamed with `damaged` in its name.

**Pages** in the [browser preview](#browser-preview) are saved too. Older versions of Kiwi cannot open a project
saved with one, and leave its file alone.

**Moved folders** are usually found again. If not, Kiwi asks where the folder
went, or forgets the project. A saved directory that is gone becomes the nearest
one that is left. A saved [profile](#named-launch-profiles) that is gone becomes
your default shell.

Kiwi can have 16 tabs and windows in all. `--project` starts without the saved
window layout and does not change it. After quitting, a restored window is no
longer tied to its project, so opening the project opens another window. Use
[templates](#named-workspaces-and-startup-templates) for a layout to share as a file.

## Explicit launches

`kiwi --working-directory /absolute/path -- command args...` starts that command
in that directory. Arguments after `--` are passed unchanged, including spaces
and empty arguments. A nonexistent directory exits the child with status 126
before executing the command. A relative working directory or empty command
is an argument error. `--help` and `--version` work without opening a window or
loading native graphics libraries.

An explicit command or working directory disables saved-layout restore and
persistence for that launch, so saved shells cannot replace the requested work
and a temporary command cannot overwrite the user's normal workspace topology.
Omit both to retain the normal restore behavior.

### Persistent tmux sessions

Use `kiwi --session project` to attach to a named session, or create it on first
launch. A source checkout can use `make run ARGS='--session project'`. For a
remote session, run `kiwi-ssh --session project -- user@host` from Kiwi, or
`make kiwi-ssh SSH_ARGS='--session project -- user@host'` from the checkout.
Install tmux on the machine that owns the session. Kiwi uses tmux's `kiwi`
server name, which gives these sessions their own socket alongside the default
tmux server.

Use `kiwi --attach-session project` or
`kiwi-ssh --attach-session project -- user@host` when you only want to attach
to an existing session. These modes require tmux 3.2 or newer on the session
host. They match the exact name and return a failure status if tmux cannot
attach. They leave a stopped tmux server stopped.

To detach, close the Kiwi pane or use the tmux detach binding (normally `Ctrl+B`
then `D`). Run the same launch again to return to the running shell and jobs.
In the WGPU terminal, a finished shell or detached tmux client closes its
pane once its output has been read. The last pane in a tab closes that tab,
and the last pane in the window closes the window.
List sessions with `tmux -L kiwi list-sessions` on the machine that owns them.
`kiwi --list-sessions` lists the local names and `kiwi-ssh --list-sessions --
user@host` lists remote names before connecting. Pass a name to `--session` to
reattach.
Exiting the last shell in a session ends it under tmux's default settings.
Sessions depend on the tmux server staying alive and end when that machine
reboots. tmux configuration can change detachment behavior.

Open the command palette with `Command+Shift+P`
and select **Reconnect to Session**.
Search by session name and press Enter to attach in a
new tab. The picker shows the number of attached clients when a session
already has clients. It checks the server PID, server start time, and
session ID before attaching, so a rename keeps the same selection valid.
Use **Refresh Sessions** if the list changes. Closing an attached tab
detaches its client and leaves the session running under the usual tmux settings.

The picker lists local sessions by default. To include SSH hosts, add entries
like these to Kiwi's configuration:

```ini
session-ssh-host = build-box
session-ssh-host = user@staging.example
```

With any hosts configured, the picker first asks which host to query. OpenSSH
uses its ordinary host aliases, keys, and host trust settings. Discovery runs
only for the selected host, uses noninteractive authentication, and reports a
failure if the host needs a login prompt. Connect with SSH first to establish
host trust and make a key available. Attaching uses Kiwi's existing SSH helper.
The picker supports up to 16 configured hosts and shows up to 62 sessions per
listing.

Names use up to 64 ASCII letters, digits, underscores or hyphens and start with
a letter or digit when using `--session` or `--attach-session`. The local flags apply to the initial pane and bypass
Kiwi's normal workspace restore. A working directory applies to the tmux
client launch, which uses it when starting a session. The running shell keeps
its existing directory on reattach. See [SSH terminfo setup](SHELL_INTEGRATION.md#ssh-terminfo-setup)
for the SSH connection options and fallback behavior.

### Multiplexer restart recovery

A detached tmux or Zellij session keeps its running processes while its server
is alive. After a server exit or a reboot, use a saved layout to start the
workspace again. Running processes and their in-memory state cannot be resumed
from these layouts.

For a local Kiwi tmux session, take an explicit checkpoint while it is running:

```sh
kiwi sessions save project "$HOME/kiwi-project.json"
kiwi sessions restore project "$HOME/kiwi-project.json"
kiwi --attach-session project
```

The checkpoint saves window names, indices, split sizes, focus and each pane's
current directory. It uses a private JSON file and refuses to overwrite it.
Restore creates a detached session with fresh login shells and refuses to
replace a running session of the same name. It needs the saved directories to
still exist. Unzoom panes before saving. The format supports up to 32 windows
and 64 panes. Paths and window names containing control characters, semicolons
or pipe delimiters are unsupported. Shell output, commands and process state
are outside the tmux checkpoint. Shell startup still follows the user's shell
configuration.

For local Zellij sessions, install Zellij and opt in at launch:

```sh
kiwi --session-backend zellij --session project
kiwi --session-backend zellij --list-sessions
kiwi --session-backend zellij --attach-session project
zellij --session project action save-session
kiwi --session-backend zellij --restore-session project
```

The list distinguishes running and resurrectable sessions. Zellij owns the
saved layout, the checkpoint schedule and any optional viewport history. Set
`session_serialization` and `serialize_pane_viewport` in Zellij as desired.
Use **Local Zellij sessions** under **Reconnect to Session** to
reattach or restore a saved layout in a new tab. Kiwi checks the exact name and
running/saved state before launching the Zellij client. Commands recorded by
Zellij remain suspended until you resume them. Zellij 0.45.1 ignores saved
layouts when its configuration is given with `ZELLIJ_CONFIG_FILE` or
`--config`, and restores a single pane. Keep the configuration in Zellij's
configuration directory or `ZELLIJ_CONFIG_DIR`. Zellij's CLI provides session
names and status for this discovery path. Configured SSH sources in the Kiwi
picker use tmux. From a checkout, pass options with
`make run ARGS='--session-backend zellij --session project'`.

### Saved scrollback and command output

Set `restore-scrollback = true` to retain recent terminal text with a saved
WGPU workspace. Set `restore-command-blocks = true` to also retain completed
command labels, output and exit status for **Browse Command Blocks**. Both
settings default to `false` and work independently. Kiwi stores plain text in
the private workspace snapshot and starts a fresh shell in every pane.
Saved history is capped at 500 scrollback rows and eight completed blocks per
pane, 16 KiB per pane and 128 KiB across the workspace. Commands with output
over 8 KiB are skipped. The normal scrollback limit still applies.

Turning either setting off omits that data the next time Kiwi saves the
workspace. Launch templates continue to contain just the reviewed startup
commands, working directories and layout.

### Named workspaces and startup templates

`kiwi --workspace project` maintains a separate saved window and split layout
that opens with fresh shells. Open the command
palette and choose **Save Workspace Template** to create a reusable JSON file
for the current workspace. Review each pane's startup command and working directory,
enter an absolute destination path, and choose **Save Template**. Use
**Command+A** to select the entire path. The dialog closes after saving. If
the destination already exists, the dialog keeps the path available so you can
choose a new filename.

Use `kiwi --workspace-file /absolute/path/to/project.json` to launch the
saved tabs and splits. Kiwi preserves their split ratios and active tab
and pane. Each pane starts a fresh process using its reviewed command and
directory. Template files contain launch arguments and directories, so
review those values before sharing a file.

Kiwi also reads hand-written version 1 templates with 1–16 tabs and an
absolute `directory` plus an optional `command` argument array per tab.
Omit `command` to start the default shell. Kiwi launches the argument array
directly, so shell syntax needs an explicit shell in the array.

```json
{
  "version": 1,
  "tabs": [
    {"directory": "/absolute/path/to/project"},
    {"directory": "/absolute/path/to/project", "command": ["git", "status", "--short"]}
  ]
}
```

Version 1 templates open in one WGPU window with the first tab active.
Named layout restore and tmux reattachment remain separate launch options.

### Named launch profiles

Use one `profile` line per shell, project, or SSH host in a Kiwi configuration
file. Open the palette and choose **New Tab from Profile**.

```ini
profile = {"name":"local","label":"Local Shell","theme":"nord"}
profile = {"name":"build","label":"Build Host","command":["ssh","dev@build.example"],"directory":"/tmp","theme":"tokyo-night"}
```

Each profile is a JSON object. The required `name` is a unique, case-sensitive
identifier, up to 64 ASCII letters, digits, underscores, or hyphens, starting
with a letter or digit. Kiwi accepts up to 16 profiles, including imports.

- `label` is the display name and defaults to `name`.
- `command` is an argument array. Kiwi starts it directly, with the default
  shell and normal shell integration used when this field is omitted. An SSH
  command uses your usual OpenSSH configuration.
- `directory` is an absolute local directory. With this field omitted, launch
  uses the caller's directory or the current pane's local directory from the
  palette when available.
- `theme` selects a built-in theme for the profile's foreground, background,
  and ANSI palette. With this field omitted, the pane uses the window's colors.

Use `kiwi --profile build` for the CLI. Add `--working-directory /absolute/path`
to override the profile's directory for that launch. Config reload affects future
profile launches. Existing profile panes keep the resolved label and theme.

A hand-written template can use `{"profile":"build"}` for a version 1 tab
or version 2 pane, and add an optional `directory` override. Save Workspace
Template records the profile name and the pane's current local directory.
Reopening resolves the name against the current configuration, so the same
profile must be configured wherever the template is used. Kiwi rejects a missing
profile before starting any template command. A template entry can specify
either `profile` or an explicit `command`.

## Background transparency

Set `background-opacity = 0.85` in your Kiwi configuration. Values range from
`0` (transparent background) to `1` (the default, opaque). Text, the cursor,
selection overlays and images keep their own opacity. This applies to all cell
backgrounds, including application colours, and to unused space around the grid.
Saving the configuration or invoking Reload Configuration applies it to existing
panes. It does not enable background blur or change window decorations.

The GLFW host requests an alpha-capable framebuffer and selects a supported
surface alpha mode. macOS/Metal is verified locally. An unsupported surface rejects the configuration instead of silently ignoring it.
Native GPU readback is available with `make appearance-smoke`.

## Accessibility

Kiwi follows what is set in **System Settings > Accessibility > Display**, and changes as soon
as you change it there:

| macOS setting | In Kiwi |
| --- | --- |
| Reduce motion | Panels appear without moving, marks and the mascot stand still, scroll bars go without a fade |
| Reduce transparency | `background-opacity` is ignored and the terminal is solid |
| Increase contrast | Lines around cards, fields and panes, darker small text, a thicker mark for the keyboard |
| Differentiate without color | Failed and waiting parts of charts, timelines and progress lines are hatched or broken, and changed words in Compare are underlined |

The accent color, the scroll bar setting and the double-click speed follow macOS too.

Every panel works by keyboard. Turn on **Keyboard navigation** in System Settings > Keyboard to
reach buttons with Tab, as in other apps. VoiceOver reads each control with its name and state,
and the key that does the same where there is one. What changes by itself, such as the number of
results, is said once it stops changing. What a person hears has not been tried with VoiceOver
yet; `docs/ACCESSIBILITY.md` says what is checked.

## Custom shaders

A custom shader changes the finished picture of a window. Kiwi runs GLSL files
written for Ghostty or Shadertoy as they are, and its own WGSL interface:

```ini
custom-shader = "effects/crt.glsl"
custom-shader-animation = false
```

Repeat `custom-shader` to run up to eight shaders in order, each on the result of
the one before; GLSL and WGSL can be mixed. The first such line in a file replaces
what an imported or earlier file chose, and `custom-shader = ""` turns shaders off.

Relative paths start at the configuration file containing the setting. Absolute
paths also work; `~` and environment variables are not expanded. Each file can be
up to 64 KiB. With `live-config-reload = true` a saved shader is applied at once.
If it is missing or wrong, the previous effect and the whole live configuration
stay, and the window title names the file, your own line number and the problem.
At startup, such an error is printed and Kiwi exits.

Effects cover everything Kiwi draws in the window, but not the title bar, menus or
the command palette. Without animation they redraw when the terminal does. Set
`custom-shader-animation = true` for anything that moves, including cursor trails:
Kiwi then redraws 30 times a second, pauses while minimized and slows down while
covered.

The Appearance page of the [Settings window](#settings-window) has both settings. It says
in plain words why a shader does not work, and puts the old line back in the file, so
Kiwi still starts.

### Try one first

```sh
kiwi shader-check effects/*.glsl
kiwi shader-check --time 2 --picture sample.png effects/crt.glsl
kiwi shader-check --chain aurora.glsl bloom.glsl
```

This opens no window. It reports errors and the GPU time per frame, and can save a
picture of a sample terminal. `--size WxH` and `--opacity N` set the sample up.

### Examples

These are in [`examples/shaders`](../examples/shaders). The cost is GPU time per
frame on an M3 MacBook Air, at 1280x800 and at 3456x2160 pixels.

| File | What it does | Animation | Cost |
| --- | --- | --- | --- |
| `crt.glsl` | Curved glass, scanlines, phosphor stripes | No | 0.4 / 1.8 ms |
| `bloom.glsl` | Bright text glows | No | 1.9 / 11.4 ms |
| `chromatic.glsl` | Colors separate towards the edges | No | 0.1 / 0.9 ms |
| `film-grain.glsl` | Fine grain and a slight vignette | To move | 0.3 / 0.9 ms |
| `cursor-trail.glsl` | The cursor stretches to where it goes | Needed | 0.2 / 0.8 ms |
| `cursor-glow.glsl` | Light around the cursor, off in the background | To swell | 0.2 / 0.5 ms |
| `aurora.glsl` | Slow northern lights behind the text | To move | 0.5 / 7.9 ms |
| `afterglow.glsl` | What disappears fades out in green; Kiwi only | Needed | 0.3 / 0.5 ms |
| `vignette.wgsl` | Darker corners | No | 0.1 / 0.2 ms |
| `paper.wgsl` | Ink on warm paper, for light themes | No | 0.3 / 3.2 ms |
| `scanlines.wgsl` | Plain scanlines | No | 0.2 / 0.6 ms |
| `grayscale.wgsl` | No color | No | 0.1 / 0.2 ms |

### GLSL

A file ending in `.glsl`, or any file but `.wgsl` that defines `mainImage`, is GLSL:

```glsl
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  fragColor = texture(iChannel0, fragCoord / iResolution.xy);
}
```

As in Ghostty, `iChannel0` is the terminal, `fragCoord` starts at the top left with
y growing downwards, and colors are sRGB numbers with premultiplied alpha. In an
opaque window the alpha you return is ignored.

| Name | Meaning |
| --- | --- |
| `iResolution`, `iChannelResolution[0]` | Window size in pixels |
| `iTime`, `iTimeDelta`, `iFrame` | Seconds since the shader loaded, seconds since the last frame, frame number |
| `iDate` | Year, month from 0, day, seconds since midnight (Ghostty leaves this empty) |
| `iCurrentCursor`, `iPreviousCursor` | `xy` is the cursor's left and lower edge, `zw` its size |
| `iCurrentCursorColor`, `iPreviousCursorColor` | Its color |
| `iCurrentCursorStyle`, `iPreviousCursorStyle` | `CURSORSTYLE_BLOCK`, `_BLOCK_HOLLOW`, `_BAR`, `_UNDERLINE` or `_LOCK` |
| `iCursorVisible`, `iTimeCursorChange` | Whether it is shown, and the `iTime` of its last change |
| `iFocus`, `iTimeFocus` | Whether the window has the keyboard, and the `iTime` it got it |
| `iPalette[256]`, `iBackgroundColor`, `iForegroundColor`, `iCursorColor`, `iCursorText`, `iSelectionBackgroundColor`, `iSelectionForegroundColor` | The focused pane's colors |
| `kiwiPreviousFrame` | This shader's own last picture: `texture(kiwiPreviousFrame, uv)`. Kiwi only |

What doesn't work:

- `iChannel1` to `iChannel3`, `#include` and your own uniforms. Kiwi says so.
- `iMouse` is always 0, as in Ghostty: dragging selects text.
- `&&` and `||` always run both sides, which matters only if the right side changes
  something.
- Passing one part of a vector, such as `p.x`, to an `inout` parameter. Copy it to a
  variable first.
- Two-dimensional arrays inside functions.
- A variable declared in a loop without a value keeps the last round's value.

### WGSL

```wgsl
fn kiwi_effect(color: vec4<f32>, uv: vec2<f32>, time: f32,
               resolution: vec2<f32>) -> vec4<f32> {
  return color;
}
```

`color` is the pixel in linear RGB with straight alpha. `uv` runs from the top-left
`(0, 0)` to the bottom-right `(1, 1)`, `resolution` is the window size in pixels and
`time` is in seconds. `kiwi_sample(uv)` reads another point of the picture and
`kiwi_previous(uv)` this shader's last one. Return straight RGBA in `[0, 1]`;
keeping `color.a` keeps transparency.

### Safety and cost

A shader is somebody else's program, so pick files you trust. Kiwi first compiles
and draws each new one in a separate process for up to ten seconds, so a file that
crashes or stalls the compiler is only an error. A shader that is merely very slow
can still make the whole screen stutter.

Each shader adds one window-sized texture and one GPU pass. Reading the previous
frame adds two textures and a copy, and GLSL in a transparent window one more pass.
The separate check takes about 50 ms at startup, or half a second the first time.
Without a shader none of this exists.

`make test-shaders` compares pixels without a window. `make shader-smoke`,
`make appearance-smoke` and `make configuration-reload-smoke` check effects,
resizing, recovery and file watching in real windows; macOS CI runs them.
