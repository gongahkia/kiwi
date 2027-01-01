-- The control API's way to work a shell: run a command and get its result, press keys, and read output in parts.
-- Kept apart from control_features, whose kit it shares.
local Commands = {}
Commands.maximum_output = 2 * 1024 * 1024 -- what is read at once to take parts from
Commands.maximum_reply = 128 * 1024
Commands.prompt_grace = 10 -- seconds a new shell has to show its first prompt

-- At most `maximum` bytes of text in whole lines: a third from the start, the rest from the end, where errors tend to be.
-- Returns it, how many lines there are, and how many were left out.
function Commands.excerpt(text, maximum, hint)
  local _, total = text:gsub("\n", "")
  if text ~= "" and text:sub(-1) ~= "\n" then total = total + 1 end
  if #text <= maximum then return text, total, 0 end
  local room = math.max(0, maximum - 160)
  local head = text:sub(1, math.floor(room / 3)):match("^.*\n") or ""
  local tail = text:sub(#text - (room - #head) + 1)
  tail = tail:match("\n(.+)$") or tail:gsub("^[\128-\191]+", "")
  local _, first = head:gsub("\n", "")
  local _, last = tail:gsub("\n", "")
  if tail:sub(-1) ~= "\n" then last = last + 1 end
  local left = math.max(0, total - first - last)
  return head .. "[… " .. left .. " lines left out" .. (hint and "; " .. hint or "") .. " …]\n" .. tail, total, math.max(1, left)
end

-- Lines `first` to `last` (negative from the end), or those with `query` or one of its words between bars in them, each after its number.
function Commands.select(text, first, last, query)
  local lines = {}
  for line in (text:sub(-1) == "\n" and text or text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  if text == "" then lines = {} end
  first, last = first or 1, last or #lines
  if first < 0 then first = #lines + first + 1 end
  if last < 0 then last = #lines + last + 1 end
  local found, lower, words = {}, query and query:lower() == query, {}
  for word in (query or ""):gmatch("[^|]+") do words[#words + 1] = word end
  local function matches(line)
    line = lower and line:lower() or line
    for _, word in ipairs(words) do if line:find(word, 1, true) then return true end end
  end
  for index = math.max(1, first), math.min(#lines, last) do
    local line = lines[index]
    if not query then found[#found + 1] = line
    elseif matches(line) then found[#found + 1] = index .. ": " .. line end
  end
  return #found > 0 and table.concat(found, "\n") .. "\n" or "", #lines, query and #found or nil
end

local named = { enter = "key_enter", ["return"] = "key_enter", tab = "key_tab", escape = "key_escape", esc = "key_escape", backspace = "key_backspace", delete = "key_delete",
  insert = "key_insert", up = "key_up", down = "key_down", left = "key_left", right = "key_right", home = "key_home", ["end"] = "key_end",
  page_up = "key_page_up", pageup = "key_page_up", page_down = "key_page_down", pagedown = "key_page_down", space = "key_space" }
local held = { ctrl = "mod_control", control = "mod_control", c = "mod_control", alt = "mod_alt", option = "mod_alt", meta = "mod_alt", shift = "mod_shift" }
local control_marks = { [" "] = "\0", ["@"] = "\0", ["["] = "\27", ["\\"] = "\28", ["]"] = "\29", ["^"] = "\30", ["_"] = "\31", ["/"] = "\31", ["?"] = "\127" }

-- The bytes a key sends to a program in this state, or nil and why not.
function Commands.key(name, modes)
  local Keyboard, glfw = require("kiwi.input.keyboard"), require("kiwi.ffi.glfw").constants
  local modifiers, rest = {}, name
  while true do
    local modifier, after = rest:match("^(%a+)[+%-](.+)$")
    local flag = modifier and held[modifier:lower()]
    if not flag then break end
    modifiers[flag], rest = true, after
  end
  local bits = 0
  for flag in pairs(modifiers) do bits = bits + glfw[flag] end
  local key = named[rest:lower()] and glfw[named[rest:lower()]] or rest:lower():match("^f(%d+)$") and glfw["key_" .. rest:lower()]
  if not key and not rest:match("^[%w%p ]$") then return nil, "unknown key: " .. name .. "; use names such as enter, tab, escape, up, f5, ctrl+c or alt+b" end
  if key == glfw.key_space then key, rest = nil, " " end
  if not key then
    if bits == 0 or bits == glfw.mod_shift then return modifiers.mod_shift and rest:upper() or rest end
    if modifiers.mod_control and not rest:match("%a") then
      local mark = control_marks[rest]
      if not mark then return nil, name .. " sends nothing in a terminal" end
      return (modifiers.mod_alt and "\27" or "") .. mark
    end
    key = rest:upper():byte()
  end
  local encoded = Keyboard.key(key, glfw.press, bits, modes, glfw, { option_as_alt = modifiers.mod_alt == true and key < 256 })
  if not encoded or not encoded.bytes then return nil, name .. (encoded and encoded.local_action and " is a key of Kiwi's own; use run-action" or " sends nothing in a terminal") end
  return encoded.bytes
end

function Commands.add(Schema, kit)
  local action, field, text, pane_id, find, state_of, clean = kit.action, kit.field, kit.text, kit.pane_id, kit.find, kit.state_of, kit.clean
  local function output_params()
    return field("maximum", { type = "integer", minimum = 200, maximum = Commands.maximum_reply, description = "At most this many bytes of output: its start and its end, with a line between that says how much is missing." })
  end
  Commands.output_params = output_params

  action("run-command", "input", "Run a command at a pane's prompt and wait for it. The best way to run something: it returns the output and the exit status.",
    { pane_id(), text("command", 24576, "The command, as you would type it. No Return at the end. May have several lines.", { required = true, min_length = 1 }),
      field("timeout", { type = "number", minimum = 0, maximum = Schema.maximum_wait_seconds, description = "Seconds to wait for its end (default 30). It is not stopped when they pass." }),
      text("until", 200, "Return as soon as the new output has this text, with the command still running, as for a server.", { min_length = 1, no_control = true }), output_params() },
    "`pane_id`, `command` (its ID), `finished`, `output`, `lines` (how many there are), `seconds`, and when known `exit_status`, `truncated`, and with `until` the `line` that matched. When not `finished` it is still running: use `wait` with `for` command and `after` the returned `cursor`, or `send-keys` ctrl+c.",
    nil, { also = function() return "content" end, destroys = true, mcp = { maximum = 8000 },
    seconds = function(request) return (request.timeout or 30) + Commands.prompt_grace end, -- the prompt may take a moment
    poll = function(control, request, memory)
      local adapter, pane = find(control, request)
      if not adapter then return nil, memory.region and "the pane closed" or pane, "not-found" end
      local pty, state, now = pane.session.pty, state_of(pane), control.clock()
      local Status = require("kiwi.terminal.command_status")
      memory.started = memory.started or now
      if not memory.region then
        if not adapter.send_text then return nil, "this window cannot receive text", "unavailable" end
        if pty and pty.exited then return nil, "the pane's program has ended", "refused" end
        local running = Status.running(state.command_regions)
        if running then return nil, "`" .. (clean(state:command_text(running), 200) or "a program") .. "` is running in this pane; wait for it, stop it with send-keys ctrl+c, or split for another shell", "busy" end
        local prompt = require("kiwi.app.command_panel").prompt(state, not pty or pty:is_foreground(), true)
        if not prompt then
          if now - memory.started < Commands.prompt_grace then return "wait" end
          return nil, "this pane shows no prompt that Kiwi can recognize; use send-text and get-text", "unavailable"
        end
        local from, at = prompt.command_start, state:shell_position()
        if from and (at.line_id ~= from.line_id or at.column ~= from.column) and prompt.state == "command" then
          -- A prompt drawn just now may still move its cursor; text that stays was typed by someone.
          memory.typed = memory.typed or now
          if now - memory.typed < 0.5 then return "wait" end
          return nil, "something is typed at this prompt already; clear it with send-keys ctrl+c first", "refused"
        end
        local command = request.command:gsub("[\r\n]+$", "")
        if command == "" then return nil, "the command is empty", "invalid-request" end
        if command:find("[\r\n]") and not state.modes.bracketed_paste then
          memory.several = memory.several or now
          if now - memory.several < 1 then return "wait" end -- a shell turns it on just after it draws the prompt
          return nil, "this shell cannot take several lines at once; send one line", "refused"
        end
        local bytes = require("kiwi.app.pane_text").input(state, command, true) .. "\r"
        memory.region, memory.cursor, memory.sent = prompt.id, control.sequence, now
        local sent, reason = adapter.send_text(pane.id, bytes, false)
        if not sent then return nil, reason, "refused" end
        return "wait"
      end
      local region = state.command_regions.by_id[memory.region]
      local result = { pane_id = request.pane_id, command = memory.region, finished = not region or region.state == "completed", seconds = region and Status.elapsed(region, now) }
      local function output(whole)
        if not region or not region.output_start then return "" end
        if region.state == "completed" then
          local read, reason = state:command_output(Commands.maximum_output, region.id, false, true)
          return read or "", not read and reason
        end
        local document = state:document("primary")
        local first, last = document:position(region.output_start.line_id), document:count()
        if not first then return "", "output-no-longer-retained" end
        if not whole then first = math.max(first, last - 300) end
        return state:range_text({ scope = "primary", start = { row_index = first, column = first == document:position(region.output_start.line_id) and region.output_start.column or 0 },
          finish = { row_index = last, column = state.columns } }, Commands.maximum_output) or ""
      end
      local function finish()
        local read, problem = output(true)
        if not result.finished then read = read:gsub("%s+$", "\n") end
        local excerpt, lines, left = Commands.excerpt(clean(read, Commands.maximum_output), request.maximum or Commands.maximum_reply, "find lines with command-output and query, such as error|fail")
        result.output, result.lines, result.truncated = excerpt, lines, left > 0 or nil
        if problem then result.truncated, result.note = true, problem == "over-limit" and "the output is over 2 MiB; read it with get-text" or "the output has left the history" end
        if result.finished then result.exit_status = region and region.exit_status
        else result.cursor = memory.cursor end
        return result
      end
      memory.finish = finish
      if result.finished then return finish() end
      if request["until"] and region.output_start then
        local shown = state.active_screen ~= state.primary and require("kiwi.app.pane_text").read(state, nil, nil, Commands.maximum_reply)
        for line in ((shown and shown.text or output(false)) .. "\n"):gmatch("([^\n]*)\n") do
          if line:find(request["until"], 1, true) then result.line = clean((line:gsub("%s+$", "")), 2048); return finish() end
        end
      end
      if now - memory.sent >= (request.timeout or 30) then
        if not region.output_start then result.note = "the shell has not started it; it may want more input, such as a closing quote" end
        return finish()
      end
      return "wait"
    end })

  action("send-keys", "input", "Press keys in a pane, such as enter, ctrl+c or up, as its program expects them.",
    { pane_id(), field("keys", { type = "array", items = "string", max_items = 64, required = true,
      description = "Keys in order: enter, tab, escape, space, backspace, delete, up, down, left, right, home, end, page_up, page_down, f1 to f12 or one character, each after ctrl+, alt+ or shift+ if wanted." }) },
    "`pane_id` and the number of `bytes` sent.", function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      if not adapter.send_text then return nil, "this window cannot receive text", "unavailable" end
      local bytes = {}
      for index, key in ipairs(request.keys) do
        local encoded, reason = Commands.key(key, state_of(pane).modes)
        if not encoded then return nil, reason, "invalid-request" end
        bytes[index] = encoded
      end
      if #bytes == 0 then return nil, "keys must name at least one key", "invalid-request" end
      local sent, reason = adapter.send_text(pane.id, table.concat(bytes), false)
      if not sent then return nil, reason, "refused" end
      return { pane_id = request.pane_id, bytes = sent }
    end, { destroys = true })
end

return Commands
