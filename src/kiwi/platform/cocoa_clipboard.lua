local ffi = require("ffi")
local Protocol = require("kiwi.terminal.kitty_clipboard")

ffi.cdef[[
typedef struct { const char* type; const char* bytes; size_t length; } KiwiCocoaPasteboardItem;
typedef struct { void* storage; const char* bytes; size_t length; } KiwiCocoaPasteboardData;
char* kiwi_cocoa_test_pasteboard_create(void);
void kiwi_cocoa_test_pasteboard_destroy(char* name);
int64_t kiwi_cocoa_pasteboard_revision(const char* name);
int kiwi_cocoa_pasteboard_formats(const char* name, char* buffer, size_t capacity, size_t* length);
int kiwi_cocoa_pasteboard_read(const char* name, const char* type, size_t maximum, KiwiCocoaPasteboardData* output);
void kiwi_cocoa_pasteboard_release(KiwiCocoaPasteboardData* data);
int kiwi_cocoa_pasteboard_write(const char* name, const KiwiCocoaPasteboardItem* items, size_t count);
]]

local Clipboard = {}
Clipboard.__index = Clipboard

local private_prefix = "io.github.gongahkia.kiwi.mime."
local plain = "text/plain"
local utf8_plain = "text/plain;charset=utf-8"
local standard = {
  [plain] = "public.utf8-plain-text",
  ["text/html"] = "public.html",
  ["text/rtf"] = "public.rtf",
  ["image/png"] = "public.png",
  ["image/jpeg"] = "public.jpeg",
  ["image/gif"] = "com.compuserve.gif",
  ["image/tiff"] = "public.tiff",
  ["application/pdf"] = "com.adobe.pdf",
}
local from_type = {}
for mime, type_name in pairs(standard) do from_type[type_name] = mime end
standard[utf8_plain] = standard[plain]

local errors = { [0] = "missing", [-1] = "EIO", [-2] = "EFBIG", [-3] = "EBUSY", [-4] = "EINVAL" }
local format_capacity = 64 * 321

function Clipboard.type_for_mime(mime)
  if not Protocol.valid_mime(mime) then return nil end
  return standard[mime:lower()] or (private_prefix .. mime:gsub(".", function(byte)
    return ("%02x"):format(byte:byte())
  end))
end

function Clipboard.mime_for_type(type_name)
  if from_type[type_name] then return from_type[type_name] end
  if type_name:sub(1, #private_prefix) ~= private_prefix then return nil end
  local hex = type_name:sub(#private_prefix + 1)
  if #hex % 2 ~= 0 or #hex > 254 or not hex:match("^[0-9a-f]+$") then return nil end
  local mime = hex:gsub("..", function(pair) return string.char(tonumber(pair, 16)) end)
  return Protocol.valid_mime(mime) and mime or nil
end

function Clipboard.new(native, name)
  return setmetatable({ native = native, name = name }, Clipboard)
end

function Clipboard.private_for_test(native)
  local owned = assert(native.kiwi_cocoa_test_pasteboard_create())
  local board = Clipboard.new(native, ffi.string(owned))
  board.owned = ffi.gc(owned, native.kiwi_cocoa_test_pasteboard_destroy)
  return board
end

function Clipboard:close_private_test_board()
  if not self.owned then return end
  self.native.kiwi_cocoa_test_pasteboard_destroy(ffi.gc(self.owned, nil))
  self.owned, self.name = nil, nil
end

function Clipboard:revision()
  local revision = tonumber(self.native.kiwi_cocoa_pasteboard_revision(self.name))
  if revision >= 0 then return revision end
end

function Clipboard:types()
  local buffer, length = ffi.new("char[?]", format_capacity), ffi.new("size_t[1]")
  local status = self.native.kiwi_cocoa_pasteboard_formats(self.name, buffer, format_capacity, length)
  if status ~= 1 then return nil, errors[status] or "EIO" end
  local formats, seen = {}, {}
  for type_name in ffi.string(buffer, length[0]):gmatch("[^%z]+") do
    local mime = Clipboard.mime_for_type(type_name)
    if mime and not seen[mime] then
      formats[#formats + 1], seen[mime] = mime, true
      if mime == plain and not seen[utf8_plain] then formats[#formats + 1], seen[utf8_plain] = utf8_plain, true end
    end
  end
  return formats
end

function Clipboard:read(mime, maximum)
  local type_name = Clipboard.type_for_mime(mime)
  if not type_name then return nil, "EINVAL" end
  local data = ffi.new("KiwiCocoaPasteboardData[1]")
  local status = self.native.kiwi_cocoa_pasteboard_read(self.name, type_name, maximum, data)
  if status ~= 1 then return nil, errors[status] or "EIO" end
  local bytes = data[0].length == 0 and "" or ffi.string(data[0].bytes, data[0].length)
  self.native.kiwi_cocoa_pasteboard_release(data)
  return bytes
end

function Clipboard:write(items)
  if #items == 0 or #items > 16 then return nil, "EINVAL" end
  local entries, type_names, seen = ffi.new("KiwiCocoaPasteboardItem[?]", #items), {}, {}
  for _, item in ipairs(items) do
    local type_name = Clipboard.type_for_mime(item.mime)
    if not type_name then return nil, "EINVAL" end
    if not seen[type_name] then
      local entry = entries[#type_names]
      entry.type, entry.bytes, entry.length = type_name, item.bytes, #item.bytes
      type_names[#type_names + 1], seen[type_name] = type_name, true
    end
  end
  local status = self.native.kiwi_cocoa_pasteboard_write(self.name, entries, #type_names)
  if status == 1 then return true end
  return nil, errors[status] or "EIO"
end

return Clipboard
