local ffi = require("ffi")
if ffi.os == "OSX" then return require("kiwi.platform.control_socket_macos") end
local bit = require("bit")

ffi.cdef[[
struct kiwi_control_address { uint16_t family; char path[108]; };
struct kiwi_control_peer { int pid; unsigned int uid; unsigned int gid; };
struct kiwi_control_poll { int fd; short events; short revents; };
int socket(int domain, int type, int protocol);
int bind(int fd, const void *address, unsigned int length);
int connect(int fd, const void *address, unsigned int length);
int listen(int fd, int backlog);
int accept4(int fd, void *address, void *length, int flags);
int getsockopt(int fd, int level, int name, void *value, unsigned int *length);
long send(int fd, const void *data, size_t length, int flags);
long recv(int fd, void *data, size_t length, int flags);
int poll(struct kiwi_control_poll *fds, unsigned long count, int timeout);
int close(int fd);
int unlink(const char *path);
unsigned int geteuid(void);
unsigned int g_unix_fd_add_full(int priority, int fd, int condition,
  int (*callback)(int, int, void *), void *data, void *destroy);
int g_source_remove(unsigned int tag);
int64_t g_get_monotonic_time(void);
void *g_file_new_for_path(const char *path);
void *g_file_query_info(void *file, const char *attributes, int flags, void *cancellable, void *error);
unsigned int g_file_info_get_attribute_uint32(void *info, const char *attribute);
int g_file_info_get_file_type(void *info);
void g_object_unref(void *object);
]]

local Socket = { maximum_request = 4096, maximum_reply = 192 * 1024 }
local Server = {}
Server.__index = Server
local C = ffi.C
local nonblock, cloexec = 0x800, 0x80000
local msg_trunc, msg_nosignal = 0x20, 0x4000
local io_in, io_err, io_hup = 1, 8, 16
local keep, remove = 1, 0
local glib, gio, gobject

local function address(name)
  if ffi.os ~= "Linux" then return nil, "workspace control is available on Linux" end
  if type(name) ~= "string" or #name > 32 or not name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$") then
    return nil, "control name must contain 1–32 letters, digits, underscores or hyphens"
  end
  local runtime = os.getenv("XDG_RUNTIME_DIR")
  if not runtime or runtime:sub(1, 1) ~= "/" then return nil, "XDG_RUNTIME_DIR must be an absolute private directory" end
  local path = runtime:gsub("/+$", "") .. "/kiwi-control-" .. name .. ".sock"
  if #path >= 108 then return nil, "control socket path is too long" end
  gio = gio or ffi.load("libgio-2.0.so.0")
  gobject = gobject or ffi.load("libgobject-2.0.so.0")
  local file = gio.g_file_new_for_path((runtime:gsub("/+$", "")))
  local info = gio.g_file_query_info(file, "standard::type,unix::uid,unix::mode", 1, nil, nil)
  gobject.g_object_unref(file)
  if info == nil then return nil, "could not inspect XDG_RUNTIME_DIR" end
  local private = gio.g_file_info_get_file_type(info) == 2
    and gio.g_file_info_get_attribute_uint32(info, "unix::uid") == C.geteuid()
    and bit.band(gio.g_file_info_get_attribute_uint32(info, "unix::mode"), 511) == 448
  gobject.g_object_unref(info)
  if not private then return nil, "XDG_RUNTIME_DIR must be a directory owned by the current user with mode 0700" end
  local result = ffi.new("struct kiwi_control_address", 1)
  ffi.copy(result.path, path)
  return result, path
end

local function same_user(fd)
  local peer = ffi.new("struct kiwi_control_peer[1]")
  local length = ffi.new("unsigned int[1]", ffi.sizeof(peer[0]))
  return C.getsockopt(fd, 1, 17, peer, length) == 0 and length[0] == ffi.sizeof(peer[0])
    and peer[0].uid == C.geteuid()
end

local function new_socket()
  return C.socket(1, bit.bor(5, nonblock, cloexec), 0)
end

local function receive(fd, buffer, limit)
  local bytes = tonumber(C.recv(fd, buffer, limit, msg_trunc))
  if bytes < 0 and (ffi.errno() == 11 or ffi.errno() == 4) then return nil, "pending" end
  if bytes <= 0 or bytes > limit then return nil, "invalid control packet" end
  return ffi.string(buffer, bytes)
end

local function wait(fd, events)
  local descriptor = ffi.new("struct kiwi_control_poll[1]")
  descriptor[0].fd, descriptor[0].events = fd, events
  return C.poll(descriptor, 1, 2500) > 0 and bit.band(descriptor[0].revents, events) ~= 0
end

function Socket.request(name, packet)
  if #packet == 0 or #packet > Socket.maximum_request then return nil, "control request exceeds the packet limit" end
  local target, path = address(name)
  if not target then return nil, path end
  local fd = new_socket()
  if fd < 0 then return nil, "could not create a control socket" end
  local reply, reason
  if C.connect(fd, target, 2 + #path + 1) ~= 0 or not same_user(fd) then
    reason = "could not connect to the named Kiwi instance"
  elseif C.send(fd, packet, #packet, msg_nosignal) ~= #packet then
    reason = "could not submit the control request"
  elseif wait(fd, io_in) then
    reply, reason = receive(fd, ffi.new("char[?]", Socket.maximum_reply), Socket.maximum_reply)
  else
    reason = "Kiwi closed the connection or did not reply within 2.5 seconds"
  end
  C.close(fd)
  return reply, reason
end

local function forget(self, fd)
  self.clients[fd] = nil
  self.count = self.count - 1
  C.close(fd)
end

function Socket.listen(name)
  local target, path = address(name)
  if not target then return nil, path end
  local fd = new_socket()
  if fd < 0 then return nil, "could not create a control listener" end
  if C.bind(fd, target, 2 + #path + 1) ~= 0 then
    C.close(fd)
    return nil, "could not bind the control name at " .. path
  end
  if C.listen(fd, 16) ~= 0 then
    C.close(fd)
    C.unlink(path)
    return nil, "could not listen on the control socket"
  end
  glib = glib or ffi.load("libglib-2.0.so.0")
  local server = setmetatable({
    fd = fd, path = path, maximum_reply = Socket.maximum_reply, clients = {}, count = 0, requests = {},
    buffer = ffi.new("char[?]", Socket.maximum_request),
  }, Server)
  server.on_client = ffi.cast("int(*)(int,int,void*)", function(client)
    local packet, reason = receive(client, server.buffer, Socket.maximum_request)
    if reason == "pending" then return keep end
    if packet then
      server.clients[client].source = nil
      server.requests[#server.requests + 1] = { fd = client, packet = packet }
    else
      forget(server, client)
    end
    return remove
  end)
  server.on_listener = ffi.cast("int(*)(int,int,void*)", function(listener)
    for _ = 1, 16 do
      local client = C.accept4(listener, nil, nil, bit.bor(nonblock, cloexec))
      if client < 0 then break end
      if server.count == 16 or not same_user(client) then
        C.close(client)
      else
        server.clients[client] = {
          source = glib.g_unix_fd_add_full(0, client, bit.bor(io_in, io_err, io_hup), server.on_client, nil, nil),
          deadline = tonumber(glib.g_get_monotonic_time()) + 2500000,
        }
        server.count = server.count + 1
      end
    end
    return keep
  end)
  server.source = glib.g_unix_fd_add_full(0, fd, io_in, server.on_listener, nil, nil)
  return server
end

function Server:timeout(timeout)
  return self.count > 0 and math.min(timeout, 0.25) or timeout
end

function Server:drain(handle)
  for _, request in ipairs(self.requests) do
    local packet = handle(request.packet)
    if #packet <= Socket.maximum_reply then
      C.send(request.fd, packet, #packet, msg_nosignal)
    end
    forget(self, request.fd)
  end
  self.requests = {}
  if self.count == 0 then return end
  local now = tonumber(glib.g_get_monotonic_time())
  for fd, client in pairs(self.clients) do
    if now >= client.deadline then
      glib.g_source_remove(client.source)
      forget(self, fd)
    end
  end
end

function Server:close()
  glib.g_source_remove(self.source)
  for fd, client in pairs(self.clients) do
    if client.source then glib.g_source_remove(client.source) end
    forget(self, fd)
  end
  C.close(self.fd)
  C.unlink(self.path)
  self.on_client:free()
  self.on_listener:free()
end

return Socket
