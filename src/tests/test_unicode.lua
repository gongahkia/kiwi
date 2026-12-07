local Assert = require("tests.assert")
local Grapheme = require("kiwi.unicode.grapheme")
local Properties = require("kiwi.unicode.properties")

local function grapheme_cases()
  local cases = {}
  for line in io.lines("unicode/17.0.0/auxiliary/GraphemeBreakTest.txt") do
    local body = line:match("^%s*(.-)%s*#") or line
    if body:find("÷", 1, true) then
      local codepoints, expected = {}, {}
      local boundary
      for token in body:gmatch("%S+") do
        if token == "÷" then
          boundary = true
        elseif token == "×" then
          boundary = false
        else
          codepoints[#codepoints + 1] = assert(tonumber(token, 16), "invalid GraphemeBreakTest codepoint")
          expected[#codepoints] = boundary
          boundary = nil
        end
      end
      expected[#codepoints + 1] = true
      cases[#cases + 1] = { codepoints = codepoints, expected = expected }
    end
  end
  return cases
end

return {
  unicode_data_is_pinned_to_17_0 = function()
    Assert.equal(Properties.version, "17.0.0")
    Assert.equal(Properties.gcb(0x0301), Properties.grapheme_break.extend)
    Assert.truthy(Properties.has("extended_pictographic", 0x1f469))
    Assert.equal(Properties.east_asian_width_of(0x4e2d), Properties.east_asian_width.wide)
  end,
  unicode_property_page_boundaries_preserve_values_and_default_gaps = function()
    local generated = require("kiwi.unicode.generated")
    local function check(ranges, stride, lookup, default)
      local offset = 1
      for page = 0, 0x1100 do
        for _, codepoint in ipairs({ page * 256 - 1, page * 256 }) do
          while ranges[offset + 1] and ranges[offset + 1] < codepoint do offset = offset + stride end
          local expected = default
          if ranges[offset] and ranges[offset] <= codepoint then
            if stride == 2 then expected = true else expected = ranges[offset + 2] end
          end
          Assert.equal(lookup(codepoint), expected)
        end
      end
    end
    check(generated.grapheme_break, 3, Properties.gcb, 0)
    check(generated.indic_conjunct_break, 3, Properties.incb, 0)
    check(generated.east_asian_width, 3, Properties.east_asian_width_of, 0)
    check(generated.extended_pictographic, 2,
      function(codepoint) return Properties.has("extended_pictographic", codepoint) end, false)
  end,
  unicode_extended_grapheme_conforms_to_the_pinned_official_corpus = function()
    local cases = grapheme_cases()
    Assert.equal(#cases, 766)
    for case_index, case in ipairs(cases) do
      local actual = Grapheme.boundaries(case.codepoints)
      for index = 1, #case.expected do
        Assert.equal(actual[index], case.expected[index], "GraphemeBreakTest case " .. case_index .. " boundary " .. index)
      end
    end
  end,
}
