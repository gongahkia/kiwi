-- Settings that hold one value for the whole app and are read deep inside it. The fields are the settings'
-- names with underscores; `apply` copies them from a configuration, at the start and after every reload.
local Tuning = {}

-- Settings that are numbers: key, default, least and most.
Tuning.numbers = {
  { "cursor-blink-interval", 0.5, 0.1, 2 }, -- seconds on, and as many off
  { "mouse-scroll-multiplier", 1, 0.1, 10 },
  { "peek-delay", 0.25, 0, 2 }, -- seconds
  { "pin-delay", 0.3, 0.1, 10 },
  { "key-sequence-timeout", 1, 0.2, 5 },
}
Tuning.integers = {
  { "inbox-after", 10, 1, 3600 }, { "inbox-width", 272, 220, 480 },
  { "menu-bar-after", 2, 1, 3600 },
  { "keep-awake-quiet-minutes", 10, 1, 120 },
  { "undo-close-count", 8, 1, 32 },
  { "rewind-pause", 3, 0, 3600 }, -- seconds; 0 keeps pauses whole
  { "search-all-length", 20, 5, 100 },
}
Tuning.words = { ["command-map-show"] = { "all", "failed" } }
Tuning.lists = { ["peek-show"] = { "files", "images", "colors", "commits" }, ["inbox-show"] = { "waiting", "working", "settled" } }

-- What ends the word that a double click selects. "paths" keeps paths, links and flags whole.
local separators = { paths = "\"'`|:;,()[]{}<>$", words = "!\"#$%&'()*+,-./:;<=>?@[\\]^`{|}~" }

-- The codepoints for a value of word-separators, or nil when it is none.
function Tuning.word_breaks(value)
  local text = separators[value]
  if not text then
    if value:find("[%w%c]") or #value > 256 then return nil end
    text = value
  end
  local breaks = { [0x20] = true, [0x09] = true, [0xa0] = true, [0x3000] = true }
  for character in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local first = character:byte()
    local codepoint = first < 0x80 and first or first < 0xe0 and first - 0xc0 or first < 0xf0 and first - 0xe0 or first - 0xf0
    for index = 2, #character do codepoint = codepoint * 64 + character:byte(index) - 0x80 end
    breaks[codepoint] = true
  end
  breaks.links = value ~= "words" -- the colon of https:// does not end a word
  return breaks
end

local function field(key) return (key:gsub("-", "_")) end

-- Puts the defaults into a configuration.
function Tuning.defaults(configuration)
  for _, kind in ipairs({ Tuning.numbers, Tuning.integers }) do for _, one in ipairs(kind) do configuration[field(one[1])] = one[2] end end
  for key, words in pairs(Tuning.words) do configuration[field(key)] = words[1] end
  for key, names in pairs(Tuning.lists) do
    local all = {}
    for _, name in ipairs(names) do all[name] = true end
    configuration[field(key)] = all
  end
  configuration.word_separators = "paths"
  return configuration
end

local known = Tuning.defaults({})
function Tuning.apply(configuration)
  for name in pairs(known) do if configuration[name] ~= nil then Tuning[name] = configuration[name] end end
  Tuning.breaks = Tuning.word_breaks(Tuning.word_separators)
end
Tuning.apply(known)

return Tuning
