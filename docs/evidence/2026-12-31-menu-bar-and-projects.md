# Menu bar item and project spaces, 2026-12-31

Features 12 and 11 of [Next features](../NEXT_FEATURES.md). Both
pass their live checks. The [user guide](../USER_GUIDE.md#menu-bar-item) says how they behave.

## Menu bar item: choices

- **Off by default.** The menu bar is shared space, and some Macs hide items
  behind the notch when it is full.
- **The icon never changes size.** The state is a shape on a template image:
  nothing, a dot, an exclamation mark or a cross. A count would move the icons
  beside it, and color would be lost in a tinted menu bar.
- **Waiting, then failed, then running.** A failure stops showing in the icon
  once its pane has been in front, and leaves the menu ten minutes after it
  happened. Control-C (exit 130) is not a failure. Editors, pagers and agents
  idle at their prompt are not listed.
- **No wakes for time passing.** Lua sends the list only when it changes, at
  most five times a second. One wake is set for a new command, two seconds
  after it starts, so short ones do not flicker. Swift counts the seconds, with
  a timer that exists only while the menu is open.
- **No callback into Lua.** A choice is noted in Swift and taken after the event
  wait, as for the quick terminal's key. AppKit runs its own loop while the menu
  is open, so nothing of Lua is running then
  ([why that matters](2026-12-30-callback-panic.md)).
- **Command text** goes only into the menu's rows, cut to 44 characters. The
  tooltip and the accessibility label hold counts. With
  `menu-bar-commands = false` it is not sent to the Swift side at all, and
  neither are messages from programs.

## Project spaces: choices

- **One file per folder** in Kiwi's state directory, named after a hash of the
  folder's real path, so symlinks reach the same space. A damaged file costs one
  project: it is renamed and kept, never overwritten. A file from a newer Kiwi
  is left alone.
- **The project folder is never read.** Kiwi checks whether a `.git` exists to
  guess which folder is the project, without opening it.
- **Commands come only from the save sheet.** What runs in a pane is offered
  behind a button and saved only when the user presses it. A saved command is
  typed at the pane's first prompt, so it shows in the shell and its history.
- **Built on what was there:** the tab tree and capture of workspace templates,
  the layout store's validation and atomic writes, and the window start of
  layout restore. Templates remain for files meant to be shared.
- **Moved folders** are found with a macOS bookmark. If that fails, Kiwi asks.
- **One window per project.** A lock file, held by the kernel, covers other
  copies of Kiwi; they are asked to bring their window forward.
- **Saving on close** keeps the window as it was before the first of its tabs
  went, if they all go within ten seconds of the first. Otherwise closing a
  window, which closes tabs one by one, would save only the last tab.

### Hook for pinned commands

Each pane in a space may have `pins`, a list of up to 16 objects of at most
4 KiB. The store bounds them and nothing more. An opened pane has them in
`session.space.pins`, and saving writes that table back. Pinned commands must
check their own fields and set `session.space = session.space or {}` first. The
format is described at the top of `src/kiwi/session/project_store.lua`.

## Checks

- `tests.test_menu_bar`: grouping, estimates, wakes, failures seen, hidden
  commands and choices, with real terminals on a pretend clock.
- `tests.test_projects`: the store, locks, symlinks, moved and deleted folders,
  the save sheet's answers, saving on close and the command line, with the real
  window manager and pretend windows.
- A scratch script typed a saved command into real zsh, bash 3.2, fish and
  Nushell with shell integration. Each ran it once and showed it once.
- The bookmark calls found a renamed folder and reported a deleted one.
- The icons and the save sheet were rendered to images, in light and dark, and
  the menu's rows were printed from a menu that was never opened.
- `make menu-bar-check` and `make projects-check` pass on an Apple Silicon Mac
  (2026-12-31), and their screenshots were looked at. In a full menu bar on a Mac
  with a notch, macOS hides the item behind the notch, as it does any other.

## Not verified

- The icon in a real light, dark and tinted menu bar, and beside a notch.
- Choosing a pane that is minimized, in another Space or in the quick terminal.
- VoiceOver on the menu and the save sheet.
- The Locate… and Choose… panels, and a folder on another volume.
- Idle wakes with the item shown (`script/idle-wake-smoke` does not set it).
- macOS older than the one built on; menu badges and subtitles need 14 and 14.4
  and fall back to plain titles.

## Left open

- A project window brought back by layout restore after quitting is not tied to
  its project: opening the project opens a second window. The layout format
  has no place for it yet.
- Each copy of Kiwi has its own menu bar item.
- The menu is not updated while it is open, except for the times.
- The quick terminal cannot be a project.
