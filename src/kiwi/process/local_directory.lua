-- Native-free helpers for deciding whether a shell-reported directory is local.
-- Kept apart from kiwi.process.pty so pure input code can use them without
-- loading the native PTY bridge.
local ffi = require("ffi")
local ShellMetadata = require("kiwi.terminal.shell_integration")

ffi.cdef[[
int gethostname(char* name, unsigned long length);
]]

local LocalDirectory = {}

function LocalDirectory.hostname()
  local buffer = ffi.new("char[256]")
  if ffi.C.gethostname(buffer, 256) ~= 0 then return nil end
  local raw = ffi.string(buffer, 256)
  local terminator = raw:find("\0", 1, true)
  if terminator == nil or terminator == 1 then return nil end
  return raw:sub(1, terminator - 1)
end

function LocalDirectory.path(directory)
  return ShellMetadata.local_path(directory, LocalDirectory.hostname())
end

return LocalDirectory
