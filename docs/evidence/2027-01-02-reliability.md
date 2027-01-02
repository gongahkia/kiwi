# Everyday reliability, 2 January 2027

Flaky tests, checks of features that had never run in a window, a soak with everything on,
and files that go wrong. On an Apple Silicon Mac. No window was shown for any of it, so what
the screen shows is still to be checked: run the targets under [To run](#to-run).

## Flaky tests

Both were mistakes in the tests, not in Kiwi. Repeated under a busy CPU:

| PTY test | Cause | Failed before | After |
| --- | --- | --- | --- |
| `foreground tells the folder of a program started after cd on the same line` | A new terminal has no foreground program until the shell takes it, and the test read Kiwi's own folder | 5 of 240 | 0 of 600 |
| `integrated_zsh_inserts_runs_and_captures_multiline_output` | It typed after the prompt was drawn but before zsh's line editor was on, so the kernel echoed the text elsewhere | 9 of 360 | 0 of 360 |

Each now waits for the event itself. No time limit was raised. The whole PTY suite then
passed 16 times and the unit suite 24 times under load.

## Mistakes found in Kiwi

- **A closed tab kept its memory**, about 5.6 MB each, for as long as Kiwi ran. The functions
  that place the inbox, the notes and the preview held their window.
- **A window that only got lower lost its last lines**: the prompt and the end of the output, and
  with them Copy Command Output. It happened when dragging the bottom edge and when a tab bar or
  another bar appeared. Found by the soak. Rows at the top now move up into the history.
- **A mistake in the settings file stopped new tabs and windows from opening**, and Kiwi from
  starting, with a line on stderr only. They now open with the last settings that worked, or
  the defaults, and the title says what is wrong. `--config FILE` still has to be right.
- **Commands of the pane in front never reached the command log**, so Command Stats and the
  palette's recent commands were empty. The window title looked at them first and marked them seen.
- **The cursor was an outline even in the pane being typed in.**
- **A look-alike letter in a pasted address went unnamed** when it was Greek or Cyrillic but not
  a twin of a Latin letter. Nothing limits how many reasons are listed; that was not the cause.

## Files that go wrong

| | Before | Now |
| --- | --- | --- |
| Command history that exists but cannot be read | Counted as empty and replaced | Left alone; new commands stay in memory |
| Disk full while adding to the history | Half a line stayed and spoilt the next | Taken back |
| History folder deleted while Kiwi runs | Never saved again | Made again |
| Project file that cannot be read | Replaced on save | Left alone; the save says so |
| Note that cannot be read for a moment | Read-only until Kiwi restarts | Can be written in again |
| Settings file that exists but cannot be read | Silently the defaults | The last settings that worked, and the title says so |

Already right: notes in a read-only folder, a full disk (the old file stays whole), notes
deleted while open, damaged project files, a settings file deleted while Kiwi runs. The full
disk was a real one, a 3 MB disk image. The preview's website data is stored by WebKit;
Kiwi reads and writes none of those files.

## Checks without a window

`KIWI_UNSEEN=1` loads `src/tests/fixtures/unseen_windows.m` into the test Kiwi. Its windows
believe they are open and have the keyboard, but are transparent, take no clicks and lie below
the desktop. Kiwi was never the app in front in 1,873 samples while two checks ran. What it
cannot do: count pixels, drag a pane with the mouse, and click into the Find field.

## Soak

`make feature-soak` switches everything on and repeats 22 features, each ten times a
round, between idle pauses. Without showing windows it ran 16 rounds, about 3,520 repeats, and passed:

| | After round 2 | After round 16 |
| --- | --- | --- |
| Memory (physical footprint) | 455 MiB | 470 MiB |
| Lua heap | 53 MiB | 43 MiB |
| Open files | 28 | 28 |
| Threads | 12 | 12 |
| Child processes | 2 | 2 |

Memory still rose by 1.1 MiB a round, or 0.005 MiB a repeat. Before the fixes, ten closed tabs alone left
56 MiB. What each feature did is in the run's table. Single features trade caches with each other, so their
numbers swing by up to 8 MiB without growth. The run used `undo-close-seconds = 1`, `rewind-memory = 1` and a
history of 2,000 lines, so that what Kiwi keeps on purpose does not look like a leak.

## To run

Real windows, in this order, with the Mac left alone: `make mistake-check`, `paste-check`,
`watch-check`, `palette-check`, `scripting-check`, `settings-check`, `mascot-check`,
`ambient-check`, `shaders-check`. Or all with `make feature-checks`, about 2.5 minutes.

## Still open

- A settings file that nobody may read cannot be watched either. A tab opened at that moment
  needs Reload Configuration once the file is right.
- A damaged window layout (`workspace-v2.json`) is reported on stderr and then replaced, where a
  damaged project file is kept beside the others.
- "Added to notes" shows even if the note then cannot be saved. The sidebar says so, but it may be
  closed. Text that still cannot be saved when Kiwi quits is lost, with a line on stderr.
- Asking for the overview again while it fades out, about a third of a second, does nothing.

## Seen once on GitHub

`integrated_fish_inserts_runs_and_captures_multiline_output` failed once on a GitHub Apple Silicon runner: the block
did not hold the command's exact output. It passed there in the three runs before, and in 300 runs here, 240 of them
under heavy load. The cause is not known; it may be Kiwi's. The test now says what the block held.

The rerun of that job passed the fish test, then hung in `script/search-smoke` until the step's limit of 6 minutes, after
"invalid pattern". It did not hang here. The likely cause, not proven, is the check itself: it looks at Kiwi only when
Kiwi wakes, and an idle Kiwi can sleep until a key arrives, so its own limit of 20 seconds could not run. It now wakes at
least every 0.1 seconds, so a stall would fail and name its stage.

On GitHub's Intel runner two checks failed once. The AppleScript check looked before `sleep 1; echo slow` had started; it
now waits for the output. The browser check waited 15 seconds in vain for a page whose server started late; whether the
server or Kiwi was late is not known. It now waits for the server first, so another failure would point to Kiwi.

## Seen in real windows

The nine feature checks had only run hidden. In real windows on this Mac they found two bugs in Kiwi and one in the checks:

- **Ambient mode** changed its colors at the right time, but an idle window kept the old ones until something else drew.
- **The command palette** could close without giving the keyboard back to its window: typing and shortcuts then did
  nothing until a click. Kiwi now makes that window key itself.
- The checks read the screen's red and blue the wrong way round, so the scripting check failed on a correct color.

After these fixes all nine pass in real windows, as do the older window checks. Those are not proof of what a
physical keyboard does: the keys are sent by the process to itself.

GitHub's Intel runner failed the browser's server check again, this time for a server that had come back. Kiwi knocked
on its port with no time limit, so one attempt that hung ended the trying. An attempt now ends after 3 seconds. Not
reproduced here.
