local ffi = require("ffi")
local Assert = require("tests.assert")
local Parser = require("kiwi.terminal.parser")
local Pty = require("kiwi.process.pty")
local State = require("kiwi.terminal.state")
local OutputService = require("kiwi.process.output_service")
local Metrics = require("kiwi.bench.process_metrics")

local function wait_for_output(pty, token)
  local output = ""
  local deadline = Metrics.monotonic_seconds() + 5
  while Metrics.monotonic_seconds() < deadline do
    output = output .. pty:read_available(4096)
    if output:find(token, 1, true) then return true, output end
    if pty.eof then break end
    ffi.C.usleep(5000)
  end
  return false, output
end

local function pump(command, columns, rows, on_responses, environment, options)
  local pty = Pty.spawn(command, columns, rows, environment or { TERM = "xterm-kiwi", COLORTERM = "truecolor" }, options)
  local state = State.new(columns, rows)
  local parser = Parser.new(function(action)
    state:apply(action)
  end)
  local transcript = {}
  for _ = 1, 400 do
    local output = pty:read_available()
    if #output > 0 then
      transcript[#transcript + 1] = output
      parser:feed(output)
    end
    local responses = state:pop_responses()
    if #responses > 0 then
      pty:enqueue(on_responses and on_responses(responses) or table.concat(responses))
      pty:flush()
    end
    local status = pty:poll_exit()
    if status and pty.eof then
      Assert.equal(pty.exit_fd, nil)
      parser:finish()
      pty:shutdown()
      return table.concat(transcript), state, status
    end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  error("PTY integration test timed out")
end

local total = 0
local selected = os.getenv("KIWI_PTY_TESTS")
local function test(name, callback)
  if selected and selected ~= "" and not name:find(selected) then return end
  total = total + 1
  local ok, message = xpcall(callback, debug.traceback)
  if not ok then
    io.stderr:write("FAIL ", name, "\n", message, "\n")
    os.exit(1)
  end
  io.stdout:write("PASS ", name, "\n")
end

test("pty_launches_shell_independent_command_and_parses_output", function()
  local transcript, state, status = pump({ "/bin/sh", "-c", "printf 'hello\\r\\n\\033[31mred\\033[0m\\rX'; exit 7" }, 16, 4)
  Assert.equal(transcript, "hello\r\r\n\27[31mred\27[0m\rX")
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 7)
  Assert.equal(state:get(0, 1).glyph, "X")
  Assert.equal(state:get(1, 1).glyph, "e")
  Assert.truthy(state:get(1, 1).fg ~= state.default_cell.fg)
end)

test("pty_tells_a_password_prompt_from_ordinary_reading", function()
  local function reading(script)
    local pty = Pty.spawn({ "/bin/sh", "-c", script .. "; printf ready; read answer" }, 16, 4, { TERM = "xterm-kiwi", PATH = os.getenv("PATH") })
    local seen, deadline = "", os.time() + 5
    while not seen:find("ready", 1, true) and os.time() < deadline do
      seen = seen .. (pty:read_available() or "")
      ffi.C.usleep(1000)
    end
    local secret = pty:is_reading_secret()
    pty:shutdown()
    assert(seen:find("ready", 1, true), "child did not start")
    return secret, pty:is_reading_secret()
  end
  Assert.equal(reading("true"), false)
  local secret, after_close = reading("stty -echo")
  Assert.equal(secret, true)
  Assert.equal(after_close, false)
  Assert.equal(reading("stty -echo -icanon"), false)
end)

test("pty_applies_the_advertised_child_terminal_environment", function()
  local transcript, _, status = pump({ "/bin/sh", "-c", "printf 'term=%s colorterm=%s' \"$TERM\" \"${COLORTERM-unset}\"" }, 16, 4, nil, {
    TERM = "xterm-kiwi",
    COLORTERM = "truecolor",
  })
  Assert.equal(transcript, "term=xterm-kiwi colorterm=truecolor")
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_resolves_unqualified_commands_with_the_inherited_path", function()
  local transcript, _, status = pump({ "sh", "-c", "printf path-search" }, 16, 4)
  Assert.equal(transcript, "path-search")
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("application_child_receives_kiwi_program_identity_and_build_version", function()
  local environment = require("kiwi.process.environment").terminal("/tmp/kiwi-terminfo-fixture")
  local expected = "Kiwi|" .. require("kiwi.build").info().version .. "|xterm-kiwi|truecolor|/tmp/kiwi-terminfo-fixture"
  local transcript, _, status = pump({ "/bin/sh", "-c",
    "printf '%s|%s|%s|%s|%s' \"$TERM_PROGRAM\" \"$TERM_PROGRAM_VERSION\" \"$TERM\" \"$COLORTERM\" \"$TERMINFO\"" },
    80, 4, nil, environment)
  Assert.equal(transcript, expected)
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_starts_a_child_in_a_validated_local_working_directory", function()
  local _, _, status = pump({ "/bin/sh", "-c", "test \"$(pwd -P)\" = \"$(cd /tmp && pwd -P)\"" }, 16, 4, nil, {
    TERM = "xterm-kiwi",
  }, { cwd = "/tmp" })
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
  Assert.truthy(not pcall(Pty.spawn, { "/bin/sh" }, 16, 4, { TERM = "xterm-kiwi" }, { cwd = "relative" }))
end)

test("pty_working_directory_sets_pwd_for_programs_that_read_it", function()
  -- No shell runs here to repair PWD: programs such as yazi trust it directly.
  local transcript, _, status = pump({ "/usr/bin/printenv", "PWD" }, 80, 4, nil, {
    TERM = "xterm-kiwi", PWD = false,
  }, { cwd = "/tmp" })
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
  Assert.equal(transcript:gsub("[\r\n]+$", ""), "/tmp")
  local explicit = pump({ "/usr/bin/printenv", "PWD" }, 80, 4, nil, {
    TERM = "xterm-kiwi", PWD = "/tmp/explicit",
  }, { cwd = "/tmp" })
  Assert.equal(explicit:gsub("[\r\n]+$", ""), "/tmp/explicit")
end)

test("pty_missing_working_directory_fails_without_executing_the_command", function()
  local transcript, _, status = pump({ "/bin/sh", "-c", "printf COMMAND_MUST_NOT_RUN" }, 80, 4, nil, nil,
    { cwd = "/kiwi-nonexistent-working-directory/child" })
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 126)
  Assert.truthy(transcript:find("cannot enter the requested working directory", 1, true))
  Assert.equal(transcript:find("COMMAND_MUST_NOT_RUN", 1, true), nil)
end)

test("pty_read_budget_preserves_all_output_across_multiple_polls", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "printf 'abcdefghijklmnopqrstuvwxyz'" }, 16, 4, { TERM = "xterm-kiwi" })
  local transcript = ""
  local status
  for _ = 1, 400 do
    local output = pty:read_available(4)
    Assert.truthy(#output <= 4)
    Assert.equal(pty.read_budget_exhausted, #output == 4 and not pty.eof)
    transcript = transcript .. output
    status = pty:poll_exit()
    if status and pty.eof then
      break
    end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  Assert.equal(transcript, "abcdefghijklmnopqrstuvwxyz")
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_coalesces_native_reads_and_preserves_data_across_buffer_boundaries", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "awk 'BEGIN { for (i=0; i<2048; i++) printf \"0123456789abcdef\" }'" }, 80, 4)
  local chunks, status, bytes = {}, nil, 0
  for _ = 1, 400 do
    local output = pty:read_available(10003)
    Assert.equal(pty.last_read_bytes, #output)
    Assert.truthy(#output <= 10003)
    if #output > 0 then Assert.truthy(pty.last_read_calls > 0) end
    chunks[#chunks + 1] = output
    bytes = bytes + #output
    status = pty:poll_exit()
    if status and pty.eof then break end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  Assert.equal(status.code, 0)
  Assert.equal(pty.bytes_read, bytes)
  Assert.equal(table.concat(chunks), string.rep("0123456789abcdef", 2048))
end)

test("pty_applies_initial_winsize_and_reaps_child", function()
  local transcript, _, status = pump({ "/bin/sh", "-c", "stty size" }, 11, 7)
  Assert.truthy(transcript:find("7 11", 1, true) ~= nil)
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("independent_pty_reader_preserves_order_at_backpressure_and_shutdown", function()
  local pty = Pty.spawn({ "/bin/sh", "-c",
    "awk 'BEGIN { for (i=0; i<5000; i++) printf \"%05d:\" , i }'" }, 80, 4)
  Assert.truthy(pty:start_reader())
  Assert.truthy(pty.read_fd ~= pty.fd)
  -- Let the producer reach backpressure before making space in uneven reads.
  ffi.C.usleep(30000)
  local chunks, status = {}, nil
  for _ = 1, 1000 do
    chunks[#chunks + 1] = pty:read_available(301)
    status = pty:poll_exit()
    if status and pty.eof then break end
    if chunks[#chunks] == "" then ffi.C.usleep(2000) end
  end
  pty:shutdown()
  local expected = {}
  for index = 0, 4999 do expected[#expected + 1] = string.format("%05d:", index) end
  Assert.equal(table.concat(chunks), table.concat(expected))
  Assert.equal(status and status.code, 0)
  Assert.equal(pty.read_fd, nil)

  local flood = Pty.spawn({ "/usr/bin/yes" }, 80, 4)
  Assert.truthy(flood:start_reader())
  ffi.C.usleep(30000)
  flood:shutdown()
  flood:shutdown()
  Assert.equal(flood.read_fd, nil)
  Assert.equal(flood.fd, nil)
end)

test("pty_resize_notifies_the_child_process_group", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "stty size; IFS= read -r line; stty size" }, 10, 6, { TERM = "xterm-kiwi" })
  local transcript = ""
  local resized = false
  local status
  for _ = 1, 400 do
    transcript = transcript .. pty:read_available()
    if not resized and transcript:find("6 10", 1, true) then
      pty:resize(13, 5)
      pty:enqueue("\n")
      pty:flush()
      resized = true
    end
    status = pty:poll_exit()
    if status and pty.eof then
      break
    end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  Assert.truthy(resized)
  Assert.truthy(transcript:find("5 13", 1, true) ~= nil)
  Assert.equal(status.kind, "exit")
end)

test("pty_reports_pixel_dimensions_at_launch_and_after_font_resize", function()
  local child = [[
local ffi = require("ffi")
ffi.cdef("int ioctl(int fd, unsigned long request, ...);")
local query = 0x40087468
local function report()
  local size = ffi.new("unsigned short[4]")
  assert(ffi.C.ioctl(0, query, size) == 0)
  print(string.format("%d %d %d %d", size[0], size[1], size[2], size[3]))
  io.stdout:flush()
end
report()
assert(io.read())
report()
]]
  local pty = Pty.spawn({ arg[-1] or "luajit", "-e", child }, 10, 6, nil, { cell_width = 8, cell_height = 16 })
  local ready, first = wait_for_output(pty, "6 10 80 96")
  if ready then pty:resize(10, 6, 9, 18); pty:enqueue("\n"); pty:flush() end
  local resized, second = wait_for_output(pty, "6 10 90 108")
  pty:shutdown()
  Assert.truthy(ready, first)
  Assert.truthy(resized, second)
end)

test("terminal_generated_response_returns_through_pty", function()
  local transcript, _, status = pump({ "/bin/sh", "-c", "stty -echo; printf '\\033[6n'; IFS= read -r reply; stty echo; printf 'reply:%s' \"$reply\"" }, 8, 2, function(responses)
    return table.concat(responses) .. "\n"
  end)
  Assert.truthy(transcript:find("reply:\27[1;1R", 1, true) ~= nil)
  Assert.equal(status.kind, "exit")
end)

test("terminal_private_mode_response_returns_through_pty", function()
  local transcript, state, status = pump({ "/bin/sh", "-c", "stty -echo; printf '\\033[?1h\\033[?1$p'; IFS= read -r reply; stty echo; printf 'reply:%s' \"$reply\"" }, 8, 2, function(responses)
    return table.concat(responses) .. "\n"
  end)
  Assert.truthy(transcript:find("reply:\27[?1;1$y", 1, true) ~= nil)
  Assert.equal(state.modes.application_cursor, true)
  Assert.equal(status.kind, "exit")
end)

test("terminal_application_theme_and_version_replies_reach_the_child", function()
  local transcript, _, status = pump({ "/bin/sh", "-c", "stty -echo; printf '\\033[?996n\\033[>q'; IFS= read -r reply; stty echo; printf 'reply:%s' \"$reply\"" }, 8, 2, function(responses)
    return table.concat(responses) .. "\n"
  end)
  Assert.truthy(transcript:find("reply:\27[?997;1n\27P>|Kiwi(development)\27\\", 1, true))
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_unintegrated_shell_accepts_input_without_enabling_the_composer", function()
  local pty = Pty.spawn({ "/bin/sh", "-i" }, 80, 4, { TERM = "xterm-kiwi", ENV = false, BASH_ENV = false, PS1 = "KIWI> " })
  pty:enqueue("printf 'typed-from-pty\\n'\nexit\n")
  pty:flush()
  local transcript = ""
  local status
  for _ = 1, 400 do
    transcript = transcript .. pty:read_available()
    status = pty:poll_exit()
    if status and pty.eof then
      break
    end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  Assert.truthy(transcript:find("typed-from-pty\r\n", 1, true) ~= nil)
  local state = State.new(80, 4)
  Parser.new(state):feed(transcript)
  Assert.equal(require("kiwi.app.command_panel").prompt(state, true), nil)
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_discards_a_terminal_response_after_the_master_observes_slave_close", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "stty -echo; printf '\\033[6n'; exit 0" }, 8, 2, { TERM = "xterm-kiwi" })
  local transcript = ""
  for _ = 1, 400 do
    transcript = transcript .. pty:read_available()
    if pty.eof then break end
    ffi.C.usleep(5000)
  end
  Assert.truthy(transcript:find("\27[6n", 1, true) ~= nil)
  Assert.truthy(pty.eof)
  pty:enqueue("\27[1;1R")
  Assert.equal(pty:flush(), false)
  Assert.equal(pty.bytes_written, 0)
  pty:shutdown()
end)

test("pty_preserves_unread_final_output_after_an_injected_write_EIO", function()
  -- Different kernels report slave closure differently. Inject EIO only into
  -- write(), while retaining a real PTY and its unread output for the regression.
  local fake_ffi = setmetatable({
    C = setmetatable({ write = function() return -1 end }, { __index = ffi.C }),
    errno = function() return 5 end,
  }, { __index = ffi })
  local loader = assert(loadfile("src/kiwi/process/pty.lua"))
  setfenv(loader, setmetatable({ require = function(name)
    if name == "ffi" then return fake_ffi end
    return require(name)
  end }, { __index = _G }))
  local fault_pty = loader()
  local pty = Pty.spawn({ "/bin/sh", "-c", "stty -echo; printf final-child-output" }, 32, 2, { TERM = "xterm-kiwi" })
  local transcript = ""
  for _ = 1, 400 do
    transcript = pty:read_available(1)
    if #transcript > 0 then break end
    ffi.C.usleep(5000)
  end
  Assert.equal(transcript, "f")
  pty:enqueue("pending-input")
  Assert.equal(fault_pty.flush(pty), false)
  Assert.equal(pty.pending, "")
  Assert.equal(pty.eof, false)
  local status
  for _ = 1, 400 do
    transcript = transcript .. pty:read_available()
    status = pty:poll_exit()
    if status and pty.eof then break end
    ffi.C.usleep(5000)
  end
  Assert.equal(transcript, "final-child-output")
  Assert.truthy(status and pty.eof)
  pty:shutdown()
end)

test("pty_ctrl_c_reaches_the_foreground_process_group", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "trap 'printf caught-int; exit 0' INT; printf ready; while :; do sleep 1; done" }, 20, 4, { TERM = "xterm-kiwi" })
  if not wait_for_output(pty, "ready") then
    pty:shutdown()
    error("PTY did not install its INT handler")
  end
  pty:enqueue("\3")
  pty:flush()
  local transcript = ""
  local status
  for _ = 1, 400 do
    transcript = transcript .. pty:read_available()
    status = pty:poll_exit()
    if status and pty.eof then
      break
    end
    ffi.C.usleep(5000)
  end
  pty:shutdown()
  Assert.truthy(transcript:find("caught-int", 1, true) ~= nil)
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0)
end)

test("pty_shutdown_reaps_a_hup_and_term_resistant_child", function()
  local pty = Pty.spawn({ "/bin/sh", "-c", "trap '' HUP TERM; printf ready; while :; do sleep 1; done" }, 20, 4, { TERM = "xterm-kiwi" })
  local ready = wait_for_output(pty, "ready")
  pty:shutdown()
  Assert.truthy(ready, "PTY did not install its HUP and TERM handlers")
  Assert.truthy(pty.exited)
  Assert.equal(pty.exit_status.kind, "signal")
  Assert.equal(pty.exit_status.signal, 9)
  Assert.equal(pty.fd, nil)
  Assert.equal(pty.exit_fd, nil)
end)

test("pty_shutdown_hangs_up_a_child_blocked_on_unread_output", function()
  -- An exiting child waits for the kernel to drain unread tty output. Closing
  -- the master releases it, so a HUP-handling shell ends without escalation.
  local pty = Pty.spawn({ "/bin/sh", "-c",
    "trap 'exit 0' HUP; printf 'ready\\n'; line=$(printf '%0512d' 0); while :; do printf '%s\\n' \"$line\"; done" },
    80, 24, { TERM = "xterm-kiwi" })
  local ok, message = xpcall(function()
    Assert.truthy(wait_for_output(pty, "ready"))
    ffi.C.usleep(300000)
    local start = Metrics.monotonic_seconds()
    local queue = Pty.shutdown_queue()
    queue:add(pty)
    queue:finish()
    local elapsed = Metrics.monotonic_seconds() - start
    Assert.equal(pty.exit_status.kind, "exit")
    Assert.equal(pty.exit_status.code, 0)
    Assert.truthy(elapsed < 0.2, string.format("blocked child took %.3f s to exit after HUP", elapsed))
    Assert.equal(pty.fd, nil)
    Assert.equal(pty.exit_fd, nil)
  end, debug.traceback)
  pty:shutdown()
  assert(ok, message)
end)

test("pty_sessions_keep_input_output_and_lifecycle_isolated", function()
  local first = Pty.spawn({ "/bin/sh", "-c", "IFS= read -r value; printf 'first:%s' \"$value\"" }, 10, 4, { TERM = "xterm-kiwi" })
  local second = Pty.spawn({ "/bin/sh", "-c", "IFS= read -r value; printf 'second:%s' \"$value\"" }, 17, 5, { TERM = "xterm-kiwi" })
  first:enqueue("alpha\n")
  second:enqueue("beta\n")
  first:flush()
  second:flush()
  local first_output, second_output = "", ""
  local first_status, second_status
  for _ = 1, 400 do
    first_output = first_output .. first:read_available()
    second_output = second_output .. second:read_available()
    first_status = first:poll_exit()
    second_status = second:poll_exit()
    if first_status and first.eof and second_status and second.eof then break end
    ffi.C.usleep(5000)
  end
  first:shutdown()
  second:shutdown()
  Assert.truthy(first_output:find("first:alpha", 1, true) ~= nil)
  Assert.truthy(second_output:find("second:beta", 1, true) ~= nil)
  Assert.truthy(first_output:find("second:beta", 1, true) == nil)
  Assert.truthy(second_output:find("first:alpha", 1, true) == nil)
  Assert.equal(first_status.kind, "exit")
  Assert.equal(second_status.kind, "exit")
end)

test("pty_reader_holds_no_more_than_the_next_block", function()
  local pty = Pty.spawn({ "/usr/bin/yes", "a line that never ends" }, 80, 24)
  assert(pty:start_reader())
  for _, block in ipairs({ 64 * 1024, 256 * 1024, 32 * 1024 }) do
    pty:set_block(block)
    while #pty:read_available(Pty.reader_bytes) > 0 do if pty:backlog() <= block then break end end
    pty:gather(block, 2)
    local deadline = Metrics.monotonic_seconds() + 0.1
    while Metrics.monotonic_seconds() < deadline do assert(pty:backlog() <= block + 16 * 1024, "read too far ahead") end -- a reply would wait behind it
    assert(pty:backlog() >= block, "and no less") -- one 16 KiB read may have been under way when the limit fell
  end
  pty:shutdown()
end)

test("pty_cooperative_service_preserves_flood_output_and_another_child_reply", function()
  local sessions = {}
  local ok, message = xpcall(function()
    for _, command in ipairs({
      "head -c 131072 /dev/zero | tr '\\000' A; printf FLOODDONE",
      "stty -echo -icanon min 1 time 0; printf READY; dd bs=1 count=1 2>/dev/null; printf ACK",
    }) do
      sessions[#sessions + 1] = { pty = Pty.spawn({ "/bin/sh", "-c", command }, 80, 24,
        { TERM = "xterm-kiwi" }), chunks = {}, count = 0 }
    end
    local service = OutputService.new({ clock = Metrics.monotonic_seconds })
    local deadline, input_sent = Metrics.monotonic_seconds() + 10, false
    local function consume(target, output)
      target.chunks[#target.chunks + 1] = output
      target.count = target.count + #output
      if target == sessions[2] and not input_sent and table.concat(target.chunks):find("READY", 1, true) then
        target.pty:enqueue("x")
        input_sent = true
      end
    end
    while Metrics.monotonic_seconds() < deadline do
      for _, target in ipairs(sessions) do target.pty:flush() end
      local bytes = service:drain(sessions, consume)
      Assert.truthy(bytes <= OutputService.default_max_bytes + (sessions[1].pty.reader and OutputService.maximum_block or 0))
      local finished = true
      for _, target in ipairs(sessions) do
        target.status = target.pty:poll_exit()
        if not target.status or not target.pty.eof then finished = false end
      end
      if finished then break end
      ffi.C.usleep(1000)
    end
    Assert.truthy(input_sent, "second child did not become ready")
    Assert.equal(table.concat(sessions[1].chunks), string.rep("A", 131072) .. "FLOODDONE")
    Assert.equal(table.concat(sessions[2].chunks), "READYxACK")
    for _, target in ipairs(sessions) do
      Assert.truthy(target.status, "cooperative output fixture timed out")
      Assert.equal(target.status.kind, "exit")
      Assert.equal(target.status.code, 0)
    end
  end, debug.traceback)
  for _, target in ipairs(sessions) do target.pty:shutdown() end
  assert(ok, message)
end)

test("composer_runs_multiline_text_through_a_real_shell_prompt", function()
  local Terminal = require("kiwi.session.terminal")
  local Panel = require("kiwi.app.command_panel")
  local terminal = Terminal.new({ columns = 80, rows = 10 })
  local child = Pty.spawn({ "zsh", "-f", "-i" }, 80, 10, {
    TERM = "xterm-256color", PS1 = "%{\27]133;A\7%}KIWI> ", RPROMPT = "", ZDOTDIR = "/nonexistent-kiwi-test-dir",
  })
  local function until_state(predicate)
    local deadline = Metrics.monotonic_seconds() + 5
    repeat
      terminal:write(child:read_available(4096))
      if predicate() then return true end
      if child.eof then break end
      ffi.C.usleep(5000)
    until Metrics.monotonic_seconds() >= deadline
    return false
  end
  local ok, message = xpcall(function()
    local state = Terminal.state(terminal)
    Assert.truthy(until_state(function()
      return state.command_regions.open and state.modes.bracketed_paste
    end), "expected Zsh prompt and bracketed paste mode")
    local editor = Panel.new("edit")
    editor:insert("printf '%s%s\\n' KIWI- FIRST\nprintf '%s%s\\n' KIWI- SECOND")
    local input = assert(editor:submission(state, state.command_regions.open, child:is_foreground(), true))
    child:enqueue(input)
    child:flush()
    Assert.truthy(until_state(function()
      state:select_all()
      local text = state:selection_text(65536) or ""
      return text:find("KIWI-FIRST", 1, true) and text:find("KIWI-SECOND", 1, true)
    end), "the shell did not run both lines")
  end, debug.traceback)
  child:shutdown()
  terminal:close()
  assert(ok, message)
end)

local function command_path(name)
  local lookup = assert(io.popen("command -v " .. name .. " 2>/dev/null"))
  local path = lookup:read("*l")
  lookup:close()
  return path
end

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function read_file(path)
  local file = io.open(path, "rb")
  if not file then return nil end
  local bytes = file:read("*a")
  file:close()
  return bytes
end

local function verify_integrated_composer(shell, executable, legacy_bash)
  local Terminal = require("kiwi.session.terminal")
  local Panel = require("kiwi.app.command_panel")
  local Integration = require("kiwi.process.shell_integration")
  local root = assert(os.getenv("KIWI_ROOT"))
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-shell.XXXXXX"))
  local directory = assert(temporary:read("*l"))
  temporary:close()
  local terminal, child
  local result_path = directory .. "/composer-output.txt"
  local ok, problem = xpcall(function()
    if shell == "zsh" then
      local zshrc = assert(io.open(directory .. "/.zshrc", "wb"))
      assert(zshrc:write("unset HISTFILE\n"))
      assert(zshrc:close())
    end
    local inputrc = assert(io.open(directory .. "/inputrc", "wb"))
    assert(inputrc:write(legacy_bash and "" or "set enable-bracketed-paste on\n"))
    assert(inputrc:close())
    local environment = require("kiwi.process.environment").terminal(root .. "/.build/terminfo")
    for name, value in pairs({ HOME = directory, ZDOTDIR = directory, XDG_CONFIG_HOME = directory,
      XDG_DATA_HOME = directory, XDG_STATE_HOME = directory, XDG_CACHE_HOME = directory,
      INPUTRC = directory .. "/inputrc", HISTFILE = "/dev/null", ENV = false, BASH_ENV = false, fish_features = false,
      PROMPT_COMMAND = false, PS0 = false, PS1 = "KIWI> ", RPROMPT = "", TMUX = false, TMUX_PANE = false,
      -- Debian and Ubuntu's /etc/zsh/zshrc runs compinit, which stops at an
      -- "insecure directories" question on some hosted runners.
      skip_global_compinit = "1",
      BASH_SILENCE_DEPRECATION_WARNING = "1", LESS = false, LESSOPEN = false, LESSCLOSE = false, LESSHISTFILE = "-",
      LC_ALL = "en_US.UTF-8" }) do environment[name] = value end
    local command, additions, reason = Integration.prepare({ executable }, root .. "/integrations/v1", function(name) return environment[name] end)
    assert(additions.KIWI_SHELL_INTEGRATION, reason)
    for name, value in pairs(additions) do environment[name] = value end
    terminal = Terminal.new({ columns = 100, rows = 24 })
    local state = Terminal.state(terminal)
    child = Pty.spawn(command, 100, 24, environment, { cwd = directory })

    local function wait(label, predicate)
      local deadline = Metrics.monotonic_seconds() + 8
      local observed = ""
      repeat
        local output = child:read_available(4096)
        observed = (observed .. output):sub(-4096)
        terminal:write(output)
        local responses = table.concat(terminal:pop_responses())
        if responses ~= "" then child:enqueue(responses) end
        child:flush()
        if predicate() then return end
        if child.eof then break end
        ffi.C.usleep(5000)
      until Metrics.monotonic_seconds() >= deadline
      error(shell .. " did not reach " .. label .. ": " .. string.format("%q", observed))
    end

    local function prompt()
      return Panel.prompt(state, child:is_foreground())
    end

    -- The marker comes before the shell's line editor is on. Text typed in between is echoed by the
    -- terminal driver, in another place than where the shell then draws it.
    local function editable(previous) return prompt() and prompt() ~= previous and (legacy_bash or state.modes.bracketed_paste) end
    wait("the integrated prompt", function() return editable() end)
    local original = prompt()
    local draft = Panel.new("edit")
    local contents = "界 é\nsecond line\n"
    assert(draft:insert("/usr/bin/printf '%s\\n' '界 é\nsecond line' | /usr/bin/tee composer-output.txt"))
    local input, submission_reason = draft:submission(state, original, child:is_foreground(), false)
    if legacy_bash then
      Assert.equal(input, nil)
      Assert.equal(submission_reason, "Shell needs bracketed paste")
      return
    end
    assert(input, submission_reason)
    child:enqueue(input)
    wait("the editable draft", function()
      state:select_all()
      local text = state:selection_text(65536) or ""
      state.selection:clear()
      return text:find("composer-output.txt", 1, true)
    end)
    Assert.equal(read_file(result_path), nil, "inserting the draft executed it")
    local edited = assert(prompt(), "the shell did not return to editable input")
    if shell ~= "nu" then Assert.equal(edited, original, "insertion unexpectedly replaced the prompt") end
    child:enqueue("\r")
    wait("the completed command and next prompt", function()
      return editable(edited) and read_file(result_path) == contents
    end)
    local blocks = assert(state:command_blocks())
    Assert.equal(blocks.rows[1][2], "0")
    local output = assert(state:command_output(4096, blocks.region_ids[blocks.rows[1]]))
    Assert.equal(output, contents, "completed block must contain the exact command output")

    if shell == "bash" then
      local idle = prompt()
      local draft = Panel.new("edit")
      assert(draft:insert("printf '%s\\n' draft-first\nprintf '%s\\n' draft-second"))
      child:enqueue(assert(draft:submission(state, idle, child:is_foreground(), true)))
      wait("the completed multiline submission", function() return editable(idle) end)
      local blocks = assert(state:command_blocks())
      Assert.equal(#blocks.rows, 2, "a multiline submission should create one completed block")
      local region = blocks.region_ids[blocks.rows[1]]
      Assert.equal(assert(state:command_output(4096, region)), "draft-first\ndraft-second\n")
    end

    do -- click between the two words of a typed command, then type there
      local PromptClick = require("kiwi.input.prompt_click")
      local function screen_text()
        state:select_all()
        local text = state:selection_text(65536) or ""
        state.selection:clear()
        return text
      end
      local idle = prompt()
      PromptClick.note_input(state)
      child:enqueue("echo left right")
      wait("the typed command", function() return screen_text():find("echo left right", 1, true) end)
      local row, column = state.primary.cursor.row
      for index = 0, state.columns - 1 do
        if state.primary.rows[row].cells[index].glyph == "r" and state.primary.rows[row].cells[index + 1].glyph == "i" then column = index end
      end
      local bytes, times = PromptClick.bytes(state, row, assert(column))
      child:enqueue(assert(bytes, "the click did nothing"):rep(times or 1))
      wait("the cursor under the click", function() return state.primary.cursor.row == row and state.primary.cursor.column == column end)
      child:enqueue("X")
      wait("text typed at the click", function() return screen_text():find("echo left Xright", 1, true) end)
      child:enqueue("\r")
      wait("the next prompt", function() return editable(idle) end)
    end

    if shell == "zsh" and command_path("less") then
      local idle = prompt()
      child:enqueue("less composer-output.txt\r")
      wait("less on the alternate screen", function() return state.active_screen == state.alternate and not child:is_foreground() end)
      Assert.equal(draft:submission(state, idle, child:is_foreground(), true), nil)
      child:enqueue("q")
      wait("the returned shell prompt", function() return state.active_screen == state.primary and editable(idle) end)
    end
  end, debug.traceback)
  if child then child:shutdown() end
  if terminal then terminal:close() end
  local cleanup = os.execute("rm -rf -- " .. shell_quote(directory))
  assert(ok, problem)
  Assert.equal(cleanup, 0, "failed to clean up the shell fixture")
end

local function has_legacy_readline(bash)
  local process = assert(io.popen(shell_quote(bash) .. " --version"))
  local major, minor = assert(process:read("*l")):match("version (%d+)%.(%d+)")
  process:close()
  major, minor = assert(tonumber(major)), assert(tonumber(minor))
  return major < 4 or (major == 4 and minor < 4)
end

local function test_composer(shell, path, legacy_bash)
  local scenario = legacy_bash and "rejects_insert_without_bracketed_paste" or "inserts_runs_and_captures_multiline_output"
  test("integrated_" .. shell .. "_" .. scenario, function() verify_integrated_composer(shell, path, legacy_bash) end)
end

local required_shells = {}
for name in (os.getenv("KIWI_REQUIRE_SHELLS") or ""):gmatch("[^,]+") do required_shells[name] = true end
for _, shell in ipairs({ "bash", "zsh", "fish", "nu" }) do
  local path = command_path(shell)
  if path then
    local legacy_bash = shell == "bash" and has_legacy_readline(path)
    test_composer(shell, path, legacy_bash)
    if shell == "bash" and not legacy_bash and has_legacy_readline("/bin/bash") then
      test_composer(shell, "/bin/bash", true)
    end
  elseif required_shells[shell] then error("required PTY shell is unavailable: " .. shell)
  else io.stdout:write("SKIP integrated composer PTY check (", shell, " unavailable).\n") end
end

-- The controller's part of a command view, over a real shell: open, press a key, follow the next prompt.
test("integrated_zsh_keeps_history_in_the_home_folder", function()
  local zsh = command_path("zsh")
  if not zsh then io.stdout:write("SKIP zsh history check (zsh unavailable).\n"); return end
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-history.XXXXXX"))
  local directory = assert(temporary:read("*l"))
  temporary:close()
  local inject = shell_quote(assert(os.getenv("KIWI_ROOT")) .. "/integrations/v1/inject/zsh")
  local function history(rc)
    local file = assert(io.open(directory .. "/.zshrc", "wb"))
    file:write(rc)
    file:close()
    local process = assert(io.popen("env -i HOME=" .. directory .. " TERM=xterm PATH=/usr/bin:/bin KIWI_SHELL_INTEGRATION_INJECT_DIR=" .. inject
      .. " ZDOTDIR=" .. inject .. " KIWI_SHELL_INTEGRATION_ORIGINAL_ZDOTDIR=" .. directory .. " " .. shell_quote(zsh) .. " -i -c 'print -r -- $HISTFILE' 2>/dev/null"))
    local text = process:read("*a")
    process:close()
    return text
  end
  local default, chosen = history(""), history("HISTFILE=/tmp/chosen\n")
  os.execute("rm -rf " .. directory)
  -- Only macOS's own /etc/zshrc sets a history file.
  assert(default == directory .. "/.zsh_history\n" or default == "\n", "history went to " .. default)
  assert(chosen == "/tmp/chosen\n", chosen)
end)

test("integrated_zsh_command_view_stages_a_file_and_reads_the_result", function()
  local zsh, git = command_path("zsh"), command_path("git")
  if not zsh or not git then io.stdout:write("SKIP command view PTY check (zsh or git unavailable).\n"); return end
  local Terminal = require("kiwi.session.terminal")
  local Panel = require("kiwi.app.command_panel")
  local CommandView = require("kiwi.app.command_view")
  local Integration = require("kiwi.process.shell_integration")
  local Filesystem = require("kiwi.platform.filesystem")
  local root = assert(os.getenv("KIWI_ROOT"))
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-view.XXXXXX"))
  local directory = assert(Filesystem.realpath(assert(temporary:read("*l"))))
  temporary:close()
  local terminal, child
  local function write(name, text)
    local file = assert(io.open(directory .. "/" .. name, "wb"))
    assert(file:write(text))
    file:close()
  end
  local function index_of()
    local process = assert(io.popen("cd " .. shell_quote(directory) .. " && git -c core.quotepath=false diff --cached --name-only"))
    local text = process:read("*a")
    process:close()
    return text
  end
  local ok, problem = xpcall(function()
    write(".zshrc", "unset HISTFILE\nPROMPT='%~ %% '\n")
    write(".gitignore", ".*\n")
    write("my file.txt", "one\n")
    write("-dash 'ü'.txt", "one\n")
    write("*.txt", "one\n")
    local environment = require("kiwi.process.environment").terminal(root .. "/.build/terminfo")
    for name, value in pairs({ HOME = directory, ZDOTDIR = directory, XDG_CONFIG_HOME = directory, XDG_STATE_HOME = directory, XDG_CACHE_HOME = directory,
      HISTFILE = "/dev/null", RPROMPT = "", TMUX = false, LESS = false, PAGER = false, GIT_PAGER = false, LC_ALL = "en_US.UTF-8", skip_global_compinit = "1",
      GIT_CONFIG_NOSYSTEM = "1", GIT_AUTHOR_NAME = "Ada", GIT_AUTHOR_EMAIL = "a@example.com", GIT_COMMITTER_NAME = "Ada", GIT_COMMITTER_EMAIL = "a@example.com" }) do environment[name] = value end
    local command, additions = Integration.prepare({ zsh }, root .. "/integrations/v1", function(name) return environment[name] end)
    for name, value in pairs(additions) do environment[name] = value end
    terminal = Terminal.new({ columns = 120, rows = 30 })
    local state = Terminal.state(terminal)
    child = Pty.spawn(command, 120, 30, environment, { cwd = directory })
    local function prompt() return Panel.prompt(state, child:is_foreground()) end
    local function wait(label, predicate)
      local deadline = Metrics.monotonic_seconds() + 8
      repeat
        terminal:write(child:read_available(4096))
        local responses = table.concat(terminal:pop_responses())
        if responses ~= "" then child:enqueue(responses) end
        child:flush()
        if predicate() then return end
        ffi.C.usleep(5000)
      until child.eof or Metrics.monotonic_seconds() >= deadline
      state:select_all()
      error("did not reach " .. label .. ":\n" .. (state:selection_text(65536) or ""))
    end
    local function ready(label, previous) wait(label, function() return prompt() and prompt() ~= previous and state.modes.bracketed_paste end) end
    local function run(line)
      local idle = prompt()
      child:enqueue(line .. "\r")
      ready("the prompt after " .. line, idle)
    end
    local function open(follow)
      return CommandView.open(state, CommandView.newest(state), { exists = Filesystem.kind, hostname = require("kiwi.process.local_directory").hostname(),
        command = follow and follow.command })
    end
    local function perform(model, key, item)
      return CommandView.perform(model, key, assert(model:find(item), "no row for " .. item), { state = state, prompt = prompt(), foreground = child:is_foreground() })
    end
    local function screen()
      state:select_all()
      local text = state:selection_text(65536) or ""
      state.selection:clear()
      return text
    end

    ready("the first prompt")
    run("git init -q -b main . && git commit -q --allow-empty -m start && git status")
    local model = open()
    Assert.equal(model.title, "Git status")
    -- Stage three awkward names, each followed to its refreshed list.
    local staged = {}
    for _, name in ipairs({ "*.txt", "my file.txt" }) do
      Assert.truthy(model:data(model:find(name)).untracked, name)
      local idle = prompt()
      local bytes, reason, follow = perform(model, "s", name)
      child:enqueue(assert(bytes, reason))
      ready("the prompt after staging " .. name, idle)
      model = open(follow)
      Assert.equal(model.title, "Git status")
      Assert.truthy(model:data(model:find(name)).staged, name .. " should read back as staged")
      staged[#staged + 1] = name
      Assert.equal(index_of(), table.concat(staged, "\n") .. "\n", "only the chosen file may be staged")
    end
    local quoted = "-dash 'ü'.txt" -- a name with a quote is typed for review, because not every shell reads that quoting alike
    child:enqueue(assert(perform(model, "s", quoted)))
    wait("the typed command", function() return screen():find("git add -- ", 1, true) and state.primary.cursor.column > 30 end)
    Assert.equal(index_of(), "*.txt\nmy file.txt\n")
    local idle = prompt()
    child:enqueue("\r")
    ready("the prompt after Return", idle)
    Assert.equal(index_of(), "*.txt\n-dash 'ü'.txt\nmy file.txt\n")

    -- A destructive key types the command and leaves the file alone until Return.
    run("git commit -qm all; echo two > 'my file.txt'; git status --short")
    model = open()
    require("kiwi.input.prompt_click").note_input(state)
    child:enqueue(assert(perform(model, "x", "my file.txt")))
    wait("the discard command at the prompt", function() return screen():find("git restore -- 'my file.txt'", 1, true) end)
    Assert.equal(read_file(directory .. "/my file.txt"), "two\n")
    Assert.equal(perform(model, "s", "my file.txt"), nil, "a second key must not join the typed command")
    idle = prompt()
    child:enqueue("\r")
    ready("the prompt after the reviewed discard", idle)
    Assert.equal(read_file(directory .. "/my file.txt"), "one\n")

    -- A pager leaves nothing, or only the page that was read; running it again fills the list.
    if command_path("less") then
      for _, less in ipairs({ "R", "RX" }) do
        run("for i in $(seq 60); do git commit -q --allow-empty -m \"change $i\"; done; export LESS=" .. less)
        idle = prompt()
        child:enqueue("git log\r")
        wait("the pager", function() return not child:is_foreground() and screen():find("change 60", 1, true) end)
        child:enqueue("q")
        ready("the prompt after the pager", idle)
        model = open()
        Assert.truthy(model.rerun, "LESS=" .. less)
        if less == "R" then Assert.equal(model.status, "No output was kept. Git may have shown it in a pager.") end
        idle = prompt()
        local bytes, reason, follow = CommandView.perform(model, "r", 1, { state = state, prompt = prompt(), foreground = child:is_foreground() })
        child:enqueue(assert(bytes, reason))
        ready("the prompt after the full log", idle)
        model = open(follow)
        Assert.equal(model.title, "Git log")
        Assert.equal(#model.rows, less == "R" and 62 or 122)
      end
    end

    run("mkdir sub; touch extra; git status --short")
    model = open()
    run("cd sub")
    Assert.truthy(select(2, perform(model, "s", "extra")):find("another folder", 1, true))
  end, debug.traceback)
  if child then child:shutdown() end
  if terminal then terminal:close() end
  local cleanup = os.execute("rm -rf -- " .. shell_quote(directory))
  assert(ok, problem)
  Assert.equal(cleanup, 0)
end)

test("table_cli_streams_text_fields_through_a_real_pty", function()
  local transcript, state, status = pump({ "/bin/sh", "-c", [[printf 'Path\tStatus\nalpha\t\nbeta\tfailed' | "$1" src/kiwi/app/main.lua --table]],
    "table-test", arg[-1] or "luajit" }, 80, 10)
  Assert.equal(status.code, 0, transcript)
  Assert.truthy(state.command_table.finished)
  Assert.equal(#state.command_table.rows, 2)
  Assert.equal(state.command_table.rows[1][2], "")
  Assert.equal(state.command_table.rows[2][2], "failed")
  Assert.truthy(transcript:find("2 rows ready", 1, true))
end)

-- A pinned command's pane: the real runner, the real shell and real file events.
local function with_pin(command, options, body)
  local Json = require("kiwi.json")
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-pin.XXXXXX"))
  local folder = temporary:read("*l")
  temporary:close()
  local work = folder .. "/work"
  assert(os.execute("mkdir -p " .. work .. "/build") == 0)
  local pin = { folder = work, state = State.new(options.columns or 60, 16, { visibility_reporting = true }) }
  local parser = Parser.new(pin.state)
  if options.prepare then options.prepare(pin) end
  local rc = assert(io.open(folder .. "/.zshrc", "wb"))
  assert(rc:write("echo NOISE from a startup file\nalias shout='echo loud'\n"))
  rc:close()
  pin.child = Pty.spawn({ arg[-1] or "luajit", "src/kiwi/app/main.lua", "pin",
    Json.encode({ definition = { version = 1, command = command, directory = work, automatic = options.automatic ~= false, every = options.every, file = options.file and work .. "/" .. options.file }, last = options.last, restored = options.restored, settings = options.settings }) },
    options.columns or 60, 16, { TERM = "xterm-kiwi", SHELL = "/bin/zsh", HOME = folder, ZDOTDIR = folder, KIWI_WIDGETS = options.widgets == false and "0" or "1" })
  function pin.write(name, text)
    local file = assert(io.open(work .. "/" .. name, "wb"))
    file:write(text or tostring(Metrics.monotonic_seconds())); file:close()
  end
  function pin.screen()
    local lines = {}
    for row = 0, 15 do
      local text = {}
      for column = 0, pin.state.columns - 1 do text[#text + 1] = pin.state:get(column, row).glyph end
      lines[#lines + 1] = (table.concat(text):gsub("%s+$", ""))
    end
    return table.concat(lines, "\n")
  end
  function pin.pump(seconds, wanted)
    local deadline = Metrics.monotonic_seconds() + seconds
    repeat
      parser:feed(pin.child:read_available(65536))
      pin.child:flush()
      if wanted and wanted() then return true end
      ffi.C.usleep(5000)
    until Metrics.monotonic_seconds() >= deadline
    return false
  end
  function pin.shows(text, seconds)
    Assert.truthy(pin.pump(seconds or 10, function() return pin.screen():find(text, 1, true) end), "expected " .. text .. " in:\n" .. pin.screen())
  end
  function pin.runs()
    local count = 0
    for _, region in ipairs(pin.state.command_regions.regions) do if region.state == "completed" then count = count + 1 end end
    return count
  end
  function pin.key(text) pin.child:enqueue(text); pin.child:flush() end
  local ok, problem = xpcall(function() body(pin) end, debug.traceback)
  pin.child:shutdown()
  os.execute("rm -rf " .. folder)
  assert(ok, problem)
end

test("pin_from_a_project_waits_for_a_change", function()
  with_pin("echo ran > /dev/null; echo hello", { restored = true, columns = 40 }, function(pin)
    pin.shows("Runs when a file changes"); pin.shows("echo hello")
    pin.pump(1.2)
    Assert.equal(pin.runs(), 0)
    pin.write("in.txt", "go\n"); pin.shows("Done at")
    Assert.equal(pin.runs(), 1)
    pin.key("q")
  end)
end)

test("pin_reruns_in_the_users_shell_when_a_file_changes", function()
  with_pin("cat in.txt; shout; false", {}, function(pin)
    pin.shows("p pause")
    Assert.equal(pin.screen():find("NOISE", 1, true), nil)
    pin.shows("loud"); pin.shows("Exit 1 at")
    pin.pump(1.2)
    pin.write("in.txt", "first\n")
    pin.shows("first"); pin.shows("last change in.txt"); pin.shows("Changed: ")
    Assert.equal(pin.runs(), 2)
    Assert.equal(pin.state.command_regions.regions[2].command_text, "cat in.txt; shout; false")
    Assert.equal(pin.state.command_regions.regions[2].exit_status, 1)
    pin.pump(1.2)
    pin.write("build/out.o"); pin.write(".in.txt.swp") -- neither is a reason
    pin.pump(1.5)
    Assert.equal(pin.runs(), 2)
    pin.key("p"); pin.shows("Paused")
    Assert.equal(pin.state.user_vars.kiwi_pin, "paused")
    pin.write("in.txt", "second\n"); pin.pump(1.2)
    Assert.equal(pin.runs(), 2)
    pin.key("r"); pin.shows("second")
    pin.key("q")
    Assert.truthy(pin.pump(5, function() return pin.child:poll_exit() end))
  end)
end)

-- What a watched command's pane marks in reverse video.
local function marked(pin)
  local parts = {}
  for row = 0, 15 do for column = 0, pin.state.columns - 1 do
    local cell = pin.state:get(column, row)
    if cell.bg ~= pin.state.default_cell.bg then parts[#parts + 1] = cell.glyph end
  end end
  return table.concat(parts)
end

test("watch_runs_again_in_place_and_marks_what_changed", function()
  with_pin("echo x >> ran; /usr/bin/wc -l < ran; echo steady; shout; false", { every = 1, settings = { chart = true } }, function(pin)
    pin.shows("Every 1 s"); pin.shows("Exit 1 at")
    Assert.equal(pin.screen():find("NOISE", 1, true), nil)
    Assert.truthy(pin.pump(8, function() return marked(pin) == "3" end), "nothing marked:\n" .. pin.screen())
    Assert.truthy(pin.screen():find("^%$ echo x")); pin.shows("loud"); pin.shows("last change")
    Assert.equal(pin.state.scrollback:size(), 0) -- runs replace each other
    Assert.equal(#pin.state.widgets.list, 1); Assert.truthy(#pin.state.widgets.list[1].values >= 2)
    local before = pin.runs()
    pin.pump(3.2)
    Assert.truthy(pin.runs() - before >= 2 and pin.runs() - before <= 4, "ran " .. pin.runs() - before .. " times")
    Assert.equal(pin.state.command_regions.regions[#pin.state.command_regions.regions].exit_status, 1)
    Assert.equal(#pin.state.widgets.list, 1)
    local marks = require("kiwi.terminal.command_status").marks(pin.state, 400)
    Assert.equal(#marks, 1); Assert.equal(marks[1].count, 1) -- one command, however often it ran
    pin.key("p"); pin.shows("Paused"); before = pin.runs(); pin.pump(1.6); Assert.equal(pin.runs(), before)
    Assert.equal(pin.state.user_vars.kiwi_pin, "paused")
    pin.key("+"); pin.pump(0.3); Assert.equal(pin.state.user_vars.kiwi_pin_every, "2")
    pin.key("c"); pin.pump(3, function() return #pin.state.widgets.list == 0 end); pin.shows("c chart")
    pin.key("p"); pin.shows("Every 2 s")
    pin.state:resize(44, 16); pin.child:resize(44, 16); pin.pump(1.5); pin.shows("steady")
    pin.key("q")
    Assert.truthy(pin.pump(5, function() return pin.child:poll_exit() end))
  end)
end)

test("watch_never_piles_up_and_stops_while_hidden", function()
  with_pin("echo start >> ran; /bin/sleep 1.6; echo end >> ran; echo 7", { every = 1, widgets = false, settings = { pause_hidden = true } }, function(pin)
    pin.shows("Done at", 8)
    pin.pump(4)
    local order = {}
    for line in io.lines(pin.folder .. "/ran") do order[#order + 1] = line end
    for index, line in ipairs(order) do Assert.equal(line, index % 2 == 1 and "start" or "end") end
    Assert.truthy(#order <= 5, "ran too often")
    local parser = Parser.new(pin.state)
    local function see(visible)
      pin.state:set_view_visibility(visible)
      for _, response in ipairs(pin.state:pop_responses()) do pin.key(response) end
    end
    see(false); pin.pump(3)
    local hidden = pin.runs(); pin.pump(3); Assert.equal(pin.runs(), hidden)
    see(true); Assert.truthy(pin.pump(4, function() return pin.runs() > hidden end), "it did not go on")
    pin.key("q")
  end)
end)

test("watch_asks_before_it_repeats_something_risky_and_waits_when_restored", function()
  with_pin("rm gone", { every = 1 }, function(pin)
    pin.shows("Run it every 1 s?"); pin.pump(1.5); Assert.equal(pin.runs(), 0)
    pin.key("y"); pin.shows("Exit 1 at"); pin.key("q")
  end)
  with_pin("echo hello", { every = 1, restored = true }, function(pin)
    pin.shows("Paused"); pin.pump(1.5); Assert.equal(pin.runs(), 0)
    pin.key("p"); pin.shows("Done at"); pin.key("q")
  end)
end)

test("follow_keeps_up_with_a_log_that_is_replaced_and_emptied", function()
  with_pin("unused", { file = "app.log", prepare = function(pin) local file = io.open(pin.folder .. "/app.log", "wb"); file:write("old one\nold two\n"); file:close() end }, function(pin)
    local function append(text) local file = assert(io.open(pin.folder .. "/app.log", "ab")); file:write(text); file:close() end
    pin.shows("old two"); pin.shows("Following app.log")
    append("\27[31mred\27[2J line\nhalf"); pin.shows("red line"); pin.shows("half"); pin.shows("1 new line")
    Assert.truthy(pin.screen():find("old one", 1, true)) -- the file cannot clear the pane
    append(" done\n"); pin.shows("half done")
    assert(os.rename(pin.folder .. "/app.log", pin.folder .. "/app.log.1")); append("fresh\n"); pin.shows("fresh")
    pin.write("app.log", "x\n"); pin.shows("The file was emptied")
    os.remove(pin.folder .. "/app.log"); pin.shows("The file is gone; waiting for it"); append("back again\n"); pin.shows("back again")
    append(("filler line\n"):rep(600000)); pin.shows("filler line"); pin.shows("205 new lines") -- it skipped the rest
    pin.key("p"); pin.shows("Paused: app.log"); append("unseen\n"); pin.pump(1); Assert.equal(pin.screen():find("unseen", 1, true), nil)
    pin.key("p"); pin.shows("unseen")
    Assert.equal(pin.runs(), 0)
    pin.key("q"); Assert.truthy(pin.pump(5, function() return pin.child:poll_exit() end))
  end)
end)

test("pin_leaves_out_what_git_ignores", function()
  with_pin("true", {}, function(pin)
    pin.shows("p pause")
    pin.key("q"); pin.pump(1)
    assert(os.execute("cd " .. pin.folder .. " && git init -q . && printf 'skipped/\n' > .gitignore && mkdir skipped") == 0)
    local ignored = require("kiwi.app.pin_runner").git_ignored(pin.folder, { "skipped/a b's.txt", "src/a.c", "build/rules.mk" })
    Assert.truthy(ignored["skipped/a b's.txt"])
    Assert.equal(ignored["src/a.c"], nil); Assert.equal(ignored["build/rules.mk"], nil)
  end)
end)

test("pin_pauses_a_command_that_writes_its_own_files", function()
  with_pin("date +%s%N > out.txt", {}, function(pin)
    pin.shows("Paused: every run changes out.txt", 25)
    local runs = pin.runs()
    Assert.truthy(runs >= 3 and runs <= 6, "ran " .. runs .. " times")
    pin.pump(1.5)
    Assert.equal(pin.runs(), runs)
    pin.key("i"); pin.shows("Watching")
    pin.write("source.c")
    Assert.truthy(pin.pump(10, function() return pin.runs() == runs + 1 end))
    pin.pump(2.5)
    Assert.equal(pin.runs(), runs + 1) -- its own file no longer counts
  end)
end)

test("pin_asks_before_it_repeats_a_risky_command", function()
  with_pin("rm -f victim.txt", { last = { status = 0, at = os.time() }, prepare = function(pin)
    local file = assert(io.open(pin.folder .. "/victim.txt", "wb")); file:close()
  end }, function(pin)
    pin.shows("can change or delete"); pin.shows("rm -f victim.txt")
    pin.pump(1.5)
    pin.write("other.txt"); pin.pump(1.5)
    Assert.equal(pin.runs(), 0)
    pin.key("y")
    Assert.truthy(pin.pump(10, function() return pin.runs() == 1 end))
  end)
end)

test("pin_that_was_saved_paused_waits_to_be_asked", function()
  with_pin("echo ran", { automatic = false }, function(pin)
    pin.shows("Paused"); pin.pump(1)
    Assert.equal(pin.runs(), 0)
    pin.key("r")
    Assert.truthy(pin.pump(10, function() return pin.runs() == 1 end))
  end)
end)

test("pin_stops_its_command_when_the_pane_closes", function()
  with_pin("trap '' TERM; echo $$ > pid.txt; echo started; sleep 300", {}, function(pin)
    pin.shows("started")
    pin.pump(0.3)
    local file = assert(io.open(pin.folder .. "/pid.txt")); local pid = tonumber(file:read("*l")); file:close()
    Assert.equal(ffi.C.kill(pid, 0), 0)
    pin.child:shutdown()
    local deadline = Metrics.monotonic_seconds() + 5
    while ffi.C.kill(pid, 0) == 0 and Metrics.monotonic_seconds() < deadline do ffi.C.usleep(10000) end
    Assert.truthy(ffi.C.kill(pid, 0) ~= 0, "the command outlived its pane")
  end)
end)

-- Runs `kiwi widget ...` in a shell on a real PTY. `step` runs between reads and may click or type.
local function widget_session(script, step, environment)
  local Widgets = require("kiwi.terminal.widgets")
  local child_environment = { TERM = "xterm-kiwi", TERM_PROGRAM = "Kiwi", KIWI_WIDGETS = "1", TMUX = "", STY = "", ZELLIJ = "" }
  for name, value in pairs(environment or {}) do child_environment[name] = value end
  local pty = Pty.spawn({ "/bin/sh", "-c", 'widget() { "$LUA" src/kiwi/app/main.lua widget "$@"; }; ' .. script }, 80, 20, child_environment)
  local state = State.new(80, 20)
  state.widget_host = function() return pty end
  local parser = Parser.new(state)
  local session = { state = state, pty = pty, transcript = "" }
  function session.click(column, row)
    local taken = false
    for _, action in ipairs({ "press", "release" }) do
      taken = Widgets.pointer(state, { kind = "button", button = 0, action = action, selection_column = column, selection_row = row }) or taken
    end
    return taken
  end
  local deadline = Metrics.monotonic_seconds() + 10
  while Metrics.monotonic_seconds() < deadline do
    local output = pty:read_available()
    session.transcript = session.transcript .. output
    parser:feed(output)
    for _, response in ipairs(state:pop_responses()) do pty:enqueue(response) end
    if step then step(session) end
    pty:flush()
    local status = pty:poll_exit()
    if status and pty.eof then pty:shutdown(); return session, status end
    ffi.C.usleep(2000)
  end
  pty:shutdown()
  error("widget session timed out: " .. session.transcript:gsub("\27", "ESC"))
end

local function widget_line(state, row)
  local text = {}
  for column = 0, state.columns - 1 do text[#text + 1] = state:get(column, row).glyph end
  return (table.concat(text):gsub(" +$", ""))
end

test("widget_cli_draws_and_updates_through_a_real_pty", function()
  local script = "widget progress 5 --id b --label Build && widget progress 80 --id b && printf '1 2\n3\n' | widget line --label Load --unit ms"
  for _, environment in ipairs({ {}, { TERM_PROGRAM = "", KIWI_WIDGETS = "" } }) do -- told by the environment, then asked
    environment.LUA = command_path(arg[-1] or "luajit")
    local session, status = widget_session(script, nil, environment)
    Assert.equal(status.code, 0, session.transcript)
    Assert.equal(widget_line(session.state, 0), "Build: 80%")
    Assert.equal(widget_line(session.state, 1), "Load: 3 ms")
    Assert.equal(widget_line(session.state, 2), "(min 1, max 3, 3 values)")
    Assert.equal(#session.state.widgets.list, 2)
  end
end)

test("widget_cli_prints_text_in_other_terminals", function()
  local session, status = widget_session("widget progress 50 --label Build; widget card a b; widget query", nil,
    { LUA = command_path(arg[-1] or "luajit"), TERM_PROGRAM = "Apple_Terminal" })
  Assert.equal(status.code, 1)
  Assert.equal(session.state.widgets, nil)
  Assert.truthy(session.transcript:find("[############------------] Build: 50%", 1, true), session.transcript)
  Assert.truthy(not session.transcript:find("\27]", 1, true))
end)

test("widget_button_click_and_key_reach_the_waiting_program", function()
  local lua = command_path(arg[-1] or "luajit")
  local script = 'answer=$(widget buttons Yes No --label "Go?"); echo "code $? answer $answer"; stty -a | tr " " "\\n" | grep -x "icanon\\|echo\\|isig" | tr "\\n" " "'
  local clicked
  local session = widget_session(script, function(session)
    if not clicked and session.state.widgets and #session.state.widgets.list == 1 then clicked = session.click(15, 0) end
  end, { LUA = lua })
  Assert.truthy(clicked)
  Assert.truthy(session.transcript:find("code 0 answer No", 1, true), session.transcript)
  for _, mode in ipairs({ "icanon", "echo", "isig" }) do Assert.truthy(session.transcript:find(mode, 1, true), "the terminal lost " .. mode) end
  Assert.equal(widget_line(session.state, 0), "Go? [ Yes ] [✓No ]")
  Assert.equal(session.click(5, 0), false)
  for key, expected in pairs({ ["1"] = "code 0 answer Yes", ["\3"] = "code 130 answer", ["\27"] = "code 130 answer" }) do
    local typed
    session = widget_session(script, function(live)
      if not typed and live.state.widgets then live.pty:enqueue(key); typed = true end
    end, { LUA = lua })
    Assert.truthy(session.transcript:find(expected, 1, true), session.transcript)
  end
end)

test("widget_buttons_printed_by_a_plain_command_send_nothing", function()
  -- What `cat` of a hostile file does: the program is gone, or reads whole lines.
  local clicks, sent = 0, 0
  local session = widget_session([[printf '\033]5494;type=buttons;items=Run\033\\'; read -r line; echo "got<$line>"]], function(session)
    if session.state.widgets and clicks < 3 then
      local enqueue = session.pty.enqueue
      session.pty.enqueue = function(...) sent = sent + 1; return enqueue(...) end
      Assert.equal(session.click(2, 0), false)
      session.pty.enqueue = enqueue
      clicks = clicks + 1
      if clicks == 3 then session.pty:enqueue("done\r") end
    end
  end, { LUA = "" })
  Assert.equal(clicks, 3)
  Assert.equal(sent, 0)
  Assert.truthy(session.transcript:find("got<done>", 1, true), session.transcript)
end)

test("widget_button_does_not_answer_a_shell_started_by_hand", function()
  -- An inner shell waits at its prompt with line input off and marks nothing.
  local clicked, tries = nil, 0
  local session = widget_session([[PS1='in> ' /bin/bash --norc --noprofile -i; echo over]], function(session)
    if session.state.widgets and session.transcript:find("in> .*in> ") then
      tries = tries + 1
      if tries <= 20 then clicked = session.click(2, tries % 6) or clicked
      elseif tries == 21 then session.pty:enqueue("exit\r") end
    elseif session.transcript:find("in> ", 1, true) and not session.sent then
      session.sent = true
      session.pty:enqueue([[printf '\033]5494;type=buttons;items=Run\033\\']] .. "\r")
    end
  end, { LUA = "" })
  Assert.truthy(tries > 20)
  Assert.equal(clicked, nil)
  Assert.truthy(not session.transcript:find("5494:", 1, true))
end)

-- `instead(run, state, child, wait)` takes the place of the comparison.
local function verify_compared_runs(shell, executable, instead)
  local Terminal = require("kiwi.session.terminal")
  local Panel = require("kiwi.app.command_panel")
  local Compare = require("kiwi.app.command_compare")
  local root = assert(os.getenv("KIWI_ROOT"))
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-compare.XXXXXX"))
  local directory = assert(temporary:read("*l"))
  temporary:close()
  local terminal, child
  local ok, problem = xpcall(function()
    local zshrc = assert(io.open(directory .. "/.zshrc", "wb"))
    assert(zshrc:write("unset HISTFILE\nPROMPT='%D{%s%6.} $ '\n")) -- a prompt that never repeats
    assert(zshrc:close())
    local environment = require("kiwi.process.environment").terminal(root .. "/.build/terminfo")
    for name, value in pairs({ HOME = directory, ZDOTDIR = directory, XDG_CONFIG_HOME = directory, XDG_DATA_HOME = directory,
      XDG_STATE_HOME = directory, XDG_CACHE_HOME = directory, HISTFILE = "/dev/null", ENV = false, fish_features = false,
      RPROMPT = "", TMUX = false, TMUX_PANE = false, skip_global_compinit = "1", LC_ALL = "en_US.UTF-8" }) do environment[name] = value end
    local command, additions, reason = require("kiwi.process.shell_integration").prepare({ executable }, root .. "/integrations/v1",
      function(name) return environment[name] end)
    assert(additions.KIWI_SHELL_INTEGRATION, reason)
    for name, value in pairs(additions) do environment[name] = value end
    terminal = Terminal.new({ columns = 100, rows = 24, state_options = { command_regions = { clock = Metrics.monotonic_seconds } } })
    local state = Terminal.state(terminal)
    child = Pty.spawn(command, 100, 24, environment, { cwd = directory })
    local function wait(label, predicate)
      local deadline, observed = Metrics.monotonic_seconds() + 8, ""
      repeat
        local output = child:read_available(4096)
        observed = (observed .. output):sub(-4096)
        terminal:write(output)
        local responses = table.concat(terminal:pop_responses())
        if responses ~= "" then child:enqueue(responses) end
        child:flush()
        if predicate() then return end
        if child.eof then break end
        ffi.C.usleep(5000)
      until Metrics.monotonic_seconds() >= deadline
      error(shell .. " did not reach " .. label .. ": " .. string.format("%q", observed))
    end
    local function prompt() return Panel.prompt(state, child:is_foreground()) end
    local function write(text)
      local file = assert(io.open(directory .. "/results", "wb"))
      assert(file:write(text))
      assert(file:close())
    end
    wait("the integrated prompt", function() return prompt() and state.modes.bracketed_paste end)
    local function newest()
      local blocks = state:command_blocks()
      return blocks and blocks.rows[1] and blocks.region_ids[blocks.rows[1]]
    end
    local function run(line)
      local idle, before = prompt(), newest()
      child:enqueue(line .. "\r")
      wait("the prompt after " .. line, function() -- a shell may draw its prompt twice, so a new one alone proves nothing
        return prompt() and prompt() ~= idle and state.modes.bracketed_paste and newest() and newest() ~= before
      end)
      return state.command_regions.by_id[newest()]
    end
    if instead then return instead(run, state, child, wait) end
    write("started\nPASS one\nPASS two\nran in 0.12s\n")
    Assert.equal(run("/bin/cat  'results'").command_text, "/bin/cat  'results'")
    Assert.equal(run("/bin/echo 100%").command_text, "/bin/echo 100%")
    write("started\nPASS one\nFAIL two\nran in 3.4s\n")
    Assert.equal(run("/bin/cat  'results'").command_text, "/bin/cat  'results'")
    local text, _, details = Compare.build(state, nil, Panel.output_limit)
    Assert.equal(text, "1 line added, 1 removed, 3 unchanged since the previous run.\nNewly failing (1): two\n\n"
      .. "  started\n  PASS one\n- PASS two\n+ FAIL two\n  ran in 3.4s")
    Assert.equal(details.label, "/bin/cat  'results'")
    Assert.equal(details.previous_exit_status, 0)
  end, debug.traceback)
  if child then child:shutdown() end
  if terminal then terminal:close() end
  local cleanup = os.execute("rm -rf -- " .. shell_quote(directory))
  assert(ok, problem)
  Assert.equal(cleanup, 0, "failed to clean up the comparison fixture")
end

-- A paste that goes one command at a time, into the real shell.
local function verify_paste_steps(shell, executable)
  local Terminal, Steps = require("kiwi.session.terminal"), require("kiwi.app.paste_steps")
  local root = assert(os.getenv("KIWI_ROOT"))
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-pty-paste.XXXXXX"))
  local directory = assert(temporary:read("*l"))
  temporary:close()
  local terminal, child
  local ok, problem = xpcall(function()
    local environment = require("kiwi.process.environment").terminal(root .. "/.build/terminfo")
    for name, value in pairs({ HOME = directory, ZDOTDIR = directory, XDG_CONFIG_HOME = directory, XDG_DATA_HOME = directory, XDG_STATE_HOME = directory,
      XDG_CACHE_HOME = directory, HISTFILE = "/dev/null", ENV = false, TMUX = false, TMUX_PANE = false, skip_global_compinit = "1", LC_ALL = "en_US.UTF-8" }) do environment[name] = value end
    local file = assert(io.open(directory .. "/.zshrc", "wb")); file:write("unset HISTFILE\nPROMPT='ready $ '\n"); file:close()
    local command, additions, reason = require("kiwi.process.shell_integration").prepare({ executable }, root .. "/integrations/v1", function(name) return environment[name] end)
    assert(additions.KIWI_SHELL_INTEGRATION, reason)
    for name, value in pairs(additions) do environment[name] = value end
    terminal = Terminal.new({ columns = 100, rows = 24 })
    local state = Terminal.state(terminal)
    child = Pty.spawn(command, 100, 24, environment, { cwd = directory })
    local session = { terminal = terminal, pty = child }
    local function pump(seconds, predicate)
      local deadline = Metrics.monotonic_seconds() + seconds
      repeat
        terminal:write(child:read_available(4096))
        local responses = table.concat(terminal:pop_responses())
        if responses ~= "" then child:enqueue(responses) end
        if session.paste_steps then Steps.pump(session) end
        child:flush()
        if predicate and predicate() then return true end
        ffi.C.usleep(5000)
      until Metrics.monotonic_seconds() >= deadline
      return false
    end
    local function screen()
      local lines = {}
      for row = 0, 23 do for column = 0, 99 do lines[#lines + 1] = state:get(column, row).glyph end; lines[#lines + 1] = "\n" end
      return table.concat(lines)
    end
    local function wait(label, predicate) if not pump(8, predicate) then error(shell .. " did not reach " .. label .. ":\n" .. screen()) end end
    local function at_prompt() local open = state.command_regions.open; return open and (open.state == "prompt" or open.state == "command") and (state.modes.bracketed_paste or shell == "bash") and child:is_foreground() end -- the Bash in macOS marks no pastes
    local function ran(name) local handle = io.open(directory .. "/" .. name); if handle then handle:close() end; return handle ~= nil end
    local function paste(text)
      local configuration = { clipboard_paste_protection = "careful", clipboard_paste_large = 1, clipboard_paste_suggest = true }
      local clipboard = require("kiwi.input.clipboard").new({ clipboard_read = function() return text end, clipboard_write = function() return true end })
      local window = { review_paste = function(_, question) for index, choice in ipairs(question.choices) do if choice.id == "step" then return index end end end }
      child:enqueue(assert(clipboard:paste(state, nil, function(value)
        local answer
        answer, session.paste_steps = Steps.confirm(value, configuration, state, child, window)
        return answer
      end)))
    end
    wait("the prompt", at_prompt)
    paste("touch a\nrm a\ntouch c\n")
    wait("the first command", function() return screen():find("touch a", 1, true) end)
    pump(0.5)
    Assert.equal(ran("a"), false) -- it waits for Return
    child:enqueue("\r"); wait("the second command", function() return screen():find("rm a", 1, true) end)
    Assert.truthy(ran("a")); pump(0.5); Assert.truthy(ran("a"))
    child:enqueue("\r"); wait("the third command", function() return screen():find("touch c", 1, true) end)
    Assert.equal(ran("a"), false); Assert.equal(session.paste_steps, nil)
    child:enqueue("\r"); wait("the last command", function() return ran("c") and at_prompt() end)
    pump(0.3)
    paste("rm d\n/bin/sleep 30\ntouch never\n")
    wait("the next paste", function() return screen():find("rm d", 1, true) end)
    child:enqueue("\r"); wait("sleep", function() return screen():find("/bin/sleep 30", 1, true) end)
    child:enqueue("\r"); wait("sleep running", function() return not child:is_foreground() end)
    if shell == "nu" then Steps.typed(session, "\3") end -- it does not report the interruption
    child:enqueue("\3"); wait("Control-C", function() return session.paste_steps == nil and at_prompt() end)
    pump(0.5)
    Assert.equal(screen():find("touch never", 1, true), nil)
  end, debug.traceback)
  if child then child:shutdown() end
  if terminal then terminal:close() end
  os.execute("rm -rf -- " .. shell_quote(directory))
  assert(ok, problem)
end

for _, shell in ipairs({ "zsh", "bash", "fish", "nu" }) do
  local path = command_path(shell)
  if path then test("paste_steps_run_one_at_a_time_in_" .. shell, function() verify_paste_steps(shell, path) end)
  else io.stdout:write("SKIP paste steps PTY check (", shell, " unavailable).\n") end
end

for _, shell in ipairs({ "zsh", "fish", "nu" }) do -- Bash does not report its command line
  local path = command_path(shell)
  if path then test("integrated_" .. shell .. "_compares_two_runs_by_command_line", function() verify_compared_runs(shell, path) end)
  else io.stdout:write("SKIP compared runs PTY check (", shell, " unavailable).\n") end
end

-- What a shell really reports reaches the log, private commands do not, and a recent one goes to the prompt without running.
for _, shell in ipairs({ "zsh", "fish", "nu" }) do
  local path = command_path(shell)
  if path then test("integrated_" .. shell .. "_fills_the_command_log", function()
    verify_compared_runs(shell, path, function(run, state, child, wait)
      local Panel = require("kiwi.app.command_panel")
      local Status = require("kiwi.terminal.command_status")
      local file = os.tmpname()
      os.remove(file)
      local log, history = require("kiwi.session.command_log").new({ path = file }), Status.new_history()
      log:configure("saved", 90)
      local function settle(line) run(line); Status.observe(state, history, function(region, source) log:observe(region, source) end) end
      local ok, problem = pcall(function()
        settle("/bin/sleep 0.3"); settle(" /bin/echo unseen"); settle("/bin/echo --token hunter2"); settle("/bin/cat nothing-here"); settle("/bin/echo  'two  spaces'")
        local entries = log:list()
        Assert.equal(#entries, 3)
        Assert.equal(entries[1].command, "/bin/sleep 0.3"); Assert.truthy(entries[1].seconds >= 0.2 and entries[1].seconds < 5); Assert.equal(entries[1].status, 0)
        Assert.truthy(entries[1].directory:find("kiwi-pty-compare", 1, true), entries[1].directory)
        Assert.equal(entries[2].status, 1); Assert.equal(entries[3].command, "/bin/echo  'two  spaces'")
        local saved = assert(io.open(file, "rb")); local text = saved:read("*a"); saved:close()
        Assert.truthy(not text:find("unseen", 1, true) and not text:find("hunter2", 1, true))
        local function finished() local count = 0; for _, region in ipairs(state.command_regions.regions) do if region.finished_at then count = count + 1 end end; return count end
        local before = finished() -- Nushell can draw its prompt again, which is a region too
        child:enqueue(assert(Panel.submission({ kind = "edit" }, state, Panel.prompt(state, child:is_foreground(), true), true, false, entries[1].command)))
        wait("the command at the prompt", function()
          for row = 0, state.rows - 1 do
            local line = {}
            for column = 0, state.columns - 1 do line[#line + 1] = state:visible_row(row).cells[column].glyph or " " end
            if row == state.active_screen.cursor.row and table.concat(line):find("/bin/sleep 0.3", 1, true) then return true end
          end
        end)
        Assert.equal(finished(), before); Assert.truthy(Panel.prompt(state, child:is_foreground()))
      end)
      os.remove(file); os.remove(file .. ".lock")
      assert(ok, problem)
    end)
  end)
  else io.stdout:write("SKIP command log PTY check (", shell, " unavailable).\n") end
end

test("a_window_of_resistant_children_uses_one_shutdown_grace_period", function()
  local children = {}
  local ok, message = xpcall(function()
    for index = 1, 4 do
      children[index] = Pty.spawn({ "/bin/sh", "-c", "trap '' HUP TERM; printf ready; while :; do sleep 1; done" }, 20, 4)
      Assert.truthy(wait_for_output(children[index], "ready"))
    end
    local start = Metrics.monotonic_seconds()
    Pty.shutdown_all(children)
    Assert.truthy(Metrics.monotonic_seconds() - start < 1.4, "window close waited for each child in sequence")
    for _, child in ipairs(children) do
      Assert.equal(child.exit_status.signal, 9)
      Assert.equal(child.fd, nil)
      Assert.equal(child.exit_fd, nil)
    end
  end, debug.traceback)
  Pty.shutdown_all(children)
  assert(ok, message)
end)

test("deferred_pty_shutdown_signals_the_foreground_job_while_a_sibling_exchanges_input", function()
  local closing, live
  local temporary = assert(io.popen("mktemp /tmp/kiwi-hangup.XXXXXX"))
  local marker = assert(temporary:read("*l"))
  temporary:close()
  os.remove(marker)
  local ok, message = xpcall(function()
    closing = Pty.spawn({ assert(command_path("python3")), "-c", [[
import os
import signal

signal.signal(signal.SIGHUP, signal.SIG_IGN)
signal.signal(signal.SIGTERM, signal.SIG_IGN)
ready, announce = os.pipe()
foreground = os.fork()
if foreground == 0:
    os.close(ready)
    os.setpgid(0, 0)

    def hangup(*args):
        with open(os.environ['KIWI_HANGUP_MARKER'], 'w') as marker:
            marker.write('job-hangup')
        os._exit(0)

    signal.signal(signal.SIGHUP, hangup)
    os.write(announce, b'1')
    os.close(announce)
    while True:
        signal.pause()

os.close(announce)
assert os.read(ready, 1) == b'1'
os.close(ready)
os.tcsetpgrp(0, foreground)
os.write(1, b'foreground-ready')
os.waitpid(foreground, 0)
while True:
    signal.pause()
    ]] }, 80, 24, { KIWI_HANGUP_MARKER = marker })
    Assert.truthy(wait_for_output(closing, "foreground-ready"))
    live = Pty.spawn({ "/bin/sh", "-c", "printf ready; IFS= read -r value; printf 'sibling:%s' \"$value\"" }, 80, 24)
    Assert.truthy(wait_for_output(live, "ready"))

    local queue = Pty.shutdown_queue()
    queue:add(closing)
    Assert.truthy(queue.pending[closing] and not closing.exited)
    live:enqueue("still-running\n")
    live:flush()
    Assert.truthy(wait_for_output(live, "sibling:still-running"))
    -- No timer has advanced the shutdown yet. Only the initial hangup can
    -- have reached the separate foreground process group. The master is
    -- closed by then, so the job reports through a file.
    local deadline = Metrics.monotonic_seconds() + 5
    while read_file(marker) ~= "job-hangup" and Metrics.monotonic_seconds() < deadline do ffi.C.usleep(5000) end
    Assert.equal(read_file(marker), "job-hangup")
    Assert.equal(closing.fd, nil)
    Assert.equal(closing:poll_exit(), nil)
    queue:finish()
    Assert.equal(closing.exit_status.signal, 9)
    Assert.equal(closing.fd, nil)
    Assert.equal(closing.exit_fd, nil)
  end, debug.traceback)
  if live then live:shutdown() end
  if closing then closing:shutdown() end
  os.remove(marker)
  assert(ok, message)
end)

test("image_helper_uploads_a_chunked_png_and_reuses_it_after_pty_acknowledgement", function()
  local transcript, state, status = pump({ "/bin/sh", "-c", [[
    set -e
    ./script/kiwi-image --file assets/kiwi-bird.png --id 41 --placement-id 17 --columns 8 --rows 4 --no-cursor-advance
    printf '\033[7;12H'
    ./script/kiwi-image --place-only --id 41 --placement-id 18 --columns 5 --rows 3 --no-cursor-advance
  ]] }, 80, 24)
  Assert.equal(status.kind, "exit")
  Assert.equal(status.code, 0, transcript:sub(-300))
  local graphics = state.kitty_graphics:view()
  Assert.equal(graphics.image_count, 1)
  Assert.equal(graphics.stats.decoded, 1)
  Assert.equal(graphics.images[1].width, 320)
  Assert.equal(graphics.images[1].height, 320)
  local placements = state:kitty_placements_view().placements
  Assert.equal(#placements, 2)
  Assert.equal(placements[1].image_id, 41)
  Assert.equal(placements[1].placement_id, 17)
  Assert.equal(#placements[1].rows, 4)
  Assert.equal(placements[2].image_id, 41)
  Assert.equal(placements[2].placement_id, 18)
  Assert.equal(placements[2].column, 11)
  Assert.equal(placements[2].rows[1].row, 6)
  Assert.equal(#placements[2].rows, 3)
  Assert.equal(state.cursor.row, 6)
  Assert.equal(state.cursor.column, 11)
end)

local tmux_path = command_path("tmux")
if tmux_path then
  test("named_tmux_session_retains_the_shell_after_the_kiwi_pty_closes", function()
    local temporary = assert(io.popen("mktemp -d /tmp/kiwi-session.XXXXXX"))
    local directory = assert(temporary:read("*l"))
    temporary:close()
    local config = assert(io.open(directory .. "/.tmux.conf", "w"))
    config:write('set -g default-command "env PS1=KIWI-SESSION-PROMPT /bin/sh -i"\nset -g status off\n')
    config:close()
    local environment = { ENV = "/dev/null", HOME = directory, SHELL = "/bin/sh", TERM = "xterm-256color",
      TMUX = "inherited-client", TMUX_TMPDIR = directory, XDG_CONFIG_HOME = directory }
    local options = require("kiwi.app.options").parse({ "--session", "keep-shell" })
    local client
    local function wait_for(needle)
      local observed, output = wait_for_output(client, needle)
      assert(observed, "tmux client did not print " .. needle .. ": " .. output)
    end
    local ok, message = xpcall(function()
      client = Pty.spawn(options.command, 80, 24, environment, { cwd = directory })
      wait_for("KIWI-SESSION-PROMPT")
      client:enqueue("marker=persistent; printf 'KIWI-%s\\n' assigned\n")
      client:flush()
      wait_for("KIWI-assigned")
      client:shutdown()
      local parsed = require("kiwi.app.options").parse({ "--attach-session", "keep-shell" })
      client = Pty.spawn(parsed.command, 80, 24, environment, { cwd = directory })
      wait_for("KIWI-SESSION-PROMPT")
      client:enqueue("printf 'KIWI-%s\\n' \"$marker\"\n")
      client:flush()
      wait_for("KIWI-persistent")
      client:shutdown()
      local missing = require("kiwi.app.options").parse({ "--attach-session", "keep" })
      client = Pty.spawn(missing.command, 80, 24, environment, { cwd = directory })
      wait_for("can't find session")
    end, debug.traceback)
    if client then client:shutdown() end
    local cleanup = { HOME = directory, TMUX = false, TMUX_TMPDIR = directory, XDG_CONFIG_HOME = directory }
    pump({ tmux_path, "-L", "kiwi", "kill-server" }, 80, 24, nil, cleanup)
    local uid_command = assert(io.popen("id -u"))
    local uid = assert(uid_command:read("*l"))
    uid_command:close()
    os.remove(directory .. "/tmux-" .. uid)
    os.remove(directory .. "/.tmux.conf")
    os.remove(directory)
    assert(ok, message)
  end)

  test("tmux_checkpoint_round_trips_splits_names_and_directories_through_real_tmux", function()
    local run = require("kiwi.process.session_command").run
    local temporary = assert(io.popen("mktemp -d /tmp/kiwi-checkpoint.XXXXXX"))
    local work = assert(temporary:read("*l"))
    temporary:close()
    local spaced = work .. "/dir with spaces"
    local environment = { HOME = work, TMUX_TMPDIR = work, TMPDIR = work, SHELL = "/bin/sh", ENV = false,
      -- The C locale is where tmux replaces non-ASCII names unless given -u.
      TMUX = "/tmp/elsewhere,1,0", TERM = "xterm-256color", XDG_CONFIG_HOME = work, LC_ALL = "C" }
    local luajit = arg[-1] or "luajit"
    local function kiwi(...)
      local output, status = run({ luajit, "src/kiwi/app/main.lua", ... }, environment)
      assert(output, status)
      return (output:gsub("\r\n", "\n")), status.code
    end
    local function tmux(...)
      local output, status = run({ tmux_path, "-u", "-f", "/dev/null", "-L", "kiwi", ... }, environment)
      assert(output, status)
      Assert.equal(status.code, 0, table.concat({ ... }, " ") .. ": " .. output)
      return (output:gsub("[\r\n]+$", ""))
    end
    local function layout(name)
      local rows = {}
      for line in tmux("list-panes", "-s", "-t", "=" .. name, "-F",
          "#{window_index}|#{window_name}|#{window_active}|#{pane_left},#{pane_top},#{pane_width}x#{pane_height}|#{pane_active}|#{pane_current_path}"):gmatch("[^\r\n]+") do
        rows[#rows + 1] = line
      end
      table.sort(rows)
      return table.concat(rows, "\n")
    end
    local ok, message = xpcall(function()
      local made = os.execute("mkdir '" .. spaced .. "'")
      Assert.truthy(made == 0 or made == true)
      -- No server yet: listing succeeds with nothing, despite an inherited $TMUX.
      local listed, code = kiwi("--list-sessions")
      Assert.equal(code, 0, listed)
      Assert.equal(listed, "")
      tmux("new-session", "-d", "-x", "80", "-y", "24", "-s", "work", "-n", "edit ##{pane_id} ####1 café", "-c", work, "/bin/sh")
      tmux("split-window", "-h", "-t", "work:0", "-c", spaced, "/bin/sh")
      tmux("split-window", "-v", "-t", "work:0.1", "-c", work, "/bin/sh")
      tmux("new-window", "-d", "-t", "work:4", "-n", "logs ☕", "-c", spaced, "/bin/sh")
      tmux("select-pane", "-t", "work:0.1")
      local real = assert(require("kiwi.platform.filesystem").realpath(work))
      local before = layout("work"):gsub(real:gsub("%p", "%%%0"), "WORK")
      listed, code = kiwi("--list-sessions")
      Assert.equal(code, 0, listed)
      Assert.equal(listed, "work\n")
      local saved = work .. "/work.json"
      local output, saved_code = kiwi("sessions", "save", "work", saved)
      Assert.equal(saved_code, 0, output)
      output, saved_code = kiwi("sessions", "save", "work", saved)
      Assert.truthy(saved_code ~= 0 and output:find("already exists", 1, true), output)
      output, saved_code = kiwi("sessions", "restore", "work", saved)
      Assert.truthy(saved_code ~= 0 and output:find("already has this name", 1, true), output)
      tmux("kill-session", "-t", "=work")
      output, saved_code = kiwi("sessions", "restore", "work", saved)
      Assert.equal(saved_code, 0, output)
      local after = layout("work"):gsub(real:gsub("%p", "%%%0"), "WORK")
      Assert.equal(after, before)
      Assert.truthy(after:find("edit #{pane_id} ##1 café", 1, true), after)
      Assert.truthy(after:find("WORK/dir with spaces", 1, true), after)
      -- Names tmux cannot frame are refused with a clear reason.
      tmux("rename-window", "-t", "work:4", "a|b")
      output, saved_code = kiwi("sessions", "save", "work", work .. "/pipe.json")
      Assert.truthy(saved_code ~= 0 and output:find("containing | cannot be saved", 1, true), output)
      Assert.equal(io.open(work .. "/pipe.json"), nil)
    end, debug.traceback)
    run({ tmux_path, "-L", "kiwi", "kill-server" }, environment)
    os.execute("rm -rf '" .. work .. "'")
    assert(ok, message)
  end)
else
  -- CI installs both multiplexers and sets this, so a skip there is a failure.
  assert(not (os.getenv("KIWI_REQUIRE_MULTIPLEXERS") or ""):find("tmux", 1, true), "tmux is required but unavailable")
  io.stdout:write("SKIP named tmux session PTY test (tmux unavailable).\n")
end

local zellij_path = command_path("zellij")
if zellij_path then
  test("zellij_reattaches_a_live_shell_and_restores_a_saved_split_explicitly", function()
    local Terminal = require("kiwi.session.terminal")
    local Options = require("kiwi.app.options")
    local Keyboard = require("kiwi.input.keyboard")
    local run = require("kiwi.process.session_command").run
    local keys = require("kiwi.ffi.glfw").constants
    local temporary = assert(io.popen("mktemp -d /tmp/kiwi-zellij.XXXXXX"))
    local work = assert(temporary:read("*l"))
    temporary:close()
    local client, terminal
    local name = assert(work:match("/kiwi%-zellij%.([A-Za-z0-9]+)$"))
    name = "kiwi-pty-" .. name
    local environment = { HOME = work, TMPDIR = work, XDG_CONFIG_HOME = work, XDG_CACHE_HOME = work, XDG_DATA_HOME = work,
      XDG_RUNTIME_DIR = work, ZELLIJ_SOCKET_DIR = work .. "/sockets", ZELLIJ_CONFIG_DIR = work .. "/zellij",
      ZELLIJ_CONFIG_FILE = false, ZELLIJ = false, ZELLIJ_SESSION_NAME = false,
      ZELLIJ_PANE_ID = false, TERM = "xterm-kiwi", SHELL = "/bin/sh", ENV = false,
      TERMINFO = assert(os.getenv("KIWI_ROOT")) .. "/.build/terminfo",
      LC_ALL = "en_US.UTF-8" }
    local function write(name, contents)
      local file = assert(io.open(work .. "/" .. name, "w"))
      assert(file:write(contents)); assert(file:close())
    end
    local function connect(option)
      local args = Options.parse({ "--session-backend", "zellij", option, name })
      client = Pty.spawn(args.command, 100, 32, environment, { cwd = work, cell_width = 10, cell_height = 20 })
      terminal = Terminal.new({ columns = 100, rows = 32 })
    end
    local function service()
      terminal:write(client:read_available(8192))
      for _, response in ipairs(terminal:pop_responses()) do client:enqueue(response) end
      client:flush()
    end
    local function wait(label, probe)
      local deadline = Metrics.monotonic_seconds() + 8
      while Metrics.monotonic_seconds() < deadline do
        service()
        local value = probe()
        if value then return value end
        assert(not client:poll_exit(), "Zellij client exited before " .. label)
        ffi.C.usleep(5000)
      end
      local state = Terminal.state(terminal)
      state:select_all()
      error("Zellij did not reach " .. label .. "\n" .. (state:selection_text(8192) or ""))
    end
    local function expect_file(name)
      return wait(name, function()
        local bytes = read_file(work .. "/" .. name)
        return bytes and bytes:match("^([^\n]+)\n$")
      end)
    end
    local function wait_for_prompt()
      wait("the attached shell prompt", function()
        local state = Terminal.state(terminal)
        state:select_all()
        local text = state:selection_text(8192) or ""
        state:clear_selection()
        return text:find("kiwi-zellij>", 1, true)
      end)
    end
    local function send(command)
      local modes = Terminal.state(terminal).modes
      client:enqueue(assert(Keyboard.text_sequence({ command:byte(1, #command) }, modes)))
      client:enqueue(assert(Keyboard.key(keys.key_enter, keys.press, 0, modes, keys)).bytes)
    end
    local function disconnect()
      if client then client:shutdown(); client = nil end
      if terminal then terminal:close(); terminal = nil end
    end
    local function detach()
      local modes = Terminal.state(terminal).modes
      local command = assert(Keyboard.key(string.byte("O"), keys.press, keys.mod_control, modes, keys))
      client:enqueue(command.bytes)
      wait("the Zellij session menu", function()
        local state = Terminal.state(terminal)
        state:select_all()
        local text = state:selection_text(8192) or ""
        state:clear_selection()
        return text:find("Detach", 1, true)
      end)
      client:enqueue(assert(Keyboard.text(string.byte("d"), Terminal.state(terminal).modes)))
      local status = wait("the detached client to exit", function() return client:poll_exit() end)
      Assert.equal(status.code, 0)
      disconnect()
    end
    local function listing()
      local output, status = run({ arg[-1] or "luajit", "src/kiwi/app/main.lua", "--session-backend", "zellij",
        "--list-sessions" }, environment)
      assert(output, status)
      Assert.equal(status.code, 0, output)
      for line in output:gmatch("[^\r\n]+") do
        local session, state = line:match("^([^\t]+)\t([^\t]+)$")
        if session == name then return state end
      end
    end
    local function expect_status(expected)
      local deadline = Metrics.monotonic_seconds() + 5
      repeat
        if listing() == expected then return end
        if client then service() end
        ffi.C.usleep(50000)
      until Metrics.monotonic_seconds() >= deadline
      error("Kiwi did not discover the Zellij fixture as " .. expected)
    end
    local function zellij(arguments)
      local command = { zellij_path }
      for _, argument in ipairs(arguments) do command[#command + 1] = argument end
      local output, status = run(command, environment)
      assert(output, status)
      Assert.equal(status.code, 0, output)
      return output
    end

    local ok, message = xpcall(function()
      write("shell", "#!/bin/sh\nexport PS1='kiwi-zellij> '\nprintf '%s\\n' \"$$\" > ~/shell-ready\nexec /bin/sh -i\n")
      local _, _, chmod_status = pump({ "/bin/chmod", "700", work .. "/shell" }, 100, 32, nil, environment)
      Assert.equal(chmod_status.code, 0)
      write("fixture.kdl", 'layout {\n  pane\n  pane size=1 borderless=true { plugin location="zellij:status-bar"; }\n}\n')
      -- Zellij 0.45.1 ignores session layouts, including resurrected ones,
      -- when its configuration comes from ZELLIJ_CONFIG_FILE or --config.
      -- A configuration directory matches ordinary user installs.
      local _, _, mkdir_status = pump({ "/bin/mkdir", work .. "/zellij" }, 100, 32, nil, environment)
      Assert.equal(mkdir_status.code, 0)
      -- Zellij 0.46 opens a first-run setup pane that takes the shell's focus.
      -- The pinned 0.45.1 has no such option, so set it only where it exists.
      local listed = assert(run({ "/bin/sh", "-c", '"$1" setup --dump-config | grep -c show_setup_screen', "sh", zellij_path }, environment))
      local setup_screen = assert(tonumber(listed:match("%d+")), listed) > 0 and "show_setup_screen false\n" or ""
      write("zellij/config.kdl", 'default_shell "' .. work .. '/shell"\n'
        .. 'default_layout "' .. work .. '/fixture.kdl"\n'
        .. 'on_force_close "detach"\nshow_startup_tips false\nshow_release_notes false\n'
        .. 'session_serialization true\nserialization_interval 1\nweb_server false\n' .. setup_screen)
      Assert.equal(listing(), nil)
      connect("--session")
      local shell_pid = expect_file("shell-ready")
      wait_for_prompt()
      send("export KIWI_ZELLIJ_MARKER=retained; printf '%s\\n' \"$$\" > ~/before")
      Assert.equal(expect_file("before"), shell_pid)
      expect_status("running")
      detach()
      expect_status("running")

      connect("--attach-session")
      wait_for_prompt()
      send("printf '%s:%s\\n' \"$$\" \"$KIWI_ZELLIJ_MARKER\" > ~/after")
      Assert.equal(expect_file("after"), shell_pid .. ":retained")

      local saved_command = work .. "/saved-command.py"
      write("saved-command.py", [[
from pathlib import Path
import time

with (Path.home() / "command-runs").open("a") as output:
    output.write("started\n")
time.sleep(45)
      ]])
      zellij({ "--session", name, "action", "new-pane", "--name", "Recovery fixture", "--",
        assert(command_path("python3")), saved_command })
      Assert.equal(expect_file("command-runs"), "started")
      wait("the command in the live layout", function()
        local layout, layout_status = run({ zellij_path, "--session", name, "action", "dump-layout" }, environment)
        return layout and layout_status.code == 0 and layout:find(saved_command, 1, true)
      end)
      zellij({ "--session", name, "action", "save-session" })
      detach()
      zellij({ "kill-session", name })
      expect_status("resurrectable")
      local saved, saved_status = run({ "/usr/bin/find", work, "-name", "session-layout.kdl",
        "-exec", "/bin/cat", "{}", ";" }, environment)
      assert(saved, saved_status)
      Assert.equal(saved_status.code, 0, saved)
      local _, command_end = saved:find(saved_command, 1, true)
      Assert.truthy(command_end, "the saved layout lost the command")
      local command_body = saved:sub(command_end + 1):match("^([^}]+)")
      Assert.truthy(command_body and command_body:find("start_suspended true", 1, true),
        "the saved command was not marked suspended")

      local output, checked = run({ arg[-1] or "luajit", "-e", [[
        local Sessions = require("kiwi.process.zellij_sessions")
        local attached, reason = Sessions.check(arg[1], "--attach-session")
        assert(not attached and reason:find("Use --restore-session explicitly", 1, true), reason)
        assert(Sessions.check(arg[1], "--restore-session"))
      ]], "--", "/dev/null", name }, environment)
      assert(output, checked)
      Assert.equal(checked.code, 0, output)
      Assert.equal(read_file(work .. "/command-runs"), "started\n")

      connect("--restore-session")
      -- Zellij 0.45.1 can panic when another client disconnects while a
      -- resurrected session is still initializing, so wait for the restored
      -- frame in Kiwi's terminal before querying the session from the CLI.
      wait("the restored command pane", function()
        local state = Terminal.state(terminal)
        state:select_all()
        local text = state:selection_text(8192) or ""
        state:clear_selection()
        return text:find("Recovery fixture", 1, true)
      end)
      local panes = wait("both restored panes", function()
        local listed, listed_status = run({ zellij_path, "--session", name, "action", "list-panes" }, environment)
        if listed and listed_status.code == 0 then
          local count = select(2, listed:gsub("\n[^\n]*terminal_%d+%s+terminal", ""))
          if count == 2 then return listed end
        end
      end)
      Assert.truthy(panes:find("Recovery fixture", 1, true), panes)
      expect_status("running")
      Assert.equal(read_file(work .. "/shell-ready"), shell_pid .. "\n", "restore started a fresh default shell")
      Assert.equal(read_file(work .. "/command-runs"), "started\n", "restore reran the suspended command")
    end, debug.traceback)
    disconnect()
    pump({ zellij_path, "kill-session", name }, 100, 32, nil, environment)
    pump({ "/bin/rm", "-rf", work }, 100, 32, nil, environment)
    assert(ok, message)
  end)
else
  -- CI installs both multiplexers and sets this, so a skip there is a failure.
  assert(not (os.getenv("KIWI_REQUIRE_MULTIPLEXERS") or ""):find("zellij", 1, true), "zellij is required but unavailable")
  io.stdout:write("SKIP named Zellij session PTY test (zellij unavailable).\n")
end

test("cocoa_private_pasteboard_transfers_rich_formats_to_a_real_pty_once", function()
  local Terminal = require("kiwi.session.terminal")
  local Clipboard = require("kiwi.platform.cocoa_clipboard")
  local surface = require("kiwi.ffi.wgpu").surface
  local board = Clipboard.private_for_test(surface)
  local temporary = assert(io.popen("mktemp -d /tmp/kiwi-rich-paste.XXXXXX"))
  local directory = assert(temporary:read("*l"))
  temporary:close()
  local bridge = {
    clipboard_mime_types = function() return board:types() end,
    clipboard_mime_revision = function() return board:revision() end,
    clipboard_mime_write = function(_, _, items) return board:write(items) end,
    clipboard_mime_read = function(_, _, mime, maximum)
      local bytes, reason = board:read(mime, maximum)
      if not bytes then return nil, reason end
      return { poll = function() return bytes end, destroy = function() end }
    end,
  }
  local terminal = Terminal.new({
    columns = 80, rows = 24, clipboard_mime_supported = true, clipboard_paste_supported = true,
    state_options = { osc52_read = false, osc52_write = true },
  })
  local child
  local ok, message = xpcall(function()
    child = Pty.spawn({ assert(command_path("python3")), "src/tests/fixtures/cocoa_rich_paste.py", directory },
      80, 24, { TERM = "xterm-256color" })
    local deadline = Metrics.monotonic_seconds() + 12
    local granted, exit = false, nil
    repeat
      terminal:write(child:read_available(4096))
      for _, response in ipairs(terminal:pop_responses()) do child:enqueue(response) end
      local now = Metrics.monotonic_seconds()
      if not granted and Terminal.state(terminal).modes.clipboard_paste_events then
        Assert.truthy(terminal:paste_event(bridge, child, now, false))
        granted = true
      end
      terminal:poll_clipboard(bridge, child, now)
      child:flush()
      exit = child:poll_exit()
      if exit and child.eof then break end
      ffi.C.usleep(1000)
    until Metrics.monotonic_seconds() >= deadline
    Assert.truthy(granted, "PTY did not negotiate a private paste event")
    Assert.truthy(exit and exit.kind == "exit" and exit.code == 0, "rich paste client did not complete")
    local evidence = assert(io.open(directory .. "/rich-result", "r"))
    Assert.equal(evidence:read("*a"), "passed")
    evidence:close()
  end, debug.traceback)
  if child then child:shutdown() end
  terminal:close()
  board:close_private_test_board()
  os.remove(directory .. "/rich-result")
  os.remove(directory .. "/rich-ready")
  os.remove(directory)
  assert(ok, message)
end)

-- What native/peek.swift reads, on this thread and without its panel.
local function peek_library()
  pcall(ffi.cdef, "int32_t kiwi_peek_describe(const uint8_t*, size_t, char*, size_t);")
  local library = ffi.load(assert(os.getenv("KIWI_ROOT")) .. "/.build/native/libkiwi_surface.dylib")
  return function(request)
    local json, output = require("kiwi.json").encode(request), ffi.new("char[65536]")
    assert(library.kiwi_peek_describe(ffi.cast("const uint8_t*", json), #json, output, 65536) >= 0, "the request did not decode")
    return ffi.string(output)
  end
end

local function peek_folder(script)
  local directory = os.tmpname()
  os.remove(directory)
  assert(os.execute("mkdir -p '" .. directory .. "' && cd '" .. directory .. "' && export HOME='" .. directory .. "' GIT_CONFIG_GLOBAL=/dev/null && { " .. script:gsub("\n%s*", " ") .. "; } >/dev/null 2>&1") == 0, "the fixture failed")
  return directory, function() os.execute("rm -rf '" .. directory .. "'") end
end

test("peek reads files, lines, folders and images within bounds", function()
  local directory, clean = peek_folder([[seq 1 100 | sed 's/^/line /' > a.txt && mkdir -p sub/.hidden sub/inner && touch sub/b.lua && mkfifo pipe && printf 'a\0b' > data.bin
    && : > empty && ln -s /dev/zero device && ln -s pipe link && seq 1 2000000 > big.txt &&
    printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==' | base64 -D > dot.png]])
  local ok, message = xpcall(function()
    local describe = peek_library()
    local function show(path, line) return describe({ base = directory, home = "/nowhere", paths = { { path = path, line = line } } }) end
    local text = show("a.txt", 50)
    Assert.truthy(text:find("^text\na.txt:50\n") and text:find("\n50>line 50\n") and text:find("\n45 line 45\n") and text:find("100 lines"), text)
    Assert.truthy(show("a.txt"):find("\n1 line 1\n"), show("a.txt"))
    Assert.truthy(show("a.txt", 400):find("No line 400"), show("a.txt", 400))
    Assert.truthy(show("big.txt", 100000):find("\n100000>100000\n"))
    Assert.truthy(show("big.txt", 1900000):find("too far in"), show("big.txt", 1900000))
    local folder = show("sub")
    Assert.truthy(folder:find("folder.fill inner", 1, true) and folder:find("b.lua", 1, true) and folder:find("2 items, 1 hidden", 1, true), folder)
    Assert.truthy(show("dot.png"):find("^image\n") and show("dot.png"):find("1 × 1", 1, true), show("dot.png"))
    Assert.truthy(show("data.bin"):find("^note\n"), show("data.bin")); Assert.truthy(show("empty"):find("Empty"))
    local started = Metrics.monotonic_seconds()
    Assert.truthy(show("pipe"):find("Named pipe, not opened")); Assert.truthy(show("link"):find("Named pipe, not opened"))
    Assert.truthy(show("device"):find("Device, not opened")); Assert.equal(show("/dev/zero"), "nothing"); Assert.equal(show("/net/host/x"), "nothing")
    Assert.truthy(Metrics.monotonic_seconds() - started < 1, "a pipe or device was waited for")
    Assert.equal(show("missing"), "nothing"); Assert.equal(describe({ paths = { { path = "a.txt" } } }), "nothing") -- no folder, no guess
    Assert.equal(describe({ base = directory, paths = { { path = "missing" }, { path = "empty" } } }):match("\n(%w+)"), "empty")
  end, debug.traceback)
  clean()
  assert(ok, message)
end)

test("peek asks git for one commit and runs nothing of the repository's", function()
  local directory, clean = peek_folder([[git init -q . && git config user.name Kiwi && git config user.email kiwi@example.invalid && mkdir deep && echo one > deep/a.txt
    && printf '*.txt diff=evil\n' > .gitattributes && git add . && git commit -q -m 'Add the first file'
    && printf '#!/bin/sh\ntouch "%s/ran"\ncat "$@"\n' "$PWD" > evil.sh && chmod +x evil.sh
    && for key in diff.external diff.evil.command diff.evil.textconv core.pager core.fsmonitor gpg.program core.sshCommand; do git config $key "$PWD/evil.sh"; done
    && git config log.showSignature true && git config core.hooksPath "$PWD" && git rev-parse HEAD > hash]])
  local ok, message = xpcall(function()
    local source = assert(io.open(directory .. "/hash")); local hash = source:read("*l"); source:close()
    local describe = peek_library()
    local commit = describe({ base = directory .. "/deep", hash = hash:sub(1, 9) })
    Assert.truthy(commit:find("^commit\nAdd the first file\n") and commit:find("deep/a.txt", 1, true) and commit:find("2 files changed", 1, true), commit)
    Assert.equal(io.open(directory .. "/ran"), nil)
    Assert.equal(describe({ base = directory, hash = "0123456789" }), "nothing"); Assert.equal(describe({ base = directory, hash = "--output=x" }), "nothing")
    Assert.equal(describe({ base = "/", hash = hash }), "nothing")
    Assert.truthy(describe({ base = directory .. "/deep", paths = { { path = "deep/a.txt" } } }):find("^text\n"), "a path from the top of the repository")
  end, debug.traceback)
  clean()
  assert(ok, message)
end)

test("foreground names the programs in front of a terminal", function()
  local Foreground = require("kiwi.process.foreground")
  local directory, clean = peek_folder("echo 'int sleep(unsigned); int main(void) { sleep(5); return 0; }' | cc -x c -o ssh -")
  local pty = Pty.spawn({ directory .. "/ssh", "5" }, 80, 24, { TERM = "xterm-kiwi" })
  local names, deadline = nil, Metrics.monotonic_seconds() + 3
  repeat names = Foreground.names(pty.fd); ffi.C.usleep(5000) until names and names[1] == "ssh" or Metrics.monotonic_seconds() > deadline
  local remote, folder = Foreground.is_remote(pty.fd), Foreground.directory(pty.fd)
  pty:shutdown(); clean()
  Assert.equal(names and names[1], "ssh"); Assert.equal(remote, true); Assert.equal(Foreground.is_remote(nil), true); Assert.equal(folder, nil)
end)

test("foreground tells the folder of a program started after cd on the same line", function()
  local Foreground = require("kiwi.process.foreground")
  local directory, clean = peek_folder("mkdir 'a project'")
  local pty = Pty.spawn({ "/bin/zsh", "-fi" }, 80, 24, { TERM = "xterm-kiwi" })
  local folder, deadline = nil, Metrics.monotonic_seconds() + 5
  repeat ffi.C.usleep(1000) until pty:is_foreground() or Metrics.monotonic_seconds() > deadline -- a new terminal has no foreground yet, which reads like a program in front
  pty:enqueue("cd '" .. directory .. "/a project' && /bin/sleep 5\r"); pty:flush()
  repeat pty:read_available(65536); folder = not pty:is_foreground() and Foreground.directory(pty.fd); ffi.C.usleep(5000)
  until folder or Metrics.monotonic_seconds() > deadline
  pty:shutdown(); clean()
  Assert.equal(folder and folder:match("[^/]*$"), "a project")
end)

io.stdout:write(string.format("%d deterministic PTY integration tests passed.\n", total))
