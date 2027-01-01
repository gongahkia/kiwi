-- How a character joins its neighbours, looked up once per character and width policy.
local KittyPlaceholders = require("kiwi.terminal.kitty_placeholders")
local Properties = require("kiwi.unicode.properties")
local Width = require("kiwi.terminal.width")

-- The numbers are those of native/flood.c.
local Class = { narrow = 1, wide = 2, refused = 3, extends = 4, extends_open = 5, starts_open = 6 }

-- 1 or 2 columns for a character that never joins the one before it, or how it joins.
function Class.of(codepoint, policy)
  local gcb, kinds = Properties.gcb(codepoint), Properties.grapheme_break
  if codepoint < 0xa0 or codepoint == KittyPlaceholders.codepoint then return Class.refused end
  if gcb == kinds.extend then return Properties.incb(codepoint) == Properties.indic_conjunct_break.linker and Class.extends_open or Class.extends end
  if gcb == kinds.spacing_mark then return Class.extends end
  if gcb == kinds.zwj or gcb == kinds.v or gcb == kinds.t then return Class.extends_open end
  if gcb == kinds.l or gcb == kinds.regional_indicator then return Class.starts_open end
  if gcb ~= kinds.other and gcb ~= kinds.lv and gcb ~= kinds.lvt then return Class.refused end
  local width = Width.columns({ codepoint }, policy)
  return (width == 1 or width == 2) and width or Class.refused
end

local tables = {}

-- A table of classes that fills itself, shared by every pane with this policy.
function Class.table(policy)
  local name = policy.ambiguous_width * 2 + policy.private_use_width
  local classes = tables[name]
  if not classes then
    policy = { ambiguous_width = policy.ambiguous_width, private_use_width = policy.private_use_width }
    classes = setmetatable({}, { __index = function(self, codepoint)
      local class = Class.of(codepoint, policy)
      self[codepoint] = class
      return class
    end })
    tables[name] = classes
  end
  return classes
end

return Class
