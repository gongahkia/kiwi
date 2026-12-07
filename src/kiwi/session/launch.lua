local Launch = {}

function Launch.valid_profile_name(name)
  return type(name) == "string" and #name <= 64 and name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$") ~= nil
end

function Launch.validate(entry)
  local directory, command = entry.directory, entry.command
  if directory ~= nil and (type(directory) ~= "string" or #directory > 2048 or directory:sub(1, 1) ~= "/" or directory:find("%c")) then
    return nil, "invalid absolute directory"
  end
  if command ~= nil then
    if type(command) ~= "table" or #command < 1 or #command > 64 or command[1] == "" then return nil, "invalid command" end
    for key, argument in pairs(command) do
      if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #command then return nil, "invalid command array" end
      if type(argument) ~= "string" or #argument > 4096 or argument:find("\0", 1, true) then return nil, "invalid argument" end
    end
  end
  return true
end

return Launch
