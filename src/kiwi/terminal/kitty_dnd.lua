-- The drop side of kitty's drag-and-drop protocol, OSC 72
-- (https://sw.kovidgoyal.net/kitty/dnd-protocol/). A program asks for drops
-- with t=a; Kiwi then reports drags moving over its pane (t=m), leaving, and
-- dropping (t=M), and serves the dropped data (t=r) until the program finishes
-- the drop. Starting drags from a program (t=o, t=p, t=P, t=e, t=E, t=k) and
-- reading files from another machine are not implemented: Kiwi never offers
-- drags, and it never marks a drop as remote, so programs read local paths.
--
-- receive() and the host events return the bytes to write to the program.
local Dnd = {}
Dnd.__index = Dnd

Dnd.code = 72
Dnd.max_drop_bytes = 16 * 1024 * 1024
Dnd.max_requests = 64
Dnd.max_mimes = 32
local chunk_bytes = 3072 -- 4096 base64 bytes

local base64_alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64(bytes)
  local output = {}
  for index = 1, #bytes, 3 do
    local a, b, c = bytes:byte(index, index + 2)
    local value = a * 65536 + (b or 0) * 256 + (c or 0)
    local digits = {}
    for shift = 3, 0, -1 do
      local digit = math.floor(value / 64 ^ shift) % 64
      digits[#digits + 1] = base64_alphabet:sub(digit + 1, digit + 1)
    end
    if not b then digits[3], digits[4] = "=", "=" elseif not c then digits[4] = "=" end
    output[#output + 1] = table.concat(digits)
  end
  return table.concat(output)
end
Dnd.base64 = base64

-- "t=a:i=3;text/plain text/uri-list" -> { t = "a", i = "3" }, "text/plain text/uri-list"
function Dnd.parse(payload)
  local metadata, data = payload:match("^([^;]*);(.*)$")
  if metadata == nil then metadata, data = payload, "" end
  local keys = {}
  for pair in metadata:gmatch("[^:]+") do
    local key, value = pair:match("^(%a)=(.*)$")
    if key then keys[key] = value end
  end
  return keys, data
end

local function integer(value)
  local number = tonumber(value)
  if number == nil or number % 1 ~= 0 or number < -2147483648 or number > 4294967295 then return nil end
  return number
end

local function words(text)
  local list = {}
  for word in (text or ""):gmatch("%S+") do
    if #list == Dnd.max_mimes then break end
    list[#list + 1] = word
  end
  return list
end

function Dnd.new()
  return setmetatable({ accepting = false, pending = nil }, Dnd)
end

function Dnd:message(metadata, payload)
  if self.id then metadata = metadata .. ":i=" .. self.id end
  if payload and payload ~= "" then return "\27]72;" .. metadata .. ";" .. payload .. "\27\\" end
  return "\27]72;" .. metadata .. "\27\\"
end

function Dnd:reset_drag()
  self.client_operation, self.client_mimes, self.sent_mimes, self.drop = 0, nil, nil, nil
end

function Dnd:error_reply(metadata, name)
  return self:message("t=R" .. metadata, name)
end

function Dnd:serve(keys)
  local index = integer(keys.x)
  if keys.Y then return self:error_reply(":Y=" .. keys.Y .. ":x=" .. (keys.x or "0"), "EINVAL") end
  if index == nil then
    -- t=r:o=operation ends the drop; any queued requests are discarded.
    if self.drop and self.on_finish then self.on_finish(integer(keys.o) or 0) end
    self:reset_drag()
    return nil
  end
  local where = ":x=" .. index .. (keys.y and (":y=" .. keys.y) or "")
  if not self.drop then return self:error_reply(where, "EPERM") end
  self.drop.requests = self.drop.requests + 1
  if self.drop.requests > Dnd.max_requests then
    self:reset_drag()
    return self:error_reply(where, "EMFILE")
  end
  -- Entries of a text/uri-list are read by programs on another machine; Kiwi
  -- never reports a drop as remote, so it does not serve them.
  if keys.y then return self:error_reply(where, "EINVAL") end
  local mime = self.drop.mimes[index]
  if mime == nil then return self:error_reply(where, "ENOENT") end
  local data = self.drop.data[mime]
  if data == nil then return self:error_reply(where, self.drop.errors[mime] or "ENOENT") end
  local replies = {}
  for offset = 1, #data, chunk_bytes do
    replies[#replies + 1] = self:message("t=r" .. where .. ":m=1", base64(data:sub(offset, offset + chunk_bytes - 1)))
  end
  replies[#replies + 1] = self:message("t=r" .. where .. ":m=0")
  return table.concat(replies)
end

-- A packet from the program; payload is everything after "72;". supported is
-- false when the window cannot deliver drops, in which case the protocol is
-- not advertised.
function Dnd:receive(payload, supported)
  local keys, data = Dnd.parse(payload)
  local kind = keys.t or "a"
  -- Reassemble chunked MIME lists; only the first chunk's metadata counts.
  if keys.m == "1" then
    self.pending = self.pending or { keys = keys, parts = {} }
    self.pending.parts[#self.pending.parts + 1] = data
    if #self.pending.parts > 64 then self.pending = nil end
    return nil
  elseif self.pending then
    keys = self.pending.keys
    self.pending.parts[#self.pending.parts + 1] = data
    data = table.concat(self.pending.parts)
    self.pending = nil
    kind = keys.t or "a"
  end
  if kind == "q" then
    if not supported then return nil end
    local id = integer(keys.i)
    return "\27]72;t=q" .. (id and id > 0 and (":i=" .. id) or "") .. ";T=1\27\\"
  elseif kind == "a" then
    if not supported then return nil end
    -- t=a:x=1 carries the program's machine id; drops are never remote.
    if keys.x == "1" then return nil end
    local id = integer(keys.i)
    self.accepting, self.id = true, id and id > 0 and id or nil
    self.accepted_mimes = words(data)
    self:reset_drag()
  elseif kind == "A" then
    if self.drop and self.on_finish then self.on_finish(0) end
    self.accepting, self.id = false, nil
    self:reset_drag()
  elseif kind == "m" then
    if not self.accepting then return nil end
    local operation = integer(keys.o) or 0
    self.client_operation = (operation == 1 or operation == 2) and operation or 0
    if data ~= "" then self.client_mimes = words(data) end
  elseif kind == "r" then
    if not self.accepting then return nil end
    return self:serve(keys)
  end
  return nil
end

local function position(cell_x, cell_y, pixel_x, pixel_y, operations)
  return string.format(":x=%d:y=%d:X=%d:Y=%d:o=%d", cell_x, cell_y, pixel_x, pixel_y, operations)
end

-- A drag moved over this program's pane. Returns the bytes to send and the
-- operation to report to the system: the program's last answer.
function Dnd:move(cell_x, cell_y, pixel_x, pixel_y, operations, mimes)
  if not self.accepting then return nil, nil end
  local list = table.concat(words(mimes), " ")
  local payload = nil
  if list ~= self.sent_mimes then
    payload = list
    self.sent_mimes = list
  end
  return self:message("t=m" .. position(cell_x, cell_y, pixel_x, pixel_y, operations), payload),
    self.client_operation or 0
end

-- The drag left the pane without a drop; everything about it is discarded.
function Dnd:leave()
  if not self.accepting or self.sent_mimes == nil then
    if self.accepting then self:reset_drag() end
    return nil
  end
  self:reset_drag()
  return self:message("t=m:x=-1:y=-1")
end

-- The drag was dropped. read(mime) returns the dropped bytes, or nil and a
-- POSIX error name; it is called now, while the system still holds the data.
function Dnd:drop_at(cell_x, cell_y, pixel_x, pixel_y, operations, mimes, read)
  if not self.accepting then return nil, nil end
  local operation = self.client_operation or 0
  local list = words(mimes)
  local drop = { mimes = list, data = {}, errors = {}, requests = 0 }
  local total = 0
  for _, mime in ipairs(list) do
    if drop.data[mime] == nil and drop.errors[mime] == nil then
      local bytes, failure = read(mime, Dnd.max_drop_bytes - total)
      if bytes then
        total = total + #bytes
        drop.data[mime] = bytes
      else
        drop.errors[mime] = failure or "EIO"
      end
    end
  end
  self:reset_drag()
  self.drop = drop
  return self:message("t=M" .. position(cell_x, cell_y, pixel_x, pixel_y, operations), table.concat(list, " ")), operation
end

return Dnd
