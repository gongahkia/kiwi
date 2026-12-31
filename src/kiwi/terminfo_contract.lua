local Color = require("kiwi.terminal.color")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")

local stream = io.read("*a")
assert(#stream > 0, "terminfo contract received no tput output")

local state = State.new(8, 1)
local parser = Parser.new(state)
parser:feed(stream)
parser:finish()

local function colour(cell, channel, red, green, blue)
  local actual = Color.unpack(cell[channel])
  assert(actual.red == red and actual.green == green and actual.blue == blue,
    string.format("terminfo %s expected rgb=%d,%d,%d got rgb=%d,%d,%d", channel, red, green, blue, actual.red, actual.green, actual.blue))
end

colour(state:get(0, 0), "fg", 255, 0, 0)
colour(state:get(1, 0), "bg", 0, 0, 255)
colour(state:get(2, 0), "fg", 17, 34, 51)
colour(state:get(3, 0), "bg", 68, 85, 102)
assert(state:get(4, 0).underline_style == 3, "terminfo Smulx must select curly underline")
colour(state:get(4, 0), "underline_color", 18, 171, 52)
assert(require("bit").band(state:get(5, 0).flags, State.flags.italic) ~= 0, "terminfo sitm must select italic")
assert(require("bit").band(state:get(6, 0).flags, State.flags.italic + State.flags.underline) == 0, "terminfo resets must clear italic and underline")
assert(parser.stats.errors == 0 and parser.stats.ignored == 0, "terminfo output must be a clean parser stream")
assert((state.stats.unknown.csi or 0) == 0, "terminfo output must use implemented CSI sequences")

-- Every key terminfo lists must be what the keyboard sends, or programs will not recognise it.
local glfw = require("kiwi.ffi.glfw").constants
local Keyboard = require("kiwi.input.keyboard")
local listed = {}
for name, value in assert(os.getenv("KIWI_TERMINFO_KEYS"), "terminfo contract needs the key list"):gmatch("(k%w+)=([^,%s]+)") do
  listed[name] = value:gsub("\\E", "\27")
end
local checked = 0
local function key(name, code, modifiers)
  local sent = Keyboard.key(code, glfw.press, modifiers, { application_cursor = true }, glfw)
  assert(listed[name] and sent and sent.bytes == listed[name], "terminfo " .. name .. " differs from what the key sends")
  checked = checked + 1
end
local held = { [2] = glfw.mod_shift, [3] = glfw.mod_alt, [4] = glfw.mod_shift + glfw.mod_alt, [5] = glfw.mod_control,
  [6] = glfw.mod_shift + glfw.mod_control, [7] = glfw.mod_alt + glfw.mod_control }
for index = 0, 11 do
  key("kf" .. index + 1, glfw.key_f1 + index, 0)
  for bank, modifiers in ipairs({ held[2], held[5], held[6] }) do key("kf" .. index + 1 + 12 * bank, glfw.key_f1 + index, modifiers) end
end
key("kcbt", glfw.key_tab, held[2]); key("kind", glfw.key_down, held[2]); key("kri", glfw.key_up, held[2])
key("kcuu1", glfw.key_up, 0); key("kcub1", glfw.key_left, 0); key("khome", glfw.key_home, 0)
for name, code in pairs({ kLFT = glfw.key_left, kRIT = glfw.key_right, kUP = glfw.key_up, kDN = glfw.key_down, kHOM = glfw.key_home,
  kEND = glfw.key_end, kIC = 260, kDC = 261, kPRV = 266, kNXT = 267 }) do
  for number, modifiers in pairs(held) do
    local capability = name .. (number > 2 and number or "")
    if listed[capability] then key(capability, code, modifiers) end
  end
end
assert(checked > 90, "terminfo key list is incomplete: " .. checked)
