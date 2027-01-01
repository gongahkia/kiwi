local bit = require("bit")
local ffi = require("ffi")
local Log = require("kiwi.diagnostics.log")
local LocalDirectory = require("kiwi.process.local_directory")

ffi.cdef[[
typedef struct { unsigned short ws_row; unsigned short ws_col; unsigned short ws_xpixel; unsigned short ws_ypixel; } KiwiWinsize;
int forkpty(int* amaster, char* name, const void* termp, const KiwiWinsize* winp);
void _exit(int status);
int close(int fd);
int chdir(const char* path);
long readlink(const char* path, char* buffer, unsigned long length);
long write(int fd, const void* buffer, unsigned long count);
int waitpid(int pid, int* status, int options);
int tcgetpgrp(int fd);
int kill(int pid, int sig);
extern char **environ;
int usleep(unsigned int usec);
int kiwi_pty_resize(int fd, unsigned short columns, unsigned short rows,
                    unsigned short pixel_width, unsigned short pixel_height);
int kiwi_pty_set_nonblocking(int fd);
int kiwi_pty_reading_secret(int fd);
int kiwi_pty_reading_keys(int fd);
int proc_listpgrppids(int group, void *pids, int bytes);
int proc_name(int pid, void *name, uint32_t bytes);
typedef struct { unsigned int calls; int eof; int error_number; } KiwiPtyReadResult;
size_t kiwi_pty_read_available(int fd, unsigned char *buffer, size_t capacity, KiwiPtyReadResult *result);
typedef struct KiwiPtyReader KiwiPtyReader;
KiwiPtyReader *kiwi_pty_reader_new(int master, int *ready_fd);
size_t kiwi_pty_reader_take(KiwiPtyReader *reader, unsigned char *buffer, size_t capacity, KiwiPtyReadResult *result);
void kiwi_pty_reader_limit(KiwiPtyReader *reader, size_t limit);
size_t kiwi_pty_reader_backlog(KiwiPtyReader *reader, double *waited_ms);
void kiwi_pty_reader_gather(KiwiPtyReader *reader, size_t target, unsigned int timeout_us, unsigned int quiet_us);
void kiwi_pty_reader_destroy(KiwiPtyReader *reader);
int kiwi_child_watch_open(int pid);
typedef struct { int fd; short events; short revents; } KiwiPollFd;
int poll(KiwiPollFd *fds, unsigned int count, int timeout_ms);
int kiwi_execvpe(const char* file, char* const argv[], char* const envp[]);
]]

local root = os.getenv("KIWI_ROOT") or "."
local native_path = os.getenv("KIWI_SURFACE_LIB") or root .. "/.build/native/libkiwi_surface.dylib"
local native_ok, native = pcall(ffi.load, native_path)
if not native_ok then
  error("Unable to load Kiwi native bridge at " .. native_path .. "; run make native: " .. tostring(native))
end

local util_ok, util = pcall(ffi.load, "System")
if not util_ok then
  error("Unable to load libSystem for forkpty: " .. tostring(util))
end

local Pty = {}
Pty.__index = Pty
Pty.maximum_working_directory_bytes = 2048

local constants = {
  eagain = 35,
  eintr = 4,
  eio = 5,
  echild = 10,
  wnohang = 1,
  sighup = 1,
}

local function errno_message(prefix)
  return string.format("%s: errno %d", prefix, ffi.errno())
end

local function validate_command(command)
  assert(type(command) == "table" and #command > 0, "PTY command must contain an executable")
  for index, argument in ipairs(command) do
    assert(type(argument) == "string" and not argument:find("\0", 1, true), "PTY argument " .. index .. " must be a NUL-free string")
  end
end

local function validate_working_directory(options)
  if options == nil then return nil end
  assert(type(options) == "table", "PTY options must be a table")
  local cwd = options.cwd
  if cwd == nil then return nil end
  assert(type(cwd) == "string" and #cwd <= Pty.maximum_working_directory_bytes and cwd:sub(1, 1) == "/" and not cwd:find("\0", 1, true), "PTY working directory must be an absolute NUL-free path no longer than 2048 bytes")
  return cwd
end

local function build_environment(overrides)
  local entries = {}
  local positions = {}
  local source = ffi.C.environ
  local index = 0
  while source[index] ~= nil do
    local entry = ffi.string(source[index])
    local separator = entry:find("=", 1, true)
    local name = separator and entry:sub(1, separator - 1) or entry
    local position = positions[name]
    if position then
      entries[position] = entry
    else
      positions[name] = #entries + 1
      entries[#entries + 1] = entry
    end
    index = index + 1
  end
  for name, value in pairs(overrides) do
    local position = positions[name]
    if value == false then
      if position then entries[position] = false end
    elseif position then
      entries[position] = name .. "=" .. value
    else
      positions[name] = #entries + 1
      entries[#entries + 1] = name .. "=" .. value
    end
  end

  local count = 0
  for _, entry in ipairs(entries) do
    if entry then count = count + 1 end
  end
  local environment = ffi.new("char *[?]", count + 1)
  local buffers = {}
  local output = 0
  for _, entry in ipairs(entries) do
    if entry then
      local buffer = ffi.new("char[?]", #entry + 1)
      ffi.copy(buffer, entry)
      buffers[#buffers + 1] = buffer
      environment[output] = buffer
      output = output + 1
    end
  end
  return environment, buffers
end

function Pty.default_command()
  local shell = os.getenv("SHELL")
  if shell and shell:sub(1, 1) == "/" and not shell:find("\0", 1, true) then
    return { shell }
  end
  return { "/bin/sh" }
end

local function pixel_size(columns, rows, cell_width, cell_height)
  if not cell_width or not cell_height then return 0, 0 end
  local width, height = columns * cell_width, rows * cell_height
  if width > 65535 or height > 65535 then return 0, 0 end
  return width, height
end

local shells = {}
for name in ("sh bash zsh fish dash ksh csh tcsh nu elvish xonsh pwsh login"):gmatch("%S+") do shells[name] = true end
local function is_interactive_shell(command)
  if not shells[(command[1]:match("[^/]*$"):gsub("^%-", ""))] then return false end
  if command[2] and command[2]:sub(1, 1) ~= "-" then return false end -- a script
  for index = 2, #command do if command[index]:match("^%-%l*c$") then return false end end
  return true
end

function Pty.spawn(command, columns, rows, environment, options)
  validate_command(command)
  assert(columns > 0 and rows > 0 and columns <= 65535 and rows <= 65535, "PTY dimensions must fit winsize")
  environment = environment or {}
  local cwd = validate_working_directory(options)
  for name, value in pairs(environment) do
    assert(name:match("^[A-Za-z_][A-Za-z0-9_]*$") and (value == false or (type(value) == "string" and not value:find("\0", 1, true))), "invalid PTY environment entry")
  end

  if cwd ~= nil and type(environment.PWD) ~= "string" then
    -- chdir alone leaves the inherited PWD naming Kiwi's own directory.
    -- Shells repair it, but programs started directly (yazi, editors) trust it.
    local copy = {}
    for name, value in pairs(environment) do copy[name] = value end
    copy.PWD = cwd
    environment = copy
  end

  local argv = ffi.new("char *[?]", #command + 1)
  for index, argument in ipairs(command) do
    argv[index - 1] = ffi.cast("char *", argument)
  end
  local child_environment, child_environment_buffers = build_environment(environment)
  local master = ffi.new("int[1]")
  local width, height = pixel_size(columns, rows, options and options.cell_width, options and options.cell_height)
  local size = ffi.new("KiwiWinsize", { ws_row = rows, ws_col = columns, ws_xpixel = width, ws_ypixel = height })
  local pid = util.forkpty(master, nil, nil, size)
  if pid < 0 then
    error(errno_message("forkpty"))
  end
  if pid == 0 then
    if cwd ~= nil and ffi.C.chdir(cwd) ~= 0 then
      local message = "Kiwi: cannot enter the requested working directory\r\n"
      ffi.C.write(2, message, #message)
      ffi.C._exit(126)
    end
    native.kiwi_execvpe(argv[0], argv, child_environment)
    ffi.C._exit(127)
  end

  if native.kiwi_pty_set_nonblocking(master[0]) ~= 0 then
    local message = errno_message("fcntl O_NONBLOCK")
    ffi.C.close(master[0])
    ffi.C.kill(-pid, constants.sighup)
    error(message)
  end
  local exit_fd = native.kiwi_child_watch_open(pid)
  return setmetatable({
    fd = master[0],
    exit_fd = exit_fd >= 0 and exit_fd or nil,
    pid = pid,
    shell = is_interactive_shell(command),
    read_buffer = ffi.new("uint8_t[8192]"),
    read_result = ffi.new("KiwiPtyReadResult[1]"),
    pending = "",
    pending_offset = 1,
    eof = false,
    exited = false,
    exit_status = nil,
    bytes_read = 0,
    bytes_written = 0,
    last_read_bytes = 0,
    last_read_calls = 0,
  }, Pty)
end

Pty.local_hostname = LocalDirectory.hostname

function Pty.local_working_directory(directory)
  return LocalDirectory.path(directory)
end

-- Output the reader thread has and Kiwi does not yet: bytes and milliseconds waited.
function Pty:backlog()
  if not self.reader then return 0, 0 end
  local waited = ffi.new("double[1]")
  return tonumber(native.kiwi_pty_reader_backlog(self.reader, waited)), waited[0]
end

-- Output is processed `bytes` at a time from now on, so read no further ahead than that.
function Pty:set_block(bytes)
  self.block = bytes
  if self.reader then native.kiwi_pty_reader_limit(self.reader, bytes) end
end

-- Let the reader thread collect up to `bytes`, for at most `seconds`.
function Pty:gather(bytes, seconds)
  if self.reader and seconds > 0 then native.kiwi_pty_reader_gather(self.reader, bytes, seconds * 1e6, 300) end
end

local large_buffer
Pty.reader_bytes = 2 * 1024 * 1024 -- KIWI_PTY_READER_CAPACITY in surface.c

function Pty:start_reader()
  assert(self.fd ~= nil and not self.eof and self.reader == nil, "reader requires an open PTY")
  local ready_fd = ffi.new("int[1]")
  local reader = native.kiwi_pty_reader_new(self.fd, ready_fd)
  if reader == nil then return nil, errno_message("PTY reader") end
  self.reader = reader
  large_buffer = large_buffer or ffi.new("uint8_t[?]", Pty.reader_bytes)
  self.read_buffer, self.read_capacity = large_buffer, Pty.reader_bytes -- shared: it is empty again after every read
  self.read_fd = tonumber(ready_fd[0])
  Log.event("pty", "reader-started", { pid = self.pid })
  return true
end

function Pty:read_available(max_bytes)
  if self.fd == nil or self.eof then
    self.last_read_bytes = 0
    self.last_read_calls = 0
    self.read_budget_exhausted = false
    return ""
  end
  if max_bytes ~= nil then
    assert(type(max_bytes) == "number" and max_bytes > 0 and max_bytes == math.floor(max_bytes), "PTY read budget must be a positive integer")
  end
  local remaining = max_bytes or math.huge
  local chunks
  local bytes_read = 0
  local read_calls = 0
  local buffered
  while remaining > 0 do
    local requested = math.min(self.read_capacity or 8192, remaining)
    if self.reader then
      buffered = tonumber(native.kiwi_pty_reader_take(self.reader, self.read_buffer, requested, self.read_result))
    else
      buffered = tonumber(native.kiwi_pty_read_available(self.fd, self.read_buffer, requested, self.read_result))
    end
    local result = self.read_result[0]
    bytes_read = bytes_read + buffered
    self.bytes_read = self.bytes_read + buffered
    read_calls = read_calls + tonumber(result.calls)
    remaining = remaining - buffered
    self.eof = result.eof ~= 0
    if result.error_number ~= 0 then error(string.format("PTY read failed: errno %d", result.error_number)) end
    if remaining == 0 or buffered < requested or self.eof then break end
    chunks = chunks or {}
    chunks[#chunks + 1] = ffi.string(self.read_buffer, buffered)
  end
  self.last_read_bytes = bytes_read
  self.last_read_calls = read_calls
  self.read_budget_exhausted = max_bytes ~= nil and remaining == 0 and not self.eof
  local tail = ffi.string(self.read_buffer, buffered)
  if chunks == nil then return tail end
  chunks[#chunks + 1] = tail
  return table.concat(chunks)
end

function Pty:try_enqueue(bytes, limit)
  assert(type(bytes) == "string", "PTY input must be a byte string")
  if #bytes == 0 then
    return true
  end
  if #self.pending - self.pending_offset + 1 + #bytes > (limit or 1024 * 1024) then
    return false
  end
  if self.pending_offset > 1 then
    self.pending = self.pending:sub(self.pending_offset)
    self.pending_offset = 1
  end
  self.pending = self.pending .. bytes
  return true
end

-- Input waits here while a program is not reading. False means it was dropped.
Pty.maximum_input_bytes = 34 * 1024 * 1024 -- two of the largest pastes

function Pty:enqueue(bytes)
  return self:try_enqueue(bytes, Pty.maximum_input_bytes)
end

function Pty:flush()
  if self.fd == nil or self.eof then
    self.pending = ""
    self.pending_offset = 1
    return false
  end
  while self.pending_offset <= #self.pending do
    local pointer = ffi.cast("const char *", self.pending) + self.pending_offset - 1
    local amount = tonumber(ffi.C.write(self.fd, pointer, #self.pending - self.pending_offset + 1))
    if amount > 0 then
      self.pending_offset = self.pending_offset + amount
      self.bytes_written = self.bytes_written + amount
    else
      local error_code = ffi.errno()
      if error_code == constants.eagain then
        break
      end
      if error_code == constants.eio then
        -- A PTY master reports EIO when its slave has closed. A terminal
        -- response cannot be delivered after that boundary, so do not turn a
        -- normally exiting child into an application failure. A failed write
        -- does not prove the read buffer is empty: preserve its final output
        -- until read_available observes EOF independently.
        self.pending = ""
        self.pending_offset = 1
        return false
      end
      if error_code ~= constants.eintr then
        error(string.format("PTY write failed: errno %d", error_code))
      end
    end
  end
  if self.pending_offset > #self.pending then
    self.pending = ""
    self.pending_offset = 1
  end
  return true
end

local exchange_poll = ffi.new("KiwiPollFd[2]")

-- Wait until the child takes more input or has written output.
function Pty:wait_exchange(seconds)
  if self.fd == nil or self.eof or seconds <= 0 then return false end
  local reading = self.read_fd -- a reader thread empties the PTY itself
  exchange_poll[0].fd, exchange_poll[0].events, exchange_poll[0].revents = self.fd, reading and 4 or 5, 0 -- POLLIN and POLLOUT.
  exchange_poll[1].fd, exchange_poll[1].events, exchange_poll[1].revents = reading or -1, 1, 0
  return ffi.C.poll(exchange_poll, 2, math.ceil(seconds * 1000)) > 0
end

-- Answer a program's query without waiting for the next frame.
function Pty:reply(bytes)
  self:enqueue(bytes)
  self:flush()
  self.replied = true
end

-- Give a program that is still printing a moment to refill the PTY.
function Pty:wait_output()
  if self.fd == nil or self.eof then return false end
  exchange_poll[0].fd, exchange_poll[0].events, exchange_poll[0].revents = self.read_fd or self.fd, 1, 0 -- POLLIN.
  return ffi.C.poll(exchange_poll, 1, 1) > 0
end

function Pty:resize(columns, rows, cell_width, cell_height)
  assert(columns > 0 and rows > 0 and columns <= 65535 and rows <= 65535, "PTY dimensions must fit winsize")
  if self.fd == nil then
    return false
  end
  local width, height = pixel_size(columns, rows, cell_width, cell_height)
  if native.kiwi_pty_resize(self.fd, columns, rows, width, height) ~= 0 then
    error(errno_message("TIOCSWINSZ"))
  end
  return true
end

local function close_exit_watch(pty)
  if pty.exit_fd ~= nil then
    ffi.C.close(pty.exit_fd)
    pty.exit_fd = nil
  end
end

function Pty:poll_exit()
  if self.exited or self.pid == nil then
    return self.exit_status
  end
  local status = ffi.new("int[1]")
  local result = ffi.C.waitpid(self.pid, status, constants.wnohang)
  if result == 0 then
    return nil
  end
  if result < 0 then
    local error_code = ffi.errno()
    if error_code == constants.eintr then return nil end
    if error_code == constants.echild then
      self.exited = true
      close_exit_watch(self)
      self.exit_status = { kind = "unknown" }
      return self.exit_status
    end
    error(string.format("waitpid failed: errno %d", error_code))
  end
  self.exited = true
  close_exit_watch(self)
  if bit.band(status[0], 0x7f) == 0 then
    self.exit_status = { kind = "exit", code = bit.band(bit.rshift(status[0], 8), 0xff) }
  else
    self.exit_status = { kind = "signal", signal = bit.band(status[0], 0x7f) }
  end
  return self.exit_status
end

-- Whether a program reads a line without showing it, as password prompts do.
function Pty:is_reading_secret()
  return self.fd ~= nil and not self.eof and not self.exited and native.kiwi_pty_reading_secret(self.fd) ~= 0
end

function Pty:is_foreground()
  return self.fd ~= nil and not self.eof and not self.exited and ffi.C.tcgetpgrp(self.fd) == self.pid
end

-- For widget buttons (kiwi.terminal.widgets), whose replies must not reach a shell.
function Pty:foreground_group()
  local group = self.fd ~= nil and not self.eof and not self.exited and ffi.C.tcgetpgrp(self.fd) or -1
  return group > 0 and group or nil
end

function Pty:is_shell(group) return group == self.pid and self.shell end

function Pty:group_exists(group) return ffi.C.kill(-group, 0) == 0 or ffi.errno() == 1 end -- EPERM

local group_pids, process_name = ffi.new("int[64]"), ffi.new("char[64]")

-- A shell started by hand looks like this at its prompt. A script that waits for
-- another program does not.
local function has_only_shells(group)
  local count = ffi.C.proc_listpgrppids(group, group_pids, ffi.sizeof(group_pids))
  for index = 0, math.min(count, 64) - 1 do
    if ffi.C.proc_name(group_pids[index], process_name, 64) > 0 and not shells[ffi.string(process_name)] then return false end
  end
  return true
end

-- Whether this group is in the foreground and takes keys one at a time.
function Pty:reads_keys(group)
  return self:foreground_group() == group and native.kiwi_pty_reading_keys(self.fd) ~= 0
    and (self:is_shell(group) or not has_only_shells(group))
end

function Pty:signal_shutdown(signal)
  -- The terminal may have handed foreground ownership to a job in a
  -- different process group. Signal both groups while the PTY still exists.
  -- Remember it: escalation continues after hangup closes the descriptor.
  local foreground = self.fd and ffi.C.tcgetpgrp(self.fd) or -1
  if foreground > 0 then self.shutdown_foreground = foreground else foreground = self.shutdown_foreground or -1 end
  if foreground > 0 and foreground ~= self.pid then ffi.C.kill(-foreground, signal) end
  ffi.C.kill(-self.pid, signal)
  ffi.C.kill(self.pid, signal)
end

-- Close the master like a terminal hangup. A child blocked writing to a full
-- PTY (Kiwi stopped reading) then gets EIO and can act on SIGHUP; without
-- this, an interactive shell that ignores SIGTERM lasts until SIGKILL. The
-- exit watch stays open so the scheduler can still reap the child.
function Pty:hangup()
  if self.reader then
    native.kiwi_pty_reader_destroy(self.reader)
    self.reader, self.read_fd = nil, nil
  end
  if self.fd ~= nil then
    ffi.C.close(self.fd)
    self.fd = nil
  end
end

function Pty:close_descriptors()
  close_exit_watch(self)
  if self.reader then
    native.kiwi_pty_reader_destroy(self.reader)
    self.reader, self.read_fd = nil, nil
  end
  if self.fd ~= nil then
    ffi.C.close(self.fd)
    self.fd = nil
  end
end

function Pty.shutdown_queue()
  local clock = require("kiwi.bench.process_metrics").monotonic_seconds
  return require("kiwi.process.child_shutdown").new(clock, function(delay)
    ffi.C.usleep(math.ceil(delay * 1000000))
  end)
end

function Pty.shutdown_all(ptys)
  local queue = Pty.shutdown_queue()
  for _, pty in ipairs(ptys) do queue:add(pty) end
  queue:finish()
  for pty in pairs(queue.pending) do
    -- A synchronous caller has no scheduler to keep polling. Preserve its
    -- bounded exit status while leaving waitpid available on the PTY object.
    pty.exit_status = { kind = "unknown" }
  end
end

function Pty:shutdown()
  Pty.shutdown_all({ self })
end

return Pty
