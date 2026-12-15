-- Escape sequences that popular applications send and Kiwi does not yet
-- understand, with the reason each one is tolerated. A popular-application case
-- fails on any unknown sequence that is not listed here.
--
-- Keys are application case names, or "*" for every case. Each value maps the
-- sequence name that interactive.lua reports (for example "CSI ?1034h") to a
-- reason. Remove an entry when Kiwi implements the sequence.
return {
  ["*"] = {},
  ["popular-nvim-modern"] = {
    -- Neovim 0.13 asks once whether the terminal supports kitty's multiple
    -- cursors (CSI > SP q, runtime/lua/vim/_core/mcursor.lua) and carries on
    -- without a reply. Kiwi has no multiple cursors.
    ["CSI > q"] = "Neovim 0.13's multiple-cursor support query; Kiwi has no multiple cursors and stays silent",
  },
  ["popular-yazi"] = {
    -- kitty's clipboard paste-events mode (https://sw.kovidgoyal.net/kitty/clipboard/).
    -- Not a Kiwi gap: the macOS and GTK hosts support it. This harness runs a
    -- terminal with no clipboard attached, so DECRQM answers CSI ?5522;0$y and
    -- yazi keeps to bracketed paste here.
    ["CSI ?5522h"] = "harness terminal has no clipboard; Kiwi's macOS and GTK hosts support paste-events mode",
    ["CSI ?5522l"] = "harness terminal has no clipboard; Kiwi's macOS and GTK hosts support paste-events mode",
    -- kitty's drag-and-drop protocol (https://sw.kovidgoyal.net/kitty/dnd-protocol/):
    -- yazi offers drags and accepts text/uri-list drops. Kiwi's macOS windows
    -- deliver drops to programs (kiwi.terminal.kitty_dnd); this harness has no
    -- window, and the GTK host and drags started by programs are not done yet.
    ["OSC 72"] = "harness terminal has no window; macOS windows support drops, not drags started by programs",
  },
}
