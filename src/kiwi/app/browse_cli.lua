-- `kiwi browse`: opens a page beside this shell, or HTML from standard input as it comes.
--
-- Kiwi must know that a person ran this, and not that some text was printed. So the request is a file in a folder that
-- only this user can write to, and the terminal gets no more than its random name.
local ffi = require("ffi")
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")
local Native = require("kiwi.platform.browser") -- this does not load WebKit

ffi.cdef[[
typedef struct { uint8_t size, family; char path[104]; } KiwiBrowsePlace;
int socket(int family, int kind, int protocol);
int kiwi_browse_bind(int fd, const KiwiBrowsePlace* place, unsigned int size) __asm__("bind");
int listen(int fd, int waiting);
int accept(int fd, void* address, void* size);
int fcntl(int fd, int command, ...);
int usleep(unsigned int microseconds);
void arc4random_buf(void* buffer, size_t size);
void* signal(int number, void* handler);
]]
pcall(ffi.cdef, "int isatty(int fd);")
pcall(ffi.cdef, "long read(int fd, void *buffer, unsigned long count);")

local Cli = { wait_seconds = 5 }
Cli.help = [=[Usage: kiwi browse ADDRESS|PORT|FILE|FOLDER
       COMMAND | kiwi browse [--title TEXT] [--network]

Opens a page beside this shell. `kiwi browse 3000` is localhost:3000, and a
folder opens its index.html. With a pipe it shows the HTML that the command
prints, as it is printed.

  --title TEXT   What the address bar says for piped HTML
  --window       Open it in a window of its own
  --private      Without your logins, and forget its own when it closes
  --network      Let piped HTML use the network. It may not otherwise
]=]

local function fail(message) error({ message = message }, 0) end

local function random_name()
  local bytes, name = ffi.new("uint8_t[16]"), {}
  ffi.C.arc4random_buf(bytes, 16)
  for index = 0, 15 do name[#name + 1] = ("%02x"):format(bytes[index]) end
  return table.concat(name)
end

local function parse(arguments)
  local options, index = {}, 2
  while index <= #arguments do
    local argument = arguments[index]
    if argument == "--help" or argument == "-h" then options.help = true
    elseif argument == "--network" or argument == "--window" or argument == "--private" then options[argument:sub(3)] = true
    elseif argument == "--title" then
      index = index + 1; options.title = arguments[index]
      if not options.title then fail("--title needs a text") end
    elseif argument == "-" then options.pipe = true
    elseif argument:sub(1, 2) == "--" then fail("unknown option: " .. argument)
    elseif options.address then fail("one page at a time; quote a name with spaces")
    else options.address = argument end
    index = index + 1
  end
  if options.pipe and options.address then fail("give an address or standard input, not both") end
  if not options.address then options.pipe = options.pipe or ffi.C.isatty(0) == 0 end
  return options
end

local function read_reply(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local text = file:read("*a"); file:close()
  return text
end

-- A socket that Kiwi connects to. The folder it is in keeps others out.
function Cli.listen(path)
  if #path > 103 then return nil end
  local place = ffi.new("KiwiBrowsePlace", { size = 106, family = 1 })
  ffi.copy(place.path, path)
  local file = ffi.C.socket(1, 1, 0)
  if file < 0 or ffi.C.kiwi_browse_bind(file, place, 106) ~= 0 or ffi.C.listen(file, 1) ~= 0 then return nil end
  return file
end

-- Copies standard input to Kiwi as it comes. Ends quietly when the preview is closed.
function Cli.copy(listener)
  ffi.C.signal(13, ffi.cast("void*", 1)) -- SIGPIPE, SIG_IGN
  local file = ffi.C.accept(listener, nil, nil)
  if file < 0 then return end
  local buffer = ffi.new("uint8_t[65536]")
  while true do
    local count = tonumber(ffi.C.read(0, buffer, 65536))
    if count == 0 or count < 0 and ffi.errno() ~= 4 then break end
    local sent = 0
    while sent < count do
      local wrote = tonumber(ffi.C.write(file, buffer + sent, count - sent))
      if wrote < 0 and ffi.errno() ~= 4 then ffi.C.close(file); return end
      sent = sent + math.max(0, wrote)
    end
  end
  ffi.C.close(file)
end

local function run(arguments)
  local options = parse(arguments)
  if options.help then io.stdout:write(Cli.help); return 0 end
  if not options.pipe and not options.address then io.stderr:write(Cli.help); return 2 end
  local inside = os.getenv("TERM_PROGRAM") == "Kiwi" or (os.getenv("TMUX") or "") ~= ""
  if not inside then fail("this is not a Kiwi window") end
  local terminal = io.open("/dev/tty", "wb")
  if not terminal then fail("there is no terminal here") end
  local folder = Native.requests()
  if not folder then fail("this Mac has no temporary folder") end
  ffi.C.mkdir(folder, 0x1c0) -- 0700
  local base = folder .. "/" .. random_name()
  local name = base:match("[^/]+$")
  local function clean() for _, ending in ipairs({ ".json", ".new", ".pipe", ".reply", ".reply.new" }) do os.remove(base .. ending) end end
  local request = { address = options.address, directory = Filesystem.realpath("."), pipe = options.pipe or nil, title = options.title, network = options.network, window = options.window, private = options.private }
  local listener = options.pipe and Cli.listen(base .. ".pipe")
  if options.pipe and not listener then fail("the output could not be passed on") end
  local file = io.open(base .. ".new", "wb")
  if not file then clean(); fail("the request could not be written") end
  file:write(Json.encode(request)); file:close(); os.rename(base .. ".new", base .. ".json")
  local sequence = "\27]5495;" .. name .. "\27\\"
  if (os.getenv("TMUX") or "") ~= "" then sequence = "\27Ptmux;" .. sequence:gsub("\27", "\27\27") .. "\27\\" end
  terminal:write(sequence); terminal:close()
  local reply
  for _ = 1, Cli.wait_seconds * 100 do
    reply = read_reply(base .. ".reply")
    if reply then break end
    ffi.C.usleep(10000)
  end
  clean()
  if reply == "ok" and listener then Cli.copy(listener) end -- Kiwi has connected by now
  if not reply then
    fail((os.getenv("TMUX") or "") ~= "" and "Kiwi did not answer; tmux needs: set -g allow-passthrough on" or "Kiwi did not answer")
  end
  if reply ~= "ok" then fail(reply) end
  return 0
end

function Cli.run(arguments)
  local ok, result = pcall(run, arguments)
  if ok then return result end
  return nil, type(result) == "table" and result.message or tostring(result)
end

return Cli
