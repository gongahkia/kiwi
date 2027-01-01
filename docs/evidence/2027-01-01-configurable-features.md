# What can be set up, and what cannot yet (2027-01-01)

The owner wants every feature to be fully configurable. The menu bar item, the notch panel and
shaders were done first. This lists the rest: what a user could want to change that is still
fixed in the code, with a proposed setting. **Nothing in the "Proposed" columns is built.**

## Built now

| Area | New settings |
| --- | --- |
| Menu bar item | `menu-bar-icon`, `-badge`, `-animation`, `-states`, `-text`, `-hide-when-idle`, `-show`, `-list-length`, `-failed-minutes` |
| Notch panel | `notch-after`, `-stay`, `-beside`, `-progress`, `-open`, `-hover-delay`, `-haptics`, `-animation`, `-width`, `-buttons`, `-display`, `-in-full-screen` |
| Shaders | `custom-shader` and `custom-shader-animation` existed; now they have controls |

Defaults keep the old behavior. The one visible change is the menu's new rows: Show Kiwi, Pane
Overview, About Kiwi, Settings and Quit Kiwi.

**Left out: hiding the notch panel from screen recordings.** `NSWindow.sharingType = .none` no
longer does it: ScreenCaptureKit on macOS 15.4 and later ignores it, and Apple's engineers say
there is no public way ([1](https://developer.apple.com/forums/thread/792152),
[2](https://developer.apple.com/forums/thread/859592)). A switch would promise privacy it cannot
give. `menu-bar-commands = false` keeps command text out of the panel instead.

## Settings in the file without a control

They work today; only the Settings window lacks them.

| Setting | Worth a control? |
| --- | --- |
| `foreground`, `background`, `palette-N`, `selection-color`, `search-color`, `hyperlink-color` | Yes: color wells on Appearance, under the theme |
| `font-family-bold`, `-italic`, `-bold-italic`, `font-features`, `contextual-alternates` | Yes: a "More about the font" group |
| `command-regions`, `command-region-color` | Yes: Terminal |
| `scrollback-memory` | Yes: beside Lines kept |
| `mouse-shift-capture` | Yes: Keyboard, or a Mouse page |
| `osc9-progress` | Yes: Notifications |
| `ambiguous-width` | Yes: Terminal, for East Asian text |
| `keybind`, `command-palette-entry` | Yes, but it needs its own page with a list of shortcuts |
| `profile`, `session-ssh-host`, `hint-regex` | Later: each is a list, so the same |
| `script`, `theme-file`, `font-path` | Like the shader row: choose a file |
| `import`, `diagnostics-report` | No: for people who edit the file |

## Fixed in the code

Ordered by how likely somebody is to want it. Each value was checked in the code.

| Feature | Fixed today | Proposed setting and default |
| --- | --- | --- |
| Double click | 0.4 s, also when macOS is set to another speed | No setting: follow macOS. A bug more than a choice |
| Cursor blinking | 0.5 s | `cursor-blink-interval = 0.5`; 0.1 to 2 |
| Mouse wheel | As far as macOS says, 16 lines at most for one event | `mouse-scroll-multiplier = 1`; 0.1 to 10 |
| Selecting a word | Fixed word characters | `selection-word-characters`, with today's set |
| Peek | Opens after 0.25 s (pointer) or 0.45 s (still) | `peek-delay = 0.25`; 0 to 2 |
| Peek | Files, images, colors and links together | `peek-show = files, images, colors, links` |
| Inbox | Finished commands count from 10 s | `inbox-after = 10`; 1 to 3600 |
| Inbox | 272 points wide, on the left | `inbox-width = 272`; 220 to 480. `inbox-position = left` |
| Inbox | Needs You, Working and Settled | `inbox-show = waiting, working, settled` |
| Menu bar item | Commands count from 2 s | `menu-bar-after = 2`; 1 to 3600 |
| Keeping the Mac awake | Stops for an agent quiet for 10 min | `keep-awake-quiet-minutes = 10`; 1 to 120 |
| Keeping the Mac awake | Only for agents | `keep-awake-for = agents`; also `commands` |
| Pinned commands | Rerun 0.3 s after a change, 2 s at most | `pin-delay = 0.3`; 0.1 to 10 |
| Undo close | 8 panes in a window, 8 tabs | `undo-close-count = 8`; 1 to 32 |
| Rewind | Pauses are cut to 3 s | `rewind-pause = 3`; 0 keeps them whole |
| Command map | All commands; colors from the theme | `command-map-show = all`; also `failed` |
| Search in all tabs | 20 matches for each pane | `search-all-length = 20`; 5 to 100 |
| Pane overview | Redrawn 4 times a second | None: a matter of speed, not taste |
| Key sequences | 1 s for the next key | `key-sequence-timeout = 1`; 0.2 to 5 |
| Scroll bar | Width and smallest knob | None: it should look like macOS |
| Limits on bindings, palette rows, hints, scripts and clipboard sizes | Fixed | None: they protect Kiwi |

Features with nothing fixed that a user would miss: copy and paste, paste protection, the quick
terminal, command timer, folding, program status alerts, tab activity marks, background opacity,
secure input, and restoring history.

## Checked

- Unit tests: every control writes what the parser reads back, every default is shown, wrong
  values are refused with the choices named, the menu follows its settings, the panel waits as
  long as asked, and a shader that does not work leaves the file again.
- The messages about shaders were checked with the real compiler on a graphics device without a
  window, with five shaders, one of them good.
- The Settings pages, the menu bar icon and the panel's variants were drawn without a window
  and looked at. A sidebar and switches drawn that way lack their usual colors.

## Not checked

`make settings-check` passed without showing windows ([reliability note](2027-01-02-reliability.md)). Still to look at in a running Kiwi:

- The menu bar item itself: text beside the icon, hiding when idle, and each new button,
  above all Settings coming to the front of another app.
- The notch panel opening on a click, its delay, haptics and following the active display.
  With one display, `notch-display` could not be tried at all.
- `notch-in-full-screen = false`. It asks macOS to keep the panel out of full-screen spaces;
  whether macOS does so for a panel at this height is not known.
- Choosing a shader with the file dialog, and its rollback with the real renderer.
