# Linux GTK quick terminal verification

The quick terminal evaluation is closed. The last experimental build was
`e0a7a231`. Its commands below are historical. Current builds disable the
feature across platforms and presenters, and the parity audit treats it
as outside the active scope.

The quick terminal keeps a live GTK/WGPU window and shell in one process.
The compositor shortcut launches the CLI, which either creates the
session or sends a D-Bus action to the existing process on that display.
GTK4 Layer Shell anchors the window across the top of the chosen output.
The layer is unmapped while hidden and Kiwi continues to read the PTY.

## Headless desktop

Labwc 0.20.2 ran with a headless Wayland output and a private D-Bus session
with no desktop portal activation. A real compositor binding opened the
quick terminal while a separate Foot window had keyboard focus. After
hiding, that window received keyboard input again.

The smoke checked captured screen pixels, placement on a named output,
an unavailable output error, and the same Bash PID, directory, and
environment after reopening. A background command changed the terminal
background while the layer was hidden, and the new color was rendered
when it reopened. Ordinary Escape reached a raw PTY reader.
Ctrl+Shift+Escape hid the layer. Quitting while hidden released the
session, and two concurrent start requests created one resident process.

```sh
make gtk-quick-terminal-smoke
```

The smoke uses Labwc, Foot, `wtype`, `grim`, D-Bus, and GTK4 Layer Shell.
It creates temporary configuration and runtime files for the test session.

## External output

Hyprland 0.56.2 ran on the ThinkPad E14 with GTK 4.24.1 and GTK4 Layer Shell
1.3.0. Pinning the layer with `--quick-terminal-monitor HDMI-A-1` placed it
on workspace 22 of the ASUS VY279HGE at 1920×1080 and 60 Hz. The layer had
a logical size of 1920×360 and sat below the desktop bar. The show, hide,
and show-again sequence retained the Bash PID and the same layer geometry.
With a separate Foot window underneath, the Wayland trace showed keyboard
focus returning to Foot on hide and moving back to Kiwi on reopen. This
run used CLI requests. The headless run exercised the global binding
and delivery of text into both windows.

To repeat with a designated output, first focus the intended test
workspace. Run the initial show in one shell, then send the remaining
requests from a second shell in the same Wayland session:

```sh
export LUA_PATH='src/?.lua;src/?/init.lua;;'
luajit src/kiwi/app/main.lua --quick-terminal=show --quick-terminal-monitor HDMI-A-1 --control quick-probe

hyprctl -j layers
luajit src/kiwi/app/main.lua ctl quick-probe list
luajit src/kiwi/app/main.lua --quick-terminal=hide
luajit src/kiwi/app/main.lua --quick-terminal=show
hyprctl -j layers
luajit src/kiwi/app/main.lua ctl quick-probe list
luajit src/kiwi/app/main.lua --quick-terminal=quit
```

`KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check` passed 758
Lua tests, 29 real PTY tests across four shells, and the GTK host ABI check.
The ordinary GTK Wayland single- and multi-window smoke targets also
passed on a 2200×1200 headless Labwc output. Linux skipped the Cocoa
accessibility test. Raw logs stay under `.build/quick-terminal/`.

## Pointer follow-up

Two real primary clicks reproduced a crash because GTK omitted the
button timestamp used to group clicks. With timestamps supplied by the GTK
host, a double-click published the selected word through Wayland PRIMARY
both before and after hiding and reopening the terminal. The
`make gtk-input-wayland-smoke` target checks timestamp delivery and click
grouping through the GTK input bridge.

## Blank first frame on Hyprland

The external output could show a cursor on an otherwise blank quick
terminal. The default Bash session had reached its input poll, but the
Kiwi UI thread was repeatedly waiting for DRM synchronization objects
in Vulkan image acquisition. The Wayland trace showed the GTK parent
presenting and the Vulkan child submitting FIFO barriers without
presentation feedback for those commits. Switching the GTK parent to
Cairo left the failure reproducible.

Using Mesa's Mailbox override rendered the prompt on the same stack.
Kiwi now selects Mailbox for the quick terminal when WGPU advertises it,
with FIFO as the capability fallback. Ordinary windows keep their
previous presentation mode. The successful follow-up used the default
shell and Kiwi's Mailbox selection without a Mesa override. Keyboard
input completed shell commands that wrote marker files and changed
visible framebuffer pixels before and after hide/show on workspace 22
of `HDMI-A-1`. The commands ran in the same Bash process and the quick
terminal exited through its CLI. [Mesa presentation mode documentation](https://docs.mesa3d.org/envvars.html#envvar-MESA_VK_WSI_PRESENT_MODE)

## Enter-to-command latency

The ThinkPad E14 used an Intel Core i7-1355U and Iris Xe on Mesa 26.2.5,
GTK 4.24.1, Bash 5.3.20, and Starship 1.27.0. On Hyprland, `HDMI-A-1`
was active at 1920×1080 and 60 Hz with VRR disabled. On external workspace
22, 16 Enter presses in the default shell produced these p50/p95/p99
latencies in milliseconds.

| Measured interval | p50 | p95 | p99 |
| --- | ---: | ---: | ---: |
| GTK Enter callback to PTY write return | 0.20 | 0.89 | 1.92 |
| GTK Enter callback to the shell builtin | 4.84 | 8.97 | 11.22 |
| Start of virtual Enter injection to captured output | 48.33 | 70.75 | 73.32 |

The probe typed each command before starting the timer. It sampled GTK's
Enter callback and the PTY write in Kiwi, then used Bash's `EPOCHREALTIME`
in a `printf` builtin to mark execution. The command also changed the
terminal background with OSC 11. `grim` polled a two-pixel-square region
until its color changed. That last interval includes keyboard injection,
compositor capture, and readback. The capture call alone took 14.06 ms
p50. Physical scan-out and missed refresh intervals were unavailable.
The external clean Bash series stopped after five samples when the
active workspace changed. Shell comparisons used an isolated Labwc
desktop and 16 samples per setup.

| Shell setup | GTK Enter to builtin p50 / p95 / p99 (ms) | GTK Enter to prompt received by Kiwi p50 / p95 / p99 (ms) |
| --- | ---: | ---: |
| Default Bash | 4.99 / 10.75 / 18.68 | 28.55 / 45.62 / 48.22 |
| Default Bash with Kiwi shell integration disabled | 5.23 / 10.35 / 11.27 | 28.12 / 38.70 / 40.52 |
| Default Bash with Starship's pre-command timer bypassed | 1.38 / 1.89 / 2.00 | 21.76 / 28.23 / 33.62 |
| Default Bash with a Bash builtin as Starship's timer | 1.35 / 1.75 / 1.79 | 25.64 / 47.15 / 51.30 |
| Clean interactive Bash | 0.27 / 0.61 / 0.61 | 4.88 / 18.85 / 31.34 |

The prompt measurement used a marker appended to `PS1` after the
existing `PROMPT_COMMAND` hooks ran. Kiwi timestamped the marker when it
read it from the PTY. On this setup, Starship runs an external process in
`PS0` before command execution and rebuilds the prompt after the command.
The timer ablation changed only `starship_preexec_ps0` in a disposable
shell. Replacing the external timer with a Bash builtin kept millisecond
epoch timestamps and reduced the time to command execution. The shell
integration toggle kept the median of both intervals close to the
default. A later headless run during elevated host CPU
pressure reached 230 ms from GTK Enter to the builtin and 361 ms from
injection to captured output, so the external idle series does not bound
latency under host load.

GTK also submitted redundant Wayland cursor rectangle updates. Kiwi now
updates the input method when the rectangle changes or needs resending
after focus, mapping, or allocation changes. A native counting probe
submitted two distinct rectangles across 12 setter calls. The old build
forwarded all 12 calls to GTK, and the revised build forwarded two. The
quick terminal smoke checks the Wayland caret during idle queries, after
typing, and after Backspace. It also exercises shell input after hiding
and reopening the layer.

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check gtk-gl-renderer-check
make gtk-quick-terminal-smoke

# Close each resident quick terminal before starting the next shell case.
make gtk-run ARGS='--quick-terminal --quick-terminal-monitor HDMI-A-1'
make gtk-run ARGS='--quick-terminal --quick-terminal-monitor HDMI-A-1 --shell-integration none'
make gtk-run ARGS='--quick-terminal --quick-terminal-monitor HDMI-A-1 -- /bin/bash --noprofile --norc -i'
```

With the quick terminal focused in the test workspace, this builtin
records the command start and makes a detectable pixel change. Alternate
two colors for repeated capture trials. To isolate the pre-command timer,
define the function below in the disposable default Bash session before
sampling it. The full timer ablation instead returned `0` from the
function. Raw samples and Wayland traces remain local under
`.build/quick-terminal/`.

```sh
marker=$(mktemp)
printf '%s\n' "$EPOCHREALTIME" > "$marker"; printf '\033]11;#74485e\007'

starship_preexec_ps0() {
  local usec=${EPOCHREALTIME/./}
  printf '%s' "${usec:0:-3}"
}
```

## Text redraw on the external output

A follow-up on Hyprland and `HDMI-A-1` workspace 22 sampled changed glyphs
at 1920×1080 and 60 Hz. A raw PTY fixture replaced the first row with
distinct true-color text after each `a`, `b`, or Enter key. During the
output series, the same child continuously overwrote the second row with
styled text. A separate series exercised the same edits after hiding and
reopening the layer. The fixture used the GTK/WGPU path and a private
session bus.

| Series | Changes captured | PTY read to WGPU present return p50 / p95 / p99 (ms) | GTK input to matching glyph pixels in `grim` p50 / p95 / p99 (ms) |
| --- | ---: | ---: | ---: |
| Idle | 15 / 15 | 4.57 / 9.77 / 11.64 | 32.55 / 42.35 / 56.36 |
| Sustained styled output | 15 / 15 | 6.61 / 9.23 / 12.08 | 30.13 / 38.76 / 39.97 |
| After reopening | 9 / 9 | 1.96 / 4.83 / 6.00 | 17.56 / 36.43 / 38.41 |

The image probe examined pixels in the text row and required the expected
foreground color. The capture interval includes screen capture polling
and readback. The successful capture call alone took 15–20 ms at the
median across these series. A single show invocation took 234 ms from CLI
process launch until the retained text was captured. Compositor frame
sequence, physical scan-out, and default shell prompt redraw were outside
this fixture. The small sample counts limit tail comparisons.

On this laptop, run `bash .build/quick-terminal/hyprland-glyph-probe` to
repeat the local fixture. The raw timestamps and trace remain under
`.build/quick-terminal/`. For a quick manual glyph check, run the following
in the quick terminal and then hide and reopen it.

```sh
printf '\033[38;2;100;145;255mRENDER VERIFY\033[0m\n'
```

## Manual Bash redraw follow-up

A manual run on Hyprland showed a startup flash and delayed text updates.
The preceding glyph fixture bypassed Bash and repeatedly triggered
compositor captures. This replay used the normal desktop session bus,
the default interactive Bash configuration, and individual keystrokes for
`ls` and `exit`. It left gaps between input and capture so screen polling
did not drive the redraws being tested.

The external workspace trace showed the layer negotiating 200 px and then
360 px, with GTK submitting an opaque theme background about 265 ms before
the first terminal buffer. The quick layer now maps with a 1% alpha GTK
background. A fully transparent GTK background caused the layer to stay
invisible in the isolated Labwc smoke. The revised layer still negotiates
its size, and the trace shows no opaque GTK background before the terminal
appears. The headless regression rejects the old opaque layer and checks
that a typed glyph appears before Enter and disappears after Backspace.

In the external baseline replay, the first frame with `ls` output returned
from WGPU 113 ms after Enter entered Kiwi's input queue. The revised build
showed the prompt on the external output. That trial stopped when the
workspace changed. A separate isolated replay on the revised build captured
the typed text, directory listing, and typed `exit`, then observed the
process exit. The reported three-second delay was not reproduced. The
LuaJIT notification shown during the manual run was from the earlier
caret-counting helper, as identified by the core dump command line.

```sh
make gtk-host-check gtk-gl-renderer-check gtk-quick-terminal-smoke
bash .build/quick-terminal/manual-draw/run repeat
```

The raw local traces are under `.build/quick-terminal/manual-draw/`.

## Audit disposition

The next manual test on the external display still showed an approximately
three-second redraw delay. In that session Kiwi reported 4.13 ms p95
from coalesced input through PTY output and a successful WGPU present
return over 14 samples. The report ends at the application's present
return. Compositor presentation and physical display timing for the
delayed frames remain unknown. The manual result is the basis for
retiring the experiment. Raw data remains in `.build/quick-terminal/`.
