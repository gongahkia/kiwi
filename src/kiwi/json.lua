local Json = {}
local array_metatable = {}

function Json.array(value)
  return setmetatable(value, array_metatable)
end

local function escape(value)
  return (value:gsub("[\\\"\b\f\n\r\t]", {
    ["\\"] = "\\\\",
    ["\""] = "\\\"",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
  }):gsub("[%z\1-\31]", function(byte) return string.format("\\u%04x", byte:byte()) end))
end

function Json.encode(value)
  local kind = type(value)
  if kind == "nil" then
    return "null"
  end
  if kind == "boolean" then
    return value and "true" or "false"
  end
  if kind == "number" then
    assert(value == value and value ~= math.huge and value ~= -math.huge, "JSON cannot encode non-finite numbers")
    if value % 1 == 0 and math.abs(value) <= 9007199254740991 then return string.format("%.0f", value) end
    return string.format("%.9g", value)
  end
  if kind == "string" then
    return "\"" .. escape(value) .. "\""
  end
  if kind ~= "table" then
    error("JSON cannot encode " .. kind)
  end

  local array = #value > 0 or getmetatable(value) == array_metatable
  if array then
    local items = {}
    for index = 1, #value do
      items[index] = Json.encode(value[index])
    end
    return "[" .. table.concat(items, ",") .. "]"
  end

  local keys = {}
  for key in pairs(value) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  local items = {}
  for index, key in ipairs(keys) do
    items[index] = Json.encode(key) .. ":" .. Json.encode(value[key])
  end
  return "{" .. table.concat(items, ",") .. "}"
end

local function utf8(codepoint)
  if codepoint < 0x80 then return string.char(codepoint) end
  if codepoint < 0x800 then return string.char(0xc0 + math.floor(codepoint / 0x40), 0x80 + codepoint % 0x40) end
  if codepoint < 0x10000 then return string.char(0xe0 + math.floor(codepoint / 0x1000), 0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40) end
  return string.char(0xf0 + math.floor(codepoint / 0x40000), 0x80 + math.floor(codepoint / 0x1000) % 0x40, 0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40)
end

function Json.decode(text, reject_null)
  local index = 1
  local length = #text
  local function skip_space()
    while index <= length and text:sub(index, index):match("%s") do index = index + 1 end
  end
  local parse_value
  local function parse_string()
    assert(text:sub(index, index) == '"', "expected JSON string")
    index = index + 1
    local output = {}
    while index <= length do
      local byte = text:byte(index)
      if byte == 0x22 then
        index = index + 1
        return table.concat(output)
      end
      assert(byte >= 0x20, "JSON string contains a control byte")
      if byte ~= 0x5c then
        output[#output + 1] = string.char(byte)
        index = index + 1
      else
        index = index + 1
        local escape = text:sub(index, index)
        local simple = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
        if simple[escape] then
          output[#output + 1] = simple[escape]
          index = index + 1
        else
          assert(escape == "u", "JSON string has an invalid escape")
          local hex = text:sub(index + 1, index + 4)
          assert(#hex == 4 and hex:match("^[0-9a-fA-F]+$"), "JSON string has an invalid unicode escape")
          local codepoint = tonumber(hex, 16)
          index = index + 5
          if codepoint >= 0xd800 and codepoint <= 0xdbff then
            assert(text:sub(index, index + 1) == "\\u", "JSON string has an unpaired high surrogate")
            local low_hex = text:sub(index + 2, index + 5)
            assert(#low_hex == 4 and low_hex:match("^[0-9a-fA-F]+$") and tonumber(low_hex, 16) >= 0xdc00 and tonumber(low_hex, 16) <= 0xdfff, "JSON string has an invalid low surrogate")
            codepoint = 0x10000 + (codepoint - 0xd800) * 0x400 + (tonumber(low_hex, 16) - 0xdc00)
            index = index + 6
          else
            assert(codepoint < 0xdc00 or codepoint > 0xdfff, "JSON string has an unpaired low surrogate")
          end
          output[#output + 1] = utf8(codepoint)
        end
      end
    end
    error("unterminated JSON string")
  end
  local function parse_array(depth)
    index = index + 1
    skip_space()
    local output = Json.array({})
    if text:sub(index, index) == "]" then index = index + 1; return output end
    while true do
      output[#output + 1] = parse_value(depth + 1)
      skip_space()
      local separator = text:sub(index, index)
      if separator == "]" then index = index + 1; return output end
      assert(separator == ",", "JSON array needs a comma")
      index = index + 1
      skip_space()
    end
  end
  local function parse_object(depth)
    index = index + 1
    skip_space()
    local output = {}
    local seen = {}
    if text:sub(index, index) == "}" then index = index + 1; return output end
    while true do
      local key = parse_string()
      assert(not seen[key], "JSON object repeats a key")
      seen[key] = true
      skip_space()
      assert(text:sub(index, index) == ":", "JSON object needs a colon")
      index = index + 1
      skip_space()
      output[key] = parse_value(depth + 1)
      skip_space()
      local separator = text:sub(index, index)
      if separator == "}" then index = index + 1; return output end
      assert(separator == ",", "JSON object needs a comma")
      index = index + 1
      skip_space()
    end
  end
  parse_value = function(depth)
    assert(depth <= 128, "JSON nesting is too deep")
    skip_space()
    local start = text:sub(index, index)
    if start == '"' then return parse_string() end
    if start == "[" then return parse_array(depth) end
    if start == "{" then return parse_object(depth) end
    if text:sub(index, index + 3) == "true" then index = index + 4; return true end
    if text:sub(index, index + 4) == "false" then index = index + 5; return false end
    if text:sub(index, index + 3) == "null" then
      assert(not reject_null, "null is unavailable")
      index = index + 4
      return nil
    end
    local first = index
    if text:sub(index, index) == "-" then index = index + 1 end
    local digit = text:sub(index, index)
    if digit == "0" then
      index = index + 1
      assert(not text:sub(index, index):match("%d"), "JSON number has a leading zero")
    else
      assert(digit:match("[1-9]"), "invalid JSON value")
      repeat index = index + 1 until not text:sub(index, index):match("%d")
    end
    if text:sub(index, index) == "." then
      index = index + 1
      assert(text:sub(index, index):match("%d"), "JSON number has no fractional digits")
      repeat index = index + 1 until not text:sub(index, index):match("%d")
    end
    if text:sub(index, index):lower() == "e" then
      index = index + 1
      if text:sub(index, index) == "+" or text:sub(index, index) == "-" then index = index + 1 end
      assert(text:sub(index, index):match("%d"), "JSON number has no exponent digits")
      repeat index = index + 1 until not text:sub(index, index):match("%d")
    end
    local value = text:sub(first, index - 1)
    local number = tonumber(value)
    assert(number and number == number and number ~= math.huge and number ~= -math.huge, "JSON number is invalid")
    return number
  end
  local value = parse_value(0)
  skip_space()
  assert(index > length, "JSON has trailing data")
  return value
end

return Json
