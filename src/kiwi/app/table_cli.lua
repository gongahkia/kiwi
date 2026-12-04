local Table = require("kiwi.terminal.command_table")
local ffi = require("ffi")
ffi.cdef[[long read(int fd, void *buf, unsigned long count);]]

local CLI = {}

function CLI.run()
  local entropy = assert(io.open("/dev/urandom", "rb"))
  local id = assert(entropy:read(8)):gsub(".", function(byte) return string.format("%02x", byte:byte()) end)
  entropy:close()
  local buffer = ffi.new("uint8_t[4096]")
  local function read_chunk()
    while true do
      local bytes = tonumber(ffi.C.read(0, buffer, 4096))
      if bytes > 0 then return ffi.string(buffer, bytes) end
      if bytes == 0 then return nil end
      if ffi.errno() ~= 4 then return nil, "failed to read TSV" end
    end
  end
  local rows, reason = Table.stream(read_chunk, io.stdout, id)
  if not rows then
    io.stderr:write("Kiwi table: ", reason, "\n")
    os.exit(2)
  end
  io.stdout:write(string.format("%d rows ready · Open Result Table\n", rows))
end

return CLI
