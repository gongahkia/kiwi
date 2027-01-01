# Notch panel and Settings window, 2027-01-01

- Unit tests cover what is shown, when the panel opens by itself, which pane is left out,
  every control against the settings parser, and saving: one line changes or goes, a link and
  the permissions stay, a file with a mistake is left alone, and a read-only one is reported.
- All stages were drawn to images, with and without a notch, and looked at. So was the
  Settings pages, dark and light; the sidebar's glass cannot be drawn without a window.
- A question is shown whole beside its buttons. One of more than 1,200 bytes gets no buttons.
- `make agents-check`, in a window on a Mac with a notch: passes, three times in a row. It found that
  the panel timed commands with the time since the Mac started, so one that had just begun counted as
  hours old; fixed. The pointer and the click are sent by the check, not by a hand.
- **Not verified:** full-screen apps, several displays, recording a shortcut, dragging a slider and
  the window on first launch.
- The menu bar item used to shorten a long question above its choices. Its submenu now shows the
  question and the choices whole, or offers no answers above 1,200 bytes. Not seen in a real menu yet.
