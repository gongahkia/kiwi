-- Views for common commands other than git. Most are a match, the table's columns and a few keys;
-- files, folders, links and processes get their keys from `kiwi.app.output_items`.
local Items = require("kiwi.app.output_items")
local Cli = {}

local modes = "^[-.dlbcpsD][rwxsStTl%-]+[@+.]?%s"
local function listed(name) return (name:gsub("[/*@=|%%]$", "")) end

-- ls, in columns or long. The names on screen are checked against the folder, so spaces in them are safe.
function Cli.list(text, info)
  local rows, folder, folders = {}, nil, {}
  for _, argument in ipairs(info.args) do if argument:sub(1, 1) ~= "-" then folders[#folders + 1] = argument end end
  if #folders == 1 and info.locator.kind(folders[1]) == "dir" then folder = folders[1] end
  local function known(name)
    local path = name:sub(1, 1) == "/" and name or folder and folder:gsub("/$", "") .. "/" .. name or name
    return info.locator.kind(path) and path
  end
  local function add(shown, name)
    local path = known(name)
    if not path then name = listed(name); path = known(name) end
    if not path then return false end
    rows[#rows + 1] = { text = shown, path = path, item = (name:gsub("(.)/$", "%1")) }
    return true
  end
  for _, line in ipairs(Items.lines(text)) do
    local heading = line:match("^(.+):$")
    if heading and info.locator.kind(heading) == "dir" then folder = heading
    elseif line:match(modes) then -- the name is the longest ending that exists
      local shown = line:gsub(" %-> .*$", "")
      for start in shown:gmatch("()%f[%S]%S") do
        if start > 11 and add(line, shown:sub(start)) then break end
      end
    elseif not line:match("^total %d") then
      local starts = {}
      for start, finish in line:gmatch("()%S+()") do starts[#starts + 1] = { start, finish - 1 } end
      local index = 1
      while index <= #starts do
        local taken = false
        for last = math.min(#starts, index + 11), index, -1 do
          local name = line:sub(starts[index][1], starts[last][2])
          if add(name, name) then index, taken = last + 1, true; break end
        end
        if not taken then index = index + 1 end
      end
    end
  end
  return rows
end

-- FILE:LINE:TEXT, or a file heading above LINE:TEXT, or LINE:TEXT when one file was searched.
function Cli.search(text, info)
  local rows, heading, last = {}, nil, nil
  for _, argument in ipairs(info.args) do if argument:sub(1, 1) ~= "-" then last = argument end end
  if last and info.locator.kind(last) == "file" then heading = last end
  for _, line in ipairs(Items.lines(text)) do
    local number, rest = line:match("^(%d+)[:-](.*)$")
    if info.locator.kind(line) == "file" then heading = line; rows[#rows + 1] = { text = line, path = line, item = line }
    elseif number and heading then rows[#rows + 1] = { text = line, path = heading, line = number, item = heading .. ":" .. number }
    else
      local part = Items.find(line, info.locator)[1]
      if part then rows[#rows + 1] = { text = line, path = part.path, line = part.line, url = part.url, hash = part.hash,
        item = part.line and part.item .. ":" .. part.line or part.item } end
    end
  end
  return rows
end

function Cli.sockets(text, info)
  local rows = Items.table(Items.lines(text)) or {}
  for _, row in ipairs(rows) do row.port = row.text:match(":(%d+) %(LISTEN%)") end
  return rows
end

local function resource_table(text, info)
  local kind, rows = nil, {}
  for index, argument in ipairs(info.args) do -- the first word that is not an option or an option's value
    if argument:sub(1, 1) ~= "-" and not (info.args[index - 1] or ""):match("^%-[ofl]$") then kind = argument; break end
  end
  if not kind then return rows end
  for _, row in ipairs(Items.table(Items.lines(text)) or {}) do
    local name = row.name
    if name and (name:find("/", 1, true) or not kind:find("[,/]")) then
      local short = kind:match("^[^.]+")
      row.ref = name:find("/", 1, true) and { name } or { kind, name }
      row.space = row.namespace and { "-n", row.namespace } or {}
      if short == "pod" or short == "pods" or short == "po" or name:match("^pod/") then row.pod = name end
      row.item = name
    end
    rows[#rows + 1] = row
  end
  return rows
end

local function package_names(text, info)
  local rows = {}
  if (info.exit_status or 0) > 1 then return rows end
  for _, line in ipairs(Items.lines(text)) do
    local name, versions = line:match("^(%S+) (%(.-%) [<!]=? .+)$")
    if name then rows[#rows + 1] = { text = name .. "  " .. versions, name = name }
    elseif not line:match("^==>") then
      local words = {}
      for word in line:gmatch("%S+") do
        if not word:match("^[%l%d][%w@+._-]*$") then words = {}; break end
        words[#words + 1] = word
      end
      for _, word in ipairs(words) do rows[#rows + 1] = { text = word, name = word } end
    end
  end
  return rows
end

Cli.views = {
  { name = "list", title = "Files", match = { "ls", "eza", "exa", "lsd", "gls", "ll", "la" }, parse = Cli.list, keys = {
    { key = "x", title = "Delete", command = "rm {file}", confirm = true },
  } },
  { name = "search", title = "Matches", match = { "rg", "grep", "egrep", "ag", "git grep" }, parse = Cli.search },
  { name = "processes", title = "Processes", match = "ps", table = true, item = "pid" },
  { name = "sockets", title = "Open files and ports", match = "lsof", parse = Cli.sockets, item = "pid" },
  { name = "containers", title = "Containers", match = { "docker ps", "docker container ls", "docker container ps", "podman ps" }, table = true,
    item = "id", fields = { id = "container_id" }, keys = {
      { key = "enter", title = "Logs", command = "docker logs --tail 200 {id}" },
      { key = "d", title = "Inspect", command = "docker inspect {id}" },
      { key = "t", title = "Shell", command = "docker exec -it {id} sh", confirm = true },
      { key = "s", title = "Stop", command = "docker stop {id}", confirm = true },
      { key = "x", title = "Remove", command = "docker rm {id}", confirm = true },
  } },
  { name = "images", title = "Images", match = { "docker images", "docker image ls", "podman images" }, table = true,
    item = "id", fields = { id = "image_id" }, keys = {
      { key = "enter", title = "History", command = "docker history {id}" },
      { key = "d", title = "Inspect", command = "docker inspect {id}" },
      { key = "x", title = "Remove", command = "docker rmi {id}", confirm = true },
  } },
  { name = "kubernetes", title = "Kubernetes", match = "kubectl get", parse = resource_table, keys = {
    { key = "enter", title = "Describe", command = "kubectl describe {space} {ref}" },
    { key = "l", title = "Logs", command = "kubectl logs --tail=200 {space} {pod}" },
    { key = "x", title = "Delete", command = "kubectl delete {space} {ref}", confirm = true },
  } },
  { name = "brew-services", title = "Homebrew services", match = { "brew services", "brew services list" }, table = { "Name", "Status", "User", "File" },
    item = "name", keys = {
      { key = "enter", title = "Info", command = "brew services info {name}" },
      { key = "s", title = "Start", command = "brew services start {name}", confirm = true },
      { key = "a", title = "Restart", command = "brew services restart {name}", confirm = true },
      { key = "x", title = "Stop", command = "brew services stop {name}", confirm = true },
  } },
  { name = "brew", title = "Homebrew", match = { "brew list", "brew ls", "brew leaves", "brew outdated" }, parse = package_names, item = "name", keys = {
    { key = "enter", title = "Info", command = "brew info {name}" },
    { key = "u", title = "Upgrade", command = "brew upgrade {name}", confirm = true },
    { key = "x", title = "Uninstall", command = "brew uninstall {name}", confirm = true },
  } },
  { name = "npm-outdated", title = "Outdated packages", match = "npm outdated", table = { "Package", "Current", "Wanted", "Latest" }, item = "package", keys = {
    { key = "enter", title = "Info", command = "npm view {package}" },
    { key = "u", title = "Update", command = "npm install {package}@{latest}", confirm = true },
  } },
}

return Cli
