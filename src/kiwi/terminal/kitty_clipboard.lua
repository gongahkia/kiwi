local Base64 = require("kiwi.terminal.base64")

local Protocol = {}
Protocol.__index = Protocol
Protocol.write_limit = 64 * 1024 * 1024
Protocol.read_limit = 16 * 1024 * 1024
local format_limit, chunk_limit, timeout = 16, 32768, 30
local retained_bytes, reader = 0, nil

local function metadata(payload)
  local header, encoded = payload:match("^([^;]*);?(.*)$")
  local fields = {}
  for field in (header .. ":"):gmatch("(.-):") do
    local key, value = field:match("^([a-z]+)=(.*)$")
    if not key or fields[key] or #value > 1024 then return nil end
    fields[key] = value
  end
  fields.id = fields.id and fields.id:gsub("[^a-zA-Z0-9_+%.%-]", ""):sub(1, 128) or ""
  return fields, encoded
end

local function decode(encoded)
  if not encoded:match("^[A-Za-z0-9+/]*=?=?$") then return nil end
  local ok, bytes = pcall(Base64.decode, encoded)
  if not ok then return nil end
  if encoded:sub(-1) == "=" then
    local tail = bytes:sub(encoded:sub(-2) == "==" and -1 or -2)
    if Base64.encode(tail) ~= encoded:sub(-4) then return nil end
  end
  return bytes
end

function Protocol.valid_mime(value)
  return type(value) == "string" and #value <= 127
    and value:match("^[A-Za-z0-9][A-Za-z0-9!#$&^_.+%-]*/[A-Za-z0-9][A-Za-z0-9!#$&^_.+;=%-]*$") ~= nil
end

local function mime_list(encoded)
  local bytes = decode(encoded)
  if not bytes then return nil end
  local types, seen = {}, {}
  for value in bytes:gmatch("[^ ]+") do
    if value ~= "." and not Protocol.valid_mime(value) then return nil end
    if not seen[value] then
      if #types == format_limit then return nil end
      types[#types + 1] = value
      seen[value] = true
    end
  end
  return types
end

local function reply(kind, status, request, mime, bytes)
  local header = "\27]5522;type=" .. kind .. ":status=" .. status
  if kind == "read" and status == "OK" and request.primary then header = header .. ":loc=primary" end
  if request.id ~= "" then header = header .. ":id=" .. request.id end
  if mime then header = header .. ":mime=" .. Base64.encode(mime) .. ";" .. Base64.encode(bytes) end
  return header .. "\27\\"
end

function Protocol.new()
  return setmetatable({}, Protocol)
end

local function release_write(self)
  if self.write then
    retained_bytes = retained_bytes - self.write.bytes
    self.write = nil
  end
end

local function release_job(self)
  local job = self.job
  if reader == self then reader = nil end
  if job then
    if job.pending then job.pending:destroy() end
    if job.write then retained_bytes = retained_bytes - job.write.bytes end
  end
  self.job = nil
end

function Protocol:reset()
  release_write(self)
  release_job(self)
end

local function fail_write(self, status)
  if not self.write then return nil end
  local message = reply("write", status, self.write)
  release_write(self)
  return message
end

function Protocol:expire_write(now, allowed)
  local write = self.write
  if not write then return nil end
  if not allowed then return fail_write(self, "EPERM") end
  if write.updated then write.deadline, write.updated = now + timeout, false end
  if now >= write.deadline then return fail_write(self, "EBUSY") end
end

local function append(write, mime, encoded)
  if not Protocol.valid_mime(mime) then return "EINVAL" end
  if write.current ~= mime then
    if write.tail ~= "" or write.items[mime] or #write.order == format_limit then return "EINVAL" end
    write.current, write.items[mime], write.padded = mime, {}, false
    write.order[#write.order + 1] = mime
  end
  write.chunks = write.chunks + 1
  if write.chunks > chunk_limit then return "EFBIG" end
  if write.padded and encoded ~= "" then return "EINVAL" end
  local data = write.tail .. encoded
  if not data:match("^[A-Za-z0-9+/]*=?=?$") then return "EINVAL" end
  local complete = #data - #data % 4
  local head, tail = data:sub(1, complete), data:sub(complete + 1)
  if head:find("=", 1, true) and tail ~= "" then return "EINVAL" end
  local bytes = decode(head)
  if not bytes then return "EINVAL" end
  if retained_bytes + #bytes > Protocol.write_limit then return "EFBIG" end
  write.tail, write.padded = tail, write.padded or head:find("=", 1, true) ~= nil
  if #bytes > 0 then
    retained_bytes, write.bytes = retained_bytes + #bytes, write.bytes + #bytes
    local chunks = write.items[mime]
    chunks[#chunks + 1] = bytes
  end
end

local function aliases(write, target, encoded)
  local types = mime_list(encoded)
  if not Protocol.valid_mime(target) or not types or #types == 0 then return "EINVAL" end
  for _, mime in ipairs(types) do
    if mime == "." or write.aliases[mime] or #write.alias_order == format_limit then return "EINVAL" end
    write.aliases[mime] = target
    write.alias_order[#write.alias_order + 1] = mime
  end
end

local function valid_write(write)
  if #write.order == 0 or write.tail ~= "" or #write.order + #write.alias_order > format_limit then return false end
  for alias, target in pairs(write.aliases) do
    if write.items[alias] or not write.items[target] then return false end
  end
  return true
end

function Protocol:receive(payload, incomplete, read_allowed, write_allowed, supported)
  local fields, encoded = metadata(payload)
  if incomplete then
    if fields and fields.type == "read" then return nil end
    return fail_write(self, "EINVAL")
  end
  if not fields then return fail_write(self, "EINVAL") end
  for _, key in ipairs({ "name", "pw" }) do
    if fields[key] and not decode(fields[key]) then
      if fields.type == "read" then return nil end
      if fields.type == "write" then
        local superseded = fail_write(self, "EBUSY")
        return (superseded or "") .. reply("write", "EINVAL", fields)
      end
      return fail_write(self, "EINVAL")
    end
  end
  local kind = fields.type
  local primary = fields.loc == "primary"
  if fields.loc and not primary and fields.loc ~= "clipboard" then
    if kind == "write" or kind == "read" then return reply(kind, "ENOSYS", fields) end
    return fail_write(self, "EINVAL")
  end
  if kind == "read" then
    local types = mime_list(encoded)
    if not types then return nil end
    local list = #types == 1 and types[1] == "."
    for _, mime in ipairs(types) do if mime == "." and not list then return nil end end
    if not list and not read_allowed then return reply(kind, "EPERM", fields) end
    if not supported then return reply(kind, "ENOSYS", fields) end
    if self.job or reader then return reply(kind, "EBUSY", fields) end
    reader = self
    self.job = { primary = primary, id = fields.id, types = types, list = list, items = {}, next_type = 1, bytes = 0 }
  elseif kind == "write" then
    local superseded = fail_write(self, "EBUSY")
    local status = (not write_allowed and "EPERM") or (not supported and "ENOSYS")
      or (self.job and "EBUSY") or ((encoded ~= "" or fields.mime ~= nil) and "EINVAL")
    if status then return (superseded or "") .. reply(kind, status, fields) end
    self.write = { primary = primary, id = fields.id, items = {}, order = {}, aliases = {}, alias_order = {},
      bytes = 0, tail = "", chunks = 0, updated = true }
    return superseded
  elseif self.write then
    local write = self.write
    if not write_allowed then return fail_write(self, "EPERM") end
    write.updated = true
    if fields.loc or (fields.id ~= "" and fields.id ~= write.id) then return fail_write(self, "EINVAL") end
    if kind == "wdata" and fields.mime == nil and encoded == "" then
      if not valid_write(write) then return fail_write(self, "EINVAL") end
      if self.job then return fail_write(self, "EBUSY") end
      self.write, self.job = nil, { write = write }
    else
      local mime = fields.mime and decode(fields.mime)
      local status
      if kind == "wdata" then status = append(write, mime, encoded)
      elseif kind == "walias" then status = aliases(write, mime, encoded)
      else status = "EINVAL" end
      if status then return fail_write(self, status) end
    end
  end
end

local function publish(bridge, write)
  local items, data = {}, {}
  for _, mime in ipairs(write.order) do
    data[mime] = table.concat(write.items[mime])
    items[#items + 1] = { mime = mime, bytes = data[mime] }
  end
  for _, alias in ipairs(write.alias_order) do
    items[#items + 1] = { mime = alias, bytes = data[write.aliases[alias]] }
  end
  return bridge:clipboard_mime_write(write.primary, items)
end

local function read_data(bridge, job, now)
  if job.list then
    local types, status = bridge:clipboard_mime_types(job.primary)
    if not types then return status end
    local advertised = {}
    for _, mime in ipairs(types) do
      if Protocol.valid_mime(mime) then advertised[#advertised + 1] = mime end
    end
    job.items = {{ mime = ".", bytes = table.concat(advertised, " ") }}
    job.sending, job.index, job.offset = true, 0, 1
    return nil
  end
  if bridge.clipboard_mime_revision then
    local revision = bridge:clipboard_mime_revision(job.primary)
    if not revision then return "ENOSYS" end
    if job.revision and job.revision ~= revision then return "EBUSY" end
    job.revision = revision
  end
  while job.next_type <= #job.types do
    local mime = job.types[job.next_type]
    if not job.pending then
      local status
      job.pending, status = bridge:clipboard_mime_read(job.primary, mime, Protocol.read_limit - job.bytes)
      if not job.pending and status ~= "missing" then return status end
    end
    if job.pending then
      local bytes, status = job.pending:poll()
      if status == "pending" then return nil end
      job.pending = nil
      if bytes then
        job.bytes = job.bytes + #bytes
        job.items[#job.items + 1] = { mime = mime, bytes = bytes }
      elseif status ~= "missing" then
        return "EBUSY"
      end
    end
    job.next_type = job.next_type + 1
  end
  job.sending, job.index, job.offset, job.deadline = true, 0, 1, now + timeout
end

function Protocol:wait(now)
  local delay = self.write and self.write.deadline and math.max(0, self.write.deadline - now) or math.huge
  -- GDK wakes the shared event loop when its native asynchronous read progresses.
  if self.job and (not self.job.pending or self.job.sending) then return math.min(delay, 0.004) end
  return delay
end

function Protocol:step(bridge, pty, now, read_allowed, write_allowed)
  if pty.eof or pty.fd == nil then self:reset(); return end
  local expired = self:expire_write(now, write_allowed)
  if expired then pty:try_enqueue(expired) end
  local job = self.job
  if not job then return end
  job.deadline = job.deadline or now + timeout
  if now >= job.deadline then release_job(self); return end
  if job.write then
    if not job.result then
      local written, status
      if write_allowed then written, status = publish(bridge, job.write) else status = "EPERM" end
      job.result = reply("write", written and "DONE" or status or "EIO", job.write)
    end
    if pty:try_enqueue(job.result) then release_job(self) end
    return
  end
  if not job.list and not read_allowed then
    job.error = job.index and job.index > 0 and "DONE" or "EPERM"
  elseif not job.sending and not job.error then
    job.error = read_data(bridge, job, now)
  end
  if job.error then
    if pty:try_enqueue(reply("read", job.error, job)) then release_job(self) end
    return
  end
  if not job.sending then return end
  for _ = 1, 4 do
    if job.index == 0 then
      if not pty:try_enqueue(reply("read", "OK", job)) then return end
      job.index = 1
    else
      local item = job.items[job.index]
      if not item then
        if pty:try_enqueue(reply("read", "DONE", job)) then release_job(self) end
        return
      end
      local bytes = item.bytes:sub(job.offset, job.offset + 4095)
      if not pty:try_enqueue(reply("read", "DATA", job, item.mime, bytes)) then return end
      job.offset = job.offset + #bytes
      if job.offset > #item.bytes then job.index, job.offset = job.index + 1, 1 end
    end
  end
end

return Protocol
