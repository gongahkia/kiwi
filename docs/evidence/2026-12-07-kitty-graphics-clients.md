# Kitty graphics with real Linux clients

Stock `kitten icat` 0.51.1 and Chafa 1.18.3 displayed inline images through
Kiwi's GTK/WGPU host. The first `icat` trial with default transfer detection
failed because the PTY reported zero pixel dimensions and Kiwi rejected the
probe's `S` field. The captured display stream also used unpadded Base64,
128 KiB chunks, and pixel offsets. Chafa sent an empty first chunk and, at
the X11 cell size, 601 packets for a 360 × 212 RGBA image. Kiwi now accepts
both packet layouts while retaining the 1 MiB encoded transfer cap.
[Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/)

The workflows ran on a Core i7-1355U laptop with Linux 7.3.6 and GTK 4.24.2.
Wayland used a private headless Sway 1.12 compositor. X11 used Xvfb 21.1.26
under Openbox 3.6.1. At most one client window was open on each test display.
The external monitor was disconnected. The counts below are red-dominant
pixels read back from Kiwi's WGPU render target before display composition.

| Real client | Wayland | X11 |
| --- | ---: | ---: |
| `kitten icat` with default transfer detection | 51,200 | 51,200 |
| `kitten icat --place=30x10@1x1` | 50,940 | — |
| `chafa --format kitty --size 15x5` | 16,200 | 64,800 |

Placement differences reflect scaling to the available cell size and, in
the placed test, the requested cell rectangle. The default `icat` runs show
all 51,200 pixels of the 320 × 160 image. The Wayland PNG, GIF, and APNG
framebuffer fixtures also passed, including the red-to-blue animation changes.
The test suite passed 795 LuaJIT tests, 30 real PTY tests with Bash, Zsh, Fish,
and Nushell, and the GTK ABI check. Cocoa accessibility was skipped on Linux.

## Reproduction

Run the following from the checkout with Chafa, `kitten`, and ImageMagick
available. Set `GDK_BACKEND=wayland` or `GDK_BACKEND=x11` in a test desktop
session. For Xvfb and Openbox setup, see the
[X11 clipboard qualification](2026-12-07-gtk-paste-events.md).

```sh
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check
mkdir -p .build/kitty-client-run
magick -size 120x60 xc:red .build/kitty-client-run/red.png
python3 - <<'PY'
import random, struct, zlib
from pathlib import Path

width, height = 320, 160
colors = random.Random(5522)
rows = b''.join(b'\0' + bytes(channel for _ in range(width)
    for channel in (colors.randrange(190, 256), colors.randrange(48), colors.randrange(48)))
    for _ in range(height))

def chunk(kind, data):
    body = kind + data
    return struct.pack('>I', len(data)) + body + struct.pack('>I', zlib.crc32(body))

Path('.build/kitty-client-run/red-noise.png').write_bytes(b'\x89PNG\r\n\x1a\n'
    + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
    + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))
PY
export LUA_PATH='src/?.lua;src/?/init.lua;;'
export KIWI_HOST=gtk KIWI_GTK_PRESENTER=wgpu KIWI_FRAMEBUFFER_MINIMUM_DOMINANT_PIXELS=4000
./script/kitty-framebuffer-smoke client kitten icat --stdin=no .build/kitty-client-run/red-noise.png
./script/kitty-framebuffer-smoke client kitten icat --stdin=no --place=30x10@1x1 .build/kitty-client-run/red-noise.png
./script/kitty-framebuffer-smoke client chafa -f kitty -s 15x5 --animate off .build/kitty-client-run/red.png
make kitty-framebuffer-smoke
```

The client smoke waits for the initial window layout before sending image
data, as when invoking the client from an open shell. A primary column reflow
can still release existing image placements. The tests cover direct inline
images. Yazi's Unicode placeholders, tmux graphics, file and shared-memory
transfers, and Kitty's animation control protocol remain outside this run.
[Yazi image preview documentation](https://yazi-rs.github.io/docs/image-preview/)
