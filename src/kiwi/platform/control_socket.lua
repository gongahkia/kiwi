local ffi = require("ffi")
local Metrics = require("kiwi.bench.process_metrics")
require("kiwi.process.pty_watch") -- Declare the native watcher API for FFI.

ffi.cdef[[
int kiwi_darwin_control_open(const char *name, int server, char *path, size_t size);
int kiwi_darwin_control_accept(int listener);
int kiwi_darwin_control_gone(int fd);
int kiwi_darwin_control_names(char *names, size_t size);
struct kiwi_darwin_control_poll { int fd; short events; short revents; };
int poll(struct kiwi_darwin_control_poll *fds, unsigned int count, int timeout);
int shutdown(int fd, int how);
long read(int fd, void *buffer, size_t count);
long write(int fd, const void *buffer, size_t count);
int close(int fd);
int unlink(const char *path);
]]

local C = ffi.C
local Socket = { maximum_request = 64 * 1024, maximum_reply = 192 * 1024 }
local Server = {}
Server.__index = Server
local maximum_clients = 16
local timeout_seconds = 2.5
local interrupted, would_block = 4, 35

local function open(name, listener)
  if type(name) ~= "string" or #name > 32 or not name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$") then
    return nil, "control name must contain 1–32 letters, digits, underscores or hyphens"
  end
  local native = require("kiwi.ffi.wgpu").surface
  local path = ffi.new("char[104]")
  local fd = native.kiwi_darwin_control_open(name, listener and 1 or 0, path, ffi.sizeof(path))
  if fd < 0 then
    if listener then
      local target = path[0] ~= 0 and ffi.string(path) or "/tmp/kiwi-control-<uid>"
      return nil, "could not bind the control name at " .. target
    end
    return nil, "could not connect to the named Kiwi instance"
  end
  return fd, ffi.string(path), native
end

local function send(fd, data, offset)
  local count = tonumber(C.write(fd, ffi.cast("const char *", data) + offset, #data - offset))
  if count > 0 then return offset + count end
  local reason = ffi.errno()
  if count < 0 and (reason == would_block or reason == interrupted) then return offset end
end

-- A connection carries one request and one reply. End-of-stream marks each
-- boundary and the extra byte detects oversized input before it can run.
local function receive(fd, buffer, used, limit)
  local count = tonumber(C.read(fd, buffer + used, limit + 1 - used))
  if count == 0 then return used, "done" end
  if count > 0 and used + count <= limit then return used + count, "more" end
  local reason = ffi.errno()
  if count < 0 and (reason == would_block or reason == interrupted) then return used, "wait" end
  return used, "invalid"
end

local function wait(fd, events, deadline)
  local descriptor = ffi.new("struct kiwi_darwin_control_poll[1]")
  descriptor[0].fd, descriptor[0].events = fd, events
  repeat
    local remaining = math.ceil((deadline - Metrics.monotonic_seconds()) * 1000)
    if remaining <= 0 then return false end
    local count = C.poll(descriptor, 1, remaining)
    if count >= 0 or ffi.errno() ~= interrupted then return count > 0 end
  until false
end

local function exchange(fd, packet, timeout)
  local deadline = Metrics.monotonic_seconds() + (timeout or timeout_seconds)
  local sent = 0
  while sent < #packet do
    if not wait(fd, 4, deadline) then return nil, "could not submit the control request" end
    sent = send(fd, packet, sent)
    if sent == nil then return nil, "could not submit the control request" end
  end
  if C.shutdown(fd, 1) ~= 0 then return nil, "could not finish the control request" end
  local buffer = ffi.new("char[?]", Socket.maximum_reply + 1)
  local used, status = 0, "more"
  while wait(fd, 1, deadline) do
    used, status = receive(fd, buffer, used, Socket.maximum_reply)
    if status == "done" and used > 0 then return ffi.string(buffer, used) end
    if status == "invalid" or status == "done" then return nil, "invalid control reply" end
  end
  return nil, string.format("Kiwi closed the connection or did not reply within %g seconds", timeout or timeout_seconds)
end

-- `timeout` defaults to 2.5 seconds; event reads that wait pass their wait
-- plus a margin.
function Socket.request(name, packet, timeout)
  if #packet == 0 or #packet > Socket.maximum_request then return nil, "control request exceeds the packet limit" end
  local fd, reason = open(name, false)
  if not fd then return nil, reason end
  local reply, failure = exchange(fd, packet, timeout)
  C.close(fd)
  return reply, failure
end

-- Every control name in use, sorted. One may be left over from a Kiwi that was killed.
function Socket.names()
  local buffer, names = ffi.new("char[16384]"), {}
  if require("kiwi.ffi.wgpu").surface.kiwi_darwin_control_names(buffer, 16384) == 0 then return names end
  for name in ffi.string(buffer):gmatch("[^\n]+") do if #name <= 32 and name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$") then names[#names + 1] = name end end
  table.sort(names)
  return names
end

function Socket.listen(name)
  local fd, path, native = open(name, true)
  if not fd then return nil, path end
  return setmetatable({ fd = fd, path = path, native = native, clients = {}, count = 0,
    maximum_reply = Socket.maximum_reply, fds = ffi.new("int[?]", maximum_clients + 1),
    interests = ffi.new("uint8_t[?]", maximum_clients + 1) }, Server)
end

function Server:timeout(timeout)
  -- The manager calls this only after initializing GLFW. Use the existing
  -- process-wide event wake and poll periodically only if it cannot arm.
  if self.watch == nil then
    local watch = self.native.kiwi_surface_create_pty_watch()
    self.watch = watch ~= nil and watch or false
  end
  local count, now = 1, Metrics.monotonic_seconds()
  self.fds[0], self.interests[0] = self.fd, 1
  if self.count >= maximum_clients then count = 0 end -- the others wait in the system's queue, which must not wake Kiwi
  for fd, client in pairs(self.clients) do
    if client.parked then
      -- A waiting client has sent its whole request and its read side is
      -- at end-of-stream, so it is not watched; only its wake time matters.
      timeout = math.min(timeout, math.max(0, client.wake - now))
    else
      self.fds[count], self.interests[count] = fd, client.reply and 2 or 1
      timeout = math.min(timeout, math.max(0, client.deadline - now))
      count = count + 1
    end
  end
  if not self.watch or self.native.kiwi_pty_watch_update_events(self.watch, self.fds, self.interests, count) == 0 then
    return math.min(timeout, 0.05)
  end
  return timeout
end

local function forget(self, fd)
  local client = self.clients[fd]
  self.clients[fd] = nil
  self.count = self.count - 1
  C.close(fd)
  if client and client.parked and self.on_forget then self.on_forget(client) end
end

local function answer(self, fd, client, handle, now)
  local reply, wake = handle(client.packet, client)
  if reply == nil then
    -- The request waits for events: keep the connection until `wake`.
    client.parked, client.wake, client.deadline = true, wake, wake + timeout_seconds
    return
  end
  client.parked, client.reply = nil, reply
  client.deadline = math.max(client.deadline, now + timeout_seconds)
  if #reply == 0 or #reply > Socket.maximum_reply then forget(self, fd) end
end

-- Re-run waiting requests, for example after new events arrived.
function Server:retry(handle, on_forget)
  self.on_forget = on_forget
  local now = Metrics.monotonic_seconds()
  for fd, client in pairs(self.clients) do
    if client.parked then
      answer(self, fd, client, handle, now)
      if self.clients[fd] and client.reply then
        client.sent = send(fd, client.reply, client.sent)
        if client.sent == nil or client.sent == #client.reply then forget(self, fd) end
      end
    end
  end
end

function Server:drain(handle, on_forget)
  self.on_forget = on_forget
  local now = Metrics.monotonic_seconds()
  -- A client that gave up waiting frees its place, before others are let in.
  for fd, client in pairs(self.clients) do if client.parked and self.native.kiwi_darwin_control_gone(fd) ~= 0 then forget(self, fd) end end
  for _ = 1, maximum_clients do
    if self.count >= maximum_clients then break end
    local fd = self.native.kiwi_darwin_control_accept(self.fd)
    if fd < 0 then break end
    self.clients[fd] = { used = 0, sent = 0, deadline = now + timeout_seconds }
    self.count = self.count + 1
  end
  for fd, client in pairs(self.clients) do
    if client.deadline <= now then
      forget(self, fd)
    else
      if client.parked then
        if now >= client.wake then answer(self, fd, client, handle, now) end
      elseif not client.reply then
        local status
        client.buffer = client.buffer or ffi.new("char[?]", Socket.maximum_request + 1)
        repeat
          client.used, status = receive(fd, client.buffer, client.used, Socket.maximum_request)
        until status ~= "more"
        if status == "done" and client.used > 0 and self.native.kiwi_darwin_control_gone(fd) == 0 then -- what nobody waits for any more does not run
          client.packet, client.buffer = ffi.string(client.buffer, client.used), nil
          answer(self, fd, client, handle, now)
        elseif status ~= "wait" then
          forget(self, fd)
        end
      end
      if self.clients[fd] and client.reply then
        client.sent = send(fd, client.reply, client.sent)
        if client.sent == nil or client.sent == #client.reply then forget(self, fd) end
      end
    end
  end
end

function Server:close()
  if self.watch then self.native.kiwi_pty_watch_destroy(self.watch) end
  for fd in pairs(self.clients) do forget(self, fd) end
  C.close(self.fd)
  C.unlink(self.path)
end

return Socket
