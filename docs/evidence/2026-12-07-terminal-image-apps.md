# Linux terminal image apps

Stock Yazi 26.9.1 previewed images directly in Kiwi on GTK/WGPU under
Wayland and X11. It detected inline Kitty support and chose its `KgpOld`
adapter. The recorded stream used one fixed-cell source rectangle per
preview cell. Kiwi clips the source rectangles, packs adjacent draws for
the same texture, and supports deletion of individual tiles. The X11 and
Wayland readback checks showed more than 59,000 red-dominant pixels after
the initial preview.

In a private Wayland desktop, real `j` input selected a blue image after
the red image. Compositor screenshots showed 58,968 red pixels and then
58,968 blue pixels. Pressing `q` left zero pixels in both test colours.
The 1,600 × 1,000 Wayland run displayed a larger 576 × 768 preview from
an unmodified Yazi client. Its 1,769,472 Base64 bytes exceeded the former
1 MiB transfer limit. Kiwi decodes raw RGB and RGBA incrementally and caps
the encoded raw stream at 6 MiB. The 1 MiB limit still applies to PNG, GIF,
and APNG streams.

Kitty's `icat` 0.51.1 displayed its Unicode placeholders on GTK/WGPU on
both display protocols, through a private tmux 3.8 server with passthrough.
GPU readback showed the image, a blank tmux window, the restored image
after switching back, and a blank image area after clearing the cells.
Kiwi's feature query reports `U=1`. In a separate direct run, Yazi's own
placeholder driver displayed a preview when selected with a per-process
brand override for testing. Stock `ya env` inside tmux reported `kgp: true`,
`brand: Unknown`, and selected `Chafa`. Current Yazi selects its modern
driver by terminal brand. Kiwi reports its own name and the standard
placeholder capability. [Yazi adapter selection source](https://github.com/sxyazi/yazi/blob/v26.9.1/yazi-adapter/src/drivers/drivers.rs)

The host was a Core i7-1355U laptop running Linux 7.3.6 with GTK 4.24.2.
The external monitor was disconnected. The Wayland runs used a private
headless Sway 1.12 compositor. The X11 runs used Xvfb 21.1.26 with Openbox
3.6.1. The image checks used GPU readback or a private compositor screenshot.
They did not measure physical display timing. `make check` passed 801 LuaJIT
tests and 30 real PTY tests with Bash, Zsh, Fish, and Nushell. The GTK ABI
check and the existing PNG, GIF, and APNG framebuffer checks passed. Cocoa
accessibility was skipped on Linux.

## Reproduction

Build with `KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check`.
Run the commands in a GTK test desktop with Chafa, Yazi, Kitty's `kitten`,
tmux, and ImageMagick available. The earlier
[clipboard qualification](2026-12-07-gtk-paste-events.md) includes an
isolated Xvfb/Openbox setup. Run `make kitty-framebuffer-smoke` for the
original PNG, GIF, and APNG checks.

```sh
mkdir -p .build/kitty-placeholder/small .build/kitty-placeholder/large
magick -size 320x160 xc:red PNG24:.build/kitty-placeholder/small/01-red.png
magick -size 320x160 xc:blue PNG24:.build/kitty-placeholder/small/02-blue.png
magick -size 900x1200 xc:red PNG24:.build/kitty-placeholder/large/preview.png
export LUA_PATH='src/?.lua;src/?/init.lua;;'
export KIWI_HOST=gtk KIWI_GTK_PRESENTER=wgpu KIWI_FRAMEBUFFER_MINIMUM_DOMINANT_PIXELS=4000
KIWI_MAX_SECONDS=6 ./script/kitty-framebuffer-smoke client yazi "$PWD/.build/kitty-placeholder/small/01-red.png"
KIWI_MAX_SECONDS=7 ./script/kitty-framebuffer-smoke client yazi "$PWD/.build/kitty-placeholder/large/preview.png"
```

For the lifecycle test, open `01-red.png` in Yazi, press `j` to select
`02-blue.png`, then press `q`. Use a 1,600 × 1,000 output for the large
preview check. For tmux, start `tmux -L kiwi-image-proof -f /dev/null new`
inside Kiwi, enable `tmux set -p allow-passthrough on` in that private pane,
then display an image as follows.

```sh
kitten icat --passthrough=tmux --transfer-mode=stream --stdin=no \
  --use-window-size=80,24,960,624 --place=24x8@4x3 \
  .build/kitty-placeholder/small/01-red.png
```

Switch to an empty tmux window, switch back, then clear the terminal with
`printf '\033[2J\033[H'`. Both the redraw and the clear operate on the
underlying placeholder cells. `ya env` in the private pane reports which
adapter stock Yazi selected. The machine-specific logs and captures are
local under `.build/kitty-placeholder/`.

## Relative placements

The Wayland WGPU relative-placement fixture moved a transparent parent
and checked that the red child moved, then disappeared when the parent
was deleted. The GPU samples reached 8,424 red pixels in each position
and zero after deletion. The Lua regressions exercise a child in
scrollback with an offscreen parent, a virtual parent, source clipping,
subtree deletion, bounded depth, and rejected cyclic or missing parents.

```sh
./script/kitty-framebuffer-smoke relative
```

## Yazi through tmux

In an isolated Sway/GTK/WGPU session with tmux 3.8 and pane-local
passthrough, stock Yazi 26.9.1 again selected Chafa. A source build with
the optional probe patch selected `Kgp` while retaining the terminal
identity `Kiwi(0.1.0)`. Compositor screenshots counted 62,500 red pixels
on the first preview and 62,500 blue pixels after pressing `j`. The
previous colour count fell to zero and `q` exited cleanly.
[Patch and reproduction](../../integrations/yazi/README.md)
