local Pty = require("kiwi.process.pty")
local Tmux = require("kiwi.process.tmux_sessions")
local Zellij = require("kiwi.process.zellij_sessions")

local Picker = {}
Picker.__index = Picker

local maximum_output = 32 * 1024
local maximum_sessions = 62

function Picker.new(options)
  return setmetatable({ options = options }, Picker)
end

function Picker:request()
  if not self.job then self.next = { kind = "sources" } end
end

function Picker:watch(ptys, now)
  if self.next then return 0 end
  if not self.job then return math.huge end
  ptys[#ptys + 1] = self.job.pty
  return math.max(0, self.job.deadline - now)
end

function Picker:close()
  if self.job then
    if self.options.stop_child then self.options.stop_child(self.job.pty)
    else self.job.pty:shutdown() end
    self.job = nil
  end
  self.next, self.status = nil, nil
end

function Picker:show(title, entries, choices)
  local opened, reason = self.options.show(entries, function(action)
    self.next = choices[tonumber(action)]
  end, title)
  if not opened then self.options.report("Kiwi session picker unavailable: " .. (reason or "unknown error")) end
end

local function add(entries, choices, title, description, choice)
  local index = #entries + 1
  entries[index] = { action = tostring(index), title = title, description = description }
  choices[index] = choice
end

function Picker:show_sources()
  local hosts = self.options.hosts()
  if #hosts == 0 then
    self.next = { kind = "list" }
    return
  end
  local entries, choices = {}, {}
  add(entries, choices, "Local sessions", "Sessions on this machine", { kind = "list" })
  add(entries, choices, "Local Zellij sessions", "Running sessions and saved layouts", { kind = "list", backend = Zellij })
  for _, host in ipairs(hosts) do
    add(entries, choices, host, "SSH sessions", { kind = "list", host = host })
  end
  self:show("Reconnect to Session", entries, choices)
end

function Picker:show_sessions(request, sessions, message)
  local host, backend = request.host, request.backend or Tmux
  local entries, choices = {}, {}
  sessions = sessions or {}
  if #sessions == 0 then message = message or (backend == Zellij and "No Zellij sessions or saved layouts." or "No running sessions.") end
  if #sessions > maximum_sessions then message = message or "Showing the first 62 sessions." end
  for index = 1, math.min(#sessions, maximum_sessions) do
    local session = sessions[index]
    local description = host and "SSH · " .. host or "Local tmux session"
    if backend == Zellij then
      description = session.exited and "Restore saved layout · Commands stay suspended" or "Running Zellij session"
    elseif session.attached > 0 then
      description = description .. " · " .. session.attached .. (session.attached == 1 and " attached client" or " attached clients")
    end
    add(entries, choices, session.name, description,
      { kind = "verify", host = host, backend = backend, session = session })
  end
  add(entries, choices, "Refresh Sessions", "Check for sessions again.", { kind = "list", host = host, backend = backend })
  if not host and #self.options.hosts() == 0 then
    if backend == Zellij then
      add(entries, choices, "Local tmux sessions", "Switch to tmux", { kind = "list" })
    else
      add(entries, choices, "Local Zellij sessions", "Running sessions and saved layouts", { kind = "list", backend = Zellij })
    end
  end
  if #self.options.hosts() > 0 then
    add(entries, choices, "Choose Host", "List local or configured SSH hosts", { kind = "sources" })
  end
  self:show(message or (host and "Sessions on " .. host or (backend == Zellij and "Local Zellij Sessions" or "Local tmux Sessions")), entries, choices)
end

function Picker:finish(request, sessions, message)
  local backend = request.backend or Tmux
  if request.session and sessions then
    for _, session in ipairs(sessions) do
      if backend.same_target(session, request.session) then
        local command = backend.attach_command(session, request.host, self.options.root, self.options.release)
        local opened, reason = self.options.attach(command)
        if not opened then self:show_sessions(request, sessions, reason or "Could not open the session tab.") end
        return
      end
    end
    message = "The selected session is no longer available."
  end
  self:show_sessions(request, sessions, message)
end

function Picker:step(now)
  if self.next then
    local request = self.next
    self.next = nil
    if request.kind == "sources" then self:show_sources(); return end
    -- A choice made while a listing runs replaces it; stop the old child.
    if self.job then
      if self.options.stop_child then self.options.stop_child(self.job.pty) else self.job.pty:shutdown() end
      self.job = nil
    end
    local backend = request.backend or Tmux
    local ok, pty = pcall(Pty.spawn, backend.list_command(request.host), 80, 24,
      { LC_ALL = "C", TMUX = false, ZELLIJ = false, ZELLIJ_SESSION_NAME = false, ZELLIJ_PANE_ID = false })
    if not ok then self:finish(request, nil, "Could not start session discovery."); return end
    self.job = { pty = pty, request = request, output = "", deadline = now + 5 }
    local label = backend == Zellij and "Zellij" or "tmux"
    self.status = request.session and ("Checking " .. label .. " session…") or ("Loading " .. label .. " sessions…")
  end
  local job = self.job
  if not job then return end
  job.output = job.output .. job.pty:read_available(maximum_output + 1 - #job.output)
  local exit = job.pty:poll_exit()
  local complete = exit and job.pty.eof
  local message
  if #job.output > maximum_output then message = "Session listing exceeded the output limit."
  elseif not complete and now >= job.deadline then message = "The session check timed out." end
  if not complete and not message then return end
  self:close()
  local sessions
  if not message then sessions, message = (job.request.backend or Tmux).parse_list(job.output, exit, job.request.host) end
  self:finish(job.request, sessions, message)
end

return Picker
