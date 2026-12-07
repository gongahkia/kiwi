# Configurable regex hints

Regex Hints reuses the Find matcher, the existing hint badges and label
selection, and the host clipboard and open actions. The scanner processes
logical lines intersecting the viewport, budgets work across configured
rules, clips badges to the viewport, and gives earlier rules precedence
over overlapping matches. Ordinary URL Hints keeps its own discovery
and OSC 8 behavior.

The private Sway Wayland workflow on the ThinkPad E14 exercised the GTK
palette and a configured shortcut. It selected an issue ID and checked
the exact clipboard bytes. It then selected a relative file path, checked
that selection alone had no effect, and pressed Enter. An isolated
desktop file handler received the absolute path resolved against the
pane's OSC 7 directory. The test also reloaded replacement rules and
checked the resulting hint count. The external monitor was unavailable.

```sh
make check gtk-host-check
./script/gtk-command-output-e2e --regex-hints
```

Deterministic tests cover soft wraps, Unicode cell mapping, overlapping
rules, zero-width matches, stale output, configuration errors, and local
path dispatch. Cocoa accessibility was skipped on Linux.
