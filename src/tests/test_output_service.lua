local Assert = require("tests.assert")
local Service = require("kiwi.process.output_service")
local Terminal = require("kiwi.session.terminal")
local Snapshot = require("kiwi.terminal.snapshot")

local function session(bytes)
  return { pty = { bytes = bytes, reads = {}, read_available = function(self, limit)
    self.reads[#self.reads + 1] = limit
    local output = self.bytes:sub(1, limit)
    self.bytes = self.bytes:sub(#output + 1)
    return output
  end }, output = "" }
end

local function consume(target, output) target.output = target.output .. output end

return {
  output_service_batches_fast_reads_within_both_byte_bounds = function()
    local target = session(string.rep("x", 20000))
    local service = Service.new({ clock = function() return 0 end })
    local bytes, calls = service:drain({ target }, consume)
    Assert.equal(bytes, Service.default_max_bytes)
    Assert.equal(calls, 4)
    Assert.equal(#target.output, bytes)
    for _, requested in ipairs(target.pty.reads) do Assert.truthy(requested <= Service.chunk_bytes) end
    Assert.truthy(service.pending)
    service:drain({ target }, consume)
    Assert.equal(target.output, string.rep("x", 20000))
    Assert.equal(service.pending, false)
  end,
  output_service_yields_after_expensive_parsing_and_rotates_panes = function()
    local now = 0
    local service = Service.new({ clock = function() return now end })
    local a, b, c = session(string.rep("a", 20000)), session(string.rep("b", 20000)), session(string.rep("c", 20000))
    local visited = {}
    local function slow(target, output)
      visited[#visited + 1] = target
      consume(target, output)
      now = now + 0.020 -- One non-preemptible parse already exceeds the target.
    end
    local _, calls = service:drain({ a, b, c }, slow)
    Assert.equal(calls, 1)
    Assert.truthy(service.pending)
    service:drain({ c, a, b }, slow) -- The deferred pane moved in the array.
    Assert.equal(visited[1], a)
    Assert.equal(visited[2], b)
    service:drain({ a, b }, slow) -- Closing the deferred pane cannot leave a stale cursor.
    Assert.equal(visited[3], a)
    service:drain({ a, b }, slow)
    Assert.equal(visited[4], b)
  end,
  output_service_small_global_budget_cannot_starve_a_later_pane = function()
    local service = Service.new({ max_bytes = 1, clock = function() return 0 end })
    local a, b, c = session("AA"), session("BB"), session("CC")
    for _ = 1, 6 do Assert.equal(service:drain({ a, b, c }, consume), 1) end
    Assert.equal(a.output, "AA"); Assert.equal(b.output, "BB"); Assert.equal(c.output, "CC")
    local bytes, calls = service:drain({ a, b, c }, consume)
    Assert.equal(bytes, 0); Assert.equal(calls, 3); Assert.equal(service.pending, false)
    service:drain({}, consume)
    Assert.equal(service.next_pty, nil)
  end,
  output_service_empty_and_short_reads_do_not_spin_until_the_deadline = function()
    local service = Service.new({ clock = function() return 0 end })
    local a, b, c = session(""), session("short"), session("")
    local bytes, calls = service:drain({ a, b, c }, consume)
    Assert.equal(bytes, 5); Assert.equal(calls, 3); Assert.equal(service.pending, false)
    Assert.equal(b.output, "short")
  end,
  output_service_preserves_independent_unicode_and_protocol_streams = function()
    local streams = {
      string.rep("\27[31m界é\27[0m\r\n", 40),
      string.rep("\27]8;;https://example.com\7👩‍🚀\27]8;;\7\r\n", 40),
    }
    local now = 0
    local service = Service.new({ max_bytes = 13, clock = function() return now end })
    local sessions = {}
    for _, bytes in ipairs(streams) do
      local target = session(bytes)
      target.terminal = Terminal.new({ columns = 20, rows = 3 })
      sessions[#sessions + 1] = target
    end
    for _ = 1, 2000 do
      service:drain(sessions, function(target, output)
        target.terminal:write(output)
        now = now + 0.005
      end)
      if not service.pending then break end
    end
    Assert.equal(service.pending, false)
    for index, target in ipairs(sessions) do
      Assert.equal(target.pty.bytes, "")
      local reference = Terminal.new({ columns = 20, rows = 3 })
      reference:write(streams[index])
      Assert.equal(Snapshot.encode(Terminal.state(target.terminal)), Snapshot.encode(Terminal.state(reference)))
      target.terminal:close(); reference:close()
    end
  end,
  output_service_transfer_allowance_shares_the_elapsed_budget = function()
    local now = 0
    local image, text = session(string.rep("i", 20 * 1024)), session("interactive")
    image.transfer = true
    local service = Service.new({ max_bytes = 4, transfer_bytes = 16 * 1024,
      transfer_active = function(target) return target.transfer end, clock = function() return now end })
    local bytes, calls = service:drain({ image, text }, function(target, data)
      consume(target, data)
      now = now + 0.003
    end)
    Assert.equal(bytes, 4 + Service.chunk_bytes)
    Assert.equal(calls, 3)
    Assert.equal(image.pty.reads[2], Service.chunk_bytes)
    Assert.equal(text.output, "in")
    Assert.truthy(service.pending)

    -- Finishing the image can reveal ordinary text in that chunk. The next
    -- chunk still needs an ordinary allowance, as does the other pane.
    service:drain({ image, text }, function(target, data)
      consume(target, data)
      if #data == Service.chunk_bytes then target.transfer = false end
    end)
    Assert.equal(text.output, "inte")
    Assert.equal(#image.output, 4 + Service.chunk_bytes * 2)
    Assert.truthy(service.pending)
  end,
  output_service_never_enters_the_transfer_pass_after_an_expensive_parse = function()
    local now = 0
    local target = session(string.rep("i", 20 * 1024))
    local service = Service.new({ max_bytes = 4, transfer_bytes = 16 * 1024,
      transfer_active = function() return true end, clock = function() return now end })
    local bytes, calls = service:drain({ target }, function()
      now = now + Service.max_seconds
    end)
    Assert.equal(bytes, 4)
    Assert.equal(calls, 1)
    Assert.truthy(service.pending)
  end,
  output_service_rejects_invalid_limits_and_broken_reader_contracts = function()
    for _, bytes in ipairs({ 0, -1, 1.5, math.huge }) do
      Assert.equal(pcall(Service.new, { max_bytes = bytes, clock = function() return 0 end }), false)
    end
    Assert.equal(pcall(Service.new, {}), false)
    local service = Service.new({ max_bytes = 1, clock = function() return 0 end })
    local target = session("")
    target.pty.read_available = function() return "too long" end
    Assert.equal(pcall(service.drain, service, { target }, consume), false)
  end,
  output_service_alternates_input_with_the_echo_that_blocks_it = function()
    local now, waits = 0, 0
    local target = session("")
    local pty = target.pty
    pty.pending, pty.pending_offset, pty.bytes_written = string.rep("p", 5000), 1, 0
    -- The child takes 1000 bytes only once its previous echo has been drained.
    local function flush(endpoint)
      if #endpoint.bytes > 0 or endpoint.pending_offset > #endpoint.pending then return end
      endpoint.bytes = endpoint.pending:sub(endpoint.pending_offset, endpoint.pending_offset + 999)
      endpoint.pending_offset = endpoint.pending_offset + #endpoint.bytes
      endpoint.bytes_written = endpoint.bytes_written + #endpoint.bytes
    end
    function pty:wait_exchange(seconds) waits, now = waits + 1, now + 0.0001; return seconds > 0 end
    local service = Service.new({ clock = function() return now end })
    local bytes = service:exchange({ target }, flush, consume)
    Assert.equal(bytes, 5000)
    Assert.equal(target.output, pty.pending)
    Assert.equal(waits, 4)
  end,
  output_service_bounds_input_waits_and_ignores_a_child_that_stopped_reading = function()
    local now, waits, accepts = 0, 0, true
    local target = session("")
    local pty = target.pty
    pty.pending, pty.pending_offset, pty.bytes_written = string.rep("p", 1000000), 1, 0
    local function flush(endpoint)
      if accepts then endpoint.pending_offset, endpoint.bytes_written = endpoint.pending_offset + 1, endpoint.bytes_written + 1 end
    end
    function pty:wait_exchange(seconds) waits, now = waits + 1, now + 0.001; return seconds > 0 end
    local service = Service.new({ clock = function() return now end })
    service:exchange({ target }, flush, consume)
    Assert.truthy(waits <= 6)
    accepts, waits = false, 0
    service:exchange({ target }, flush, consume)
    Assert.equal(waits, 0)
  end,
  output_service_keeps_reading_a_program_that_refills_one_kibibyte_at_a_time = function()
    local now, left = 0, 40
    local target = session("")
    local pty = target.pty
    pty.pending, pty.pending_offset, pty.bytes_written = "", 1, 0
    local read = pty.read_available
    function pty:read_available(limit)
      local output = read(self, limit)
      self.last_read_bytes, now = #output, now + 0.0001
      return output
    end
    function pty:wait_output()
      if left == 0 then return false end
      left, self.bytes = left - 1, string.rep("x", 1024)
      return true
    end
    local service = Service.new({ clock = function() return now end })
    Assert.equal(service:exchange({ target }, function() end, consume), 0) -- an idle program is not waited for
    left, pty.bytes = 40, "echo"
    Assert.equal(service:exchange({ target }, function() end, consume), 4) -- nor is typing
    pty.bytes = string.rep("x", 1024)
    Assert.equal(service:exchange({ target }, function() end, consume), 41 * 1024)
    left, pty.bytes = math.huge, string.rep("x", 1024)
    local started = now
    service:exchange({ target }, function() end, consume)
    Assert.truthy(now - started <= Service.stream_seconds + 0.001)
  end,
  output_service_reads_on_after_a_reply = function()
    local now, questions = 0, 5
    local target = session("query")
    local pty = target.pty
    pty.pending, pty.pending_offset, pty.bytes_written = "", 1, 0
    function pty:wait_output()
      now, questions = now + 0.0001, questions - 1
      if questions > 0 then self.bytes = "query"; return true end
      return false
    end
    local service = Service.new({ clock = function() return now end })
    local function reply(owner, output)
      if #output > 0 then owner.pty.replied = true end
      consume(owner, output)
    end
    Assert.equal(service:exchange({ target }, function() end, reply), 25)
    Assert.equal(pty.replied, nil)
  end,
  output_service_gives_a_streaming_pane_one_block_a_turn = function()
    local now, gathered = 0, {}
    local stream = session(string.rep("x", 40 * 1024 * 1024))
    local pty = stream.pty
    pty.fd = 1
    pty.start_reader = function(self) self.reader = true; return true end
    pty.set_block = function(self, bytes) self.block = bytes end
    pty.gather = function(_, bytes) gathered[#gathered + 1] = bytes end
    local read = pty.read_available
    pty.read_available = function(self, bytes) local output = read(self, bytes); self.last_read_bytes = #output; return output end
    local rate, suited = 200 * 1024 * 1024, true
    local service = Service.new({ clock = function() return now end })
    local function turn() return (service:drain({ stream }, function(target, output) consume(target, output); now = now + #output / rate; return suited and #output or nil end)) end
    turn()
    Assert.truthy(pty.reader, "a thread reads ahead")
    for _ = 1, 4 do turn() end
    Assert.truthy(pty.block >= rate * Service.block_seconds - 4096, "as much as its speed allows")
    local block = pty.block
    Assert.equal(turn(), block, "and one block a turn")
    rate = rate / 2
    local before_slowdown = pty.block
    turn()
    Assert.truthy(pty.block < before_slowdown, "less once it takes too long")
    rate = 1024 * 1024 -- now it prints something slow to process
    for _ = 1, 5 do turn() end
    Assert.equal(pty.block, Service.minimum_block)
    suited = false -- the fast lane cannot take it, so a large block only keeps typing waiting
    for _ = 1, 3 do turn() end
    Assert.equal(pty.block, Service.least_block)
    rate = 10 * 1024 * 1024
    for _ = 1, 6 do turn() end
    for _ = 1, 6 do
      local before, block = now, turn()
      Assert.truthy(now - before < Service.block_seconds * 1.1, "a block that just fits is not followed by one four times as long")
      Assert.truthy(block > 32 * 1024, "and it still uses its time")
    end
    rate = 1024 * 1024
    suited = true
    turn()
    Assert.equal(pty.block, Service.minimum_block)
    pty.bytes = "echo"
    turn()
    local before = #gathered
    pty.bytes = "echo"
    turn()
    Assert.equal(#gathered, before, "typing does not wait for more")
  end,
}
