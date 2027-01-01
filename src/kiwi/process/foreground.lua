-- Which programs a terminal runs in front, and whether what they print may come from somewhere
-- else: another Mac over SSH, a container, or a multiplexer that hides what runs inside it.
local ffi = require("ffi")

ffi.cdef[[
typedef struct { uint32_t pid, parent, group, status; char name[16]; uint32_t other[8]; } KiwiShortProcess;
int tcgetpgrp(int fd);
int proc_listpgrppids(int group, void* buffer, int bytes);
int proc_pidinfo(int pid, int flavor, uint64_t argument, void* buffer, int bytes);
]]

local Foreground = {}
local pids, info, capacity = ffi.new("int[64]"), ffi.new("KiwiShortProcess[1]"), 64
local short_info = 13 -- PROC_PIDT_SHORTBSDINFO, which also answers for other users
local folders, folder_info, folder_offset = ffi.new("char[2352]"), 9, 152 -- struct proc_vnodepathinfo, PROC_PIDVNODEPATHINFO, its pvi_cdir.vip_path

Foreground.remote_programs = {}
for name in ([[ssh slogin autossh sshpass mosh mosh-client telnet rsh rlogin docker podman nerdctl kubectl orbctl limactl colima vagrant
  multipass machinectl lxc tmux zellij kiwi-ssh]]):gmatch("%S+") do Foreground.remote_programs[name] = true end
for name in ("et oc container orb lima screen"):gmatch("%S+") do Foreground.remote_programs[name] = "first" end -- plain words when not the command itself

-- Whether a command line starts one of these. An alias goes unseen here; the running program does not.
function Foreground.command_is_remote(line)
  local first = true
  for word in (line or ""):gmatch("[^%s;|&()\"'`]+") do
    local kind = Foreground.remote_programs[word:match("[^/]*$")]
    if kind == true or kind and first then return true end
    first = first and (word:find("=", 1, true) ~= nil or word == "sudo" or word == "$" or word == "%" or word == "❯") -- a prompt may precede it
  end
  return false
end

-- The names of the programs in the terminal's foreground group; nil when macOS does not say.
function Foreground.names(fd)
  local group = fd and ffi.C.tcgetpgrp(fd) or -1
  if group <= 0 then return nil end
  ffi.fill(pids, ffi.sizeof(pids))
  if ffi.C.proc_listpgrppids(group, pids, ffi.sizeof(pids)) <= 0 then return nil end
  local names = {}
  for index = 0, capacity - 1 do
    if pids[index] > 0 then
      if ffi.C.proc_pidinfo(pids[index], short_info, 0, info, ffi.sizeof(info)) ~= ffi.sizeof(info) then return nil end
      names[#names + 1] = ffi.string(info[0].name, 16):match("^[^%z]*")
    end
  end
  return names
end

-- Unknown counts as somewhere else.
function Foreground.is_remote(fd)
  local names = Foreground.names(fd)
  if not names or #names == 0 then return true end
  for _, name in ipairs(names) do if Foreground.remote_programs[name] or name:match("^tmux") then return true end end
  return false
end

-- The folder the program in front runs in, or nil when it is not known or may be somewhere else.
-- A shell reports its folder only at a prompt, so after `cd project && program` that one is old.
function Foreground.directory(fd)
  if Foreground.is_remote(fd) then return nil end
  local group = ffi.C.tcgetpgrp(fd)
  if group <= 0 or ffi.C.proc_pidinfo(group, folder_info, 0, folders, ffi.sizeof(folders)) ~= ffi.sizeof(folders) then return nil end
  local path = ffi.string(folders + folder_offset, 1024):match("^[^%z]*")
  return path:sub(1, 1) == "/" and path or nil
end

return Foreground
