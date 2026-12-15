local Utf8 = require("kiwi.terminal.utf8")

local Sessions = {}
local list_format = "kiwi-session|#{pid}|#{start_time}|#{session_id}|#{session_attached}|#{session_name}"

local function label_allowed(label)
  if #label == 0 or #label > 128 or label:find("[%z\1-\31\127]") then return false end
  local valid = true
  local decoder = Utf8.Decoder.new(function(_, _, replaced)
    if replaced then valid = false end
  end)
  for index = 1, #label do decoder:feed_byte(label:byte(index)) end
  decoder:finish()
  return valid
end

function Sessions.list_command(host)
  -- -u: report names as UTF-8 even though discovery runs with LC_ALL=C.
  if host == nil then return { "tmux", "-u", "-L", "kiwi", "list-sessions", "-F", list_format } end
  return { "ssh", "-nT", "-oBatchMode=yes", "-oConnectTimeout=3", "-oConnectionAttempts=1", "-oClearAllForwardings=yes", "--", host,
    "LC_ALL=C exec tmux -u -L kiwi list-sessions -F '" .. list_format .. "'" }
end

function Sessions.parse_list(output, exit, host)
  -- No server, or a socket left behind by one that exited: no sessions.
  if exit.kind == "exit" and exit.code == 1 and (output:find("no server running on", 1, true)
      or (output:find("error connecting to", 1, true) and (output:find("No such file or directory", 1, true)
        or output:find("Connection refused", 1, true)))) then
    return {}
  end
  if exit.kind ~= "exit" or exit.code ~= 0 then
    if exit.code == 127 then return nil, host and "SSH client or remote tmux is unavailable." or "tmux is unavailable." end
    return nil, host and "Could not list sessions over SSH. Check the host and authentication." or "Could not list local tmux sessions."
  end
  local sessions, seen = {}, {}
  for line in output:gmatch("[^\r\n]+") do
    local pid, started, id, attached, name = line:match("^kiwi%-session|(%d+)|(%d+)|$(%d+)|(%d+)|(.*)$")
    if pid and #pid <= 10 and #started <= 12 and #id <= 10 and #attached <= 10
      and not seen[id] and label_allowed(name) then
      seen[id] = true
      sessions[#sessions + 1] = { pid = pid, started = started, id = id, name = name, attached = tonumber(attached) }
    end
  end
  table.sort(sessions, function(left, right) return left.name < right.name end)
  return sessions
end

function Sessions.same_target(left, right)
  return left.pid == right.pid and left.started == right.started and left.id == right.id
end

function Sessions.attach_command(session, host, root, release)
  assert(session.pid:match("^%d+$") and session.started:match("^%d+$") and session.id:match("^%d+$"))
  if host then
    local helper = release and "/bin/kiwi-ssh" or "/script/kiwi-ssh"
    return { root .. helper, "--attach-existing", session.pid .. ":" .. session.started .. ":" .. session.id, "--", host }
  end
  local target = "$" .. session.id
  return { "/usr/bin/env", "-u", "TMUX", "tmux", "-L", "kiwi", "if-shell", "-F", "-t", target,
    "#{&&:#{==:#{pid}," .. session.pid .. "},#{==:#{start_time}," .. session.started .. "}}", "attach-session -t '" .. target .. "'",
    "display-message -p 'The tmux server changed. Reopen the session picker.'" }
end

return Sessions
