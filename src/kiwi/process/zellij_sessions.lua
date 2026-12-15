local Sessions = {}

function Sessions.list_command()
  return { "zellij", "list-sessions", "--no-formatting" }
end

function Sessions.parse_list(output, exit)
  -- --no-formatting should leave no colour codes; strip any that remain.
  output = output:gsub("\27%[[%d;?]*[ -/]*[@-~]", "")
  -- Warnings may precede the message, so look for it on any line.
  if exit.kind == "exit" and exit.code == 1 and output:find("No active zellij sessions found", 1, true)
    and not output:find("%[%s*Created ") then
    return {}
  end
  if exit.kind ~= "exit" or exit.code ~= 0 then
    return nil, exit.code == 127 and "Zellij is unavailable." or "Could not list local Zellij sessions."
  end
  local sessions, seen = {}, {}
  for line in output:gmatch("[^\r\n]+") do
    local name, suffix = line:match("^([A-Za-z0-9][A-Za-z0-9_-]*) %[%s*Created .-%]%s*(.-)%s*$")
    if name and #name <= 64 and not seen[name] then
      local exited = suffix == "(EXITED - attach to resurrect)"
      if exited or suffix == "" or suffix == "(current)" then
        seen[name] = true
        sessions[#sessions + 1] = { name = name, exited = exited }
      end
    end
  end
  table.sort(sessions, function(left, right) return left.name < right.name end)
  return sessions
end

function Sessions.same_target(left, right)
  return left.name == right.name and left.exited == right.exited
end

function Sessions.attach_command(session, create)
  local argv = { "/usr/bin/env", "-u", "ZELLIJ", "-u", "ZELLIJ_SESSION_NAME",
    "-u", "ZELLIJ_PANE_ID", "zellij", "attach" }
  if create then argv[#argv + 1] = "--create" end
  argv[#argv + 1] = session.name
  return argv
end

function Sessions.discover()
  local output, status = require("kiwi.process.session_command").run(Sessions.list_command(),
    { LC_ALL = "C", ZELLIJ = false, ZELLIJ_SESSION_NAME = false, ZELLIJ_PANE_ID = false })
  if not output then return nil, status end
  return Sessions.parse_list(output, status)
end

function Sessions.check(name, operation)
  local sessions, reason = Sessions.discover()
  if not sessions then return nil, reason end
  for _, session in ipairs(sessions) do
    if session.name == name then
      if session.exited and operation ~= "--restore-session" then
        return nil, "Zellij has a saved layout for this name. Use --restore-session explicitly."
      end
      if not session.exited and operation == "--restore-session" then
        return nil, "The Zellij session is still running. Use --attach-session."
      end
      return true
    end
  end
  if operation == "--session" then return true end
  return nil, "No exact Zellij session named " .. name .. "."
end

return Sessions
