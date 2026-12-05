# GTK and Kitty OSC 5522 clipboard transfers

Kiwi accepts direct OSC 5522 format queries and MIME reads and writes on
GTK. It publishes multiple formats together, supports MIME aliases, and
uses the separate PRIMARY selection where available. GTK reads use an
asynchronous input stream. Kiwi sends binary replies to the originating
PTY in separately encoded chunks of at most 4,096 bytes, with typed
status responses and sanitized request IDs. [Kitty clipboard protocol](https://sw.kovidgoyal.net/kitty/clipboard/)

The existing deny-by-default `osc52-read` and `osc52-write` settings govern
data access. Format listing reports names independently of these grants.
A malformed, oversized, expired, or revoked write discards the staged
data. An owner change while collecting a read cancels that request. Kiwi
bounds staging to 64 MiB across writes, reads to 16 MiB per request, and
requests to 16 formats. The parser's larger per-packet buffer applies to
OSC 5522. Ordinary OSC 52 uses its established text protocol and selectors.

The MIME backend is provided by GTK. DEC 5522 unsolicited paste events
and password grants are outside this direct-request increment.

## Live validation

A nested Sway 1.12 window ran on the external ASUS VY279HGE at 1920×1080
and 60.000 Hz. Hyprland placed the nested compositor on workspace 22 of
`HDMI-A-1`. The harness used real Kiwi PTYs and independent `wl-copy` and
`wl-paste` processes. Its private Wayland display isolated clipboard state
from the main desktop.

With default permissions, GTK/WGPU listed MIME types, returned
permission-denied responses for reads and writes, and preserved the
external clipboard. The permitted runs also rejected a malformed write and
preserved the external offer. With grants enabled, GTK/WGPU, GTK/GL, and GTK/GL with
native tabs read external UTF-8 text, read a multi-chunk PNG from each
selection, published UTF-8 text, PNG, and an alias in one transaction, and
passed ordinary keyboard paste. The external client checked exact payload
bytes and selection isolation.

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check test-gtk-primary
make gtk-clipboard-mime-smoke ARGS=--nested
```

Launch the nested command on the external monitor's second workspace for
the same placement. With `--placement-ready PATH` in `ARGS`, the fixture
waits for the caller to verify placement and create the marker file before
opening Kiwi windows. Dropping `ARGS=--nested` runs the same fixture in a
private headless compositor. The Linux checks passed 757 LuaJIT tests,
29 real PTY tests covering Bash, Zsh, Fish, and Nushell, the GTK ABI check,
and the existing native GTK PRIMARY stream tests. Cocoa accessibility was
skipped on Linux and is queued in the
[MacBook verification checklist](../PARITY_TODO.md#macbook-verification-on-resume).
The 60 Hz native resize smoke also completed on
workspace 22 with 62 compositor timestamps. Raw test and placement logs
are local under `.build/osc5522/`. The resize report is local under
`.build/resize-followup/`.

## X11

The same clipboard matrix passed with GTK 4.24.1 on a private Xephyr
21.1.25 display managed by Openbox 3.6.1. The Xephyr window ran on
workspace 22 of the same external monitor. Independent `xclip` clients
offered and read binary PNGs, aliases and text. Text used the native
`UTF8_STRING` selection target. The fixture waited for GDK to finish
its asynchronous `TARGETS` exchange before issuing a MIME read.
With reads denied, enumeration still exposed the PNG format and
permission failures left the external selection intact. With grants,
WGPU, GL, and GL with native tabs passed on CLIPBOARD and PRIMARY, and
ordinary Ctrl+Shift+V delivered the published Unicode text to the PTY.

Use the private display setup from the
[GTK split drag workflow](2026-12-05-gtk-split-drag.md#x11), then run
`make gtk-clipboard-mime-smoke ARGS='--x11-display :93'`.
