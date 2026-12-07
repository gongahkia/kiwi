# AppKit command tools on Intel macOS

The workflows ran on a MacBookPro15,2 with macOS 15.8.3 (24H241), using the
Cocoa/WGPU terminal and a separate temporary home and configuration. The
driver opens the actual Kiwi application, sends process-local AppKit events
and button actions, and waits for PTY output, application state, and
filesystem results. It tests marked-text commit with AppKit's field editor.
The fixture uses a private pasteboard to avoid altering the desktop clipboard.

```sh
make cocoa-command-tools-e2e
make desktop-workflow-smoke scroll-framebuffer-smoke command-tools-smoke
make configuration-reload-smoke voiceover-validation
KIWI_REQUIRE_SHELLS=bash,zsh,fish,nu make check
```

| Workflow | Verified behavior |
| --- | --- |
| Compose Command | Two live Zsh panes. Native multiline entry, selection, paste and marked-text commit. Insert left both commands at the active prompt until Return. Run executed both lines. Escape discarded the draft. Native editing sent no PTY input before submission. |
| Command Blocks | An empty filter had no selection. The matching recorded block opened in Command Output and focus returned to the terminal after closing it. |
| Result Table | Rows streamed through a live PTY while the AppKit panel was open. Sorting and appending rows preserved the selected source record. Filter entry and keyboard navigation selected the expected Unicode row. Both the button and Edit menu copied its selected field. Command+Shift+C copied the exact TSV row. |
| Clipboard feedback | Terminal copy and paste showed feedback. Paste replaced the prior copy message, expiry hid it, and configuration reload could withdraw and disable it. The pasted command reached the active shell. |
| Workspace template | The AppKit preview showed both pane directories and startup choices. Relative and existing destinations were rejected. Saving to a new path preserved the split. A fresh Kiwi process reopened both pane directories and accepted shell commands in each. |

The full Cocoa desktop workflow exercised the composer and tables, Find, pane
movement and tab detach/reattach before reaching an existing resize wait.
The rendered window on this desktop did not match the requested dimensions.
A later full run timed out opening Find in a split. The focused Find and
Command Output workflow passed independently on the final revision.
The pixel-scroll framebuffer, inline command tools, configuration reload,
Cocoa menu dispatch and VoiceOver adapter checks also passed separately. Physical IME candidate selection
and manual VoiceOver reading remain separate accessibility checks. The full
`make check` passed 812 Lua tests and 31 PTY integration tests with Bash, Zsh,
Fish and Nushell required.

The dedicated target writes a pass or failure report, fixture process logs and
a payload-free event timeline to `.build/cocoa-command-tools-e2e/`. The macOS
CI jobs collect those files with their desktop evidence.
