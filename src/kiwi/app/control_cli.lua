local Client = require("kiwi.control")
local Json = require("kiwi.json")

local Cli = {}
local commands = {
  ["list"] = { method = "list", minimum = 0, maximum = 1, numeric = true },
  ["new-window"] = { method = "new_window", minimum = 0, maximum = 1 },
  ["new-tab"] = { method = "new_tab", minimum = 1, maximum = 1, numeric = true },
  ["focus"] = { method = "focus", minimum = 1, maximum = 1, numeric = true },
  ["rename"] = { method = "rename", minimum = 2, maximum = 2, numeric = true },
  ["split"] = { method = "split", minimum = 2, maximum = 2, numeric = true },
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
  if not command or #arguments - 3 < command.minimum or #arguments - 3 > command.maximum then
    return nil, "invalid action or arguments; see kiwi --help"
  end
  local first = arguments[4]
  if command.numeric and first ~= nil then
    if not first:match("^%d+$") then return nil, "expected a decimal ID or event cursor" end
    first = tonumber(first)
  end
  local result, reason = client[command.method](client, first, arguments[5])
  if not result then return nil, reason end
  io.stdout:write(Json.encode(result), "\n")
  return true
end

return Cli
