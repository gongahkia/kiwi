# Kitty rich paste on GTK

GTK/WGPU implements DEC mode 5522. A local paste sends the application a
MIME format list and a random token. The token authorizes one OSC 5522
read from the same pane, clipboard selection, and owner within five
seconds. It works with direct clipboard reads denied. A mode reset
restores ordinary paste, including bracketed paste when enabled.
[Kitty clipboard protocol](https://sw.kovidgoyal.net/kitty/clipboard/)

The real-PTY workflow uses independent clipboard owners and compares
the exact bytes of a PNG from both clipboard selections. It checks mode
reports, a wrong-selection request, token replay, the Kitty all-keys
shortcut path with key releases enabled, and bracketed Unicode paste
after resetting mode 5522. X11 also exercises middle-click. The existing
direct-read, write, alias, and text-paste matrix runs on both GTK
presenters. Deterministic tests also cover expiration, replacement, pane
binding, clipboard owner changes, and terminal reset.

The test laptop ran Linux 7.3.6 on an Intel Core i7-1355U with GTK 4.24.2.
The Wayland workflow used a private headless Sway 1.12 compositor. The
X11 workflow used Xvfb 21.1.26 and Openbox 3.6.1. The external monitor
was disconnected. These runs exercise GTK input, clipboard, and PTY
behavior, with no physical presentation measurements.

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check test-gtk-primary gtk-clipboard-mime-smoke

# Run after the build above, with xclip and xdotool on PATH.
env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u DBUS_SESSION_BUS_ADDRESS \
  xvfb-run -a -s '-screen 0 1280x900x24 -nolisten tcp' sh -eu -c '
  openbox --config-file /etc/xdg/openbox/rc.xml > .build/kiwi-paste-x11-openbox.log 2>&1 &
  wm=$!
  trap "kill $wm 2>/dev/null || true" EXIT
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if xprop -root _NET_SUPPORTING_WM_CHECK | rg -q "window id"; then break; fi
    sleep .1
  done
  ./script/gtk-clipboard-mime-smoke --x11-display "$DISPLAY"
  '
```

The checks passed 790 LuaJIT tests, 29 real PTY tests with Bash, Zsh, Fish,
and Nushell, the GTK ABI check, and the native PRIMARY stream tests.
Cocoa accessibility was skipped on Linux. The AppKit clipboard port is
tracked in the [macOS parity pass](../PARITY_TODO.md#macos-parity-pass).
