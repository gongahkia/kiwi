# Yazi previews inside tmux

Stock Yazi 26.9.1 selects Chafa inside tmux when the outer terminal's
name is unknown to its adapter table, even if the basic Kitty probe
succeeds. This optional patch gives Yazi an independent probe for Kitty
Unicode placeholders. The modern graphics driver is selected for an
unknown terminal after both the ordinary graphics probe and the
placeholder-specific reply succeed. Known terminal adapters continue to
use their existing detection.

Build into a separate checkout and keep the installed Yazi available:

```sh
patch_file="$PWD/integrations/yazi/26.9.1-graphics-placeholder-probe.patch"
git clone --depth 1 --branch v26.9.1 https://github.com/sxyazi/yazi.git .build/yazi-probe
git -C .build/yazi-probe apply "$patch_file"
CARGO_PROFILE_DEV_DEBUG=0 cargo build --locked --manifest-path .build/yazi-probe/Cargo.toml
```

Use Kiwi's terminal with a separate tmux socket for validation:

```sh
yazi_bin="$PWD/.build/yazi-probe/target/debug"
tmux -L kiwi-yazi-probe -f /dev/null new-session -d -s preview -e "KIWI_YAZI_BIN=$yazi_bin"
tmux -L kiwi-yazi-probe set-option -p -t preview:0.0 allow-passthrough on
tmux -L kiwi-yazi-probe attach-session -t preview
```

Inside the test pane, run:

```sh
"$KIWI_YAZI_BIN/ya" env
"$KIWI_YAZI_BIN/yazi" /path/to/images
```

The report should show `kgp_unicode: true` and
`Drivers.matches: Kgp`. Open a folder with a red and a blue PNG. Press
`j` to move from the first to the second image, then `q` to leave Yazi.
Exit the test shell when finished. No terminal brand override is needed.

The patch targets upstream tag `v26.9.1`. The [upstream adapter source](
https://github.com/sxyazi/yazi/blob/v26.9.1/yazi-adapter/src/drivers/drivers.rs)
documents the behavior of an unmodified build.
