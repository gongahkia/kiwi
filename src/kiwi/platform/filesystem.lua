local ffi = require("ffi")

ffi.cdef[[
int mkdir(const char *path, unsigned int mode);
int open(const char *path, int flags, ...);
long write(int file_descriptor, const void *buffer, unsigned long count);
int fsync(int file_descriptor);
int close(int file_descriptor);
int unlink(const char *path);
int link(const char *oldpath, const char *newpath);
int rmdir(const char *path);
char *mkdtemp(char *template);
int access(const char *path, int mode);
char *realpath(const char *path, char *resolved_path);
int rename(const char *oldpath, const char *newpath);
int copyfile(const char *from, const char *to, void *state, unsigned int flags);
]]

local Filesystem = {}

Filesystem.maximum_path_bytes = 4096

function Filesystem.realpath(path)
  if #path > Filesystem.maximum_path_bytes or path:find("%z") then return nil end
  local buffer = ffi.new("char[?]", Filesystem.maximum_path_bytes + 1)
  if ffi.C.realpath(path, buffer) == nil then return nil end
  return ffi.string(buffer)
end

-- "file", "dir" or nil. Asks for no contents, so a pipe or device cannot block it.
function Filesystem.kind(path)
  if #path > Filesystem.maximum_path_bytes or path:find("%z") or ffi.C.access(path, 0) ~= 0 then return nil end
  return ffi.C.access(path .. "/.", 0) == 0 and "dir" or "file"
end

local errno_exists = 17
local open_write_only = 1
local open_create = 0x0200
local open_exclusive = 0x0800
local file_mode_user_read_write = ffi.new("int", 0x180)

local function valid_path(path)
  return type(path) == "string" and path:sub(1, 1) == "/" and #path <= Filesystem.maximum_path_bytes
    and not path:find("\0", 1, true)
end

local function parent_directories(path)
  local parent = path:match("^(.*)/[^/]+$")
  if parent == nil or parent == "" or parent == "/" then return {} end
  local directories = {}
  local current = ""
  for component in parent:gmatch("[^/]+") do
    current = current .. "/" .. component
    directories[#directories + 1] = current
  end
  return directories
end

local function system_mkdir(path)
  if ffi.C.mkdir(path, 0x1c0) == 0 or ffi.errno() == errno_exists then return true end
  return false, "mkdir failed for " .. path .. " (errno " .. ffi.errno() .. ")"
end

local function system_create(path, contents)
  local descriptor = ffi.C.open(path, open_write_only + open_create + open_exclusive, file_mode_user_read_write)
  if descriptor < 0 then
    if ffi.errno() == errno_exists then return true, "exists" end
    return false, "exclusive create failed for " .. path .. " (errno " .. ffi.errno() .. ")"
  end
  local written = 0
  local source = ffi.cast("const unsigned char *", contents)
  while written < #contents do
    local count = ffi.C.write(descriptor, source + written, #contents - written)
    if count <= 0 then
      local error_number = ffi.errno()
      ffi.C.close(descriptor)
      ffi.C.unlink(path)
      return false, "write failed for " .. path .. " (errno " .. error_number .. ")"
    end
    written = written + tonumber(count)
  end
  if ffi.C.fsync(descriptor) ~= 0 then
    local error_number = ffi.errno()
    ffi.C.close(descriptor)
    ffi.C.unlink(path)
    return false, "sync failed for " .. path .. " (errno " .. error_number .. ")"
  end
  if ffi.C.close(descriptor) ~= 0 then
    local error_number = ffi.errno()
    ffi.C.unlink(path)
    return false, "close failed for " .. path .. " (errno " .. error_number .. ")"
  end
  return true, "created"
end

local system_operations = {
  create = system_create,
  mkdir = system_mkdir,
}

function Filesystem.ensure_new_file(path, contents, operations)
  assert(valid_path(path), "configuration path must be an absolute NUL-free path within " .. Filesystem.maximum_path_bytes .. " bytes")
  assert(type(contents) == "string" and not contents:find("\0", 1, true), "configuration template must be a NUL-free string")
  operations = operations or system_operations
  assert(type(operations.mkdir) == "function" and type(operations.create) == "function", "configuration filesystem operations are incomplete")
  for _, directory in ipairs(parent_directories(path)) do
    local created, reason = operations.mkdir(directory)
    if not created then return false, reason end
  end
  return operations.create(path, contents)
end

function Filesystem.write_new_file(path, contents)
  if not valid_path(path) or path:find("%c") or path:sub(-1) == "/" then
    return nil, "Enter an absolute file path."
  end
  local parent = path:match("^(.*)/[^/]+$")
  local directory = ffi.new("char[?]", #parent + 24, parent .. "/.kiwi-save-XXXXXX")
  if ffi.C.mkdtemp(directory) == nil then return nil, "Could not create a temporary file in the destination folder." end
  local temporary = ffi.string(directory) .. "/template"
  local written, reason = system_create(temporary, contents)
  if written and ffi.C.link(temporary, path) ~= 0 then
    written = false
    reason = ffi.errno() == errno_exists and "A file already exists at this path." or "Could not save the file to this path."
  end
  ffi.C.unlink(temporary)
  ffi.C.rmdir(directory)
  return written, reason
end

-- Put new contents in an existing file in one step, so a crash leaves the old or the new ones.
-- A link keeps pointing where it did, and permissions and attributes stay.
function Filesystem.replace_file(path, contents)
  local target = valid_path(path) and Filesystem.realpath(path)
  if not target or Filesystem.kind(target) ~= "file" then return nil, "no such file: " .. tostring(path) end
  if ffi.C.access(target, 2) ~= 0 then return nil, "the file is read-only" end
  local directory = ffi.new("char[?]", #target + 24, target:match("^(.*)/[^/]+$") .. "/.kiwi-save-XXXXXX")
  if ffi.C.mkdtemp(directory) == nil then return nil, "the folder is read-only" end
  local temporary = ffi.string(directory) .. "/file"
  local written, reason = system_create(temporary, contents)
  if written and ffi.C.copyfile(target, temporary, nil, 7) ~= 0 then written, reason = false, "could not keep the file's permissions" end -- ACL, mode and attributes
  if written and ffi.C.rename(temporary, target) ~= 0 then written, reason = false, "could not replace the file" end
  ffi.C.unlink(temporary)
  ffi.C.rmdir(directory)
  return written, reason
end

return Filesystem
