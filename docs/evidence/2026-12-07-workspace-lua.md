# Lua workspace lifecycle verification

WezTerm delivers window events through callbacks in its configuration and
exposes window and pane handles. Rex provides event callbacks inside its Lua
script runtime, with session context on each event. Kiwi uses the local
control socket and a bounded event cursor in the Lua client process. Its
tab activation event describes the selected tab in one window. Live tab moves
carry stable pane IDs across window-scoped tab IDs.
[WezTerm window events](https://wezterm.org/config/lua/window-events/index.html)
· [Rex Lua events](https://www.superlogical.com/rex/docs/automate/lua-events)

The private Sway workflow on Linux created and closed a tab through GTK
keyboard input and received the ordered events through Lua. It then opened
a second window, reordered and selected tabs, and moved a two-pane tab
through the GTK transfer path. Both child PIDs and pane IDs survived the
move. Closing a background tab and then a window emitted lifecycle events
with the expected IDs. Invalid targets left the event cursor and existing
workspace intact.

On Hyprland, the demo ran on workspace 5 of the ThinkPad's internal
display. A Lua script created a tab in the already-running window, and a
second script received the window-opened, tab-opened, and tab-activated
events in sequence. Cocoa accessibility was skipped on Linux.

```sh
make check gtk-host native terminfo
./script/gtk-command-output-e2e --workspace-lua
./script/gtk-command-output-e2e --profile-control
```
