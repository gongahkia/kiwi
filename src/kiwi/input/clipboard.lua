local Utf8 = require("kiwi.terminal.utf8")
local Base64 = require("kiwi.terminal.base64")

local Clipboard = {}
Clipboard.__index = Clipboard

Clipboard.maximum_bytes = 16 * 1024 * 1024 -- what the user copies and pastes
Clipboard.program_maximum_bytes = 1024 * 1024 -- what a program may read or write
Clipboard.rich_maximum_bytes = 1024 * 1024 -- longer selections copy as plain text only

local opening = "\27[200~"
local closing = "\27[201~"

local function valid_utf8(text)
  if text:find("\0", 1, true) then return false end
  if not text:find("[\128-\255]") then return true end
  local valid = true
  local decoder = Utf8.Decoder.new(function(_, _, replaced)
    if replaced then valid = false end
  end)
  for index = 1, #text do decoder:feed_byte(text:byte(index)) end
  decoder:finish()
  return valid
end

-- A program that does not mark pastes sees them as typing, where Return is a carriage return.
local function encode_paste(text, modes)
  text = text:gsub("\r\n", "\n")
  if modes.bracketed_paste then return opening .. text .. closing end
  return (text:gsub("\n", "\r"))
end

-- Full-width rows printed by programs end in padding nobody wants to paste.
local function trim_rows(text)
  local rows = {}
  for row in (text .. "\n"):gmatch("([^\n]*)\n") do
    local finish = #row
    while finish > 0 and (row:byte(finish) == 32 or row:byte(finish) == 9) do finish = finish - 1 end
    rows[#rows + 1] = row:sub(1, finish)
  end
  while rows[#rows] == "" do rows[#rows] = nil end
  return table.concat(rows, "\n")
end

function Clipboard.prepare_paste(text, modes, maximum_bytes)
  if type(text) ~= "string" then return nil, "unavailable" end
  if #text > maximum_bytes then return nil, "over-limit" end
  if not valid_utf8(text) then return nil, "invalid-utf8" end
  if #text == 0 then return nil, "empty" end
  return encode_paste(text, modes), "success"
end
Clipboard.valid_utf8 = valid_utf8

local function copy_counters(counters)
  local copy = {}
  for key, value in pairs(counters) do copy[key] = value end
  return copy
end

function Clipboard.new(bridge, options)
  options = options or {}
  assert(type(bridge) == "table" and type(bridge.clipboard_read) == "function" and type(bridge.clipboard_write) == "function", "clipboard needs a read/write platform bridge")
  local maximum_bytes = options.maximum_bytes or Clipboard.maximum_bytes
  assert(type(maximum_bytes) == "number" and maximum_bytes >= 1 and maximum_bytes % 1 == 0, "clipboard byte limit must be a positive integer")
  return setmetatable({
    bridge = bridge,
    on_success = options.on_success,
    on_failure = options.on_failure,
    trim = options.trim,
    rich = options.rich,
    maximum_bytes = maximum_bytes,
    program_maximum_bytes = math.min(maximum_bytes, Clipboard.program_maximum_bytes),
    counters = {
      copy_success = 0,
      copy_no_selection = 0,
      copy_over_limit = 0,
      copy_unavailable = 0,
      copy_platform_error = 0,
      osc52_success = 0,
      osc52_over_limit = 0,
      osc52_invalid_utf8 = 0,
      osc52_platform_error = 0,
      osc52_read_success = 0,
      osc52_read_over_limit = 0,
      osc52_read_invalid_utf8 = 0,
      osc52_read_unavailable = 0,
      osc52_read_platform_error = 0,
      paste_success = 0,
      paste_empty = 0,
      paste_cancelled = 0,
      paste_over_limit = 0,
      paste_invalid_utf8 = 0,
      paste_unavailable = 0,
      paste_platform_error = 0,
    },
  }, Clipboard)
end

local silent = { success = true, no_selection = true, empty = true, cancelled = true }

function Clipboard:record(kind, status)
  status = status:gsub("-", "_")
  local key = kind .. "_" .. status
  if self.counters[key] == nil then key = kind .. "_platform_error" end
  self.counters[key] = self.counters[key] + 1
  if self.on_failure and (kind == "copy" or kind == "paste") and not silent[status] then self.on_failure(kind, status) end
end

function Clipboard:copy(state)
  local text, status = state:selection_text(self.maximum_bytes)
  if text == nil then
    self:record("copy", status)
    return false, status
  end
  local view = state:selection_view()
  local trim = self.trim and self.trim() and view.mode ~= "block"
  if trim then
    local trimmed = trim_rows(text)
    if trimmed ~= "" then text = trimmed else trim = false end -- a selection of only blanks was meant
  end
  local html
  if self.rich and self.rich() and self.bridge.clipboard_write_rich and #text <= Clipboard.rich_maximum_bytes then
    html = require("kiwi.terminal.selection_html").encode(state, view, 8 * Clipboard.rich_maximum_bytes, trim)
  end
  local copied, reason = self:copy_text(text, html)
  if copied and self.on_selection_copied then self.on_selection_copied() end
  return copied, reason
end

function Clipboard:copy_text(text, html)
  if #text > self.maximum_bytes then self:record("copy", "over_limit"); return false, "over-limit" end
  if not valid_utf8(text) then self:record("copy", "platform_error"); return false, "invalid-utf8" end
  local status
  local written, write_status
  if html then written, write_status = self.bridge:clipboard_write_rich(text, html)
  else written, write_status = self.bridge:clipboard_write(text) end
  if not written then
    status = write_status == "unavailable" and "unavailable" or "platform_error"
    self:record("copy", status)
    return false, status
  end
  self:record("copy", "success")
  if self.on_success then self.on_success("copy") end
  return true, "success"
end

function Clipboard:write_osc52(text)
  if #text > self.program_maximum_bytes then
    self:record("osc52", "over_limit")
    return false, "over-limit"
  end
  if not valid_utf8(text) then
    self:record("osc52", "invalid_utf8")
    return false, "invalid-utf8"
  end
  local written, status = self.bridge:clipboard_write(text)
  if not written then
    self:record("osc52", "platform_error")
    return false, status == "unavailable" and "unavailable" or "platform-error"
  end
  self:record("osc52", "success")
  return true, "success"
end

function Clipboard:read_osc52_reply(selection, maximum_bytes)
  assert(type(selection) == "string" and #selection == 1 and not selection:find("[^cps]", 1), "OSC 52 read needs one supported selection")
  maximum_bytes = maximum_bytes or self.program_maximum_bytes
  assert(type(maximum_bytes) == "number" and maximum_bytes >= 1 and maximum_bytes % 1 == 0, "OSC 52 read limit must be a positive integer")
  maximum_bytes = math.min(maximum_bytes, self.program_maximum_bytes)
  local text, status = self.bridge:clipboard_read(maximum_bytes)
  if text == nil then
    status = status == "over-limit" and "over_limit" or status == "unavailable" and "unavailable" or "platform_error"
    self:record("osc52_read", status)
    return nil, status:gsub("_", "-")
  end
  if #text > maximum_bytes then
    self:record("osc52_read", "over_limit")
    return nil, "over-limit"
  end
  if not valid_utf8(text) then
    self:record("osc52_read", "invalid_utf8")
    return nil, "invalid-utf8"
  end
  self:record("osc52_read", "success")
  return "\27]52;" .. selection .. ";" .. Base64.encode(text) .. "\27\\", "success"
end

-- Why pasting text could run something the user did not mean to, or nil.
function Clipboard.paste_risk(text, modes)
  if text:find(closing, 1, true) then return "marker" end -- would end a bracketed paste early
  if not modes.bracketed_paste and text:find("[\r\n]") then return "lines" end
end

-- `confirm(text, risk)` is asked about risky text; anything but true cancels.
function Clipboard:paste(state, maximum_bytes, confirm)
  maximum_bytes = maximum_bytes or self.maximum_bytes
  assert(type(maximum_bytes) == "number" and maximum_bytes >= 1 and maximum_bytes % 1 == 0,
    "paste limit must be a positive integer")
  maximum_bytes = math.min(maximum_bytes, self.maximum_bytes)
  local text, status = self.bridge:clipboard_read(maximum_bytes)
  if text == nil then
    status = status == "over-limit" and "over_limit" or status == "unavailable" and "unavailable" or "platform_error"
    self:record("paste", status)
    return nil, status
  end
  if #text > maximum_bytes then
    self:record("paste", "over_limit")
    return nil, "over_limit"
  end
  if not valid_utf8(text) then
    self:record("paste", "invalid_utf8")
    return nil, "invalid_utf8"
  end
  if #text == 0 then
    self:record("paste", "empty")
    return nil, "empty"
  end
  local risk = confirm and Clipboard.paste_risk(text, state.modes)
  if risk and confirm(text, risk) ~= true then
    self:record("paste", "cancelled")
    return nil, "cancelled"
  end
  if not state.literal then text = encode_paste(text, state.modes) end
  self:record("paste", "success")
  if self.on_success then self.on_success("paste") end
  return text, "success"
end

function Clipboard:snapshot()
  return { maximum_bytes = self.maximum_bytes, counters = copy_counters(self.counters) }
end

return Clipboard
