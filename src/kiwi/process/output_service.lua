-- Cooperative ordinary PTY output service. The byte ceiling bounds work even
-- with a coarse clock; the elapsed budget lets cold/expensive parsing yield.
-- A chunk cannot be preempted. Input must be flushed before calling drain.
local Service = {}
Service.__index = Service
Service.default_max_bytes = 16 * 1024
Service.chunk_bytes = 4 * 1024
Service.max_seconds = 0.008
Service.input_seconds = 0.004
Service.stream_seconds = 0.008
Service.stream_bytes = 512 -- a shorter read is typing or a finished program, not a stream

-- A pane that prints more than reader_bytes in a turn gets a thread that reads
-- ahead, and then one large block a turn: as much as was processed lately in
-- block_seconds. In the fast lane (kiwi.terminal.flood) every block costs a screenful
-- of ordinary work however large it is, and only the last one before a frame is seen;
-- output it cannot take, such as a scroll region, costs the same per byte. The
-- thread holds one block at most: a reply to typing waits behind all of it.
Service.reader_bytes = 2 * 1024
Service.first_block = 64 * 1024 -- until its speed is known
Service.minimum_block = 64 * 1024 -- in the lane: smaller ones would mostly pay for their screenful, on a slow Mac above all
Service.least_block = 8 * 1024 -- outside it, where a large one only keeps typing waiting
Service.maximum_block = 2 * 1024 * 1024
Service.block_seconds = 0.006
Service.short_seconds = 0.003 -- outside the lane, where shorter blocks cost no more per byte; a turn takes two, but only one is read ahead of a reply
Service.gather_seconds = 0.004

function Service.new(options)
  options = options or {}
  local bytes = options.max_bytes or Service.default_max_bytes
  local transfer_bytes = options.transfer_bytes or 0
  assert(type(bytes) == "number" and bytes >= 1 and bytes < math.huge and bytes % 1 == 0,
    "output service requires a positive integer byte budget")
  assert(type(transfer_bytes) == "number" and transfer_bytes >= 0 and transfer_bytes < math.huge and transfer_bytes % 1 == 0,
    "output service requires a nonnegative integer transfer budget")
  assert(transfer_bytes == 0 or type(options.transfer_active) == "function", "output service requires a transfer predicate")
  assert(type(options.clock) == "function", "output service requires a monotonic wall clock")
  return setmetatable({ max_bytes = bytes, transfer_bytes = transfer_bytes, transfer_active = options.transfer_active,
    clock = options.clock, pending = false, stats = { processing = 0, gathering = 0, block = 0 } }, Service)
end

function Service:read_ahead(pty, bytes)
  pty.streamed = (pty.streamed or 0) + bytes
  if pty.streamed < Service.reader_bytes or not pty.start_reader or not pty.fd or pty.eof then return end
  if pty.reader or pty:start_reader() then pty:set_block(Service.first_block) end
end

function Service:drain(sessions, consume)
  local count = #sessions
  self.pending = false
  if count == 0 then self.next_pty = nil; return 0, 0 end
  local index = 1
  for candidate, session in ipairs(sessions) do
    if session.pty == self.next_pty then index = candidate; break end
  end
  local quantum = math.min(Service.chunk_bytes, math.max(1, math.floor(self.max_bytes / count)))
  local remaining, extra = self.max_bytes, self.transfer_bytes
  local calls, total, drained, skipped, empty, streams = 0, 0, 0, 0, {}, 0
  for _, session in ipairs(sessions) do if session.pty.block then streams = streams + 1 end end
  local started, stats = self.clock(), self.stats
  local previous = started
  while (remaining > 0 or extra > 0) and drained < count and skipped < count do
    local ordinary = remaining > 0
    local session = sessions[index]
    if not empty[index] and (ordinary or self.transfer_active(session)) then
      skipped = 0
      local allowance = ordinary and math.min(quantum, remaining) or math.min(Service.chunk_bytes, extra)
      local block = ordinary and session.pty.block
      local requested = math.max(allowance, block or 0)
      if block and (session.pty.last_read_bytes or 0) >= Service.chunk_bytes then -- not for an echo or a short command
        session.pty:gather(block, Service.gather_seconds - (self.clock() - started))
        local gathered = self.clock()
        stats.gathering, previous = stats.gathering + gathered - previous, gathered
      end
      local output = session.pty:read_available(requested)
      assert(type(output) == "string" and #output <= requested, "PTY exceeded its output service allowance")
      calls = calls + 1
      total = total + #output
      if ordinary then remaining = remaining - math.min(#output, allowance) else extra = extra - #output end
      if #output < requested or session.pty.eof then
        empty[index], drained = true, drained + 1
      end
      index = index % count + 1
      -- Retain identity, not an array position: panes can move or close between
      -- turns. Advance before parsing so the next hot pane gets the next turn.
      -- Extra image reads must not take away the next ordinary pane's turn.
      if ordinary then self.next_pty = sessions[index].pty end
      local suited = #output > 0 and consume(session, output) or 0 -- bytes the fast lane could take
      local now = self.clock()
      stats.processing, stats.block = stats.processing + now - previous, math.max(stats.block, #output)
      assert(now >= previous, "output service clock moved backwards")
      if block and #output >= Service.chunk_bytes then
        -- In the lane the screenful makes small blocks look slow, so grow fourfold while half the
        -- time is to spare. Nowhere else: a block that just fits would be followed by one of four
        -- times the target. A processor waking up looks slow too, so shrink no faster than fourfold.
        local lane, took = suited * 2 >= #output, math.max(now - previous, 1e-5)
        local target = (lane and Service.block_seconds or Service.short_seconds) / math.max(1, streams)
        local size = #output * target / took
        if took > target then size = math.max(size, block / 4)
        else size = math.max(block, size, lane and took * 2 <= target and #output * 4 or 0) end
        session.pty:set_block(math.floor(math.max(lane and Service.minimum_block or Service.least_block, math.min(Service.maximum_block, size))))
      elseif ordinary and not block then self:read_ahead(session.pty, #output) end
      previous = now
      if now - started >= (block and Service.gather_seconds or Service.max_seconds) then break end
    else
      index = index % count + 1
      skipped = skipped + 1
    end
  end
  -- Arrange an immediate host turn when work was deferred, even if a skipped
  -- session's previous read happened to empty its descriptor.
  self.pending = drained < count
  return total, calls
end

local function blocked_writer(sessions, written)
  for index, session in ipairs(sessions) do
    local pty = session.pty
    if pty.bytes_written > written[index] and pty.pending_offset <= #pty.pending then return pty end
  end
end

local function has_block(sessions)
  for _, session in ipairs(sessions) do if session.pty.block then return true end end
end

local function streaming_reader(sessions)
  for _, session in ipairs(sessions) do
    local pty = session.pty
    local continues = pty.replied or (pty.last_read_bytes or 0) >= Service.stream_bytes
    pty.replied = nil
    if continues and not pty.eof then return pty end
  end
end

-- Deliver input, then drain output. macOS passes about 1 KiB each way at a time,
-- and a child echoing a paste reads no more until its echo is drained, so keep
-- alternating for a few milliseconds while a child is still taking input. A
-- program printing a lot refills that 1 KiB at once, so an empty descriptor does
-- not mean it is done: keep reading, or each piece would wait for its own frame.
-- The same goes for a program that just got a reply and may ask again.
function Service:exchange(sessions, flush, consume)
  local started, bytes, calls, written = self.clock(), 0, 0, {}
  for _, session in ipairs(sessions) do session.pty.streamed = nil end
  self.stats.processing, self.stats.gathering, self.stats.block = 0, 0, 0
  while true do
    for index, session in ipairs(sessions) do
      written[index] = session.pty.bytes_written
      flush(session.pty)
    end
    local read_bytes, read_calls = self:drain(sessions, consume)
    bytes, calls = bytes + read_bytes, calls + read_calls
    local elapsed = self.clock() - started
    local writer = not self.pending and blocked_writer(sessions, written)
    if not writer or not writer:wait_exchange(Service.input_seconds - elapsed) then
      if elapsed >= (has_block(sessions) and Service.gather_seconds or Service.stream_seconds) then return bytes, calls end
      if not self.pending then
        local reader = streaming_reader(sessions)
        if not reader or not reader:wait_output() then return bytes, calls end
      end
    end
  end
end

return Service
