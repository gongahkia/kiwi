# Cocoa desktop qualification, December 2026

The run used macOS 15.8.3 (24H241) on an x86_64 MacBook, with the built-in
Retina panel only (2880×1800 backing pixels, 60 Hz, scale 2). No external
display was connected. `./script/cocoa-qualification --desktop` passed all seven
steps at `546d0846` (`.build/cocoa-takeover-desktop-3`).

| Step | Result | Covers |
| --- | --- | --- |
| build | passed | `make native terminfo` |
| command-tools | passed | composer, result tables, clipboard feedback, template review and reopen |
| workspace | passed | automation, font zoom, configuration imports, regex hints, history restore, split-tab close, typing under load |
| parity | passed | pane controls, rich paste, profile targeting, tmux reconnect, tab and pane moves |
| desktop | passed | Find and Command Output, divider and pane drop, tab detach and relaunch into 2 tab groups and 5 windows, palette dispatch, resize |
| scroll-framebuffer | passed | clipped 5 and 15 pixel history strips |
| graphics | passed | PNG, GIF, APNG and relative placements on Metal; `kitten` and `chafa` skipped as not installed |

Earlier attempts at `546d0846` failed in parity or workspace with
`active: False` when another app took activation during the run. A covered
window gets no Metal drawable. Reruns with Kiwi left frontmost passed.

## Other live smokes

These passed: interaction, pty-wake, configuration-reload, voiceover-validation
(adapter only), cocoa-menu, cocoa-toolbar, cocoa-palette, hints, search, vi,
kitty-graphics, kitty-animation, kitty-framebuffer, truecolour-framebuffer,
key-sequence, same-process-window, new-window, session-move, layout-restore,
cocoa-cwd, budget, power, accessibility, underline-framebuffer, idle-wake,
appearance, selection, hints-framebuffer, color-glyph, shader and gpu-timing.
The search and vi smokes needed `b6fdfd66`, which reads the native AppKit Find
status instead of a drawn Find bar.

Not run or blocked:

- `cocoa-automation-smoke` needs full Xcode for `sdp`. Only the Command Line
  Tools are installed.
- `cocoa-accessibility-smoke` needs an Accessibility grant for the process
  that runs it. The grant was not available.
- Physical trackpad gestures, real pointer drags, IME candidate selection,
  manual VoiceOver navigation and multi-display moves were not exercised. The
  workflows above inject AppKit events in-process.
- Screenshot review: `screencapture -l` needs Screen Recording permission,
  which was not granted.

## Timing from the workflows

These come from the functional workflows, not matched benchmark runs, and the
machine was under heavy unrelated load (load average 5–25).

- Typing under load: the callback-to-shell-file round trip for five commands,
  typed into the left pane of a split while the right pane streamed styled
  Unicode, was 47.0, 73.7, 90.6, 126.7 and 137.9 ms. Earlier runs on a lighter
  load gave 25–77 ms.
- Closing a tab with two shells took 60.2 ms from the request to the reply and
  65.4 ms from the reply until both shells exited. Before `c5271c41` hung up the
  PTY master, shells flooding output took about 615 ms to exit.
- Programmatic resize: request to present took 33.5–103.7 ms over 8 steps. The
  renderer was reused 7 times.

A matched `bench-desktop-timing lifecycle` run could not finish. Keyboard and
pointer input from someone using the Mac interrupted trials 4 and 7; the
benchmark rejects trials that receive input. The 6 completed trials measured
launch to first present with a ready prompt at 749–1155 ms (median 862 ms).
The application present and the shell prompt arrived in the same frame. Scroll,
resize and `bench-interactive` runs still need an idle machine.
