local Agents = require("kiwi.app.agents")
local Tuning = require("kiwi.tuning")
local Assert = require("tests.assert")
local Config = require("kiwi.config")
local Inbox = require("kiwi.app.inbox")
local Json = require("kiwi.json")
local Status = require("kiwi.terminal.command_status")
local Terminal = require("kiwi.session.terminal")

-- One window for each entry of `layout`, holding that many panes.
local function world(layout)
  local w = { now = 1000, panes = {}, log = {}, looked = {}, listings = {}, choices = {}, windows = {} }
  local wall = function() return w.now + 1e9 end
  w.manager = { controllers = {}, command_history = Status.new_history() }
  function w.manager:controller(id) return self.controllers[id] end
  for window, count in ipairs(layout) do
    local panes = {}
    for index = 1, count do
      local id = #w.panes + 1
      local pty = { bytes_read = 0, sent = {} }
      function pty:is_foreground() return false end
      function pty:enqueue(bytes) self.sent[#self.sent + 1] = bytes; return true end
      w.panes[id] = { session = { pty = pty, terminal = Terminal.new({ columns = 60, rows = 10, state_options = { command_regions = { clock = function() return w.now end } } }) } }
      panes[index] = w.panes[id]
    end
    w.manager.controllers[window] = { id = window, adapter = {
      workspace = function() return { panes = panes } end, looked_at = function() return w.looked[window] end,
      focus_pane = function(id) w.log[#w.log + 1] = window .. ":" .. id; return true end, bring_forward = function() end } }
    w.windows[window] = { width = 1000, log = {}, drawable_size = function(self) return self.width * 2, 1200 end, inbox_has_focus = function(self) return self.focused end,
      inbox_place = function(self, width) self.log[#self.log + 1] = width end, inbox_focus = function(self, part) self.focused = part; self.log[#self.log + 1] = part end }
  end
  w.manager.agents = Agents.new(w.manager, { clock = function() return w.now end, wall = wall })
  w.manager.answer = function(self, token, text) return self.agents:answer(token, text) end
  w.inbox = Inbox.new(w.manager, { clock = function() return w.now end, inbox_take = function() return table.remove(w.choices, 1) end,
    inbox_set = function(text) w.listings[#w.listings + 1] = Json.decode(text) end,
    inbox_found = function(text) w.found = text and Json.decode(text) end }, { clock = function() return w.now end, wall = wall })
  function w.feed(id, text) w.panes[id].session.terminal:write(text); Status.observe(Terminal.state(w.panes[id].session.terminal), w.manager.command_history) end
  function w.start(id, command) w.feed(id, "\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=" .. command:gsub(" ", "%%20") .. "\7") end
  function w.finish(id, status) w.feed(id, "\27]133;D;" .. status .. "\7") end
  function w.step(seconds) w.now = w.now + (seconds or 1); w.manager.agents:update(); w.inbox:update(); return w.listings[#w.listings] end
  function w.choose(choice) w.choices[1] = choice; w.inbox:pump() end
  return w
end
local function names(items) local out = {}; for index, item in ipairs(items) do out[index] = item.title .. "/" .. item.label end; return table.concat(out, ", ") end
local permission = "\27]7501;state=blocked:kind=permission:app=claude-code:msg=cm0gLXJmIGJ1aWxk\27\\\27[H\27[2JProceed?\r\n ❯ 1. Yes\r\n   2. Yes, always\r\n   3. No"

return {
  inbox_shows_only_the_sections_and_commands_asked_for = function()
    local w = world({ 2 })
    w.inbox:configure(true)
    w.start(1, "make"); w.step(5); w.finish(1, 0); w.start(2, "sleep 90")
    local list = w.step(3)
    Assert.equal(names(list.needs), ""); Assert.equal(names(list.working), "sleep 90/Working") -- five seconds are not worth a row
    Tuning.apply(Config.parse("inbox-after = 5\ninbox-show = waiting", "test")); list = w.step(1); Tuning.apply(Config.parse("", "test"))
    Assert.equal(names(list.needs), "make/Completed"); Assert.equal(names(list.working), "")
  end,

  inbox_is_off_by_default = function()
    Assert.equal(Config.parse("", "test").inbox, false); Assert.equal(Config.parse("inbox = true", "test").inbox, true)
    local w = world({ 1 })
    w.start(1, "make"); Assert.equal(w.step(5), nil); Assert.equal(w.inbox:timeout(math.huge), math.huge)
  end,
  inbox_sorts_commands_and_agents_by_what_they_need = function()
    local w = world({ 4, 3 })
    w.inbox:toggle(1, w.windows[1])
    w.start(1, "make all"); w.start(2, "npm test"); w.start(3, "cargo build"); w.start(4, "ls"); w.now = w.now + 1; w.finish(2, 1); w.finish(4, 0)
    w.now = w.now + 20; w.finish(3, 0)
    w.start(5, "claude"); w.feed(5, permission)
    w.start(6, "codex"); w.feed(6, "\27]7501;state=working:app=codex\27\\"); w.start(7, "claude"); w.feed(7, "\27]7501;state=idle:app=claude-code\27\\")
    local listing = w.step()
    Assert.equal(names(listing.needs), "Claude Code/Pending Approval, npm test/Failed, cargo build/Completed")
    Assert.equal(names(listing.working), "make all/Working, Codex/Working"); Assert.equal(names(listing.settled), "Claude Code/Settled")
    Assert.equal(listing.needs[2].note, "Exit 1 after 1.0 s"); Assert.equal(listing.needs[3].note, "Took 21 s")
    local ask = listing.needs[1]
    Assert.equal(ask.note, "rm -rf build"); Assert.equal(ask.approve, 1); Assert.equal(ask.decline, 3); Assert.equal(ask.choices[1].label, "Yes, always"); Assert.equal(ask.settles, nil)
    local sent = #w.listings; w.step(); w.step(); Assert.equal(#w.listings, sent) -- time passing sends nothing
    w.choose("settle " .. listing.needs[2].id); w.choose("settle " .. listing.needs[3].id); listing = w.step()
    Assert.equal(names(listing.needs), "Claude Code/Pending Approval"); Assert.equal(names(listing.settled), "Claude Code/Settled, npm test/Failed") -- the latest first
    w.choose("show " .. listing.working[1].id); Assert.equal(w.log[1], "1:1")
  end,
  inbox_answers_reach_the_program_once = function()
    local w = world({ 2 })
    w.inbox:toggle(1, w.windows[1]); w.start(1, "claude"); w.feed(1, permission)
    local ask = w.step().needs[1]
    w.choose("answer " .. ask.token .. " 3"); Assert.equal(w.panes[1].session.pty.sent[1], "3"); Assert.equal(#w.log, 0) -- and no tab is switched
    w.feed(1, "\27]7501;state=blocked:kind=question:app=claude-code:msg=V2hpY2ggcG9ydD8=\27\\\27[H\27[2JWhich port?")
    w.choose("answer " .. ask.token .. " 1"); Assert.equal(#w.panes[1].session.pty.sent, 1) -- a later question
    ask = w.step().needs[1]
    Assert.equal(ask.label, "Awaiting Input"); Assert.equal(ask.reply, true); Assert.equal(ask.choices, nil)
    w.choose("answer " .. ask.token .. " 80 80"); Assert.equal(w.panes[1].session.pty.sent[2], "80 80\r")
  end,
  inbox_takes_room_only_when_docked_and_there_is_enough = function()
    local w = world({ 1, 1 })
    local one, two = w.windows[1], w.windows[2]
    Assert.equal(w.inbox:place(1, one, 2), 0)
    w.inbox:toggle(1, one)
    Assert.equal(w.inbox:place(1, one, 2), Tuning.inbox_width * 2); Assert.equal(w.inbox:place(2, two, 2), Tuning.inbox_width * 2)
    Assert.equal(table.concat(one.log, " "), Tuning.inbox_width .. " list"); Assert.equal(table.concat(two.log, " "), tostring(Tuning.inbox_width)) -- only one gets the keyboard
    two.width = 400; Assert.equal(w.inbox:place(2, two, 2), 0); Assert.equal(two.log[2], 0)
    w.inbox:toggle(1, one); Assert.equal(w.inbox:place(1, one, 2), 0) -- it had the keyboard
  end,
  inbox_searches_every_tab_and_goes_to_the_match = function()
    local w = world({ 1, 1 })
    w.feed(1, "alpha needle\r\n" .. ("x\r\n"):rep(50)); w.feed(2, "beta NEEDLE two")
    w.inbox:open_search(2)
    Assert.equal(w.inbox:place(2, w.windows[2], 2), 0); Assert.equal(table.concat(w.windows[2].log, " "), Tuning.inbox_width .. " search") -- over the terminal
    w.choose("query needle"); Assert.equal(w.found.pending, true); Assert.equal(w.inbox:timeout(9), 0)
    w.step()
    Assert.equal(w.found.pending, false); Assert.equal(#w.found.groups, 2); Assert.equal(w.found.groups[1].matches[1].before, "beta "); Assert.equal(w.found.groups[1].matches[1].match, "NEEDLE")
    w.choose("open 2 1"); Assert.equal(w.log[1], "1:1"); Assert.equal(Terminal.state(w.panes[1].session.terminal):selection_text(99), "needle")
    Assert.equal(w.inbox:shown(), false); Assert.equal(w.found, nil)
    w.choose("open 2 1"); Assert.equal(#w.log, 1) -- results are gone with the search
  end,
}
