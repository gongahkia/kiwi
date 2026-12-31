local Json = require("kiwi.json")
local Filesystem = require("kiwi.platform.filesystem")
local History = require("kiwi.session.workspace_history")
local Launch = require("kiwi.session.launch")
local ffi = require("ffi")

local Store = { maximum_bytes = 64 * 1024, schema_version = 3, history_schema_version = 4 }
local maximum_snapshot_bytes = Store.maximum_bytes + History.maximum_bytes * 6

ffi.cdef[[
int mkdir(const char* path, unsigned int mode);
int getpid(void);
]]

local function valid_integer(value, minimum, maximum)
  return type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum
end

local function exact_keys(value, allowed)
  if type(value) ~= "table" then return false end
  for key in pairs(value) do
    if not allowed[key] then return false end
  end
  return true
end

local function array(value)
  if type(value) ~= "table" then return false end
  for key in pairs(value) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #value then return false end
  end
  return true
end

local function validate_node(node, depth, pane_ids)
  if type(node) ~= "table" or depth > 64 then return nil end
  if node.kind == "leaf" then
    if not exact_keys(node, { kind = true, pane_id = true }) or not valid_integer(node.pane_id, 1, 4096) or pane_ids[node.pane_id] then return nil end
    pane_ids[node.pane_id] = true
    return 1
  end
  if not exact_keys(node, { kind = true, direction = true, ratio = true, first = true, second = true })
    or node.kind ~= "split" or (node.direction ~= "vertical" and node.direction ~= "horizontal")
    or type(node.ratio) ~= "number" or node.ratio < 0.1 or node.ratio > 0.9 then return nil end
  local first = validate_node(node.first, depth + 1, pane_ids)
  local second = first and validate_node(node.second, depth + 1, pane_ids)
  return first and second and first + second or nil
end

local function validate_workspace(workspace)
  if not exact_keys(workspace, { active_tab_id = true, tabs = true })
    or not valid_integer(workspace.active_tab_id, 1, 4096) or not array(workspace.tabs)
    or #workspace.tabs < 1 or #workspace.tabs > 32 then return nil end
  local tab_ids, pane_ids = {}, {}
  local initial_pane, pane_count = nil, 0
  for _, tab in ipairs(workspace.tabs) do
    if not exact_keys(tab, { active_pane_id = true, id = true, pane_count = true, root = true })
      or not valid_integer(tab.id, 1, 4096) or tab_ids[tab.id]
      or not valid_integer(tab.active_pane_id, 1, 4096) then return nil end
    tab_ids[tab.id] = true
    if tab.id == workspace.active_tab_id then initial_pane = tab.active_pane_id end
    local tab_pane_ids = {}
    local tab_panes = validate_node(tab.root, 0, tab_pane_ids)
    if not tab_panes or not tab_pane_ids[tab.active_pane_id]
      or (tab.pane_count ~= nil and tab.pane_count ~= tab_panes) then return nil end
    for pane_id in pairs(tab_pane_ids) do
      if pane_ids[pane_id] then return nil end
      pane_ids[pane_id] = true
    end
    pane_count = pane_count + tab_panes
  end
  if not initial_pane or pane_count > 64 then return nil end
  return pane_ids, initial_pane
end

local function text_bytes(text, maximum)
  if type(text) ~= "string" or #text > maximum or text:gsub("\n", ""):find("%c") then return nil end
  return #text
end

local function validate_history(entries, pane_ids)
  if not array(entries) or #entries < 1 or #entries > 64 then return nil end
  local seen, bytes = {}, 0
  for _, entry in ipairs(entries) do
    if not exact_keys(entry, { pane_id = true, scrollback = true, commands = true })
      or not pane_ids[entry.pane_id] or seen[entry.pane_id]
      or (entry.scrollback == nil and entry.commands == nil) then return nil end
    local size = entry.scrollback == nil and 0 or text_bytes(entry.scrollback, History.pane_bytes)
    if not size then return nil end
    if entry.commands ~= nil then
      if not array(entry.commands) or #entry.commands < 1 or #entry.commands > History.maximum_blocks then return nil end
      for _, command in ipairs(entry.commands) do
        if not exact_keys(command, { label = true, output = true, exit_status = true })
          or (command.exit_status ~= nil and not valid_integer(command.exit_status, -2147483648, 2147483647)) then return nil end
        local label, output = text_bytes(command.label, 512), text_bytes(command.output, 8192)
        if not label or not output then return nil end
        size = size + label + output + 32
      end
    end
    if size > History.pane_bytes then return nil end
    seen[entry.pane_id], bytes = true, bytes + size
  end
  return bytes
end

local function validate_snapshot(snapshot, schema_version)
  if not exact_keys(snapshot, { schema_version = true, windows = true, native_groups = schema_version >= 3 })
    or snapshot.schema_version ~= schema_version or not array(snapshot.windows) or #snapshot.windows < 1 or #snapshot.windows > 16 then
    return nil, "invalid-layout"
  end
  local window_ids, history_bytes = {}, 0
  for _, window in ipairs(snapshot.windows) do
    if type(window) ~= "table" then return nil, "invalid-layout" end
    local geometry = window.geometry
    local workspace = window.workspace
    local pane_ids = validate_workspace(workspace)
    local valid_window = schema_version == 1
      and exact_keys(window, { geometry = true, id = true, workspace = true }) and valid_integer(window.id, 1, 4096)
      or schema_version >= 2 and exact_keys(window, { geometry = true, workspace = true, history = schema_version == 4 })
    if not valid_window or (schema_version == 1 and window_ids[window.id]) or not exact_keys(geometry, { height = true, width = true, x = true, y = true })
      or not valid_integer(geometry.x, -32768, 32768) or not valid_integer(geometry.y, -32768, 32768)
      or not valid_integer(geometry.width, 320, 16384) or not valid_integer(geometry.height, 240, 16384)
      or not pane_ids then
      return nil, "invalid-layout"
    end
    if window.history ~= nil then
      local bytes = validate_history(window.history, pane_ids)
      if not bytes then return nil, "invalid-layout" end
      history_bytes = history_bytes + bytes
      if history_bytes > History.maximum_bytes then return nil, "invalid-layout" end
    end
    if schema_version == 1 then window_ids[window.id] = true end
  end
  local groups = snapshot.native_groups
  if groups ~= nil then
    if not array(groups) or #groups > 8 then return nil, "invalid-layout" end
    local assigned = {}
    for _, group in ipairs(groups) do
      if not exact_keys(group, { windows = true, selected = true }) or not array(group.windows)
        or #group.windows < 2 or #group.windows > #snapshot.windows then return nil, "invalid-layout" end
      if not valid_integer(group.selected, 1, #group.windows) then return nil, "invalid-layout" end
      for _, index in ipairs(group.windows) do
        if not valid_integer(index, 1, #snapshot.windows) or assigned[index]
          or #snapshot.windows[index].workspace.tabs ~= 1 then return nil, "invalid-layout" end
        assigned[index] = true
      end
    end
  end
  return true
end

-- The pane IDs of a tab tree, or nil when it is not one.
Store.validate_workspace = validate_workspace

function Store.validate(snapshot)
  local version = type(snapshot) == "table" and snapshot.schema_version
  if version ~= Store.schema_version and version ~= Store.history_schema_version then return nil, "invalid-layout" end
  return validate_snapshot(snapshot, version)
end

function Store.migrate(snapshot)
  if type(snapshot) ~= "table" or type(snapshot.schema_version) ~= "number" or snapshot.schema_version % 1 ~= 0 then
    return nil, "invalid-layout"
  end
  if snapshot.schema_version == Store.schema_version or snapshot.schema_version == Store.history_schema_version then
    if not Store.validate(snapshot) then return nil, "invalid-layout" end
    return snapshot, false
  end
  if snapshot.schema_version ~= 1 and snapshot.schema_version ~= 2 then return nil, "unsupported-layout-version" end
  if not validate_snapshot(snapshot, snapshot.schema_version) then return nil, "invalid-layout" end
  local windows = {}
  for index, window in ipairs(snapshot.windows) do
    -- v1 controller IDs are process-local and were never consumed by restore.
    -- v2 keeps only the ordered geometry/topology contract.
    windows[index] = { geometry = window.geometry, workspace = window.workspace }
  end
  local migrated = { schema_version = Store.schema_version, windows = windows }
  assert(validate_snapshot(migrated, Store.schema_version))
  return migrated, true
end

function Store.path(environment)
  environment = environment or os.getenv
  local home = environment("HOME") or "."
  return home .. "/Library/Application Support/io.github.gongahkia.kiwi/workspace-v2.json"
end

function Store.legacy_path(environment)
  environment = environment or os.getenv
  local home = environment("HOME") or "."
  return home .. "/Library/Application Support/io.github.gongahkia.kiwi/workspace-v1.json"
end

function Store.named_path(name, environment)
  assert(type(name) == "string" and #name <= 64 and name:match("^[A-Za-z0-9][A-Za-z0-9_-]*$"), "invalid workspace name")
  local directory = assert(Store.path(environment):match("^(.+)/[^/]+$"))
  return directory .. "/workspaces/" .. name .. ".json"
end

function Store.encode(snapshot)
  assert(Store.validate(snapshot))
  return Json.encode(snapshot)
end

local function make_directories(path)
  local directory = path:match("^(.+)/[^/]+$")
  if directory == nil or directory == "" then return true end
  local current = directory:sub(1, 1) == "/" and "/" or ""
  for component in directory:gmatch("[^/]+") do
    current = current == "/" and current .. component or current == "" and component or current .. "/" .. component
    if ffi.C.mkdir(current, 448) ~= 0 and ffi.errno() ~= 17 then return nil, "could not create layout directory" end
  end
  return true
end

function Store.load(path)
  assert(type(path) == "string" and #path > 0, "layout path must be a non-empty string")
  local file = io.open(path, "rb")
  if file == nil then return nil, ffi.errno() == 2 and "missing" or "unavailable" end
  local text = file:read(maximum_snapshot_bytes + 1)
  file:close()
  if text == nil or #text > maximum_snapshot_bytes then return nil, "invalid-layout" end
  local decoded, decoded_or_error = pcall(Json.decode, text)
  if not decoded then return nil, "invalid-layout" end
  if #text > Store.maximum_bytes and (type(decoded_or_error) ~= "table"
    or decoded_or_error.schema_version ~= Store.history_schema_version) then return nil, "invalid-layout" end
  local migrated, migration_or_reason = Store.migrate(decoded_or_error)
  if migrated == nil then return nil, migration_or_reason end
  return migrated, nil, migration_or_reason
end

local function validate_launch(entry, allowed)
  if not exact_keys(entry, allowed) then return nil, "invalid launch entry" end
  if entry.profile ~= nil and (not Launch.valid_profile_name(entry.profile) or entry.command ~= nil) then
    return nil, "a profile launch needs a valid profile name and no explicit command"
  end
  return Launch.validate(entry)
end

local function validate_split_template(template)
  if not exact_keys(template, { version = true, workspace = true, panes = true }) or not array(template.panes) then
    return nil, "invalid workspace template"
  end
  local expected, initial = validate_workspace(template.workspace)
  if not expected then return nil, "invalid workspace template layout" end
  local launches = {}
  for _, pane in ipairs(template.panes) do
    local valid, reason = validate_launch(pane, { id = true, directory = true, command = true, profile = true })
    if not valid then return nil, reason end
    if not expected[pane.id] or launches[pane.id] then return nil, "invalid workspace template pane ID" end
    launches[pane.id] = pane
  end
  for id in pairs(expected) do
    if not launches[id] then return nil, "workspace template is missing a pane launch" end
  end
  return { version = 2, workspace = template.workspace, launches = launches, initial_pane = initial }
end

function Store.encode_template(workspace, panes)
  local template = { version = 2, workspace = workspace, panes = panes }
  local valid, reason = validate_split_template(template)
  if not valid then return nil, reason end
  local text = Json.encode(template) .. "\n"
  if #text > Store.maximum_bytes then return nil, "workspace template exceeds 64 KiB" end
  return text
end

function Store.load_template(path)
  local file, reason = io.open(path, "rb")
  if not file then return nil, reason end
  local text = file:read(Store.maximum_bytes + 1)
  file:close()
  if not text or #text > Store.maximum_bytes then return nil, "workspace template exceeds 64 KiB" end
  local ok, template = pcall(Json.decode, text, true)
  if not ok then return nil, "invalid workspace template JSON" end
  if type(template) == "table" and template.version == 2 then return validate_split_template(template) end
  if not exact_keys(template, { version = true, tabs = true }) or template.version ~= 1
    or not array(template.tabs) or #template.tabs < 1 or #template.tabs > 16 then
    return nil, "expected a version 2 workspace template or a version 1 template with 1 to 16 tabs"
  end
  for index, tab in ipairs(template.tabs) do
    local valid, problem = validate_launch(tab, { directory = true, command = true, profile = true })
    if not valid then return nil, problem .. " for workspace tab " .. index end
  end
  return template.tabs
end

-- Written exclusively, fsynced and private (0600) before the rename, so a crash
-- cannot leave a partial file behind.
function Store.replace_file(path, contents)
  local directories, directory_reason = make_directories(path)
  if not directories then return nil, directory_reason end
  local temporary = path .. ".tmp-" .. tostring(ffi.C.getpid())
  os.remove(temporary) -- a crashed process with this PID may have left one
  local written, reason = Filesystem.write_new_file(temporary, contents)
  if not written then return nil, reason end
  if os.rename(temporary, path) then return true end
  os.remove(temporary)
  return nil, "could not replace layout"
end

function Store.write(path, snapshot)
  assert(type(path) == "string" and #path > 0, "layout path must be a non-empty string")
  if not Store.validate(snapshot) then return nil, "invalid-layout" end
  if snapshot.schema_version == Store.history_schema_version or path:sub(1, 1) == "/" then return Store.replace_file(path, Store.encode(snapshot)) end
  local directories, directory_reason = make_directories(path)
  if not directories then return nil, directory_reason end
  local temporary = path .. ".tmp-" .. tostring(ffi.C.getpid())
  -- A process that crashed with this PID may have left its temporary file.
  os.remove(temporary)
  local file = io.open(temporary, "wb")
  if file == nil then return nil, "could not create temporary layout" end
  local written = file:write(Store.encode(snapshot))
  local closed = file:close()
  if not written or not closed then
    os.remove(temporary)
    return nil, "could not write layout"
  end
  if not os.rename(temporary, path) then
    os.remove(temporary)
    return nil, "could not replace layout"
  end
  return true
end

return Store
