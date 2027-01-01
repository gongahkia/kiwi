# Inbox sidebar and search, 2027-01-01

## How it is built

- `src/kiwi/app/inbox.lua` decides what is listed, `native/inbox.swift` draws it. AppKit gets
  a new list only when something changed; ages are counted natively and wake Kiwi's
  process only when the shown text changes.
- Docked, the sidebar is added to the left inset that `dimensions` in
  `host_controller.lua` returns, so every program is told its new width. Opened only for a
  search it lies over the terminal, and nothing is resized.
- `native/history_text.c` turns compact history rows into text; `search_all.lua` looks through
  one pane after another between frames.

## Results

- 500,000 lines in ten panes: 0.13 s in all, the longest pause 16 ms (headless, this Mac,
  one run of `needle`, `zzz` and `needle` again).
- The native text of rows equals the Lua text for 40 random terminals with wide and joined
  characters, links, erased cells and resizes.
- Drawn without a window in light and dark and looked at.
- `make agents-check`, in a window: passes, three times in a row. It found that Search All Tabs did
  not search at all: the sidebar removed the search field's observer with its own; fixed.
- Pasting into the search field is not checked: AppKit's field reads the user's own clipboard.
- Not checked: VoiceOver, input methods in the search and reply fields, several displays.
