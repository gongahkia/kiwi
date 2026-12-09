-- Escape sequences that popular applications send and Kiwi does not yet
-- understand, with the reason each one is tolerated. A popular-application case
-- fails on any unknown sequence that is not listed here.
--
-- Keys are application case names, or "*" for every case. Each value maps the
-- sequence name that interactive.lua reports (for example "CSI ?1034h") to a
-- reason. Remove an entry when Kiwi implements the sequence.
return {
  ["*"] = {},
}
