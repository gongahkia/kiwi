# Program status alerts, 2026-12-30

OSC 7501 program status now reaches the user outside the window: a Dock badge
(on by default), and a notification and a sound (both off by default). The
settings are in the [user guide](../USER_GUIDE.md).

## Choices

- Notifications default to `never` because turning them on makes macOS ask for
  permission. The notification title is always Kiwi's; only the body holds
  text from the program, on one line of at most 1,024 bytes.
- Only a change alerts. A repeated report does not, unless the last result has
  been looked at. A finished task is quiet while others in the pane run.
- The badge counts panes, not records, across every window.

## Checked

Host: Apple Silicon, macOS 26.5.2.

- Unit tests for the policies, the alert text and what counts as news.
- `make cocoa-workspace-e2e`: a result in a background tab alerts once with one
  sound and the text `probe finished`, and AppKit's Dock badge reads `1`. The
  badge clears when the tab is seen. Work reported in the focused pane sends
  nothing. The check records notifications and sounds instead of sending them.

## Not verified

- A real notification banner, its permission prompt, and the sound by ear.
  They use the same calls as OSC 9 notifications and the bell.
- The badge as drawn on the Dock; the check reads its label from AppKit.
- A real coding agent sending these reports.
