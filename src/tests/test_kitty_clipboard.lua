local Assert = require("tests.assert")
local Base64 = require("kiwi.terminal.base64")
local Protocol = require("kiwi.terminal.kitty_clipboard")
local Terminal = require("kiwi.session.terminal")

local function osc(fields, payload)
  return "\27]5522;" .. fields .. (payload and ";" .. payload or "") .. "\27\\"
end

local function mime(value)
  return ":mime=" .. Base64.encode(value)
end

local function terminal(read, write, supported)
  return Terminal.new({ columns = 8, rows = 2, clipboard_mime_supported = supported ~= false,
    state_options = { osc52_read = read, osc52_write = write } })
end

local function pty()
  return { fd = 3, queue = {}, try_enqueue = function(self, reply)
    if self.blocked then return false end
    self.queue[#self.queue + 1] = reply
    return true
  end }
end

return {
  kitty_clipboard_denies_payload_access_by_default_with_status_and_sanitized_id = function()
    local t = terminal()
    t:write(osc("type=read:id=x:pw=YWJj", Base64.encode("image/png")))
    Assert.equal(t:pop_response(), osc("type=read:status=EPERM:id=x"))
    t:write(osc("type=write:id=a!+b") .. osc("type=wdata" .. mime("text/plain"), "dGVzdA==") .. osc("type=wdata"))
    Assert.equal(t:pop_response(), osc("type=write:status=EPERM:id=a+b"))
    Assert.equal(t:pop_response(), nil)
    Assert.equal(#t:pop_effects(), 0)
    t:close()

    t = terminal(true, true, false)
    t:write(osc("type=read", "Lg==") .. osc("type=write"))
    Assert.equal(t:pop_response(), osc("type=read:status=ENOSYS"))
    Assert.equal(t:pop_response(), osc("type=write:status=ENOSYS"))
    t:close()
  end,

  kitty_clipboard_commits_binary_formats_and_aliases_as_one_write = function()
    local t, sink = terminal(false, true), pty()
    local published
    local bridge = { clipboard_mime_write = function(_, primary, items)
      Assert.equal(primary, true)
      published = items
      return true
    end }
    local raw = ("\0\xffx"):rep(1365) .. "!"
    local encoded = Base64.encode(raw)
    local request = osc("type=write:loc=primary:id=write")
      .. osc("type=walias" .. mime("image/png"), Base64.encode("image/x-png"))
      .. osc("type=wdata" .. mime("image/png"), encoded:sub(1, 7))
      .. osc("type=wdata" .. mime("image/png"), encoded:sub(8))
      .. osc("type=wdata" .. mime("text/plain;charset=utf-8"), Base64.encode("Kiwi 中"))
    for start = 1, #request, 219 do t:write(request:sub(start, start + 218)) end
    t:poll_clipboard(bridge, sink, 0)
    Assert.equal(published, nil)
    t:write(osc("type=wdata"))
    t:poll_clipboard(bridge, sink, 1)
    Assert.equal(#published, 3)
    Assert.equal(published[1].bytes, raw)
    Assert.equal(published[2].bytes, "Kiwi 中")
    Assert.equal(published[3].mime, "image/x-png")
    Assert.equal(published[3].bytes, raw)
    Assert.equal(sink.queue[1], osc("type=write:status=DONE:id=write"))
    t:close()
  end,

  kitty_clipboard_aborts_malformed_and_over_limit_writes_before_publish = function()
    local t, sink = terminal(true, true), pty()
    local bridge = { clipboard_mime_write = function() error("an aborted write was published") end }
    t:write(osc("type=write:id=bad-name:name=YQ"))
    Assert.equal(t:pop_response(), osc("type=write:status=EINVAL:id=bad-name"))
    for _, packet in ipairs({
      osc("type=wdata" .. mime("image/png"), "YQ==Yg=="),
      osc("type=wdata" .. mime("image/png"), "YR=="),
      osc("type=wdata" .. mime("image/png"), "A"):sub(1, -3) .. osc("type=wdata"),
      osc("type=wdata" .. mime("image/png"), ("A"):rep(9000)),
      osc("type=walias" .. mime("image/png"), Base64.encode("image/x-png")),
    }) do
      t:write(osc("type=write:id=bad") .. packet .. osc("type=wdata"))
      Assert.equal(t:pop_response(), osc("type=write:status=EINVAL:id=bad"))
      Assert.equal(t:pop_response(), nil)
      t:poll_clipboard(bridge, sink, 0)
    end
    local limit = Protocol.write_limit
    Protocol.write_limit = 3
    t:write(osc("type=write:id=big") .. osc("type=wdata" .. mime("image/png"), "MTIzNA==") .. osc("type=wdata"))
    Protocol.write_limit = limit
    Assert.equal(t:pop_response(), osc("type=write:status=EFBIG:id=big"))
    t:poll_clipboard(bridge, sink, 0)
    t:close()
  end,

  kitty_clipboard_reports_mime_types_without_read_grant_and_frames_binary_data = function()
    local t, sink = terminal(false, false), pty()
    local binary = ("\0\xffx"):rep(3000)
    local bridge = {
      clipboard_mime_types = function() return { "image/png", "text/plain;charset=utf-8", "UTF8_STRING" } end,
      clipboard_mime_read = function(_, _, target)
        if target ~= "image/png" then return nil, "missing" end
        return { poll = function() return binary end }
      end,
    }
    t:write(osc("type=read:id=list", "Lg=="))
    t:poll_clipboard(bridge, sink, 0)
    Assert.equal(table.concat(sink.queue), osc("type=read:status=OK:id=list")
      .. osc("type=read:status=DATA:id=list" .. mime("."), Base64.encode("image/png text/plain;charset=utf-8"))
      .. osc("type=read:status=DONE:id=list"))
    Terminal.state(t):configure_osc52_read(true)
    sink.queue, sink.blocked = {}, true
    t:write(osc("type=read:id=data", Base64.encode("image/png text/html")))
    t:poll_clipboard(bridge, sink, 1)
    Assert.equal(#sink.queue, 0)
    sink.blocked = false
    t:poll_clipboard(bridge, sink, 2)
    t:poll_clipboard(bridge, sink, 3)
    Assert.equal(#sink.queue, 5)
    for index = 1, 3 do
      local raw = binary:sub((index - 1) * 4096 + 1, index * 4096)
      Assert.equal(sink.queue[index + 1], osc("type=read:status=DATA:id=data" .. mime("image/png"), Base64.encode(raw)))
    end
    Assert.equal(sink.queue[5], osc("type=read:status=DONE:id=data"))
    t:close()
  end,

  kitty_clipboard_cancels_async_requests_on_revoke_or_close = function()
    local t, other, sink = terminal(true, true), terminal(true, true), pty()
    local destroyed = 0
    local bridge = { clipboard_mime_read = function()
      return { poll = function() return nil, "pending" end,
        destroy = function() destroyed = destroyed + 1 end }
    end }
    local request = osc("type=read:id=read", Base64.encode("text/plain"))
    t:write(request)
    t:poll_clipboard(bridge, sink, 0)
    other:write(request)
    Assert.equal(other:pop_response(), osc("type=read:status=EBUSY:id=read"))
    Terminal.state(t):configure_osc52_read(false)
    t:poll_clipboard(bridge, sink, 1)
    Assert.equal(sink.queue[1], osc("type=read:status=EPERM:id=read"))
    Assert.equal(destroyed, 1)
    other:write(request)
    other:poll_clipboard(bridge, sink, 1)
    other:close()
    Assert.equal(destroyed, 2)
    t:close()
  end,

  kitty_clipboard_expires_abandoned_writes_and_does_not_mix_owners = function()
    local t, sink = terminal(true, true), pty()
    local revision, destroyed = 1, false
    local bridge = {
      clipboard_mime_revision = function() return revision end,
      clipboard_mime_read = function()
        return { poll = function() return nil, "pending" end,
          destroy = function() destroyed = true end }
      end,
    }
    t:write(osc("type=write:id=abandoned") .. osc("type=wdata" .. mime("image/png"), "MTIzNA=="))
    t:poll_clipboard(bridge, sink, 0)
    Assert.equal(t:clipboard_wait(0), 30)
    t:poll_clipboard(bridge, sink, 30)
    Assert.equal(sink.queue[1], osc("type=write:status=EBUSY:id=abandoned"))
    t:write(osc("type=wdata"))
    t:write(osc("type=read:id=owner", Base64.encode("image/png text/plain")))
    t:poll_clipboard(bridge, sink, 31)
    revision = 2
    t:poll_clipboard(bridge, sink, 32)
    Assert.truthy(destroyed)
    Assert.equal(sink.queue[2], osc("type=read:status=EBUSY:id=owner"))
    Assert.equal(#sink.queue, 2)
    t:close()
  end,
}
