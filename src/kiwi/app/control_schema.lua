-- The control API's single description. Requests are validated against it,
-- `describe` reports it as JSON Schema, the CLI lists it, and the in-app Lua
-- API (`kiwi.<action>`), the MCP server and docs/CONTROL_API.md are generated
-- from it, so they cannot drift. Actions for single features, with the code that
-- carries them out, are in kiwi.app.control_features.
local Schema = {}

Schema.version = 1
Schema.maximum_wait_seconds = 60
Schema.maximum_event_kinds = 32

-- What an action may do. `kiwi --control-access` grants all of them, or some.
Schema.permissions = {
  { name = "state", description = "Read windows, tabs, titles, folders, settings and events." },
  { name = "content", description = "Read screens, history, commands, notes and what waits for the user." },
  { name = "control", description = "Open, close, arrange and show things, and send notifications." },
  { name = "input", description = "Type into a shell, answer a program, or start commands." },
  { name = "settings", description = "Change the configuration file." },
}
-- Every error has one of these beside its message; the message may change, the code does not.
Schema.errors = {
  { name = "invalid-request", description = "The request does not match the schema." },
  { name = "unknown-action", description = "There is no such action." },
  { name = "unsupported-version", description = "The protocol version is another." },
  { name = "not-found", description = "The window, tab, pane, setting or other thing does not exist." },
  { name = "denied", description = "This Kiwi was started without the permission." },
  { name = "unavailable", description = "This build, window or configuration cannot do it." },
  { name = "refused", description = "It exists, but could not be done now." },
  { name = "timeout", description = "`wait` ended without what it waited for." },
  { name = "too-large", description = "The reply would be over the size limit." },
  { name = "busy", description = "Too many clients are waiting." },
  { name = "internal", description = "Kiwi failed; its error output says more." },
}

local function field(name, spec)
  spec.name = name
  return spec
end

local cwd = field("cwd", { type = "string", max_length = 2048, absolute_path = true,
  description = "Absolute working directory for the new shell." })
local profile = field("profile", { type = "string", max_length = 64, pattern = "^[A-Za-z0-9][A-Za-z0-9._-]*$",
  description = "Name of a configured launch profile." })
local function window_id(required, description)
  return field("window_id", { type = "integer", minimum = 0, required = required,
    description = description or "Window ID from `list`." })
end
local function pane_id(description)
  return field("pane_id", { type = "integer", minimum = 0, required = true,
    description = description or "Pane ID from `list`. IDs are stable while the pane exists, even across windows." })
end
local function direction(description)
  return field("direction", { type = "string", enum = { "left", "right", "up", "down" }, required = true,
    description = description })
end
local function tab_id(name, required, description)
  return field(name, { type = "integer", minimum = 0, required = required, description = description })
end

Schema.actions = {
  { name = "describe", permission = "state", summary = "Describe this API: every action and event, or one of them as JSON Schema.",
    params = {
      field("name", { type = "string", max_length = 64, description = "An action or event name. Omit to list everything." }),
    },
    result = "Without name: `version`, `actions` (name, permission and summary), `events` (name and summary), `permissions` and `errors` (the codes). With name: `kind` (action or event), `name`, `summary` and its JSON Schema (`params` and `result` for actions, `payload` for events)." },
  { name = "list", permission = "state", summary = "List windows, their tabs and each tab's panes.",
    params = {
      window_id(false, "Only this window."),
      field("profile", { type = "string", max_length = 64, pattern = profile.pattern, description = "Only panes launched from this profile." }),
    },
    result = "`windows`: each with `id`, `tabs` and, for AppKit tab groups, `native_tab`. Each tab has `id`, `active`, `zoomed` and `panes`; each pane has `id`, `active`, `pid`, `title`, `cwd`, `profile`, and, when its program reports them, `progress` (OSC 9;4: `state` and `progress`) and `status` (its most important OSC 7501 record, as in `program-status`). `metadata_omitted` is true when titles and directories were dropped to fit the reply." },
  { name = "profiles", permission = "state", summary = "List the configured launch profiles.",
    params = { window_id(false, "Read profiles from this window's configuration.") },
    result = "`profiles` (name, label, directory, theme) and the `window_id` they came from." },
  { name = "events", permission = "state", summary = "Read events after a cursor, optionally waiting for the next one.",
    params = {
      field("after", { type = "integer", minimum = 0, description = "Return events after this sequence number. Omit to get the current cursor only." }),
      field("wait", { type = "number", minimum = 0, maximum = Schema.maximum_wait_seconds,
        description = "Seconds to wait for a matching event when none is ready. Needs `after`. The reply comes as soon as one arrives." }),
      field("kinds", { type = "array", items = "string", max_items = Schema.maximum_event_kinds,
        description = "Only return these event kinds. The cursor still advances past other events." }),
    },
    result = "`cursor` (pass it as `after` next time), `events` (oldest first) and `missed` (events lost because more than 1024 arrived since `after`)." },
  { name = "new-window", permission = "control", summary = "Open a window.",
    params = { cwd, profile },
    result = "`window_id`." },
  { name = "new-tab", permission = "control", summary = "Open a tab in a window.",
    params = { window_id(true), cwd, profile },
    result = "`tab_id` and `pane_id`, or `window_id` when the tab is a native AppKit tab window." },
  { name = "focus", permission = "control", summary = "Focus a pane and raise its window.",
    params = { pane_id() }, result = "`pane_id`." },
  { name = "rename", permission = "control", summary = "Set a pane's title for this session. An empty title restores the program's title.",
    params = { pane_id(), field("title", { type = "string", max_length = 160, no_control = true, required = true, description = "The new title." }) },
    result = "`pane_id`." },
  { name = "split", permission = "control", summary = "Split a pane, starting a new shell beside or below it.",
    params = { pane_id(), field("direction", { type = "string", enum = { "right", "down" }, required = true, description = "Where the new pane goes." }), cwd, profile },
    result = "`pane_id` of the new pane." },
  { name = "close", permission = "control", destroys = true, summary = "Close a pane.",
    params = { pane_id() }, result = "`pane_id`." },
  { name = "zoom-pane", permission = "control", summary = "Zoom a pane to fill its tab, or restore the split layout. Focuses the pane.",
    params = { pane_id(),
      field("zoomed", { type = "boolean", description = "True to zoom, false to restore. Omit to toggle." }) },
    result = "`pane_id` and `zoomed`, the tab's zoom state afterwards. A tab with one pane never zooms." },
  { name = "focus-direction", permission = "control", summary = "Focus the nearest pane in a direction from a pane.",
    params = { pane_id("The pane to start from."), direction("Which way to look.") },
    result = "`pane_id` of the pane focused afterwards and `moved`, false when no pane lies that way." },
  { name = "swap-pane", permission = "control", summary = "Swap a pane with the nearest pane in a direction. Focuses the pane.",
    params = { pane_id(), direction("Which neighbor to swap with.") },
    result = "`pane_id` and `swapped`, false when no pane lies that way or the tab is zoomed." },
  { name = "resize-pane", permission = "control", summary = "Move the divider nearest a pane, in cells. Focuses the pane.",
    params = { pane_id(), direction("Which way to move the divider."),
      field("cells", { type = "integer", minimum = 1, maximum = 1000, description = "How far, in cells (default 2)." }) },
    result = "`pane_id` and `resized`, false when no divider lies that way or the tab is zoomed." },
  { name = "send-text", permission = "input", summary = "Type text into a pane. To run a command use run-command, for keys send-keys.", destroys = true,
    params = { pane_id(),
      field("text", { type = "string", min_length = 1, max_length = 24576, required = true, error = "text must be 1 to 24576 bytes; for Return or Ctrl-C alone use send-keys",
        description = "UTF-8 text." }),
      field("enter", { type = "boolean", description = "True to press Return after it." }),
      field("paste", { type = "boolean", error = "paste must be a boolean",
        description = "As a paste, in which a Return only starts a new line, when the program asks for it (default true). False sends the bytes as typed." }) },
    result = "`pane_id` and the number of `bytes` queued." },
  { name = "get-text", permission = "content", summary = "Read a pane's text. Line 0 is the top of the screen; negative lines are scrollback.",
    params = { pane_id(),
      field("start_line", { type = "integer", minimum = -1000000, maximum = 1000000, error = "line numbers must be integers within one million of the screen",
        description = "First line (default 0)." }),
      field("end_line", { type = "integer", minimum = -1000000, maximum = 1000000, error = "line numbers must be integers within one million of the screen",
        description = "Last line, inclusive (default: the bottom of the screen)." }) },
    result = "`pane_id`, `text`, `screen` (primary or alternate) and the line range read. At most 128 KiB." },
  { name = "user-vars", permission = "state", summary = "Read a pane's user variables, set by programs with OSC 1337 SetUserVar.",
    params = { pane_id() }, result = "`pane_id` and `vars`, an object of names to values." },
  { name = "program-status", permission = "state", summary = "Read the work a pane's programs report with OSC 7501.",
    params = { pane_id() },
    result = "`pane_id` and `records`, root first. Each has `state` (idle, working, done, blocked or error), and when reported `id`, `kind` (permission, question or auth, for blocked), `progress` (0 to 100), `app`, `title` and `message`. `seen` is true once a done or error record has been in front of the user." },
  { name = "focus-tab", permission = "control", summary = "Select a tab.",
    params = { window_id(true), tab_id("tab_id", true, "Tab ID from `list`.") }, result = "`window_id` and `tab_id`." },
  { name = "close-tab", permission = "control", destroys = true, summary = "Close a tab and all its panes.",
    params = { window_id(true), tab_id("tab_id", true, "Tab ID from `list`.") }, result = "`window_id` and `tab_id`." },
  { name = "move-tab", permission = "control", summary = "Move a tab within a window or to another window.",
    params = { window_id(true), tab_id("tab_id", true, "The tab to move."),
      field("target_window_id", { type = "integer", minimum = 0, required = true, description = "The window to move it to." }),
      tab_id("target_tab_id", false, "Place it next to this tab in the target window. Omit to place it last."),
      field("before", { type = "boolean", description = "Place it before `target_tab_id` rather than after. Needs `target_tab_id`." }) },
    result = "`window_id` and `tab_id` where the tab ended up." },
  { name = "close-window", permission = "control", destroys = true, summary = "Close a window.",
    params = { window_id(true) }, result = "`window_id`." },
  { name = "undo-close", permission = "control", summary = "Bring back the pane or tab most recently closed in a window by a key, menu or tab button, while `undo-close-seconds` has not passed. Panes closed through this API are not kept.",
    params = { window_id(true) }, result = "`window_id`, `tab_id` and `pane_id` of the restored pane; only the new `window_id` for an AppKit tab." },
}

local function event(name, summary, fields)
  return { name = name, summary = summary, fields = fields or {} }
end
local window_field = { name = "window_id", type = "integer", description = "The window." }
local tab_field = { name = "tab_id", type = "integer", description = "The tab." }
local pane_field = { name = "pane_id", type = "integer", description = "The pane." }

Schema.events = {
  event("window-opened", "A window opened.", { window_field }),
  event("window-closed", "A window closed.", { window_field }),
  event("window-focused", "A window gained keyboard focus.", { window_field }),
  event("window-blurred", "A window lost keyboard focus.", { window_field }),
  event("tab-opened", "A tab opened.", { window_field, tab_field, pane_field }),
  event("tab-closed", "A tab closed.", { window_field, tab_field, pane_field }),
  event("tab-activated", "A tab became the selected tab of its window.", { window_field, tab_field, pane_field }),
  event("pane-opened", "A pane opened in a new tab or split.", { window_field, tab_field, pane_field }),
  event("pane-moved", "A live pane moved to another tab or window.", { window_field, tab_field, pane_field,
    { name = "from_window_id", type = "integer", description = "The window it left." },
    { name = "from_tab_id", type = "integer", description = "The tab it left." } }),
  event("pane-focused", "A pane became the active pane of its window.", { window_field, tab_field, pane_field }),
  event("pane-closed", "A pane closed.", { window_field, pane_field }),
  event("process-exited", "A pane's program exited. The pane may stay open.", { window_field, pane_field,
    { name = "exit_status", type = "integer", optional = true, description = "Exit status, absent when the program was killed by a signal." } }),
  event("title-changed", "A program set the pane's title (OSC 0 or 2).", { window_field, pane_field,
    { name = "title", type = "string", description = "The new title, at most 256 bytes." } }),
  event("cwd-changed", "The pane's working directory changed (OSC 7).", { window_field, pane_field,
    { name = "cwd", type = "string", optional = true, description = "The directory path. Absent when it was cleared." },
    { name = "host", type = "string", optional = true, description = "The host the shell reported, when not local." } }),
  event("bell", "A program rang the bell. Bursts within 250 ms report once.", { window_field, pane_field }),
  event("user-var-changed", "A program set a user variable with OSC 1337 SetUserVar.", { window_field, pane_field,
    { name = "name", type = "string", description = "Variable name." },
    { name = "value", type = "string", description = "New value, at most 1024 bytes." } }),
  event("progress-changed", "A program reported progress with OSC 9;4, or it ended.", { window_field, pane_field,
    { name = "state", type = "string", description = "normal, error, indeterminate or paused; none once cleared or the program exited." },
    { name = "progress", type = "integer", optional = true, description = "Percent done, 0 to 100, when reported." } }),
  event("program-status-changed", "The work a pane's programs report with OSC 7501 changed. Fields describe its most important record: blocked first, then error, working, done and idle.", { window_field, pane_field,
    { name = "state", type = "string", description = "idle, working, done, blocked or error; none once no records are left." },
    { name = "id", type = "string", optional = true, description = "The record's id; absent for the root record." },
    { name = "blocked_kind", type = "string", optional = true, description = "For blocked: permission, question or auth." },
    { name = "progress", type = "integer", optional = true, description = "Percent done, 0 to 100." },
    { name = "app", type = "string", optional = true, description = "The reporting program's name, its own or its nearest ancestor record's." },
    { name = "title", type = "string", optional = true, description = "The record's label, at most 192 bytes." },
    { name = "message", type = "string", optional = true, description = "Why, at most 2048 bytes. Untrusted text from the program." },
    { name = "seen", type = "boolean", optional = true, description = "True once a done or error record has been in front of the user." } }),
  event("command-started", "Shell integration reported that a command started (OSC 133 C).", { window_field, pane_field }),
  event("command-finished", "Shell integration reported that a command finished (OSC 133 D).", { window_field, pane_field,
    { name = "exit_status", type = "integer", optional = true, description = "The command's exit status, when the shell reported one." } }),
}

require("kiwi.app.control_features").add(Schema, { field = field, pane_id = pane_id, window_id = window_id,
  window_field = window_field, tab_field = tab_field, pane_field = pane_field })

Schema.by_name, Schema.events_by_name = {}, {}
for _, action in ipairs(Schema.actions) do
  action.by_name = {}
  for _, param in ipairs(action.params) do action.by_name[param.name] = param end
  Schema.by_name[action.name] = action
end
for _, spec in ipairs(Schema.events) do Schema.events_by_name[spec.name] = spec end

local function is_integer(value)
  return type(value) == "number" and value == value and value % 1 == 0 and math.abs(value) <= 9007199254740991
end

local function check(param, value)
  local kind = param.type
  local problem
  if kind == "integer" then
    if not is_integer(value) then problem = "must be an integer" end
  elseif kind == "number" then
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then problem = "must be a number" end
  elseif kind == "boolean" then
    if type(value) ~= "boolean" then problem = "must be a boolean" end
  elseif kind == "string" then
    if type(value) ~= "string" then problem = "must be a string"
    elseif param.min_length and #value < param.min_length then problem = "must have at least " .. param.min_length .. " bytes"
    elseif param.max_length and #value > param.max_length then problem = "must have at most " .. param.max_length .. " bytes"
    elseif value:find("%z") then problem = "must not contain NUL"
    elseif param.no_control and value:find("%c") then problem = "must not contain control characters"
    elseif param.absolute_path and (value:sub(1, 1) ~= "/" or value:find("%c")) then problem = "must be an absolute path"
    -- Patterns are written so they read the same as a Lua pattern and as
    -- a JSON Schema regular expression; test_control_api checks both uses.
    elseif param.pattern and not value:match(param.pattern) then problem = "has an invalid format"
    elseif param.enum then
      local found = false
      for _, option in ipairs(param.enum) do found = found or option == value end
      if not found then problem = "must be one of " .. table.concat(param.enum, ", ") end
    end
  elseif kind == "array" then
    if type(value) ~= "table" then problem = "must be an array"
    else
      local count = 0
      for key in pairs(value) do
        count = count + 1
        if not is_integer(key) or key < 1 then problem = "must be an array" end
      end
      if not problem and count ~= #value then problem = "must be an array" end
      if not problem and param.max_items and #value > param.max_items then problem = "must have at most " .. param.max_items .. " items" end
      for _, item in ipairs(value) do
        if not problem and type(item) ~= param.items then problem = "must contain only " .. param.items .. "s" end
      end
    end
  end
  if not problem and param.minimum and value < param.minimum then problem = "must be at least " .. param.minimum end
  if not problem and param.maximum and value > param.maximum then problem = "must be at most " .. param.maximum end
  if problem then return nil, param.error or (param.name .. " " .. problem) end
  return true
end

-- Returns the action's description, or nil and a reason the request is invalid.
function Schema.validate(request)
  if type(request) ~= "table" or request.version ~= Schema.version then return nil, "unsupported control protocol version", "unsupported-version" end
  local action = type(request.action) == "string" and Schema.by_name[request.action]
  if not action then return nil, "unknown control action", "unknown-action" end
  for key in pairs(request) do
    if key ~= "version" and key ~= "action" and not action.by_name[key] then
      return nil, "unknown field for " .. action.name .. ": " .. tostring(key), "invalid-request"
    end
  end
  for _, param in ipairs(action.params) do
    local value = request[param.name]
    if value == nil then
      if param.required then return nil, param.name .. " is required", "invalid-request" end
    else
      local ok, reason = check(param, value)
      if not ok then return nil, reason, "invalid-request" end
    end
  end
  return action
end

-- The code for a reason whose place gave none.
function Schema.code(reason)
  reason = tostring(reason)
  if reason:find("^unknown ") then return "not-found" end
  if reason:find("^invalid ") or reason:find(" must be ", 1, true) or reason:find(" needs ", 1, true) then return "invalid-request" end
  if reason:find("unavailable", 1, true) or reason:find("^this window cannot") or reason:find("does not use AppKit tabs", 1, true) then return "unavailable" end
  return "refused"
end

-- The permissions a valid request needs: its action's, and one more for some values.
function Schema.needs(action, request)
  local also = action.also and action.also(request)
  return action.permission, also ~= action.permission and also or nil
end

-- "full", "read-only" or a comma-separated list, as a set. Nil and why not.
function Schema.access(text)
  local granted = {}
  for _, permission in ipairs(Schema.permissions) do granted[permission.name] = text == "full" or text == "read-only" and (permission.name == "state" or permission.name == "content") or false end
  if text == "full" or text == "read-only" then return granted end
  for name in (text .. ","):gmatch("([^,]*),") do
    if granted[name] == nil then return nil, "control access is full, read-only, or a list of state, content, control, input and settings" end
    granted[name] = true
  end
  return granted
end

local function json_schema_type(param)
  local schema = { type = param.type, description = param.description }
  if param.type == "array" then
    schema.items = { type = param.items }
    schema.maxItems = param.max_items
  end
  schema.minimum, schema.maximum = param.minimum, param.maximum
  schema.minLength, schema.maxLength = param.min_length, param.max_length
  schema.enum, schema.pattern = param.enum, param.pattern
  if param.absolute_path then schema.pattern = "^/" end
  return schema
end

-- A JSON Schema (draft 2020-12) object for an action's parameters.
function Schema.params_schema(action, array)
  local properties, required = {}, array({})
  for _, param in ipairs(action.params) do
    properties[param.name] = json_schema_type(param)
    if param.required then required[#required + 1] = param.name end
  end
  return { ["$schema"] = "https://json-schema.org/draft/2020-12/schema", type = "object",
    properties = properties, required = required, additionalProperties = false }
end

function Schema.event_schema(spec, array)
  local properties = {
    sequence = { type = "integer", description = "Position in the event stream; pass the last one as `after`." },
    kind = { type = "string", enum = array({ spec.name }) },
  }
  local required = array({ "sequence", "kind" })
  for _, item in ipairs(spec.fields) do
    properties[item.name] = { type = item.type, description = item.description, items = item.items and { type = item.items } or nil }
    if not item.optional then required[#required + 1] = item.name end
  end
  return { ["$schema"] = "https://json-schema.org/draft/2020-12/schema", type = "object",
    properties = properties, required = required }
end

-- The `describe` action's result. `array` marks lists for the JSON encoder.
function Schema.describe(name, array)
  array = array or function(value) return value end
  if name == nil then
    local actions, events = array({}), array({})
    for _, action in ipairs(Schema.actions) do actions[#actions + 1] = { name = action.name, permission = action.permission, summary = action.summary } end
    for _, spec in ipairs(Schema.events) do events[#events + 1] = { name = spec.name, summary = spec.summary } end
    return { version = Schema.version, actions = actions, events = events, permissions = array(Schema.permissions), errors = array(Schema.errors) }
  end
  local action = Schema.by_name[name]
  if action then
    return { kind = "action", name = name, permission = action.permission, summary = action.summary, params = Schema.params_schema(action, array),
      result = { type = "object", description = action.result } }
  end
  local spec = Schema.events_by_name[name]
  if spec then return { kind = "event", name = name, summary = spec.summary, payload = Schema.event_schema(spec, array) } end
  return nil, "no action or event named " .. name, "not-found"
end

local replacement = "\239\191\189"

-- Valid UTF-8 of at most `maximum` bytes, cut at a character boundary.
-- Invalid bytes become U+FFFD so every event encodes as valid JSON.
function Schema.clean_text(value, maximum)
  if type(value) ~= "string" then return nil end
  local output, size, index, length = {}, 0, 1, #value
  while index <= length do
    local byte = value:byte(index)
    local width = byte < 0x80 and 1 or (byte >= 0xc2 and byte <= 0xdf) and 2 or (byte >= 0xe0 and byte <= 0xef) and 3
      or (byte >= 0xf0 and byte <= 0xf4) and 4 or 0
    local valid = width > 0 and index + width - 1 <= length
    if valid and width > 1 then
      for offset = 1, width - 1 do
        local next_byte = value:byte(index + offset)
        if next_byte < 0x80 or next_byte > 0xbf then valid = false end
      end
      local second = value:byte(index + 1)
      if valid and ((byte == 0xe0 and second < 0xa0) or (byte == 0xed and second > 0x9f)
        or (byte == 0xf0 and second < 0x90) or (byte == 0xf4 and second > 0x8f)) then valid = false end
    end
    local piece = valid and value:sub(index, index + width - 1) or replacement
    if size + #piece > maximum then break end
    output[#output + 1], size = piece, size + #piece
    index = index + (valid and width or 1)
  end
  return table.concat(output)
end

return Schema
