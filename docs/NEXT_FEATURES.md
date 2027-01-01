# Next features: plan and reasoning

Written 2026-12-31 for whoever picks this up next, including a new Claude Code
session. It says what was agreed, why, and how far each part is. Update the
status column as work lands, and put test results in `docs/evidence/`.

## Direction

- Kiwi should be an extremely good macOS terminal, and especially pleasant for
  people running **coding agents** (Claude Code and similar) in it.
- It should lean a little towards agent-focused terminals such as cmux, but not
  be over-optimized for that or turn into a multiplexer.
- It should feel like a native Mac product. The look and feel matters as much
  as the feature, above all for the pane overview and rewind.
- **Ghostty's speed is the minimum, not the goal.** Reaching it is a basic
  requirement; after that, keep going past it. Kiwi matches it for long plain
  and styled output, and is behind on short prints, Unicode, reply time and
  memory: see the [comparison](evidence/2026-12-31-ghostty-comparison.md#after-the-fixes).
- **Anyone should be able to see inside Kiwi with one command.** Use
  `script/debug` ([guide](DEBUGGING.md)) before guessing, and add to it when a
  question needs a probe it does not have.
- Ghostty and Rex features come first where they are missing. The features
  below are meant to go beyond both.

## Engineering decisions

- **No full rewrite in Swift.** Kiwi is about 53,000 lines of Lua and 7,000 of
  native code. A rewrite would stop everything else and would not look more
  native by itself. This was put to the owner with the last four features; they
  said to carry on.
- **New Mac interface in Swift:** pane overview, peek, rewind timeline, widgets
  and the menu bar item. Existing Objective-C stays.
- **Output processing moves to native code.** Done for rows that scroll past:
  `native/flood.c` writes them, and a random test compares it with the Lua path.
  Everything on screen is still Lua.
- **Native icons:** the toolbar already uses SF Symbols. The app itself still
  needs a proper icon.
- Every feature has a setting in the config file and is tested in a live window
  before it is called done.

## The twelve features

| # | Feature | What it does | Status |
| --- | --- | --- | --- |
| 1 | Clickable output | Turns a command's output into rows to act on. Any CLI command, with richer views for git | Done, checked in a window ([notes](evidence/2026-12-31-command-views.md)) |
| 2 | Command map | Marks for every command beside the scroll bar, failures in red, click to jump | Done, checked in a window ([note](evidence/2026-12-31-command-map-and-timer.md)) |
| 3 | Compare runs | Rerun a command and see only what changed | Done, checked in a window ([notes](evidence/2026-12-31-compare-runs.md)) |
| 4 | Rewind | Scrub a pane back to what it showed earlier | Done, checked in a window ([notes](evidence/2026-12-31-rewind.md)) |
| 5 | Peek | Hover a path, image or color to preview it | Done, checked in a window ([notes](evidence/2026-12-31-overview-and-peek.md)) |
| 6 | Pane overview | Every tab and pane live at once, opened with a pinch | Done, checked in a window ([notes](evidence/2026-12-31-overview-and-peek.md)) |
| 7 | Live widgets | Programs draw charts, progress rings and buttons | Done, checked in a window ([note](evidence/2026-12-31-widgets.md)) |
| 8 | Pinned commands | Output stays visible and reruns when files change | Done, checked in a window ([note](evidence/2026-12-31-folds-and-pins.md)) |
| 9 | Command timer | Live timer on long commands, with an estimate from earlier runs | Done, checked in a window ([note](evidence/2026-12-31-command-map-and-timer.md)) |
| 10 | Smart folding | Long output collapses to one line; click to open | Done, checked in a window ([note](evidence/2026-12-31-folds-and-pins.md)) |
| 11 | Project spaces | Open a folder and get its tabs, layout and pins back | Done, checked in a window, pins included ([note](evidence/2026-12-31-menu-bar-and-projects.md)) |
| 12 | Menu bar Kiwi | Running commands and failures without switching windows | Done, checked in a window ([note](evidence/2026-12-31-menu-bar-and-projects.md)) |

Considered and left out: a warning before dangerous commands (shown too often,
it just gets clicked through) and a share card (nice, rarely used).

### Reasoning for each

- **Clickable output:** two layers. A generic one finds paths, URLs, hashes and
  table columns in any output; specific views know a command's format. Anything
  that can lose work only fills in the prompt and never runs on one key.
- **Command map, timer, folding, menu bar:** all read the command regions that
  shell integration already records (`src/kiwi/terminal/command_regions.lua`),
  so they share one source. Build the map first.
- **Compare runs:** compares the retained output of two runs of the same
  command in the same directory.
- **Rewind:** a slim timeline slides up from the bottom of the pane, with a
  mark per command. A label says how far back the view is. Programs keep
  running, Esc returns to now, and past text can be selected and copied.
  Nothing goes to disk. Images are not kept.
- **Peek and overview:** the overview draws each pane's cells natively at small
  size, so what is shown is live and hidden tabs stay asleep. The
  [notes](evidence/2026-12-31-overview-and-peek.md) say why the GPU renderer is
  not used for this.
- **Widgets:** need a small documented escape sequence. Treat what programs
  send as untrusted: bound the size and count, and a button may only send
  input to the program that drew it.
- **Pinned commands and project spaces:** a pinned command reruns on file
  changes, so it must be pinned by the user and never by a project file
  without asking.

### For coding agents

Small things to keep in mind while building the above: an agent waiting for an
answer should stand out in the overview and menu bar (program status alerts
already exist), long agent output should fold well, and paths an agent prints
should open with a click.

## Also agreed, outside the twelve

- Quick terminal, opened by a global key, optimized for time to first frame.
- Much longer history (done: [50,000 lines in 3 to 8 MiB](evidence/2026-12-31-compact-history.md)).
- Click to move the cursor and copy with formatting (done in `00078984`).
- Memory kept by closed tabs (fixed, see the [soak note](evidence/2026-12-10-daily-use-soak.md)).
- A mark on each tab that is thinking, needs you, failed or finished, asked for on
  2027-01-01. Built (`native/tab_status.swift`); unit tests and an offscreen picture
  pass, the live check (`make cocoa-workspace-e2e`) has not run yet. Claude Code
  2.1.353 was recorded asking Kiwi for OSC 7501 support, then sending `idle`,
  `working` and `done` by itself, so it needs no setup.

## For coding agents, agreed 2027-01-01

All five are built; [evidence](evidence/2027-01-01-agents.md): a key to the pane that
has waited longest, an agent timeline, answers from notifications and the menu bar,
the files changed since a prompt, and keeping the Mac awake while an agent works.

## Inbox and search, agreed 2027-01-01

Built: a sidebar in the style of T3 Code's (its MIT source was read for the labels,
colors and sections; no code was taken) and a search through every pane.
[Evidence](evidence/2027-01-01-inbox-and-search.md). The owner does not want Kiwi to be
only for agents: the sidebar lists commands too, and the next features should be useful
without any.

## Programmable Kiwi, agreed 2027-01-01

The owner's goal from the start: settings that change live, and an API that reaches
everything, for people, coding agents and uses nobody has thought of yet. Built;
[evidence](evidence/2027-01-01-programmable.md).

- **Settings:** each one has a line in `src/kiwi/config_keys.lua`; the parser refuses a name
  that has none, and a test changes every one in a running configuration.
- **Actions and events:** one entry in `src/kiwi/app/control_schema.lua` or `control_features.lua`
  gives the CLI, Lua, MCP, checks and [reference](CONTROL_API.md). A new product action needs
  a permission there, or a reason not to be offered; a test fails otherwise.
- **After adding one:** run `script/control-api-docs`.

## Notch panel and Settings window, agreed 2027-01-01

The owner wants a polished panel like Alcove's for all of Kiwi, not for agents, with sensible
defaults and a choice for everything. Each feature was judged by one question: would
somebody who is in another app want to know this now?

| Feature | In the notch | Why |
| --- | --- | --- |
| Slow commands, with progress or the usual time | on | The main thing people wait for |
| How a slow command ended | on | Saves going back to look |
| Pinned commands | on | Only when one starts to fail or passes again |
| Password prompts | on | Work stands still until somebody notices |
| Bells | off | Many programs ring for nothing |
| Coding agents | off | The owner does not want the panel to be about them |
| New window, quick terminal, overview | buttons | Useful from any app |
| Inbox, menu bar item | no | They show the same things in another place |
| Projects, profiles, search in all tabs | not yet | Would fit the open panel, but need a list or a field there |
| Quick commands, servers | no | Over at once, or never over |
| Copying, secure input, Mac kept awake | no | Shown where they happen, or not worth a place |
| Peek, rewind, folds, widgets, find, hints, vi mode, command views | no | Only useful in the pane itself |
| Themes, fonts, shaders, splits, tmux, layouts, scripting | no | Settings or arrangement, not news |

Built: `src/kiwi/app/notch.lua` and `native/notch.swift`; `src/kiwi/app/settings.lua` and
`native/settings.swift`. [Evidence](evidence/2027-01-01-notch-and-settings.md).

The owner asked for settings pages like Alcove's and Klack's that complement the settings
file. From the names in the two installed apps: both have one page for each area and keep a
feature's options on its page. Kiwi does the same. The file stays the only store: a control
is one line in it. A new setting needs an entry in `Settings.pages`, and a test checks that
the parser reads back what its control writes.

Opening on a click, haptics, full screen and the display can now be set, as in Alcove. Hiding
from screen recordings was left out, because macOS no longer lets an app promise it.

## Everything can be set up, agreed 2027-01-01

**The owner wants every feature to be fully configurable, and easy to configure in Settings.**
For each new or changed feature:

- What a user could reasonably want otherwise is a setting, not a number in the code: when it
  appears, how long it stays, what it shows, where, how it looks and moves, and whether it is on.
- Each setting has a key in the file and a control in `Settings.pages`, applies without a
  restart, and has a default that suits most people.
- Pages stay easy to scan: common settings first, in groups, and rows that depend on a switch
  follow it. Where a choice can be seen, a preview shows it.
- Limits that protect Kiwi, and what should simply follow macOS, are not settings.
- A setting that cannot keep its promise is left out, and the docs say why.

The menu bar item, notch panel and shaders follow this.
[The inventory](evidence/2027-01-01-configurable-features.md) lists what the other features
got on 2 January 2027, and what stays in the file only.

## Live review and next batch, agreed 2027-01-01

The owner went through Kiwi in a live window and asked for the following. Every feature gets its
own settings, in the file and in the Settings window.

| Feature | What was agreed | Status |
| --- | --- | --- |
| Native feel | A UI pass, and dragging one window into another with a glass-like preview | Built, window checks pass ([note](evidence/2027-01-01-native-polish.md)) |
| Progress bar and title | A moving bar along the top like Ghostty's; the window says what runs in it | Built, window checks pass ([note](evidence/2027-01-01-native-polish.md)) |
| Menu bar and notch settings | Many more choices, and the usual menu items down to Quit | Built; every choice still to be tried in a window ([note](evidence/2027-01-01-configurable-features.md)) |
| GLSL shaders | Run Ghostty and Shadertoy style shaders as they are, and ship more examples | Built, not yet seen in a window ([evidence](evidence/2027-01-01-glsl-shaders.md)) |
| Command palette | Fuzzy search over every action and recent commands | Built, and searches tabs, projects and settings too. Not seen in a window yet. [Evidence](evidence/2027-01-01-palette-and-stats.md) |
| Scratchpad | A pane for notes beside the shell | Built, and its window check passes ([note](evidence/2027-01-01-notes-and-compare.md)) |
| Text diff | Compare any two texts: selections, outputs, notes, the clipboard. Not tied to commands | Built, and its window check passes ([note](evidence/2027-01-01-notes-and-compare.md)) |
| Browser preview | A page, a file or piped HTML beside the terminal or in its own window. Keeps logins. Find, errors for the prompt or an agent, before and after, pages saved with projects. A preview, not a browser | Built, not yet checked in a window ([note](evidence/2027-01-01-browser-preview.md)) |
| Command stats | Most used and slowest commands | Built. Kept until Kiwi quits unless turned on. Not seen in a window yet. [Evidence](evidence/2027-01-01-palette-and-stats.md) |
| Ambient mode | The look shifts with the time of day | Built, off by default. Not yet seen in a live window ([notes](evidence/2027-01-01-ambient-and-mascot.md)) |
| Smart paste | Builds on paste protection: says what is risky and offers a safer paste | Built; not yet tried in a live window ([note](evidence/2027-01-01-smart-paste.md)) |
| Watch | A pane that reruns a command or follows a file, and shows how it changes | Built; not yet tried in a live window ([note](evidence/2027-01-01-watch.md)) |
| Mascot | A small companion that reacts to builds. For fun | Built, off by default. Not yet seen in a live window ([notes](evidence/2027-01-01-ambient-and-mascot.md)) |

### Decided by the owner

On 2 January 2027: windows join by dragging only with Shift held; command history is kept until Kiwi quits;
notes stay in Kiwi's own folder; pasting asks about `sudo`, deleting and downloaded scripts too, with a
lighter choice in Settings; scripting stays off until asked for, then has full access. In the browser
preview, links to this Mac open in Kiwi, logins are kept, and a page can have a window of its own.

### Deepening what is built

Agreed on 2 January 2027, before any more new features. In order:

1. **Reliability.** Live checks for everything not yet seen in a window, long runs with every feature
   on, failure paths, and the two flaky tests.
2. **Speed.** Rerun the Ghostty comparison on the merged build, then heavy colored and Unicode output,
   startup, and what the new features cost while idle and typing.
3. **Mac polish.** VoiceOver on every panel, the Mac's own double-click speed and display settings, and
   settings for values that are fixed today. Built on 2 January; listening with VoiceOver and trying each
   display setting in a window are left ([note](evidence/2027-01-02-panels-and-display-settings.md)).
4. **Scripting.** Main menu items from Lua, AppleScript at the level of `kiwi ctl`, and a trial with a real
   coding agent.
5. **Browser preview.** Real development servers, find in page, page errors to the notes or an agent,
   before and after pictures, and projects that reopen their page.

Not now: a signed app that updates itself, which needs a paid Apple Developer account.

Left out: a session recorder (rewind covers it) and snippets with blanks (aliases and history
cover them). Still to be thought through with the owner: typing into several panes at once, and
what makes SSH painful, such as dropped connections and slow links.

## Order

1. Output speed and idle memory. Much better, not level with Ghostty: the
   [matched comparison](evidence/2026-12-31-ghostty-comparison.md#matched-comparison)
   has the numbers and the next leads.
2. Clickable output, compare runs and longer history, already being built.
3. Quick terminal, then command map, timer and folding.
4. Pane overview, peek and menu bar.
5. Rewind, then pinned commands, project spaces and widgets.
6. A matched rerun of the Ghostty comparison. Done.

New features are committed locally and not pushed until the owner says so.
Fixes that CI has to test may be pushed.
