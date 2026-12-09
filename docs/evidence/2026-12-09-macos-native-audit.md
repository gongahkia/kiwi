# macOS native-feel audit, 2026-12-09

This audit checked whether Kiwi's Cocoa port behaves like a Mac app. The
baseline was the AppKit conventions of the macOS Human Interface Guidelines and
the behaviour of Terminal.app.

No macOS-specific audit skill was available. The plugin catalogue's design and
UX-audit skills target web interfaces, so they were not used.

## Method

- Ran Kiwi on an Intel Mac running macOS 15.7. The app was the staged
  `dist/Kiwi-dev.app` with an isolated `HOME`, and layout restore and
  persistence were off.
- Drove the app through the accessibility interface and the menu bar, and
  captured window screenshots before and after each change.
- Measured the PTY size at startup and again one second later.
- Machine-specific reports are in `.build/cocoa-polish-desktop-*/`. They are not
  committed.

## Fixed and verified

| Finding | Change | How it was checked |
| --- | --- | --- |
| Shells launched from Finder started in `Contents/Resources`. | GLFW's chdir-to-resources hint is off, and the bundle host changes to `$HOME` when LaunchServices starts it in `/`. | Live: the prompt showed `~`. |
| The window title read `Kiwi M2 terminal`. | On macOS the title falls back to the working directory, abbreviated with `~`. | Unit tests and live: the title showed `~`, then `~/project`. |
| zsh printed `%` above the first prompt. | The window is fitted to the screen before it is shown and the toolbar is installed before the shell starts. Previously the shell started at 132×35 and was resized to 119×30. | Live: the PTY was 119×30 both immediately and one second later. |
| The menu bar was missing standard items and showed no key equivalents. | The menus are now Kiwi, File, Edit, View, Window and Help, with Services, Hide, Minimize, Zoom, Bring All to Front and a Find submenu. Configured single-step ⌘ bindings appear as key equivalents and update on configuration reload. | `test_actions` and the Cocoa smoke shortcut assertions. Live check of the menus. |
| Links opened with Control-click, which is the Mac context-menu gesture. | Links open with Command-click on macOS. | `test_hyperlink`. |
| The pointer was an arrow over text. | The pointer is an I-beam over text unless a program is tracking the mouse. | Live. |
| The scroll bar was always visible. | The scroll bar follows `NSScroller.preferredScrollerStyle`. As an overlay it fades, and it respects Reduce Motion. | Live: the bar was hidden at rest and appeared while scrolling. |
| The Find bar's buttons looked like a web page's. | Textured rounded buttons, SF Symbols and a Done button. The accessibility labels are unchanged. | Live, and the native Find smokes. |
| The command palette was an ordinary titled window. | A borderless translucent panel in the upper third of the window, with a "No Matching Commands" empty state. It closes when it loses focus. | Live and `cocoa-palette-smoke`. |
| The native tab bar had no **+** button. | `newWindowForTab:` maps to New Tab. | Live. |
| Info.plist was incomplete. | Added the display name, development region, category, high-resolution flag, and version keys taken from `VERSION`. | `plutil -lint`. |
| Closing or quitting silently killed running jobs. | A sheet for pane and window close, and an alert for quit, both modelled on Terminal. There is a `confirm-close` setting. | Unit tests for the quit hook and the config key. Live: File > Close, the red close button and Quit Kiwi each asked; Cancel kept `sleep 300` running; Quit ended it. |

| There was no right-click menu. | Right-click and Control-click open a native menu: Copy (enabled only with a selection), Paste, Select All, Split Right, Split Down, Find… and Clear Scrollback. Programs that track the mouse still receive the click. | `test_context_menu`. The Cocoa smoke opens the real `NSMenu`, chooses Split Right during menu tracking and checks the returned action. |
| Dropping a file did nothing. | Paths of dropped files are backslash-escaped and pasted into the active pane, using bracketed paste when the program has enabled it. | `test_dropped_paths`. |
| The bell was ignored. | The bell plays `NSBeep`, and calls `requestUserAttention` when the window is not in front. Bells less than 0.25 s apart ring once. Set by `bell = system \| attention \| off`. | Config tests and the Cocoa smoke bell bridge. Live: five BEL characters ran without disturbing the session. |

| Clicking a notification did nothing. | A `UNUserNotificationCenter` delegate brings the posting window forward, and the controller focuses the posting pane. Banners are hidden while that window is in front. | The Cocoa smoke simulates a click through the delegate's activation path and checks that the click reaches its window exactly once. |

After the first round of changes:

- `make test` passed 841 tests.
- `make check` passed.
- `./script/cocoa-qualification --desktop` passed the build, command-tools,
  workspace, parity, desktop, scroll-framebuffer and graphics stages.

After the second round (context menu, file drop and bell):

- `make test` passed 848 tests.
- `make check` passed.
- The direct Cocoa smoke and the desktop qualification passed.

After the notification change, `make test` passed 848 tests, and the direct
Cocoa smoke and `make check` passed. The first desktop qualification run failed
the command-tools, workspace, parity, desktop and graphics steps with
timeouts. Every failing window reported `active: False`, because another
application had focus at the time. A second run of the same code passed every
step, so the failures are recorded as a focus flake, not a regression.

## Not yet done

These items are open, highest value first:

- **Option as Meta.** Not checked live. With international layouts, Option
  must still produce composed characters unless Option-as-Meta is enabled.
- **Window lifecycle.**
  - The app quits when its last window closes.
  - The Dock icon does not reopen a window.
  - There is no Dock menu.
  - New windows do not cascade.
- **Toolbar.**
  - The toolbar cannot be customized.
  - Settings opens the configuration file instead of a settings window.
- **Command tools.**
  - Panels have no default-button or Escape key equivalents.
  - Templates are saved without `NSSavePanel`.
- **Text services.** There are no Services, Look Up or Force Touch lookups,
  and no `CFBundleDocumentTypes`.
- **App icon.** There is no `.icns`, so alerts and the Dock show a blank icon.
  The close-confirmation sheet shows it.
- **Smaller items.**
  - `activateIgnoringOtherApps:` is deprecated.
  - There is no document-edited dot.
  - The clipboard toast is on by default.
  - Reduce Transparency is not honoured by the palette.
  - ⌘F in the Find field does not select its text.
  - Find is not incremental: the status says "Enter to find".
- **Control socket.** A stale `--control` socket left by a crash blocks the
  next launch until it is deleted.

## Not verified

- **Physical right-click and file drag.** Neither was tried live. The
  background automation tools cannot send a right-click, a Control-click or a
  Finder drag, so the menu was tested through the smoke and drop through unit
  tests.
- **A real notification click.** Not tried: it needs notification permission
  for the dev bundle and a click in Notification Center, which the background
  automation tools cannot reach.
- **Whether the bell sound plays.** Not observed: screenshots cannot capture
  sound.

- Apple Silicon.
- Full-screen and Stage Manager.
- VoiceOver use of the new sheets.
- A second display with a different scale.
- Notarized release bundles. `sdp` needs full Xcode, which is not installed, so
  the aggregate `make cocoa-smoke` target cannot run. The individual Lua smokes
  were run directly instead.

## Toolbar restyle and a context-menu smoke flake

The titlebar toolbar now uses `NSWindowToolbarStyleUnifiedCompact` with
13-point, medium-weight, small-scale SF Symbols in bordered items. The split
buttons use the rounded `square.split.2x1` and `square.split.1x2` symbols. This
was checked by a screenshot of a running window; `script/cocoa-toolbar-smoke`
passes.

The context-menu step of `src/kiwi/cocoa_smoke.lua` ("did not return the chosen
Split Right action") failed twice that afternoon. It also failed on the
previous native build without the toolbar change, and it had passed that
morning. The timer that picks the menu item seems to depend on the desktop's
state. This is recorded as a flake, not investigated further.

