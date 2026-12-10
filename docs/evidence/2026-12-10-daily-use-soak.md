# Daily-use soak and opt-in diagnostics report, 2026-12-10

## Soak

`make daily-use-soak` repeats ordinary use in one Kiwi window, and
`.github/workflows/soak.yml` runs it on an Apple Silicon runner. See
`docs/TESTING.md` for what each cycle does.

### First CI trial (4 minutes, `55eae3a9`): failed

- **Memory rose about 75 MiB every cycle** and never fell, even though each
  cycle closed its tab. It reached 2,012 MiB after 26 cycles.
- **In cycle 27, the 20,000-line output burst never finished.**
- **The cause was the test, not Kiwi.** The Cocoa desktop test fixture
  (`src/tests/fixtures/desktop_workflow.lua`) kept each window's last rendered
  frame in tables it never cleared. That frame references the terminal model
  and its scrollback, so every closed tab stayed alive. The fixture now drops
  closed windows. Each cycle also records the Lua heap after a full garbage
  collection, so Lua retention can be told apart from native and GPU memory.
- **The stall in cycle 27 has no separate explanation.** It happened at about
  2 GiB, and it did not recur once the retention was fixed.

### Second CI trial (4 minutes, `f42b0f65`): passed

- 56 cycles completed.
- **Memory:**
  - Resident memory stayed between 276 and 329 MiB, ending 31 MiB below its
    warm level.
  - The Lua heap stayed between 12 and 15 MiB.
- **Speed:** the median cycle time went from 4.1 s early in the run to 4.4 s
  late, a ratio of 1.05.

Within each plateau, resident memory crept up by about 1 MiB per cycle, then
dropped back, once by 53 MiB. The Lua heap stayed flat throughout. This looks
like the native allocator holding and releasing pages, not retention.

### Full 30-minute run (`f42b0f65`): failed on memory growth

- 348 cycles completed, with no hang or exit.
- **Resident memory grew steadily**, from 299 MiB at warm-up to 489 MiB by the
  end: about 0.55 MiB for each tab opened and closed. That is past the
  64 MiB limit.
- **The Lua heap stayed flat** at 12 to 15 MiB the whole time.
- **Speed:** the median cycle time rose from 4.65 s to 5.43 s, a ratio of 1.17.
- **Conclusion so far:** a closed tab leaves about half a mebibyte of memory
  outside Lua. That points to native or GPU resources (renderer buffers,
  textures, the window and its layer) or to leaked file descriptors. It has
  not been found yet. The 4-minute trial was too short to separate this from
  allocator noise.

### A local trial

On a developer Mac with other apps in front, the Kiwi window was not key. Its
resize was applied by AppKit, but no frame was drawn at the new size. Run the
soak locally only when Kiwi can stay in front.

## Opt-in diagnostics report

- **Turning it on:** `diagnostics-report = true`, or `KIWI_DIAGNOSTICS=1`.
- **What it records:** the names of escape sequences Kiwi ignored, and the
  first line of any crash. Both go into one local file; see
  `docs/USER_GUIDE.md`.
- **Reading it:** `kiwi --report` prints the totals.
- **Tests:** unit tests cover:
  - that names never carry text;
  - that crash lines hide the home folder;
  - that nothing is recorded or written while the report is off;
  - that totals add up across sessions.

  `script/test-cli` checks the output of `--report` when no report exists yet.
- **Not yet tested:** a real friend's use. No reports from other machines have
  been collected.
