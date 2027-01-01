-- Internal application terminal session. Owns parser, state and queued host effects.
local Parser = require("kiwi.terminal.parser")
local UsageReport = require("kiwi.diagnostics.usage_report")
local State = require("kiwi.terminal.state")

local Terminal = {}
Terminal.__index = Terminal

local function copy_table(value)
  local copy = {}
  for key, item in pairs(value or {}) do copy[key] = item end
  return copy
end

local function validate_dimension(value, name)
  assert(type(value) == "number" and value % 1 == 0 and value > 0, name .. " must be a positive integer")
end

function Terminal.new(options)
  options = options or {}
  validate_dimension(options.columns, "terminal columns")
  validate_dimension(options.rows, "terminal rows")
  assert(options.effects == nil or type(options.effects) == "table", "terminal effects must be a table")

  local self = setmetatable({
    closed = false,
    effect_errors = {},
    effect_limit = options.effect_limit or 256,
    effects = {},
    effect_handlers = options.effects or {},
    in_write = false,
    clipboard_mime_supported = options.clipboard_mime_supported == true,
    responses = {},
  }, Terminal)
  assert(type(self.effect_limit) == "number" and self.effect_limit >= 1 and self.effect_limit % 1 == 0, "terminal effect limit must be a positive integer")

  local state_options = copy_table(options.state_options)
  state_options.queue_responses = false
  state_options.clipboard_paste_supported = options.clipboard_paste_supported == true and self.clipboard_mime_supported
  state_options.drag_drop_supported = options.drag_drop_supported == true
  state_options.effect_sink = function(kind, value)
    self:emit_effect(kind, value)
  end
  self._state = State.new(options.columns, options.rows, state_options)
  self._parser = Parser.new(self._state, options.parser_options)
  self:set_rewind(options.rewind_memory, options.rewind_clock)
  return self
end

-- Keep up to `memory` bytes of this terminal's past; 0 or nil keeps none.
function Terminal:set_rewind(memory, clock)
  if (memory or 0) <= 0 then
    if self.rewind then self.rewind:clear() end
    self.rewind = nil
  elseif self.rewind then self.rewind.memory = memory
  else self.rewind = require("kiwi.terminal.rewind").new({ memory = memory, clock = clock }) end
end

function Terminal:assert_open()
  assert(not self.closed, "terminal is closed")
end

function Terminal:emit_effect(kind, value)
  if kind == "unknown_sequence" then UsageReport.record_unknown(value.family, value.detail) end
  if kind == "clipboard_paste_cancel" then
    self:cancel_paste_event()
    return
  end
  if kind == "shell_marker" and value.kind == "command_finished" then self:cancel_paste_event() end
  if kind == "drag_drop_packet" then
    local reply = self:drag_drop():receive(value.payload, true)
    if reply then self.responses[#self.responses + 1] = reply end
    return
  end
  if kind == "clipboard_mime_packet" then
    self.kitty_clipboard = self.kitty_clipboard or require("kiwi.terminal.kitty_clipboard").new()
    local state = self._state
    local reply = self.kitty_clipboard:receive(value.payload, value.incomplete,
      state.osc52_read, state.osc52_write, self.clipboard_mime_supported)
    if reply then self.responses[#self.responses + 1] = reply end
    return
  end
  local effect = { kind = kind, value = copy_table(value) }
  if #self.effects == self.effect_limit then table.remove(self.effects, 1) end
  self.effects[#self.effects + 1] = effect
  if kind == "write_pty" then self.responses[#self.responses + 1] = effect.value.bytes end

  local handler = self.effect_handlers[kind] or self.effect_handlers.any
  if handler == nil then return end
  local ok, message = pcall(handler, effect)
  if not ok and #self.effect_errors < self.effect_limit then
    self.effect_errors[#self.effect_errors + 1] = { kind = kind, message = tostring(message) }
  end
end

-- The kitty drag-and-drop state for this terminal's program.
function Terminal:drag_drop()
  self.kitty_dnd = self.kitty_dnd or require("kiwi.terminal.kitty_dnd").new()
  return self.kitty_dnd
end

function Terminal:accepts_drops()
  return self.kitty_dnd ~= nil and self.kitty_dnd.accepting
end

function Terminal:paste_event(window, pty, now, primary)
  if not self._state.modes.clipboard_paste_events then return nil, "unavailable" end
  self.kitty_clipboard = self.kitty_clipboard or require("kiwi.terminal.kitty_clipboard").new()
  return self.kitty_clipboard:paste_event(window, pty, now, primary == true)
end

function Terminal:cancel_paste_event()
  if self.kitty_clipboard then self.kitty_clipboard:cancel_paste() end
end

function Terminal:clipboard_wait(now)
  return self.kitty_clipboard and self.kitty_clipboard:wait(now) or math.huge
end

function Terminal:poll_clipboard(window, pty, now)
  if self.kitty_clipboard then
    self.kitty_clipboard:step(window, pty, now, self._state.osc52_read, self._state.osc52_write)
  end
end

function Terminal:write(bytes)
  self:assert_open()
  assert(not self.in_write, "terminal effect callbacks must not write to the same terminal")
  assert(type(bytes) == "string", "terminal input must be a byte string")
  self.in_write = true
  local rewind = self.rewind
  if rewind then rewind:before(self._state, self._parser) end
  local ok, reason = xpcall(self._parser.feed, debug.traceback, self._parser, bytes) -- no new function: LuaJIT does not compile that
  self.in_write = false
  if not ok then error(reason, 0) end
  if rewind then rewind:after(self._state, self._parser, bytes) end
  return #bytes
end

function Terminal:finish()
  self:assert_open()
  assert(not self.in_write, "terminal effect callbacks must not finish the same terminal")
  self.in_write = true
  local ok, result = xpcall(function()
    self._parser:finish()
  end, debug.traceback)
  self.in_write = false
  if not ok then error(result, 0) end
  return result
end

function Terminal:resize(columns, rows, options)
  self:assert_open()
  validate_dimension(columns, "terminal columns")
  validate_dimension(rows, "terminal rows")
  self._state:resize(columns, rows, options)
end

function Terminal:set_cell_metrics(width, height)
  self:assert_open()
  self._state:set_cell_metrics(width, height)
end

-- Bytes written since the last call that the fast lane took or could take.
function Terminal:take_suited()
  local lane = self._parser.flood
  if not lane then return 0 end
  local bytes = lane.suited
  lane.suited = 0
  return bytes
end

function Terminal.state(terminal)
  terminal:assert_open()
  return terminal._state
end

function Terminal.parser(terminal)
  terminal:assert_open()
  return terminal._parser
end

function Terminal:pop_responses()
  local responses = self.responses
  self.responses = {}
  return responses
end

function Terminal:pop_response()
  if #self.responses == 0 then return nil end
  return table.remove(self.responses, 1)
end

function Terminal:pop_effect()
  if #self.effects == 0 then return nil end
  return table.remove(self.effects, 1)
end

function Terminal:pop_effects()
  local effects = self.effects
  self.effects = {}
  return effects
end

function Terminal:diagnostics()
  local errors = {}
  for index, value in ipairs(self.effect_errors) do errors[index] = copy_table(value) end
  return {
    effect_errors = errors,
    effects_pending = #self.effects,
    parser_errors = self._parser.stats.errors,
    responses_pending = #self.responses,
  }
end

function Terminal:close()
  if self.closed then return end
  assert(not self.in_write, "cannot close terminal during an active operation")
  self.closed = true
  if self.kitty_clipboard then self.kitty_clipboard:reset(); self.kitty_clipboard = nil end
  self.effects = {}
  self.responses = {}
  self:set_rewind(nil)
  self._state:release_history()
end

return Terminal
