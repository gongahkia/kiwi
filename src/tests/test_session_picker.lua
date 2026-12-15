local Assert = require("tests.assert")
local Pty = require("kiwi.process.pty")
local Picker = require("kiwi.app.session_picker")
local Zellij = require("kiwi.process.zellij_sessions")

-- A listing child that prints `output` and exits with `code` once released.
local function child(output, code, options)
  options = options or {}
  return {
    output = output, code = code, stopped = 0, released = options.released ~= false,
    read_available = function(self, limit)
      if not self.released then return "" end
      local chunk = self.output:sub(1, limit)
      self.output = self.output:sub(#chunk + 1)
      if self.output == "" then self.eof = true end
      return chunk
    end,
    poll_exit = function(self)
      if self.released and self.eof then return { kind = "exit", code = self.code } end
    end,
    shutdown = function(self) self.stopped = self.stopped + 1 end,
  }
end

local function harness(options)
  options = options or {}
  local spawned, shown, attached, reports = {}, {}, {}, {}
  local queue = options.children or {}
  local original = Pty.spawn
  Pty.spawn = function(argv, _, _, environment)
    local next_child = table.remove(queue, 1)
    if not next_child then error("no fake child left for " .. table.concat(argv, " ")) end
    spawned[#spawned + 1] = { argv = argv, environment = environment, child = next_child }
    return next_child
  end
  local picker = Picker.new({
    hosts = function() return options.hosts or {} end,
    show = function(entries, choose, title)
      shown[#shown + 1] = { entries = entries, choose = choose, title = title }
      return true
    end,
    attach = function(command)
      attached[#attached + 1] = command
      if options.attach_fails then return false, "tab limit reached" end
      return true
    end,
    report = function(message) reports[#reports + 1] = message end,
    root = "/kiwi", release = false,
  })
  local function restore() Pty.spawn = original end
  local function last() return shown[#shown] end
  local function choose(title)
    local menu = last()
    for _, entry in ipairs(menu.entries) do
      if entry.title == title then menu.choose(entry.action); return end
    end
    error("no entry " .. title .. " in " .. tostring(menu.title))
  end
  return picker, { spawned = spawned, shown = shown, attached = attached, reports = reports,
    restore = restore, last = last, choose = choose, queue = queue }
end

local function run(fn)
  return function()
    local cleanup
    local ok, reason = xpcall(function() cleanup = fn() end, debug.traceback)
    if cleanup then cleanup() end
    assert(ok, reason)
  end
end

-- Step until the picker is idle or waiting on a child that has not finished.
local function settle(picker, now)
  for _ = 1, 8 do
    if not picker.next and not (picker.job and picker.job.pty.released) then return end
    picker:step(now or 0)
  end
  error("picker did not settle")
end

local listing = "kiwi-session|25|1700000000|$1|0|alpha\nkiwi-session|25|1700000000|$2|2|beta\n"

return {
  picker_lists_tmux_sessions_and_attaches_after_rechecking_identity = run(function()
    local picker, h = harness({ children = { child(listing, 0), child(listing, 0) } })
    picker:request()
    Assert.equal(picker:watch({}, 0), 0)
    settle(picker)
    Assert.equal(h.spawned[1].environment.TMUX, false)
    Assert.equal(h.spawned[1].environment.LC_ALL, "C")
    Assert.equal(h.spawned[1].argv[2], "-u")
    Assert.equal(h.last().title, "Local tmux Sessions")
    Assert.equal(h.last().entries[2].description, "Local tmux session · 2 attached clients")
    h.choose("beta")
    settle(picker, 1)
    Assert.equal(#h.attached, 1)
    Assert.truthy(table.concat(h.attached[1], " "):find("attach-session -t '$2'", 1, true))
    Assert.equal(h.spawned[1].child.stopped, 1)
    Assert.equal(h.spawned[2].child.stopped, 1)
    return h.restore
  end),

  picker_reports_a_session_that_disappeared_before_attach = run(function()
    local picker, h = harness({ children = { child(listing, 0),
      child("kiwi-session|25|1700000000|$1|0|alpha\n", 0) } })
    picker:request(); settle(picker)
    h.choose("beta")
    settle(picker, 1)
    Assert.equal(#h.attached, 0)
    Assert.equal(h.last().title, "The selected session is no longer available.")
    return h.restore
  end),

  picker_treats_a_restarted_server_as_a_different_session = run(function()
    local restarted = "kiwi-session|26|1700000099|$2|0|beta\n"
    local picker, h = harness({ children = { child(listing, 0), child(restarted, 0) } })
    picker:request(); settle(picker)
    h.choose("beta")
    settle(picker, 1)
    Assert.equal(#h.attached, 0)
    Assert.equal(h.last().title, "The selected session is no longer available.")
    return h.restore
  end),

  picker_shows_attach_failures_in_place = run(function()
    local picker, h = harness({ attach_fails = true, children = { child(listing, 0), child(listing, 0) } })
    picker:request(); settle(picker)
    h.choose("alpha")
    settle(picker, 1)
    Assert.equal(h.last().title, "tab limit reached")
    return h.restore
  end),

  picker_stops_a_listing_that_is_replaced_by_a_new_choice = run(function()
    local stalled = child("", 0, { released = false })
    local picker, h = harness({ children = { child(listing, 0), stalled, child(listing, 0) } })
    picker:request(); settle(picker)
    h.choose("Refresh Sessions")
    settle(picker, 1)
    Assert.equal(picker.job.pty, stalled)
    Assert.equal(picker.status, "Loading tmux sessions…")
    -- The menu stays open; another choice arrives while the listing runs.
    h.choose("Refresh Sessions")
    settle(picker, 2)
    Assert.equal(stalled.stopped, 1)
    Assert.equal(h.last().title, "Local tmux Sessions")
    return h.restore
  end),

  picker_times_out_and_bounds_listing_output = run(function()
    local stalled = child("", 0, { released = false })
    local flood = child(("x"):rep(40 * 1024), 0)
    local picker, h = harness({ children = { stalled, flood } })
    picker:request(); settle(picker)
    picker:step(4.9)
    Assert.equal(#h.shown, 0)
    local ptys = {}
    Assert.truthy(math.abs(picker:watch(ptys, 4.9) - 0.1) < 1e-9)
    Assert.equal(ptys[1], stalled)
    picker:step(5)
    Assert.equal(stalled.stopped, 1)
    Assert.equal(h.last().title, "The session check timed out.")
    h.choose("Refresh Sessions")
    settle(picker, 6)
    Assert.equal(flood.stopped, 1)
    Assert.equal(h.last().title, "Session listing exceeded the output limit.")
    return h.restore
  end),

  picker_explains_unavailable_tmux_and_empty_servers = run(function()
    local picker, h = harness({ children = { child("tmux: not found", 127), child("no server running on /tmp/x", 1) } })
    picker:request(); settle(picker)
    Assert.equal(h.last().title, "tmux is unavailable.")
    h.choose("Refresh Sessions")
    settle(picker, 1)
    Assert.equal(h.last().title, "No running sessions.")
    return h.restore
  end),

  picker_offers_hosts_and_switches_to_zellij = run(function()
    local zellij = "work [Created 1h ago] \nold [Created 2d ago] (EXITED - attach to resurrect)\n"
    local picker, h = harness({ hosts = { "build" }, children = { child(zellij, 0), child(zellij, 0),
      child("kiwi-session|9|1|$4|0|remote\n", 0) } })
    picker:request(); settle(picker)
    Assert.equal(h.last().title, "Reconnect to Session")
    h.choose("Local Zellij sessions")
    settle(picker, 1)
    Assert.equal(h.spawned[1].argv[1], "zellij")
    Assert.equal(h.spawned[1].environment.ZELLIJ, false)
    Assert.equal(h.last().title, "Local Zellij Sessions")
    Assert.equal(h.last().entries[1].title, "old")
    Assert.equal(h.last().entries[1].description, "Restore saved layout · Commands stay suspended")
    h.choose("work")
    settle(picker, 2)
    Assert.equal(h.attached[1][#h.attached[1]], "work")
    h.choose("Choose Host")
    settle(picker, 3)
    h.choose("build")
    settle(picker, 3)
    Assert.equal(h.spawned[3].argv[1], "ssh")
    Assert.equal(h.last().title, "Sessions on build")
    Assert.equal(h.last().entries[1].description, "SSH · build")
    return h.restore
  end),

  picker_caps_the_menu_and_close_stops_the_child = run(function()
    local lines = {}
    for index = 1, 70 do lines[index] = ("kiwi-session|1|1|$%d|0|s%02d"):format(index, index) end
    local running = child("", 0, { released = false })
    local picker, h = harness({ children = { child(table.concat(lines, "\n"), 0), running } })
    picker:request(); settle(picker)
    Assert.equal(h.last().title, "Showing the first 62 sessions.")
    Assert.equal(h.last().entries[62].title, "s62")
    Assert.equal(h.last().entries[63].title, "Refresh Sessions")
    h.choose("Refresh Sessions")
    settle(picker, 1)
    picker:close()
    Assert.equal(running.stopped, 1)
    Assert.equal(picker.job, nil)
    Assert.equal(picker:watch({}, 1), math.huge)
    return h.restore
  end),

  zellij_listing_tolerates_colour_codes_warnings_and_reports_unavailability = function()
    local coloured = "\27[32;1mwork\27[m [Created \27[35;1m1h\27[m ago] \n"
    local sessions = Zellij.parse_list(coloured, { kind = "exit", code = 0 })
    Assert.equal(#sessions, 1)
    Assert.equal(sessions[1].name, "work")
    local warned = Zellij.parse_list("Warning: config is deprecated\nNo active zellij sessions found.\n",
      { kind = "exit", code = 1 })
    Assert.equal(#warned, 0)
    local missing, reason = Zellij.parse_list("", { kind = "exit", code = 127 })
    Assert.equal(missing, nil)
    Assert.equal(reason, "Zellij is unavailable.")
    local failed, failure = Zellij.parse_list("thread panicked", { kind = "exit", code = 101 })
    Assert.equal(failed, nil)
    Assert.equal(failure, "Could not list local Zellij sessions.")
    local signalled = Zellij.parse_list("", { kind = "signal", signal = 9 })
    Assert.equal(signalled, nil)
  end,
}
