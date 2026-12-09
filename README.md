[![Linux CI](https://github.com/gongahkia/kiwi/actions/workflows/ci.yml/badge.svg)](https://github.com/gongahkia/kiwi/actions/workflows/ci.yml)
[![macOS](https://github.com/gongahkia/kiwi/actions/workflows/macos.yml/badge.svg)](https://github.com/gongahkia/kiwi/actions/workflows/macos.yml)

# `Kiwi`

<div align="center">
  <img src="./asset/logo/kiwi.png" width="25%" alt="Kiwi logo: a fresh green kiwi fruit cut in half">
  <p><strong>A fast, native-feeling terminal for Linux and macOS, built in LuaJIT on WebGPU.</strong></p>
</div>

## Rationale

[`Ghostty`](https://github.com/ghostty-org/ghostty) is loved for a [reason](https://github.com/mitchellh).

[Mitchell Hashimoto](https://mitchellh.com/ghostty) set out to show that a terminal emulator doesn't have to choose between being fast, being feature-rich and feeling like it belongs on your computer. Ghostty gets there by pairing a shared core with genuinely native application chrome on each platform.

In a bid to *(attempt to)* learn how a modern terminal is put together, I tried to build `Kiwi` on the same premise, with a different set of parts:

- A terminal engine written in [LuaJIT](https://luajit.org).
- Text shaped by [HarfBuzz](https://harfbuzz.github.io) and rasterised by [FreeType](https://freetype.org).
- Every frame drawn by [wgpu-native](https://github.com/gfx-rs/wgpu-native), on Vulkan on Linux and Metal on macOS.

Around that core, each platform gets the windows, menus and conventions its users already know.

Kiwi is experimental. It does not claim full xterm or Ghostty parity, and Windows is not supported. The gaps are written down rather than hidden: see the [compatibility ledger](docs/DAILY_DRIVER_COMPATIBILITY.md) and the [parity assessment](docs/PRODUCT_PARITY.md).

## What it does

| Feature | What you get |
| --- | --- |
| 🪟 **Tabs, splits and windows** | Split panes, tabs and multiple windows. On macOS, tabs are native AppKit tabs. |
| 🔎 **Find anything** | Search scrollback by text or regular expression, navigate with vi keys, and pick URLs from keyboard hints. |
| 🐚 **Shell-aware** | Kiwi integrates with Bash, Zsh, fish and Nushell automatically. You can jump between commands, copy a command's output, and open results as a sortable table. |
| 🖼️ **Inline images** | PNG, GIF and APNG through the Kitty graphics protocol. This works with `kitten icat` and Chafa, and with Yazi previews on Linux. |
| 🍎 **At home on macOS** | Standard menus, ⌘ shortcuts, a right-click menu, file drag-and-drop, and notifications that take you back to their pane. Kiwi also asks before closing a running job. [Mac conventions](docs/MACOS.md#mac-conventions) |
| 🐧 **At home on Linux** | A GTK4 host with Wayland and X11 primary selection, and basic screen-reader support through AT-SPI. |
| 🎨 **Yours to tune** | Themes, fonts, transparency, custom shaders and launch profiles, all in one plain-text configuration file that reloads live. |
| 🔁 **Sessions that survive** | Named tmux sessions you can attach to by name, a Linux picker for reconnecting to local or SSH sessions, and saved workspace templates. |

## Video of `Kiwi` in action

<!-- Upload .build/demo-reel/kiwi-demo.mp4 (made by script/demo-reel) to GitHub, then
     replace the src below with its user-attachments link and remove this comment's
     fences so the player shows:
<div align="center">
  <video width="85%" src="https://github.com/user-attachments/assets/REPLACE-ME" controls muted playsinline preload="metadata"></video>
</div>
-->

## Using Kiwi

### macOS

```sh
brew install luajit glfw freetype harfbuzz fontconfig giflib libpng pkgconf ncurses
make bootstrap
make run
```

`./script/build_and_run.sh` builds a project-local `Kiwi.app` and opens it. See [macOS support](docs/MACOS.md).

### Linux (Fedora 43, x86_64)

```sh
sudo dnf install luajit gcc make curl unzip pkgconf-pkg-config ncurses \
  glib2-devel glfw-devel gtk4-devel libadwaita-devel libepoxy-devel freetype-devel harfbuzz-devel \
  giflib libpng-devel mesa-vulkan-drivers vulkan-loader-devel vulkan-tools fontconfig google-noto-sans-mono-fonts
make bootstrap
make run
```

Kiwi needs GLFW 3.4 or newer. For Ubuntu 24.04 and other distributions with an older GLFW, see [Linux prerequisites](docs/REFERENCE.md#linux-prerequisites).

### Everyday use

```sh
make run ARGS="--working-directory $HOME/project"     # start in a folder
make run ARGS='--session project'                      # attach to (or create) a tmux session
make run ARGS='--theme dracula --font-size 18'         # try a theme for this launch
make run ARGS='-- /bin/zsh -l'                         # run a specific program
```

| Action | macOS | Linux |
| --- | --- | --- |
| New tab | ⌘T | Ctrl+Shift+T |
| Split right / split down | ⌘D / ⇧⌘D | Ctrl+Shift+Enter / Ctrl+Shift+J |
| Find | ⌘F | Ctrl+Shift+F |
| Command palette | ⇧⌘P | Ctrl+Shift+P |
| Open settings | ⌘, | Command palette → Open Configuration |

The full shortcut table, every configuration key and how they interact are in the [user guide](docs/USER_GUIDE.md).

## For the curious

- **How it works:** the [architecture](docs/ARCHITECTURE.md) and the [native host design](docs/NATIVE_HOSTS.md). Decisions are recorded in the [architecture decision records](docs/adr).
- **What it supports:** the escape-sequence [conformance matrix](docs/CONFORMANCE.md), the [text and Unicode contract](docs/TEXT.md) and the [Kitty graphics notes](docs/KITTY_GRAPHICS.md).
- **How it's checked:** the [test guide](docs/TESTING.md), [benchmarks](docs/BENCHMARKS.md) and the dated [evidence records](docs/evidence).
- **Everything else:** the [technical reference](docs/REFERENCE.md), with every `make` target, the release process and the deliberate limits, plus the [roadmap](docs/ROADMAP.md).

## Reference

`Kiwi` exists because of [Ghostty](https://ghostty.org) and [Mitchell Hashimoto](https://github.com/mitchellh).

- His [Ghostty devlog](https://mitchellh.com/ghostty) and [notes on Ghostty's Zig patterns](https://mitchellh.com/writing/ghostty-and-useful-zig-patterns) showed what careful terminal engineering looks like.
- Ghostty's approach of a shared core with platform-native application chrome is the direction Kiwi's [native hosts](docs/NATIVE_HOSTS.md) are working towards.

Any rough edges in Kiwi are entirely its own.

The logo is a [photo by Kostiantyn Vierkieiev](https://unsplash.com/photos/a-kiwi-cut-in-half-on-a-white-surface-Zaj2mlKhtmA) on [Unsplash](https://unsplash.com), used under the [Unsplash License](https://unsplash.com/license).

Kiwi also stands on [LuaJIT](https://luajit.org), [GLFW](https://www.glfw.org), [wgpu-native](https://github.com/gfx-rs/wgpu-native), [HarfBuzz](https://harfbuzz.github.io), [FreeType](https://freetype.org) and [JetBrains Mono](https://www.jetbrains.com/lp/mono/).
