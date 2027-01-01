# What can be set up, and what cannot yet (2027-01-01)

The owner wants every feature to be fully configurable. The menu bar item, the notch panel and
shaders were done first. This lists the rest: what a user could want to change that is still
fixed in the code, and what was done about it.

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

## Built on 2027-01-02

Every default is what Kiwi did before, except for the two bugs named below.

| Setting | Default | Range |
| --- | --- | --- |
| `cursor-blink-interval` | 0.5 s | 0.1 to 2 |
| `mouse-scroll-multiplier` | 1 | 0.1 to 10 |
| `word-separators` | `paths` | `paths`, `words`, or the characters |
| `peek-delay`, `peek-show` | 0.25 s, all | 0 to 2; `files`, `images`, `colors`, `commits` |
| `inbox-after`, `inbox-width`, `inbox-show` | 10 s, 272, all | 1 to 3600; 220 to 480; `waiting`, `working`, `settled` |
| `menu-bar-after` | 2 s | 1 to 3600 |
| `keep-awake-quiet-minutes` | 10 | 1 to 120 |
| `pin-delay` | 0.3 s | 0.1 to 10 |
| `undo-close-count` | 8 | 1 to 32 |
| `rewind-pause` | 3 s | 0 to 3600 |
| `command-map-show` | `all` | `all`, `failed` |
| `search-all-length` | 20 | 5 to 100 |
| `key-sequence-timeout` | 1 s | 0.2 to 5 |

These older settings have controls now: the colors, `font-family-bold`, `-italic` and
`-bold-italic`, `font-features`, `contextual-alternates`, `command-regions` and its color,
`scrollback-memory`, `mouse-shift-capture`, `osc9-progress` and `ambiguous-width`.

Two bugs were found on the way:

- **Double click** took 0.4 s whatever macOS was set to; this Mac is set to 0.5 s.
- **The blinking cursor** was drawn every 0.5 s but hidden by a sine of another length, so it
  was dark in 4 of 40 draws and lit for nine seconds at a time. It blinks evenly now, and
  starts over when the cursor moves.

## Left out

| What | Why |
| --- | --- |
| `keybind`, `command-palette-entry`, `profile`, `session-ssh-host`, `hint-regex`, `palette-N` | Lists: they need a page of their own. Only in the file |
| `script`, `theme-file`, `font-path`, `notes-folder` | Each needs its own check of the chosen file. Only in the file |
| `import`, `diagnostics-report` | For people who edit the file |
| The inbox on the right | The notes and the browser preview are there |
| Keeping the Mac awake for ordinary commands | New behavior, not a fixed value; not decided |
| Overview redraw rate, scroll bar size, limits that protect Kiwi | Not a matter of taste |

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
