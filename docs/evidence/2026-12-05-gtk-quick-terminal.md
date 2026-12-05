# Linux GTK quick terminal verification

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
