# Pane overview and peek

Built 2026-12-31 on macOS 26 (Apple silicon). Unit tests, native reader tests
and offscreen pictures only: **no live window run yet**.

## Pane overview

`src/kiwi/app/overview.lua` says what each pane is and packs its cells;
`native/overview.swift` lays out, paints, animates and takes input. Swift never
calls Lua. It queues what the user did, calls `kiwi_cocoa_wake`, and the window
manager's `pump` fetches it.

**How the pictures are made.** Three ways were considered:

- *The Metal layer's last frame:* stale for hidden tabs, which present nothing.
- *The GPU renderer offscreen:* full-size draws and a readback for each pane,
  and it would disturb the damage tracking of the real frames.
- *Drawing the cells natively, chosen:* Lua copies the visible cells into one
  buffer and Core Text draws them on background threads at the card's size. Text
  stays sharp, hidden windows are only read, and nothing is kept when closed.

Packing a 180 by 50 pane takes 0.08 ms (LuaJIT, synthetic colored text). While
open, a pane is packed again only if it printed, scrolled or was resized, at
most every 0.25 s and for about 4 ms per turn. Closed, the cost is one nil check
and one empty queue read per turn.

Left out of the pictures: inline images, ligatures, custom shaders, and all but
the first code point of a combined character.

**State.** A program's own report (OSC 7501) comes first, then shell
integration, then, without either, whether something other than the shell has the
terminal. Exit status 130 (Control-C) does not count as a failure.

## Peek

`src/kiwi/app/peek.lua` finds the item with `output_items.lua` and decides
whether it is on this Mac. `native/peek.swift` reads it on background threads.

- The panel is a borderless one that cannot become key and ignores the mouse. An
  `NSPopover` can take focus and clicks.
- "Disappears on move" means moving off the item. Moving along a long path keeps
  the preview, or it would flicker away with every tremor.
- Paths are looked at with `stat` first, opened with `O_NONBLOCK` only if they
  are regular files, and checked again with `fstat`. Text: 64 KiB, or up to 4 MiB
  to reach a named line. Images: 32 MiB and 120 megapixels. Folders: 2,000
  entries. Late results are dropped after 2.5 s, and at most three reads run.
- Only volumes macOS calls local are read. `/net`, `/Network`, `/home` and `/dev`
  are not even looked at. iCloud placeholders are not downloaded.
- git runs from Homebrew, the Command Line Tools or Xcode, never the
  `/usr/bin/git` stub, which can offer an install. It ignores global and system
  configuration, and is stopped after 2 s.
- OSC 8 links show nothing: Kiwi accepts only web and mail addresses there.

**Remote text.** Files and commits are refused when the shell reported another
host for that command, when the command line starts a remote program, when one
has the terminal now, or when one had it while the command ran. The last is
sampled at each new command and up to four times a second during output, which
catches aliases. The programs are listed in `src/kiwi/process/foreground.lua`.
tmux, screen and Zellij are on the list because they hide what runs inside.

Known gap: a remote program under a name not on that list, on a host whose shell
reports no directory, is taken for local.

## Checked

- `make test`: 9 overview and 10 peek tests.
- `make test-pty`: the reader against files, a FIFO, a link to `/dev/zero`,
  images and folders; git in a repository whose own configuration sets an
  external diff, text conversion, pager, fsmonitor, hooks and signature program,
  none of which ran; foreground program names.
- `./script/native-preview DIRECTORY`: both looked at, dark and light, with 1, 7
  and 40 panes, a filter, no match, and each kind of peek. Real windows have a
  blurred background, which the pictures replace with a flat color.

## Not verified

Run this, and leave the mouse alone while it runs:

```sh
KIWI_DESKTOP_SCREENSHOTS=.build/overview-peek/shots \
  ./script/desktop-workflow-smoke --overview-peek-only --report .build/overview-peek/report.json
```

It has not been run, so the script itself may need fixing. Then by hand:

- [ ] A real trackpad pinch: follows the fingers, opens and closes smoothly, and
      a small accidental pinch does nothing. The script calls the recognizer
      directly, as macOS lets no program make a pinch.
- [ ] Cards fly from their panes and back without a jump, also from full screen,
      on a second display and with the quick terminal showing.
- [ ] Reduce Motion fades only. VoiceOver reads each card and the selection.
- [ ] Peek with a real pointer: it leaves on moving into another app, and
      Command-C over a path does not bring it up.
- [ ] Frame pacing with 40 panes, some of them printing.
