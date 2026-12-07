local Client = require("kiwi.control")
local Json = require("kiwi.json")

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
  ["events"] = { method = "events", minimum = 0, maximum = 1, numeric = true },
}

function Cli.run(arguments)
  local name, action = arguments[2], arguments[3]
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
  local command = commands[action]
  if not command then return nil, "unknown action; see kiwi --help" end
  local positional, options = {}, {}
  local index = 4
  while index <= #arguments do
    local argument = arguments[index]
    local flag = command.profile and argument:match("^%-%-([a-z]+)$")
    if flag then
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
  local first = positional[1]
  if command.numeric and first ~= nil then
    if not first:match("^%d+$") then return nil, "expected a decimal ID or event cursor" end
    first = tonumber(first)
  end
  local result, reason
  if action == "new-window" then
    if first and options.cwd then return nil, "specify the working directory once" end
    options.cwd = options.cwd or first
    result, reason = client:new_window(options)
  elseif action == "split" then
    result, reason = client:split(first, positional[2], options)
  elseif command.profile then
    result, reason = client[command.method](client, first, options)
  else
    result, reason = client[command.method](client, first, positional[2])
  end
  if not result then return nil, reason end
  io.stdout:write(Json.encode(result), "\n")
  return true
end

return Cli
