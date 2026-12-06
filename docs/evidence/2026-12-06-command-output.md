# Command-output search and filtering

The live fixture ran GTK 4.24.2 and WGPU/Vulkan on a ThinkPad E14 with an
Intel Core i7-1355U and Iris Xe graphics. Hyprland reported only the internal
1920×1200 display at 60 Hz. The fixture ran on workspace 5 of an isolated Sway
Wayland session, with a 1600×1000 virtual output resized to 1280×800.

The test sends keyboard input to integrated Bash and uses compositor
screenshots to verify that the pager opens the right command. An 840-line log
contains four occurrences on three lines, including two on the same line. The
test checks forward and backward navigation and wraparound, the pinned header
after scrolling and resizing, the no-match view, and return to the shell.
The Wayland clipboard must return the exact complete log with filtering active.
The command-tools smoke also checks the rendered pager on GTK/Wayland and
GTK/X11. The macOS accessibility contract was skipped on Linux.

One `make bench-command-tools` sample searched a 224,015-byte block in 15.3 ms
and advanced the match, toggled filtering, and updated the viewport in 6.5 ms.
These samples end at the in-memory viewport and exclude GPU presentation and
display latency.

```sh
make gtk-host native terminfo
./script/gtk-command-output-e2e
KIWI_HOST=gtk make command-tools-smoke
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check gtk-host-check gtk-gl-renderer-check
make bench-command-tools
```

## Native GTK toolbar

The GTK/WGPU pager now keeps the command header and search controls in a
GTK popover above the Vulkan surface. The log still uses the existing text
renderer and bounded output snapshot. The pane stays attached to its shell
while the toolbar and log are open.

The Wayland workflow also checks Ctrl+A and replacement in the GTK entry,
query focus after opening the pager, and the pinned controls after resize.
A separate live split check verified the toolbar stayed within the active
right pane and both shells remained usable. An isolated X11 session with
Openbox and Xvfb exercised Find, filtering and return to the live shell.
Xvfb emitted EGL/DRI3 and GDK frame-timing warnings. The Wayland and X11
checks used virtual displays because the external monitor was disconnected.

## Native scrollback Find

GTK/WGPU shares the native popover between the scrollback Find bar and the
command-output pager. Scrollback Find still uses the terminal's bounded
literal and regex search, and the renderer still highlights the matching
cells. GTK provides the entry, regex toggle, navigation and close controls.

The private Wayland workflow checks clipboard paste into Find, matches in an
840-line Bash log, keyboard navigation after submitting the query, and return
to Bash before exercising the command-output pager. The isolated X11 check
opens Find, submits a regex, dismisses it, and opens the pager in the same
window. No physical-display measurements were taken.

## Native Compose, Command Blocks and Result Table

The GTK/WGPU host now presents Compose Command in a GTK text editor and
Command Blocks and Result Table in GTK column views. The shell controller
still validates the foreground prompt and bracketed paste before sending a
draft. The block browser opens the pager using the selected region ID.
Result Table keeps stable source row IDs while GTK filters and sorts the
list, so clipboard actions read the original field or row.

The private Wayland workflow proves that Insert leaves a multiline draft
unexecuted until Enter, Run submits it, and Escape discards the draft. It
opens a streaming table before its final rows arrive, sorts and filters the
rows, compares exact field and TSV clipboard bytes, and opens an older block
from the GTK browser. The isolated X11 check exercises a click on **Run**,
block activation, and the native result table in the same session.

## Native URL badges, scrollbar, dividers and zoom

The Wayland workflow also submits three Bash commands in one Compose draft
and verifies that their output remains in one block. It exercises Ctrl+Shift+U
and checks the exact copied URL. The PTY tests independently verify the
multiline Bash block count and output bytes. The Wayland fixture compares
`stty size` before and after keyboard zoom, then checks that a newly opened
split reports its final grid as soon as Bash starts.

Pointer checks used the same laptop and isolated desktops. The Wayland check
clicked a native badge and verified the exact destination copied with
Ctrl+Shift+C. Dragging a native scrollbar thumb switched between the first
and last visible ranges of a 400-line fixture. On a private Xvfb/Openbox
display, Ctrl+Plus and Ctrl+wheel up each changed the first Bash grid from
28×98 to 27×98. Ctrl+Minus and Ctrl+wheel down restored 28×98. Dragging the
vertical divider changed the right split from 28×48 to 28×34. Measurements
are PTY rows by columns. The external output and macOS were unavailable.
The GTK Wayland IME smoke failed before preedit. System libpinyin reported
the same Lua error as the [earlier laptop run](2026-11-21-laptop/ime-initial-failure.log).

To repeat the pointer checks, launch `make gtk-run` in a private GTK desktop.
Print two URLs, press Ctrl+Shift+U, click the second badge, and copy its
destination with Ctrl+Shift+C. Run `seq -w 400`, then drag the scrollbar thumb
from the bottom to the top and use Ctrl+Shift+End to return to live output.
Run `stty size` before and after Ctrl+wheel up and down. Open a split with
Ctrl+Shift+Enter, drag its divider, and run `stty size` again in the right pane.

### Wayland wheel and GTK shortcut follow-up

The physical desktop run exited when a wheel event supplied non-finite
coordinates to the pane hit test. GTK now falls back to the pointer's last
known position in the terminal widget. A private Sway run with a single
virtual wheel device scrolled retained Bash output up and back down.
Ctrl+wheel increased the font size and changed the PTY grid from 40×144 to
38×144. Ctrl+0 restored the original grid. With two splits open, the wheel
moved the history in the pane under the pointer. A separate test that recreated
the virtual pointer between scroll gestures hit a GTK segmentation fault.
Physical pointer hotplug remains unverified.

The GTK defaults now use Ctrl+Alt+U for Open URL Hints and Ctrl+Alt+Y for
Copy URL Hints. The private Wayland command-output workflow checks the new
open shortcut and the exact URL copied from it. On the laptop desktop,
Fcitx already uses Ctrl+Shift+U for Unicode input.

### Clipboard feedback and workspace template

On a private Wayland workspace 5, the GTK/WGPU test observed both copy and
paste confirmations in compositor screenshots. It also checked the copied
bytes, automatic dismissal and disabling the confirmation through live
configuration reload. The template workflow reviewed and saved two tabs,
including a split, with distinct working directories. It rejected a
duplicate filename without changing the file. The test moves focus to Save
Template and checks that Ctrl+A still selects the path. A successful save
closes the review, and the saved file reopens all three shells in their
reviewed directories with the selected tab active.

```sh
make gtk-host native terminfo
./script/gtk-command-output-e2e --workspace-template
```

### Native GTK workspace tab bar

The Linux GTK/WGPU bar uses the workspace's existing tab and pane IDs. On
private Sway 1.12 Wayland and Xvfb/Openbox X11 sessions, the pointer selected
tabs, reordered them, and opened and closed tabs with the bar's buttons.
The control CLI confirmed the shell PIDs survived a reorder. Closing an
inactive tab kept the selected shell in focus. The bar rendered on each
edge, and moving between horizontal and vertical placement updated the
Bash PTY grid on Wayland. Compositor screenshots showed intermediate
positions during both the opening and closing animations. The laptop,
GTK version and display availability were the same as above. macOS
retains its AppKit tab groups.

To repeat the live check in a test desktop, run the following from Kiwi's
checkout.

```sh
make check gtk-host-check gtk-gl-renderer-check
kiwi_tabs_config=$(mktemp)
printf 'tab-bar-position = top\n' > "$kiwi_tabs_config"
make gtk-run ARGS="--config $kiwi_tabs_config --no-restore-layout --control tabs-demo"
luajit src/kiwi/app/main.lua ctl tabs-demo list
```

Run the control query in a second terminal while Kiwi is open. Open two
new tabs with **+**, run `echo first` or another unique command in each,
and click each label to return to its shell. Drag a tab past another
and compare the new tab order and original PIDs with the control CLI.
Click an inactive tab's **×**. Set the edge to `left`, `right`, and
`bottom`, press **F6** after each edit, and use `stty size` to check the PTY
grid. With a left or right bar, drag a tab above or below another one.

### Workspace history and configuration imports

The private Wayland workflow edited only an imported file and verified
that the live Bash grid changed. An invalid edit kept the old grid and
the same shell PID. A valid replacement recovered without a restart.
The test then closed Kiwi, checked the snapshot's file mode, relaunched
with a new Bash process, scrolled to restored output, and opened a
completed block with its original exit status. Turning off both settings
removed the stored text on the next save.

```sh
make gtk-host native terminfo
./script/gtk-command-output-e2e --workspace-history
```

### Live tab dragging

On a private Sway Wayland desktop, compositor pixels confirmed that the
label and close button share their hover background. The bar showed the
pending order with the pointer held down, while the control API still
reported the original order. Releasing an interior tab moved the entire
Shift-click range and preserved all shell PIDs.

The live window transfer moved a tab containing two splits into a second
window, then tore it out into a third. The control API confirmed both pane
IDs and PIDs survived. A separate Xvfb/Openbox run exercised single-tab
reordering and checked all four bar edges.

To reproduce, start one Kiwi instance with `--control tabs-demo`, open
two windows with at least two tabs each, and split a pane in one tab.
Use `kiwi ctl tabs-demo list` before and after dragging that tab to the
other window, then drag it from the bar into its own terminal area to make a new
window. Compare pane IDs and PIDs, and check the split in the new window.
On Wayland, a drop on bare desktop is allowed to cancel because GDK can
report the same result when the user presses Escape.
