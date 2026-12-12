local Assert = require("tests.assert")
local Dnd = require("kiwi.terminal.kitty_dnd")
local Terminal = require("kiwi.session.terminal")

local function osc(body) return "\27]72;" .. body .. "\27\\" end

return {
  kitty_dnd_parses_metadata_and_payload = function()
    local keys, data = Dnd.parse("t=a:i=3;text/plain text/uri-list")
    Assert.equal(keys.t, "a")
    Assert.equal(keys.i, "3")
    Assert.equal(data, "text/plain text/uri-list")
    keys, data = Dnd.parse("t=A")
    Assert.equal(keys.t, "A")
    Assert.equal(data, "")
  end,

  kitty_dnd_encodes_base64 = function()
    Assert.equal(Dnd.base64(""), "")
    Assert.equal(Dnd.base64("f"), "Zg==")
    Assert.equal(Dnd.base64("fo"), "Zm8=")
    Assert.equal(Dnd.base64("foo"), "Zm9v")
    Assert.equal(Dnd.base64("file:///tmp/a\r\n"), "ZmlsZTovLy90bXAvYQ0K")
  end,

  kitty_dnd_answers_queries_only_when_supported = function()
    local dnd = Dnd.new()
    Assert.equal(dnd:receive("t=q:i=7", true), osc("t=q:i=7;T=1"))
    Assert.equal(dnd:receive("t=q", true), osc("t=q;T=1"))
    Assert.equal(dnd:receive("t=q", false), nil)
    Assert.equal(dnd:receive("t=a", false), nil)
    Assert.truthy(not dnd.accepting)
  end,

  kitty_dnd_reports_moves_drops_and_serves_data = function()
    local dnd = Dnd.new()
    Assert.equal(dnd:receive("t=a;text/uri-list", true), nil)
    Assert.truthy(dnd.accepting)
    local bytes, operation = dnd:move(2, 3, 20, 45, 3, "text/uri-list text/plain")
    Assert.equal(bytes, osc("t=m:x=2:y=3:X=20:Y=45:o=3;text/uri-list text/plain"))
    Assert.equal(operation, 0)
    -- The MIME list is sent again only when it changes.
    bytes = dnd:move(3, 3, 30, 45, 3, "text/uri-list text/plain")
    Assert.equal(bytes, osc("t=m:x=3:y=3:X=30:Y=45:o=3"))
    -- Data requests before a drop are refused.
    Assert.equal(dnd:receive("t=r:x=1", true), osc("t=R:x=1;EPERM"))
    Assert.equal(dnd:receive("t=m:o=1;text/uri-list", true), nil)
    bytes, operation = dnd:move(3, 3, 30, 45, 3, "text/uri-list text/plain")
    Assert.equal(operation, 1)
    local reads = {}
    bytes, operation = dnd:drop_at(3, 4, 30, 50, 3, "text/uri-list text/plain", function(mime)
      reads[#reads + 1] = mime
      if mime == "text/uri-list" then return "file:///tmp/a\r\n" end
      return nil, "ENOENT"
    end)
    Assert.equal(bytes, osc("t=M:x=3:y=4:X=30:Y=50:o=3;text/uri-list text/plain"))
    Assert.equal(operation, 1)
    Assert.equal(table.concat(reads, ","), "text/uri-list,text/plain")
    Assert.equal(dnd:receive("t=r:x=1", true), osc("t=r:x=1:m=1;ZmlsZTovLy90bXAvYQ0K") .. osc("t=r:x=1:m=0"))
    Assert.equal(dnd:receive("t=r:x=2", true), osc("t=R:x=2;ENOENT"))
    Assert.equal(dnd:receive("t=r:x=9", true), osc("t=R:x=9;ENOENT"))
    -- Remote file reads and directory handles are not served.
    Assert.equal(dnd:receive("t=r:x=1:y=1", true), osc("t=R:x=1:y=1;EINVAL"))
    local finished
    dnd.on_finish = function(value) finished = value end
    Assert.equal(dnd:receive("t=r:o=1", true), nil)
    Assert.equal(finished, 1)
    Assert.equal(dnd.drop, nil)
    Assert.equal(dnd:receive("t=r:x=1", true), osc("t=R:x=1;EPERM"))
  end,

  kitty_dnd_echoes_the_multiplexer_id = function()
    local dnd = Dnd.new()
    dnd:receive("t=a:i=5", true)
    Assert.equal(dnd:move(0, 0, 0, 0, 1, "text/plain"), osc("t=m:x=0:y=0:X=0:Y=0:o=1:i=5;text/plain"))
    Assert.equal(dnd:leave(), osc("t=m:x=-1:y=-1:i=5"))
  end,

  kitty_dnd_leave_discards_the_drag = function()
    local dnd = Dnd.new()
    dnd:receive("t=a", true)
    Assert.equal(dnd:leave(), nil)
    dnd:move(1, 1, 10, 10, 1, "text/plain")
    dnd:receive("t=m:o=1", true)
    Assert.equal(dnd:leave(), osc("t=m:x=-1:y=-1"))
    Assert.equal(dnd.client_operation, 0)
    -- The full MIME list is sent again after the drag re-enters.
    Assert.equal(dnd:move(1, 1, 10, 10, 1, "text/plain"), osc("t=m:x=1:y=1:X=10:Y=10:o=1;text/plain"))
  end,

  kitty_dnd_stops_accepting_and_ignores_drag_offers = function()
    local dnd = Dnd.new()
    dnd:receive("t=a", true)
    Assert.equal(dnd:receive("t=o:x=1", true), nil)
    Assert.equal(dnd:receive("t=A", true), nil)
    Assert.truthy(not dnd.accepting)
    Assert.equal(dnd:move(0, 0, 0, 0, 1, "text/plain"), nil)
  end,

  kitty_dnd_reassembles_chunked_mime_lists = function()
    local dnd = Dnd.new()
    Assert.equal(dnd:receive("t=a:m=1;text/plain ", true), nil)
    Assert.truthy(not dnd.accepting)
    Assert.equal(dnd:receive("m=0;text/uri-list", true), nil)
    Assert.truthy(dnd.accepting)
    Assert.equal(table.concat(dnd.accepted_mimes, ","), "text/plain,text/uri-list")
  end,

  kitty_dnd_limits_requests_per_drop = function()
    local dnd = Dnd.new()
    dnd:receive("t=a", true)
    dnd:drop_at(0, 0, 0, 0, 1, "text/plain", function() return "x" end)
    for _ = 1, Dnd.max_requests do dnd:receive("t=r:x=1", true) end
    Assert.equal(dnd:receive("t=r:x=1", true), osc("t=R:x=1;EMFILE"))
    Assert.equal(dnd.drop, nil)
  end,

  kitty_dnd_reaches_the_session_only_where_drops_work = function()
    local supported = Terminal.new({ columns = 20, rows = 4, drag_drop_supported = true })
    supported:write(osc("t=q:i=2"))
    Assert.equal(table.concat(supported:pop_responses()), osc("t=q:i=2;T=1"))
    supported:write(osc("t=a;text/uri-list"))
    Assert.truthy(supported:accepts_drops())
    local unsupported = Terminal.new({ columns = 20, rows = 4 })
    unsupported:write(osc("t=q"))
    Assert.equal(#unsupported:pop_responses(), 0)
    Assert.truthy(not unsupported:accepts_drops())
  end,
}
