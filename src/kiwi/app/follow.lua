-- Follows a file as it grows, and keeps up when it is replaced, emptied, removed or much too fast.
-- It only reads. poll() returns what is new as text, with plain notes about what happened to the file.
local ffi = require("ffi")
ffi.cdef[[
typedef struct { int32_t device; uint16_t mode; uint16_t links; uint64_t inode; uint32_t user, group; int32_t special; int32_t padding;
  int64_t times[8]; int64_t size; int64_t blocks; int32_t block_bytes; uint32_t flags; uint32_t generation; int32_t spare; int64_t spares[2]; } KiwiFileStatus;
int open(const char *path, int flags, ...);
int close(int file_descriptor);
long long lseek(int file_descriptor, long long offset, int whence);
long read(int fd, void *buffer, unsigned long count);
]]
if ffi.arch == "x64" then
  ffi.cdef[[int kiwi_stat(const char *path, KiwiFileStatus *status) __asm__("stat$INODE64"); int kiwi_fstat(int fd, KiwiFileStatus *status) __asm__("fstat$INODE64");]]
else ffi.cdef[[int kiwi_stat(const char *path, KiwiFileStatus *status) __asm__("stat"); int kiwi_fstat(int fd, KiwiFileStatus *status) __asm__("fstat");]] end

local Follow = { tail_bytes = 64 * 1024, tail_lines = 200, step_bytes = 256 * 1024, behind_bytes = 4 * 1024 * 1024 }
Follow.__index = Follow
local chunk = 64 * 1024
local buffer, status = ffi.new("uint8_t[?]", chunk), ffi.new("KiwiFileStatus")

function Follow.new(path) return setmetatable({ path = path, lines = 0 }, Follow) end

local function regular() return bit.band(status.mode, 0xf000) == 0x8000 end

local function size(bytes)
  if bytes >= 1024 * 1024 then return ("%.1f MB"):format(bytes / 1024 / 1024) end
  return ("%d KB"):format(math.ceil(bytes / 1024))
end

function Follow:open()
  if ffi.C.kiwi_stat(self.path, status) ~= 0 then return nil, "missing" end
  if not regular() then return nil, "not a file" end -- a pipe would block, and a folder has no lines
  local fd = ffi.C.open(self.path, 0x01000004) -- O_CLOEXEC | O_NONBLOCK
  if fd < 0 then return nil, ffi.errno() == 2 and "missing" or "unreadable" end
  assert(ffi.C.kiwi_fstat(fd, status) == 0)
  self.fd, self.device, self.inode, self.at = fd, status.device, status.inode, 0
  return tonumber(status.size)
end

function Follow:close() if self.fd then ffi.C.close(self.fd); self.fd = nil end end

function Follow:read(maximum)
  local parts, total = {}, 0
  while total < maximum do
    local count = tonumber(ffi.C.read(self.fd, buffer, math.min(chunk, maximum - total)))
    if count <= 0 then break end
    parts[#parts + 1], total = ffi.string(buffer, count), total + count
  end
  self.at = self.at + total
  return table.concat(parts)
end

function Follow:seek(at) self.at = tonumber(ffi.C.lseek(self.fd, at, 0)) end

-- Go near the end: the last lines of at most a few pages, from the start of a line.
function Follow:tail(bytes)
  local from = math.max(0, bytes - Follow.tail_bytes)
  self:seek(from)
  local text = self:read(bytes - from)
  if from > 0 then text = text:match("\n(.*)$") or text end
  local at, count = #text, 0
  if text:sub(-1) == "\n" then at = at - 1 end
  while at > 0 do
    if text:byte(at) == 10 then
      count = count + 1
      if count == Follow.tail_lines then return text:sub(at + 1), true end
    end
    at = at - 1
  end
  return text, from > 0
end

-- New text and notes as { { kind = "text" | "note", text } }, and whether there is more to read at once.
function Follow:poll()
  local events = {}
  local function add(kind, text)
    if text == "" then return end
    events[#events + 1] = { kind = kind, text = text }
    if kind == "text" then self.lines = self.lines + select(2, text:gsub("\n", "")) end
  end
  if not self.fd then
    local bytes, problem = self:open()
    if not bytes then
      if problem ~= self.problem then
        self.problem = problem
        add("note", problem == "missing" and "Waiting for this file to appear" or problem == "unreadable" and "You may not read this file" or "This is not a file with text")
      end
      return events, false
    end
    if self.started then add("note", "The file is back") end
    if not self.started and not self.problem then
      local text, cut = self:tail(bytes)
      if cut then add("note", "The last lines of " .. size(bytes)) end
      add("text", text)
      self.lines = 0 -- what was there is not new
    end
    self.started, self.problem = true, nil
  end
  local now = ffi.C.kiwi_fstat(self.fd, status) == 0 and tonumber(status.size) or self.at
  if now < self.at then
    add("note", "The file was emptied")
    self:seek(0)
  elseif now - self.at > Follow.behind_bytes then
    local before = self.at
    local text = self:tail(now)
    add("note", "Skipped " .. size(now - before - #text) .. " to keep up")
    add("text", text)
  end
  add("text", self:read(Follow.step_bytes))
  if self.at < now then return events, true end
  -- Only once all of it is read: is this still the file with that name?
  if ffi.C.kiwi_stat(self.path, status) ~= 0 then
    if ffi.errno() == 2 then self:close(); self.problem = "missing"; add("note", "The file is gone; waiting for it") end
  elseif status.inode ~= self.inode or status.device ~= self.device then
    self:close()
    if regular() and self:open() then add("note", "A new file took its place"); return events, true end
  end
  return events, false
end

return Follow
