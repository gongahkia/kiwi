local Client = require("kiwi.control")
local Json = require("kiwi.json")
local Schema = require("kiwi.app.control_schema")

local Cli = {}
local commands = {
  ["list"] = { method = "list", minimum = 0, maximum = 1, numeric = true, profile = true },
  ["profiles"] = { method = "profiles", minimum = 0, maximum = 1, numeric = true },
  ["new-window"] = { method = "new_window", minimum = 0, maximum = 1, profile = true, cwd = true },
  ["new-tab"] = { method = "new_tab", minimum = 1, maximum = 1, numeric = true, profile = true, cwd = true },
  ["focus"] = { method = "focus", minimum = 1, maximum = 1, numeric = true },
  ["rename"] = { method = "rename", minimum = 2, maximum = 2, numeric = true },
  ["split"] = { method = "split", minimum = 2, maximum = 2, numeric = true, profile = true, cwd = true },
  ["close"] = { method = "close", minimum = 1, maximum = 1, numeric = true },
  ["user-vars"] = { method = "user_vars", minimum = 1, maximum = 1, numeric = true },
  ["program-status"] = { method = "program_status", minimum = 1, maximum = 1, numeric = true },
  ["focus-tab"] = { method = "focus_tab", minimum = 2, maximum = 2, all_numeric = true },
  ["close-tab"] = { method = "close_tab", minimum = 2, maximum = 2, all_numeric = true },
  ["move-tab"] = { method = "move_tab", minimum = 3, maximum = 4, all_numeric = true, before = true },
  ["close-window"] = { method = "close_window", minimum = 1, maximum = 1, numeric = true },
  ["undo-close"] = { method = "undo_close", minimum = 1, maximum = 1, numeric = true },
  ["zoom-pane"] = { method = "zoom_pane", minimum = 1, maximum = 2, numeric = true },
  ["focus-direction"] = { method = "focus_direction", minimum = 2, maximum = 2, numeric = true },
  ["swap-pane"] = { method = "swap_pane", minimum = 2, maximum = 2, numeric = true },
  ["resize-pane"] = { method = "resize_pane", minimum = 2, maximum = 3, numeric = true },
}

-- Actions whose arguments are written in a form of their own, described in the User Guide.
Cli.own_form = { ["events"] = true, ["send-text"] = true, ["get-text"] = true }
for name in pairs(commands) do Cli.own_form[name] = true end

local function write_json(value)
  io.stdout:write(Json.encode(value), "\n")
  io.stdout:flush()
end

-- Shared option parsing for `events` and `subscribe`.
local function event_options(arguments, first, allowed)
  local options, positional, kinds = {}, {}, {}
  local index = first
  while index <= #arguments do
    local argument = arguments[index]
    if argument:sub(1, 2) == "--" then
      local name = argument:sub(3)
      if not allowed[name] then return nil, "unknown option: " .. argument end
      local value = arguments[index + 1]
      if value == nil then return nil, argument .. " needs a value" end
      if name == "kind" then
        kinds[#kinds + 1] = value
      else
        if options[name] ~= nil then return nil, "option repeated: " .. argument end
        local number = tonumber(value)
        if number == nil or number < 0 or (name ~= "wait" and number % 1 ~= 0) then
          return nil, argument .. " needs a " .. (name == "wait" and "non-negative number" or "non-negative integer")
        end
        options[name] = number
      end
      index = index + 2
    else
      positional[#positional + 1] = argument
      index = index + 1
    end
  end
  if #kinds > 0 then options.kinds = kinds end
  return options, positional
end

local function events_command(client, arguments)
  local options, positional = event_options(arguments, 4, { wait = true, kind = true })
  if not options then return nil, positional end
  if #positional > 1 or (positional[1] and not positional[1]:match("^%d+$")) then
    return nil, "usage: kiwi ctl NAME events [CURSOR] [--wait SECONDS] [--kind KIND]..."
  end
  local result, reason, code = client:events(positional[1] and tonumber(positional[1]), options)
  if not result then return nil, reason, code end
  write_json(result)
  return true
end

-- Prints each event as one JSON line as it happens.
local function subscribe_command(client, arguments)
  local options, positional = event_options(arguments, 4, { kind = true, count = true, from = true })
  if not options then return nil, positional end
  if #positional > 0 then return nil, "usage: kiwi ctl NAME subscribe [--kind KIND]... [--from CURSOR] [--count N]" end
  local cursor = options.from
  if cursor == nil then
    local current, reason = client:events()
    if not current then return nil, reason end
    cursor = current.cursor
  end
  local remaining = options.count
  if remaining == 0 then return true end
  repeat
    local batch, reason = client:events(cursor, { wait = 30, kinds = options.kinds })
    if not batch then return nil, reason end
    if batch.missed > 0 then io.stderr:write("Kiwi control: ", batch.missed, " events were missed\n") end
    cursor = batch.cursor
    for _, event in ipairs(batch.events) do
      write_json(event)
      if remaining then
        remaining = remaining - 1
        if remaining == 0 then return true end
      end
    end
  until false
end

local function api_command(client, arguments)
  local verb = arguments[4]
  if verb == "list" and #arguments == 4 then
    local result, reason, code = client:describe()
    if not result then return nil, reason, code end
    write_json(result)
    return true
  end
  if verb == "describe" and #arguments == 5 then
    local result, reason, code = client:describe(arguments[5])
    if not result then return nil, reason, code end
    write_json(result)
    return true
  end
  if verb == "call" and (#arguments == 5 or #arguments == 6) then
    local params = {}
    if arguments[6] then
      local ok, decoded = pcall(Json.decode, arguments[6], true)
      if not ok or type(decoded) ~= "table" then return nil, "parameters must be a JSON object" end
      params = decoded
    end
    local result, reason, code = client:call(arguments[5], params)
    if not result then return nil, reason, code end
    write_json(result)
    return true
  end
  return nil, "usage: kiwi ctl NAME api list | api describe ACTION_OR_EVENT | api call ACTION [JSON]"
end

local function pane_text(client, action, arguments)
  local pane, positional, options = arguments[4], {}, {}
  if not pane or not pane:match("^%d+$") then return nil, "expected a decimal pane ID" end
  local index = 5
  while index <= #arguments do
    local argument = arguments[index]
    if action == "send-text" and argument == "--no-paste" then
      options.paste = false
    elseif action == "send-text" and argument == "--enter" then
      options.enter = true
    elseif action == "get-text" and (argument == "--start-line" or argument == "--end-line") then
      local value = arguments[index + 1]
      if not value or not value:match("^%-?%d+$") then return nil, argument .. " needs an integer" end
      options[argument == "--start-line" and "start_line" or "end_line"], index = tonumber(value), index + 1
    else
      positional[#positional + 1] = argument
    end
    index = index + 1
  end
  if action == "get-text" then
    if #positional > 0 then return nil, "usage: kiwi ctl NAME get-text PANE [--start-line N] [--end-line N]" end
    local result, reason, code = client:get_text(tonumber(pane), options)
    if not result then return nil, reason, code end
    io.stdout:write(result.text, result.text:sub(-1) == "\n" and "" or "\n")
    return true
  end
  if #positional > 1 then return nil, "quote the text as one argument" end
  local text = positional[1]
  if text == nil then text = io.stdin:read("*a") end
  local result, reason, code = client:send_text(tonumber(pane), text, options)
  if not result then return nil, reason, code end
  io.stdout:write(Json.encode(result), "\n")
  return true
end

-- How an action is written on the command line, from the schema: required parameters by place, the others by name.
function Cli.usage(spec)
  local parts = {}
  for _, param in ipairs(spec.params) do
    local value = param.enum and table.concat(param.enum, "|") or param.name:upper()
    if param.required then parts[#parts + 1] = value end
  end
  for _, param in ipairs(spec.params) do
    if not param.required then
      local flag = param.name:gsub("_", "-")
      parts[#parts + 1] = param.type == "boolean" and "[--" .. flag .. " | --no-" .. flag .. "]"
        or "[--" .. flag .. " " .. (param.enum and table.concat(param.enum, "|") or param.name:upper()) .. "]" .. (param.type == "array" and "..." or "")
    end
  end
  return spec.name .. (#parts > 0 and " " .. table.concat(parts, " ") or "")
end

local function help(name)
  local specs = name and { Schema.by_name[name] } or Schema.actions
  if name and not specs[1] then return nil, "unknown action: " .. name, "unknown-action" end
  for _, spec in ipairs(specs) do
    io.stdout:write(Cli.usage(spec), "\n    ", spec.summary, " (", spec.permission, ")\n")
    if name then for _, param in ipairs(spec.params) do io.stdout:write("    ", param.name, ": ", param.description, "\n") end; io.stdout:write("    Returns ", spec.result, "\n") end
  end
  return true
end

-- Words on the command line as an action's parameters. A `-` for text reads standard input.
function Cli.params(spec, arguments, first)
  local params, places = {}, {}
  for _, param in ipairs(spec.params) do if param.required then places[#places + 1] = param end end
  local place, index, literal = 1, first, false
  local function put(param, raw)
    local value = raw
    if param.type == "integer" or param.type == "number" then
      value = tonumber(raw)
      if not value or not raw:match("^%-?[%d.]+$") then return nil, param.name .. " must be a number" end
    elseif param.type == "boolean" then return nil, param.name .. " is an option"
    elseif param.type == "string" and raw == "-" then value = io.stdin:read("*a") end
    if param.type == "array" then params[param.name] = params[param.name] or {}; table.insert(params[param.name], value); return true end
    if params[param.name] ~= nil then return nil, "option repeated: " .. param.name end
    params[param.name] = value
    return true
  end
  while index <= #arguments do
    local word = arguments[index]
    if word == "--" and not literal then literal = true
    elseif word:sub(1, 2) == "--" and not literal then
      local flag = word:sub(3):gsub("-", "_")
      local param = spec.by_name[flag]
      local off = not param and spec.by_name[flag:match("^no_(.*)$") or ""]
      if param and param.type == "boolean" or off and off.type == "boolean" then params[(param or off).name] = param ~= nil
      elseif param then
        index = index + 1
        if arguments[index] == nil then return nil, word .. " needs a value" end
        local ok, reason = put(param, arguments[index])
        if not ok then return nil, reason end
      else return nil, "unknown option: " .. word .. "; usage: " .. Cli.usage(spec) end
    else
      if not places[place] then return nil, "usage: " .. Cli.usage(spec) end
      local ok, reason = put(places[place], word)
      if not ok then return nil, reason end
      place = place + 1
    end
    index = index + 1
  end
  local request = { version = Schema.version, action = spec.name }
  for key, value in pairs(params) do request[key] = value end
  local valid, reason = Schema.validate(request)
  if not valid then return nil, reason .. "; usage: " .. Cli.usage(spec) end
  return params
end

function Cli.run(arguments)
  local name, action = arguments[2], arguments[3]
  if name == "help" and #arguments <= 3 then return help(action) end
  if not name or not action then return nil, "usage: kiwi ctl NAME ACTION [ARGUMENTS]" end
  local client = Client.connect(name)
  if action == "lua" then
    if not arguments[4] then return nil, "usage: kiwi ctl NAME lua FILE [ARGUMENTS]" end
    local script, reason = loadfile(arguments[4])
    if not script then return nil, reason end
    local ok, result = pcall(script, client, unpack(arguments, 5))
    if not ok then return nil, result end
    return true
  end
  if action == "send-text" or action == "get-text" then return pane_text(client, action, arguments) end
  if action == "events" then return events_command(client, arguments) end
  if action == "subscribe" then return subscribe_command(client, arguments) end
  if action == "api" then return api_command(client, arguments) end
  if action == "help" then return help(arguments[4]) end
  if action == "mcp" then return require("kiwi.app.control_mcp").run(client, arguments) end
  local command = commands[action]
  if not command then
    local spec = Schema.by_name[action]
    if not spec then return nil, "unknown action; see kiwi ctl help", "unknown-action" end
    local params, problem = Cli.params(spec, arguments, 4)
    if not params then return nil, problem, "invalid-request" end
    local result, reason, code = client:call(action, params)
    if not result then return nil, reason, code end
    write_json(result)
    return true
  end
  local positional, options = {}, {}
  local index = 4
  while index <= #arguments do
    local argument = arguments[index]
    local flag = command.profile and argument:match("^%-%-([a-z]+)$")
    if command.before and argument == "--before" then
      if options.before then return nil, "option repeated: " .. argument end
      options.before = true
    elseif flag then
      if flag ~= "profile" and (flag ~= "cwd" or not command.cwd) then return nil, "unknown option: " .. argument end
      if options[flag] ~= nil then return nil, "option repeated: " .. argument end
      local value = arguments[index + 1]
      if not value or value == "" or value:sub(1, 2) == "--" then return nil, argument .. " needs a value" end
      options[flag], index = value, index + 1
    else
      positional[#positional + 1] = argument
    end
    index = index + 1
  end
  if #positional < command.minimum or #positional > command.maximum then
    return nil, "invalid action or arguments; see kiwi --help"
  end
  if command.all_numeric then
    for position, value in ipairs(positional) do
      if not value:match("^%d+$") then return nil, "expected decimal IDs" end
      positional[position] = tonumber(value)
    end
  end
  local first = positional[1]
  if command.numeric and first ~= nil then
    if not first:match("^%d+$") then return nil, "expected a decimal ID or event cursor" end
    first = tonumber(first)
  end
  local result, reason, code
  if action == "new-window" then
    if first and options.cwd then return nil, "specify the working directory once" end
    options.cwd = options.cwd or first
    result, reason, code = client:new_window(options)
  elseif action == "zoom-pane" then
    local state = positional[2]
    if state ~= nil and state ~= "on" and state ~= "off" then return nil, "zoom state must be on or off" end
    result, reason, code = client:zoom_pane(first, state and state == "on")
  elseif action == "resize-pane" then
    local cells = positional[3]
    if cells ~= nil and not cells:match("^%d+$") then return nil, "cells must be a whole number" end
    result, reason, code = client:resize_pane(first, positional[2], cells and tonumber(cells))
  elseif action == "move-tab" then
    if options.before and not positional[4] then return nil, "--before needs an anchor tab" end
    result, reason, code = client:move_tab(first, positional[2], positional[3], { tab_id = positional[4], before = options.before })
  elseif action == "split" then
    result, reason, code = client:split(first, positional[2], options)
  elseif command.profile then
    result, reason, code = client[command.method](client, first, options)
  else
    result, reason, code = client[command.method](client, first, positional[2])
  end
  if not result then return nil, reason, code end
  io.stdout:write(Json.encode(result), "\n")
  return true
end

return Cli
