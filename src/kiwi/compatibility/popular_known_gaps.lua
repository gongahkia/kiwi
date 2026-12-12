-- Escape sequences that popular applications send and Kiwi does not yet
-- understand, with the reason each one is tolerated. A popular-application case
-- fails on any unknown sequence that is not listed here.
--
-- Keys are application case names, or "*" for every case. Each value maps the
-- sequence name that interactive.lua reports (for example "CSI ?1034h") to a
-- reason. Remove an entry when Kiwi implements the sequence.
return {
  ["*"] = {},
  ["popular-yazi"] = {
    -- kitty's clipboard paste-events mode (https://sw.kovidgoyal.net/kitty/clipboard/).
    -- Not a Kiwi gap: the macOS and GTK hosts support it. This harness runs a
    -- terminal with no clipboard attached, so DECRQM answers CSI ?5522;0$y and
    -- yazi keeps to bracketed paste here.
    ["CSI ?5522h"] = "harness terminal has no clipboard; Kiwi's macOS and GTK hosts support paste-events mode",
    ["CSI ?5522l"] = "harness terminal has no clipboard; Kiwi's macOS and GTK hosts support paste-events mode",
    -- kitty's drag-and-drop protocol (https://sw.kovidgoyal.net/kitty/dnd-protocol/):
    -- yazi offers drags and accepts text/uri-list drops. Kiwi does not forward
    -- drag-and-drop to programs, so dragging files into yazi does nothing.
    ["OSC 72"] = "kitty drag-and-drop protocol is not implemented",
  },
}
