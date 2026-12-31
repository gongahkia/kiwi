# Click to move the cursor, and copying with formatting (2026-12-31)

Two features Ghostty has and Kiwi lacked.

## Click to move

- Shells have no "move the cursor to here" request, so Kiwi counts the
  characters between the cursor and the click and sends that many arrow keys.
  A shell that adds `click_events=1` to its OSC 133 prompt mark (fish 4) gets
  the click as an SGR mouse press instead.
- Most shells do not mark where their prompt ends. Kiwi remembers where the
  cursor was at the first key after the prompt, and never sends the cursor left
  of that. Text typed before the prompt appeared makes that place wrong; the
  cost is a few extra Left keys.
- Moving right stops at faint or bright-black text, which is how zsh and fish
  show a suggestion: a Right key there would accept it. A command that is
  really coloured that way, such as a highlighted comment, stops it too.

## Formatted copy

The pasteboard gets HTML next to the plain text. `javascript:` and `file:`
links are dropped. Rich text (RTF) is not written; apps that read only RTF get
plain text.

## Checks

- Unit tests: arrow counts, wide characters, wrapped lines, suggestions,
  resizing, the escaping and trimming of HTML, and which links survive.
- Real zsh, fish 4.10 and Nushell on this Mac: click between two typed words,
  then type there. macOS's Bash 3.2 is skipped by that test.
- `make cocoa-input-e2e` covers both in a live window. It passed on this Mac at `00078984`, all 26 steps.

## Not verified

Pasting into real apps such as Pages, Mail or Google Docs.
