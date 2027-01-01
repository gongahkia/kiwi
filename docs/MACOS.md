# macOS support

Kiwi has source-build paths for Intel and Apple Silicon Macs. The current
Intel macOS 15.7.7 checks are recorded in [TESTING.md](TESTING.md). It uses a
GLFW Cocoa window, an Objective-C `CAMetalLayer` bridge, and wgpu-native's
Metal backend; the terminal kernel, HarfBuzz shaping, FreeType rasterization,
and renderer passes are platform neutral.

## Install and run

```sh
brew install luajit glfw freetype harfbuzz fontconfig giflib libpng pkgconf ncurses
make check
make run
```

`make bootstrap` selects the pinned archive for the host architecture, checks
its SHA-256, and `make native` creates `.build/native/libkiwi_surface.dylib`.
`make release` writes a deterministically ad-hoc-signed, unnotarized local
`kiwi-<version>-macos-<architecture>.tar.gz`; it contains both `bin/kiwi` and
`Kiwi.app`. Use `./script/build_and_run.sh` for a project-local `.app` launch
path.

The packaged and source launchers require the Homebrew LuaJIT, GLFW, FreeType,
HarfBuzz, Fontconfig, giflib, and libpng runtimes. The runtime checks standard
Homebrew `opt` paths when a library is installed but not globally linked; custom platform loader paths retain precedence.
The app bundle's in-process
LuaJIT host accepts `KIWI_LUAJIT_LIB` for a nonstandard LuaJIT library location.

## Boundaries and verification

The current local Intel checks cover `make check`, live interaction and
PTY-wake smokes, and bounded Cocoa/Metal bridges. `make release-check` verified
archive reproducibility and the extracted CLI launcher before the dictionary
check stopped: `sdp` requires full Xcode, which this host does not have. The
aggregate Cocoa smoke has the same limitation. See [TESTING.md](TESTING.md) for
the individual passing checks and explicit exclusions.

`make daily-driver-compatibility COMPAT_ARGS='--require-desktop --report artifacts/compatibility.json'`
adds bounded tmux, shell-integration, OSC 8, Neovim, Vim, `top`, private
pasteboard, and optional controlled-SSH evidence. The repository's
`macos-15-intel` CI job is the Intel x86_64 collection path; it verifies the
architecture before running the same suite. It must complete successfully
before Intel macOS can be described as qualified. Local Intel evidence now
includes source build, unit/PTY checks and bounded Cocoa/Metal interaction. This does not establish complete Intel desktop
qualification or replace the CI application corpus.

`make cocoa-smoke` additionally round-trips a fixed UTF-8 string through a
private AppKit pasteboard, checks the bounded `NSAccessibilityTextArea`
projection and `NSTextInputClient` marked/commit/candidate-rectangle lifecycle,
checks that the current Carbon keyboard layout resolves the layout, Shift, and
PC-101 values used for Kitty keyboard flag 4,
constructs the Cocoa global main menu and dispatches one logical action through
its C-to-Lua callback bridge,
installs a compact unified titlebar toolbar of small SF Symbol buttons for
New Tab, Split Right, Split Down, Commands, and Settings,
routes active-session OSC 7 metadata to `NSWindow.representedURL` only for an
empty, `localhost`, or current-host authority and clears it for a remote
authority,
groups two independently rendered Cocoa/Metal top-level windows into an AppKit
tab group, moves one live PTY between them, writes and restores a bounded
tab/split topology with fresh shells, resizes the primary drawable after the
second window closes, then stages and launches the project-local `Kiwi-dev.app`.
`make cocoa-menu-smoke` additionally sends the `New Tab` menu action through
that native bridge and verifies the live host tab controller schedules a second
Cocoa window. That controller joins the source window's AppKit tab group.
`New Window` starts an independent window whose tab can join another group.
`make cocoa-toolbar-smoke` dispatches `New
Tab` from the actual AppKit toolbar item. `make cocoa-palette-smoke` opens the
searchable native palette and programmatically selects `New Tab` through the
same controller. `make cocoa-smoke` verifies AppKit selection, detachment,
creation in a second group, and reattachment. Physical mouse gestures,
interactive filtering, keyboard navigation, and native split content have
separate qualification requirements.

Launch Kiwi with `--control NAME` to use the local workspace CLI and Lua API.
The control socket accepts connections from the same user and exposes pane
and AppKit tab operations. See the [workspace automation guide](USER_GUIDE.md#local-workspace-automation)
for commands and native tab IDs. `make test-cocoa-control` exercises the
socket and CLI headlessly. `make cocoa-workspace-e2e` exercises the live AppKit
workflows in a graphical session.

The OSC 7 bridge does not stat, resolve, or automatically open a path. It is a
titlebar proxy affordance for the active local shell only; remote and absent
metadata clear it rather than presenting a remote path as a Finder URL. The
smokes check local assignment and remote clearing, not interactive Finder
disclosure or a user's actual shell/SSH hostname behavior.

## Mac conventions

Kiwi on macOS follows these AppKit conventions:

- **Menu bar.** The menus are Kiwi, File, Edit, View, Window and Help, with
  Services, Hide, Hide Others, Show All, Minimize, Zoom and Bring All to Front.
  Find has its own submenu under Edit. Each menu item shows the Command
  shortcut that your configuration binds to the action, and the shortcuts
  follow configuration reloads. Chorded bindings, such as `cmd+k>r`, have no
  key equivalent.
- **Window titles.** Before the shell sets a title, a window shows its working
  directory with your home folder written as `~`, for example `~/project`.
  When the shell sets a title, that title is used instead.
- **Starting directory.** A shell started from Finder or the Dock opens in your
  home folder, not the app bundle.
- **Window size.** Kiwi fits the first window to the screen before the shell
  starts, so the shell does not receive a resize during startup.
- **Links and pointer.** Command-click opens a link. Control-click is left for
  the context menu. The pointer is an I-beam over text unless a program has
  taken the mouse.
- **Option key.** Option types accents and symbols, as in other Mac apps. Set
  `macos-option-as-alt` to `true`, `left` or `right` to make both Option keys
  or one of them act as Alt instead: Option-B then sends Escape and `b`, which
  shells and Emacs read as Meta-B. Programs that use the Kitty or
  modifyOtherKeys keyboard modes receive Alt in their own encoding. Kiwi
  shortcuts that use Option still work.
- **Secure Keyboard Entry.** While it is on, other apps cannot read what you
  type, and a 🔒 shows in the title. Kiwi turns it on by itself while a program
  in the focused pane reads a password (`macos-auto-secure-input = false` stops
  that), and **Kiwi > Secure Keyboard Entry**, the `toggle-secure-input`
  action, keeps it on until you turn it off or quit. It is released whenever
  another app is in front, because global shortcuts in other apps do not work
  while it is on. Kiwi recognises a password prompt by a terminal that reads a
  line without showing it. It cannot see one on a remote host over SSH or
  inside tmux, or one that prints `*` for each key; use the menu for those.
- **Scroll bar.** The scrollback bar follows the system "Show scroll bars"
  setting. As an overlay it appears while you scroll and fades afterwards; the
  fade is instant with Reduce Motion. When the setting keeps bars visible, each
  pane leaves room for its bar, so text never sits under it.
- **Find bar.** The Find bar uses textured buttons and has a Done button.
- **Command palette.** The palette is a translucent panel in the upper third
  of the window. It shows "No Matching Commands" when nothing matches and
  closes when you click elsewhere.
- **Tab bar.** The native tab bar's **+** button opens a new tab.
- **Context menu.** Right-click or Control-click opens a menu with Copy, Paste,
  Select All, Split Right, Split Down, Find and Clear Scrollback. Copy is
  available only when text is selected. When a program in the terminal is
  tracking the mouse, the click goes to the program instead.
- **Dropped files.** Dropping files on a window pastes their paths into the
  active pane. Each path is escaped for the shell and followed by a space.
  Paths that contain control characters are skipped.
- **Bell.** The terminal bell plays the system alert sound. If the window is
  not in front, the Dock icon also bounces once. Several bells within a
  quarter of a second ring once. Set `bell = attention` to bounce the Dock
  icon without a sound, or `bell = off` to ignore the bell.
- **Notifications.** Clicking a Kiwi notification brings its window forward
  and focuses the pane that posted it. While that window is in front, the
  notification goes to Notification Center without a banner.
- **Dock badge.** The Dock icon counts panes whose programs report that they
  need you, failed or finished (`dock-badge`). Notifications and a sound for
  the same reports are off by default; see the
  [user guide](USER_GUIDE.md).
- **Close and quit confirmation.** Kiwi asks before you close a pane or
  window, or quit, if that would end a running process. A process counts as
  running when a program other than the idle shell owns the terminal. Closing
  a window asks with a sheet and quitting asks with an alert. **Terminate** or
  **Quit** is the default button, and Escape cancels. Set
  `confirm-close = false` to turn the confirmation off. Hidden windows, such
  as those in automated runs, never ask.

The [native audit](evidence/2026-12-09-macos-native-audit.md) lists the macOS
conventions that are still missing.

## AppleScript and Shortcuts

`Kiwi.app` is a real application process: `native/macos_app_host.c` loads the LuaJIT
application in the executable LaunchServices starts, rather than forking a second
terminal process. Script Editor shows its dictionary with File > Open Dictionary.

```applescript
tell application "Kiwi"
	set here to split current pane toward right side in folder "/tmp"
	set name of here to "Tests"
	set ran to run command "make test" waiting 60 in here
	if exit_status of ran is not 0 then notify "Tests failed" for here
	get working folder of every pane of window 1
	set value of setting "font-size" to 15
end tell
```

- **Objects:** windows hold tabs, tabs hold panes, and there are settings. Window 1 is the one
  used last. References by number, `id`, name, range and `whose` work. A pane tells its
  name, folder, process, last command, exit status, screen text and whether it is busy.
- **Commands:** `run command`, `send text`, `press keys`, `wait until`, `get output`, `search panes`,
  `open window`, `open tab`, `split`, `focus`, `close`, `notify`, `read notes`, `add note` and
  `run action`. They are the [control API's](CONTROL_API.md) actions under other names.
- **Everything else:** `control "ACTION" with data {...}` does any action of the control API, for
  example `control "settings-list" with data {query:"cursor"}`. Put bars around a word that
  is also in the dictionary: `|settings| of result`.
- **The eight commands from before** (`new terminal tab`, `split terminal right` and the others)
  work as they did, on the active window, and need no permission of Kiwi's.

`macos-applescript-access` says what scripts may do, with the
[permissions](USER_GUIDE.md#local-workspace-automation) of the control API. The default, `state, control`, lets them see
and arrange windows but not read text, type or change settings; a refused command says so.
`full` allows everything. macOS also asks you once for each app that wants to script Kiwi, but
probably not for a program that runs inside Kiwi, which is why the default is narrow.
`macos-applescript = false` turns all of it off. Both apply on reload.

In the Shortcuts app use the action "Run AppleScript", or "Run Shell Script" with `kiwi ctl`.
Kiwi has no actions of its own there. Those need App Intents, whose description only the full
Xcode can extract at build time, and nothing here has shown that macOS accepts them from
an app that is signed only for this Mac.
[`run-tests.applescript`](../examples/automation/run-tests.applescript) is a script to start from.

An event is suspended and answered from Kiwi's main loop, so a long `run command` holds up
neither Kiwi nor other scripts (`native/apple_script.swift`, `src/kiwi/app/apple_script.lua`). The
dictionary is written by `script/control-api-docs`. `make cocoa-automation-smoke` invokes one of the
eight older commands in the live bundle process and does not start the consent flow.
`make release-check` additionally launches an extracted release `Kiwi.app`
through LaunchServices after checking archive reproducibility. It
does not read or replace the user's general clipboard, so it is not a test of
third-party clipboard-manager behavior or rich clipboard formats.

NSAccessibility receives a bounded active-pane read-only text area with value,
visible range, caret/selection range, and update/focus notifications.
`make voiceover-validation` checks that adapter contract on a real Cocoa view,
but cannot enable or assess spoken VoiceOver output; manual VoiceOver
navigation remains required. On macOS, a small `NSTextInputClient` overlay
keeps AppKit marked text, commit delivery, and the candidate rectangle at the
active pane cursor while transiently rendering preedit without mutating the
terminal grid or PTY. Real input-source qualification remains manual.

The bootstrap script can select the matching macOS x86_64 wgpu-native archive,
but that path has not been compiled or run on an Intel Mac. The macOS bundle
launcher is ad-hoc signed only so LaunchServices can start it reproducibly; it
has no Developer ID signature or notarization, and distribution readiness is
outside the current support claim.

## Demo video

`script/demo-reel` records a short demo of a staged `dist/Kiwi-dev.app` to
`.build/demo-reel/kiwi-demo.mov` (run `./script/build_and_run.sh --stage`
first). It uses an isolated `HOME`. `script/demo-reel-scene` plays the opening
scene: logo, 24-bit colour, text shaping, underline styles, a hyperlink and a
5,000-line output burst. The driver then uses `kiwi ctl` to open themed profile
splits (an animated 24-bit plasma panel and a git history) and an editor tab. `screencapture` records only the
Kiwi window. Pass `--no-record` to rehearse without recording. The plasma
aims for 30 fps using synchronized output. On the Intel MacBook Pro it reaches
about 30 fps unrecorded but only about 13 fps while `screencapture -v` is
recording, so the video looks choppier than the live app.
