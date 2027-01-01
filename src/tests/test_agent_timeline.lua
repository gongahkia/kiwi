local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Timeline = require("kiwi.app.agent_timeline")

return {
  agent_timeline_is_sent_only_while_open_and_after_changes = function()
    local now, sent, choices, closed = 10, {}, {}, 0
    local agents = { version = 1, clock = function() return now end, shown = {}, show_track = function(self, id) self.shown[#self.shown + 1] = id; return true end,
      tracks = { { id = 1, app = "claude-code", closed = 90, spans = { { phase = "working", start = 50, finish = 90 } }, totals = { working = 40, blocked = 3, error = 0, done = 2, idle = 9 } },
        { id = 2, app = "codex", phase = "blocked", directory = { path = "/work/app" }, spans = { { phase = "blocked", start = 95 } }, totals = { working = 0, blocked = 0, error = 0, done = 0, idle = 0 } } } }
    local timeline = Timeline.new(agents, { timeline_show = function(text, front) sent[#sent + 1] = { Json.decode(text), front } end,
      timeline_close = function() closed = closed + 1; choices[1] = "closed" end, timeline_take = function() return table.remove(choices, 1) end })
    timeline:update(); Assert.equal(#sent, 0)
    timeline:toggle(); Assert.equal(sent[1][2], true)
    local tracks = sent[1][1].tracks
    Assert.equal(tracks[1].title, "Codex"); Assert.equal(tracks[1].place, "/work/app"); Assert.equal(tracks[1].spans[1].finish, nil) -- open panes first
    Assert.equal(tracks[2].worked, 40); Assert.equal(tracks[2].waited, 5); Assert.equal(tracks[2].closed, true)
    timeline:update(); Assert.equal(#sent, 1)
    agents.version = 2; timeline:update(); Assert.equal(#sent, 1); Assert.near(timeline:timeout(math.huge), Timeline.interval, 1e-6)
    now = now + 1; timeline:update(); Assert.equal(#sent, 2); Assert.equal(sent[2][2], false); Assert.equal(timeline:timeout(math.huge), math.huge)
    choices[1] = "show 2"; timeline:pump(); Assert.equal(agents.shown[1], 2)
    timeline:toggle(); Assert.equal(closed, 1); timeline:pump()
    agents.version, now = 3, now + 1; timeline:update(); Assert.equal(#sent, 2)
  end,
}
