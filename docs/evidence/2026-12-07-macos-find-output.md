# Cocoa Find and Command Output on Intel MacBook Pro

The checkout started at `04736b74`, which contains the Linux parity baseline
`d200ceb9`. The AppKit workflow and interactive timing ran with the port in
`156a55e6`. The test Mac was a MacBookPro15,2 on macOS 15.8.3 (24H241), with
Intel Iris Plus Graphics 655 and WGPU/Metal. The active Space used the built-in
display. CoreGraphics reported a 1440 × 900 logical mode with 2880 × 1800
backing pixels and a refresh value of zero. The external high-refresh monitor
was absent. No active refresh rate, compositor cadence, or physical
input-to-display timing was established.

## Checks

Run from the checkout with the documented macOS dependencies. Put recent Bash,
Fish, and Nushell on `PATH` before requiring all four shells.

```sh
make native terminfo
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check
./script/desktop-workflow-smoke --native-find-only --report .build/macos-resume/native-find.json
make desktop-workflow-smoke scroll-framebuffer-smoke
make voiceover-validation
./script/cocoa-accessibility-smoke --report .build/macos-resume/cocoa-accessibility.json
```

- The focused AppKit workflow passed with a real shell in each of two panes.
  Process-local AppKit events exercised Command+F, typing, text selection,
  private pasteboard paste, and matching with native Regex. The field editor
  accepted marked-text commits in both views. Command Output verified match
  navigation, Matching lines, full-output copy, and Escape clearing Find and
  then closing the view. The workflow checked that the native controls appear
  in the accessibility tree, focus returns to the terminal, and editing sends
  zero bytes to the PTYs.
- The 811 Lua tests, Cocoa accessibility contract, VoiceOver adapter checks,
  and 5- and 15-pixel scroll framebuffer readback passed. An intermittent
  PTY shutdown test failed in the aggregate run. A dedicated rerun passed all
  31 PTY tests with Bash 5.3, system Bash, Zsh, Fish 4.9.3, and Nushell 0.117.
- The full desktop workflow passed at the starting revision. The port's full
  runs passed the focused AppKit scenario but had intermittent failures
  waiting for the requested native window size or verifying the selected
  tabs in the saved layout. The focused result and framebuffer check are
  independently reproducible. The external accessibility client was blocked
  by the missing macOS Accessibility grant. Manual VoiceOver navigation and
  system IME candidate selection still need testing.

## Interactive timing

```sh
./script/bench-interactive --trials 3 --samples 20 --traffic styled-unicode \
  --keep-visible --report .build/macos-resume/interactive-floating.json
```

The ordinary windowed trial was invalidated by a drawable geometry change.
The floating-window run completed with the inline reader, in scrolling-region
mode, with sixty measured callbacks per workload. The checkout had a local
handoff-file deletion, which the runner recorded as dirty.

| Workload | Callback to presentation return p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| Idle | 6.05 ms | 8.28 ms | 9.71 ms |
| Saturated styled Unicode | 65.78 ms | 77.53 ms | 125.51 ms |

Across six fresh processes, both the first presentation and controlled child
readiness were observed between 769 and 1,325 ms after launch. These timings
end at the application's presentation return. Shell startup with personal
configuration, window-close latency, and physical refresh intervals require
separate measurements.
