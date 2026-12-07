# Named launch profile verification

The Linux GTK/WGPU workflow on a ThinkPad E14 ran against a private Sway
display. It launched a Bash profile by name from the CLI and a second
profile through the native command palette. A local SSH fixture recorded
the exact arguments and started a shell so the test could verify the
initial directory without connecting to an external machine. Display
capture checked both themes after switching tabs and checked that
reloading the base background affected an ordinary tab while preserving
explicit profile colors.

The workflow saved a workspace template through the GTK review dialog,
then reopened both profiles with their names, colors, and reviewed
directories. It also launched a hand-written version 1 template with a
directory override and checked that a missing profile failed before any
template command started. The existing template test still exercised
ordinary commands, split geometry, and overwrite protection.

The Hyprland demo opened on workspace 5 of the internal 1920×1200 display
at 1.5× scale. Separate live Bash and Fish processes started in the project
directory and `/tmp`. Compositor captures confirmed the Nord and Dracula
background colors while switching between them. No external monitor was
connected. Cocoa accessibility was skipped on Linux, and the Cocoa profile
workflow remains pending live verification.

```sh
make check gtk-host-check gtk-host native terminfo
./script/gtk-command-output-e2e --profiles
./script/gtk-command-output-e2e --workspace-template
```
