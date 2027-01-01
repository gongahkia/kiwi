-- Command views: a completed command's output as rows with keys that act on them. Everything
-- here is pure over the terminal state it is given; the controller sends the bytes it returns.
local Clipboard = require("kiwi.input.clipboard")
local CommandLine = require("kiwi.app.command_line")
local Items = require("kiwi.app.output_items")
local PromptClick = require("kiwi.input.prompt_click")
local State = require("kiwi.terminal.state")

local CommandView = {
  input_limit = 256 * 1024, maximum_rows = 2048, row_bytes = 512, command_bytes = 3072,
  maximum_views = 32, maximum_keys = 16, label_columns = 96, quote = CommandLine.quote,
}
local quote = CommandLine.quote

local actions = { copy = true, insert = true, ["open-file"] = true, ["open-url"] = true }

local function plain_text(value, maximum)
  return type(value) == "string" and value ~= "" and #value <= maximum and not value:find("%c") and not value:find("\194[\128-\159]")
    and Clipboard.valid_utf8(value)
end

local function list(value) return type(value) == "table" and value or { value } end

local function check_key(key)
  if type(key) ~= "table" then error("each key needs a table") end
  if type(key.key) ~= "string" or not (key.key == "enter" or key.key:match("^[a-z0-9]$")) then error("keys are one of a-z, 0-9 or enter") end
  if not plain_text(key.title, 32) then error("key " .. key.key .. " needs a title of at most 32 bytes") end
  local kinds = (key.command ~= nil and 1 or 0) + (key.run ~= nil and 1 or 0) + (key.action ~= nil and 1 or 0)
  if kinds ~= 1 then error("key " .. key.key .. " needs one of command, run or action") end
  if key.command ~= nil and not plain_text(key.command, 512) then error("key " .. key.key .. ": command must be one line of at most 512 bytes") end
  if key.run ~= nil and type(key.run) ~= "function" then error("key " .. key.key .. ": run must be a function") end
  if key.action ~= nil and not actions[key.action] then error("key " .. key.key .. ": action is copy, insert, open-file or open-url") end
  if key.when ~= nil and type(key.when) ~= "string" then error("key " .. key.key .. ": when names a field") end
  return { key = key.key, title = key.title, command = key.command, run = key.run, action = key.action, when = key.when,
    confirm = key.confirm and true or nil, refresh = key.refresh and true or nil }
end

-- Checks a view and returns Kiwi's own copy of it. Errors are messages for the person who wrote it.
function CommandView.validate(name, spec, script)
  if type(name) ~= "string" or #name > 64 or not name:match("^[A-Za-z_][A-Za-z0-9_-]*$") then
    error("view names use letters, digits, _ and -, at most 64 bytes")
  end
  if type(spec) ~= "table" then error("kiwi.view needs a table") end
  local view = { name = name, title = spec.title or name, match = {}, keys = {}, script = script, after = spec.after, item = spec.item,
    parse = spec.parse, table = spec.table, fields = {} }
  if not plain_text(view.title, 64) then error("title must be text of at most 64 bytes") end
  for _, pattern in ipairs(list(spec.match)) do
    if not plain_text(pattern, 128) or not pattern:find("%S") then error("match must be a command such as \"docker ps\"") end
    view.match[#view.match + 1] = pattern
  end
  if #view.match == 0 or #view.match > 32 then error("match must be a command such as \"docker ps\", or a list of up to 32") end
  if (view.parse ~= nil) == (view.table ~= nil) then error("a view needs either parse or table") end
  if view.parse ~= nil and type(view.parse) ~= "function" then error("parse must be a function") end
  if view.table ~= nil and view.table ~= true then
    if type(view.table) ~= "table" or #view.table < 2 or #view.table > 32 then error("table is true or a list of header words") end
    local headers = {}
    for index, header in ipairs(view.table) do
      if not plain_text(header, 64) then error("table is true or a list of header words") end
      headers[index] = header
    end
    view.table = headers
  end
  if view.item ~= nil and type(view.item) ~= "string" then error("item names a field") end
  if view.after ~= nil and not plain_text(view.after, 512) and not (type(view.after) == "function" and not script) then
    error("after must be one line of at most 512 bytes")
  end
  if spec.fields ~= nil then
    if type(spec.fields) ~= "table" then error("fields maps a name to header names") end
    for field, from in pairs(spec.fields) do
      if type(field) ~= "string" then error("fields maps a name to header names") end
      view.fields[field] = {}
      for _, source in ipairs(list(from)) do
        if type(source) ~= "string" then error("fields maps a name to header names") end
        table.insert(view.fields[field], source)
      end
    end
  end
  local keys = spec.keys or {}
  if type(keys) ~= "table" then error("keys must be a table") end
  if keys[1] ~= nil then for _, key in ipairs(keys) do view.keys[#view.keys + 1] = check_key(key) end
  else
    for name_of_key, key in pairs(keys) do
      if type(key) ~= "table" then error("each key needs a table") end
      local named = { key = name_of_key }
      for field, value in pairs(key) do if field ~= "key" then named[field] = value end end
      view.keys[#view.keys + 1] = check_key(named)
    end
    table.sort(view.keys, function(a, b) return a.key < b.key end)
  end
  if #view.keys > (script and CommandView.maximum_keys or 64) then error("at most " .. CommandView.maximum_keys .. " keys") end
  for _, key in ipairs(view.keys) do if key.refresh and not view.after then error("key " .. key.key .. ": refresh needs the view's after") end end
  return view
end

for index, key in ipairs(Items.keys) do Items.keys[index] = check_key(key) end
local builtins
function CommandView.builtins()
  if not builtins then
    builtins = {}
    for _, module in ipairs({ "kiwi.app.git_views", "kiwi.app.cli_views" }) do
      for _, spec in ipairs(require(module).views) do
        local view = CommandView.validate(spec.name, spec)
        builtins[#builtins + 1] = view
      end
    end
  end
  return builtins
end

local function call(view, scripting, fn, ...)
  if view.script then
    if not scripting then return false, "hooks are not loaded" end
    return scripting:call_view(view, fn, ...)
  end
  return pcall(fn, ...)
end

-- Finds the view for a parsed command. `user` is in registration order and may replace a built-in by name.
function CommandView.select(user, command)
  local taken = {}
  for _, views in ipairs({ user or {}, CommandView.builtins() }) do
    for _, view in ipairs(views) do
      if not taken[view.name] and not view.disabled then
        taken[view.name] = view.script or nil
        for _, pattern in ipairs(view.match) do
          local info = CommandLine.match(command, pattern)
          if info then return view, info end
        end
      end
    end
  end
end

local function display(text)
  text = text:gsub("%c", " "):gsub("\194[\128-\159]", " "):gsub("\226\128[\170-\174]", ""):gsub("\226\129[\166-\169]", "")
  if #text > CommandView.row_bytes then
    local stop = CommandView.row_bytes
    while stop > 0 and (text:byte(stop + 1) or 0) >= 128 and text:byte(stop + 1) < 192 do stop = stop - 1 end
    text = text:sub(1, stop)
  end
  return text
end

CommandView.display = display

-- Fields that built commands rely on being what they say.
local shapes = { line = "^%d+$", pid = "^%d+$", port = "^%d+$", hash = "^%x+$" }

local function finish_part(data, view, locator, folder)
  for field, sources in pairs(view.fields or {}) do
    for _, source in ipairs(sources) do if data[field] == nil then data[field] = data[source] end end
  end
  for field, shape in pairs(shapes) do
    if data[field] ~= nil and not tostring(data[field]):match(shape) then data[field] = nil end
  end
  if data.item == nil then
    data.item = data[view.item or "path"]
    if data.item == nil and not view.item then data.item = data.url or data.hash or data.pid or data.port or data.name end
  end
  return Items.locate(data, locator, folder)
end

-- Runs a view over output. Returns rows, or nil and why.
function CommandView.build(view, text, info, scripting)
  local found, partial
  if view.table then
    found = Items.table(Items.lines(text), view.table ~= true and view.table or nil) or {}
  else
    local shown = info
    if view.script then
      shown = { label = info.label, exit_status = info.exit_status, directory = info.directory, args = { unpack(info.args) } }
    end
    local ok, value = call(view, scripting, view.parse, text, shown)
    if not ok then return nil, tostring(value) end
    found = value
  end
  if type(found) ~= "table" then return nil, "parse must return a list of rows" end
  local rows = {}
  for index, entry in ipairs(found) do
    if index > CommandView.maximum_rows then partial = true; break end
    if type(entry) ~= "table" or type(entry.text) ~= "string" then return nil, "row " .. index .. " needs a text" end
    if not Clipboard.valid_utf8(entry.text) then return nil, "row " .. index .. " is not UTF-8 text" end
    local parts = entry.parts or { entry }
    for _, part in ipairs(parts) do finish_part(part, view, info.locator, info.folder) end
    rows[index] = { text = display(entry.text), parts = parts, part = entry.part or 1 }
  end
  return rows, partial
end

local Model = {}
Model.__index = Model

function Model:data(index)
  local row = self.rows[index]
  return row and row.parts[row.part]
end

local function usable(key, data)
  if key.when and not data[key.when] then return false end
  if key.command then
    for field in key.command:gmatch("{([%w_]+)}") do if data[field] == nil then return false end end
  end
  return true
end

-- The keys that do something for a row, at most one per letter.
function Model:keys(index)
  local data, result, taken = self:data(index), {}, {}
  if not data then return result end
  for _, keys in ipairs({ self.view.keys, not self.view.own_keys and Items.keys or nil }) do
    for _, key in ipairs(keys) do
      if not taken[key.key] and usable(key, data) then taken[key.key] = key; result[#result + 1] = key end
    end
  end
  return result, taken
end

function Model:move_part(index, step)
  local row = self.rows[index]
  if not row or #row.parts < 2 then return false end
  row.part = (row.part - 1 + step) % #row.parts + 1
  return true
end

function Model:find(item)
  for index, row in ipairs(self.rows) do
    for _, part in ipairs(row.parts) do if part.item == item then return index end end
  end
end

local function one_line(text)
  if type(text) ~= "string" or text == "" then return nil, "Nothing to do for this row" end
  if #text > CommandView.command_bytes then return nil, "That command is too long" end
  if text:find("%c") or text:find("\194[\128-\159]") or not Clipboard.valid_utf8(text) then
    return nil, "That name has characters Kiwi will not type"
  end
  return text
end

-- Fills a template. Every value is quoted, and one that could be read as an option is refused.
local function render(template, data)
  local problem
  local text = template:gsub("(.?){([%w_]+)}", function(before, field)
    local words = {}
    if type(data[field]) == "table" and #data[field] == 0 then return "" end
    for _, value in ipairs(list(data[field])) do
      value = tostring(value)
      if before:match("^%s?$") and type(data[field]) ~= "table" and value:sub(1, 1) == "-" and not template:find(" -- ", 1, true) then
        problem = "That name starts with a dash and could be read as an option"
      end
      words[#words + 1] = quote(value)
    end
    return before .. table.concat(words, " ")
  end)
  if problem then return nil, problem end
  return text
end

-- The command a key would send, and whether it only goes to the prompt for review.
function CommandView.command(model, name, index, scripting)
  local data = model:data(index)
  local _, keys = model:keys(index)
  local key = keys and keys[name]
  if not key then return nil, "Nothing to do for this row" end
  if key.action then return nil, nil, key end
  local text, reason
  if key.literal then text = key.literal
  elseif key.run then
    local copy = {}
    for field, value in pairs(data) do if type(value) == "string" or type(value) == "number" then copy[field] = value end end
    local ok, value = call(model.source, scripting, key.run, copy)
    if not ok then return nil, tostring(value) end
    text, reason = one_line(value)
  else
    text, reason = render(key.command, data)
    if text then text, reason = one_line(text) end
  end
  if not text then return nil, reason end
  local info = model.info
  local first = text:match("^%S+")
  if info.program and not key.literal and (first == info.known_as or first == info.program) then text = info.prefix .. text:sub(#first + 1)
  elseif info.sudo and text:match("^kill ") then text = "sudo " .. text end
  local confirm = key.confirm or model.unsure or text:find("'\\", 1, true) ~= nil -- Nushell reads that quoting differently
  if key.refresh and not confirm then
    local after = type(model.view.after) == "function" and model.view.after(info) or model.view.after
    text, reason = one_line(text .. " && " .. after)
    if not text then return nil, reason end
  end
  return text, nil, key, confirm
end

function CommandView.newest(state)
  local regions = state.command_regions.regions
  for index = #regions, 1, -1 do
    if regions[index].scope == "primary" and regions[index].state == "completed" then return regions[index].id end
  end
end

local function prompt_text(state)
  local region = PromptClick.region(state)
  if not region then return nil end
  local place = region.command_start or region.input_start
  local row, column = state.primary.cursor.row, state.primary.cursor.column
  if place then
    row = nil
    for index = 0, state.rows - 1 do if state.primary.rows[index].line_id == place.line_id then row, column = index, place.column end end
  end
  if not row then return nil end
  local text = {}
  for index = 0, column - 1 do
    local cell = state.primary.rows[row].cells[index]
    if cell and not cell.continuation then text[#text + 1] = cell.glyph end
  end
  return table.concat(text)
end

-- True when something is typed at the prompt, so a command would join onto it.
function CommandView.typed(state)
  local region = PromptClick.region(state)
  local place = region and (region.command_start or region.input_start)
  if not place then return false end
  local cursor, rows = state.primary.cursor, state.primary.rows
  if rows[cursor.row].line_id ~= place.line_id or cursor.column ~= place.column then return true end
  local _, times = PromptClick.bytes(state, cursor.row, state.columns - 1)
  return times ~= nil
end

local function directory_path(directory) return directory and (directory.host or "") .. ":" .. directory.path end

local reasons = {
  ["over-limit"] = "This output is larger than 256 KiB, the most a view reads.",
  ["alternate-screen"] = "Close the full-screen program first.",
  ["output-no-longer-retained"] = "This output has scrolled out of the history.",
  ["no-completed-output"] = "No finished command to show. Views need Kiwi's shell integration.",
}

local fallback = { name = "output", title = "Output", keys = {} }

-- Reads a command block. Always returns a model; `status` says why it has no rows.
-- `options`: scripting, exists(path), hostname, command (the exact text, when Kiwi typed it).
function CommandView.open(state, region_id, options)
  options = options or {}
  local scripting = options.scripting
  local text, reason, details = state:command_output(CommandView.input_limit, region_id, true)
  local model = setmetatable({ view = fallback, title = fallback.title, rows = {}, label = details and details.label or "", info = { args = {} } }, Model)
  if text == nil then model.status = reasons[reason] or tostring(reason); return model end
  local region = details.region_id and state.command_regions.by_id[details.region_id]
  local directory = region and region.cwd_id and state.shell.directories[region.cwd_id]
  model.region_id, model.directory = details.region_id, directory_path(directory)

  local label, prompt = options.command or details.label, nil
  local command, start, stop = nil, region and region.command_start, region and region.output_start
  if options.command or start and stop and (start.line_id ~= stop.line_id or start.column ~= stop.column) then prompt = "" -- the label is only the command
  else prompt = prompt_text(state) end
  local view, info
  for _, candidate in ipairs(CommandLine.starts(label, prompt)) do
    command = CommandLine.parse(candidate)
    if command then view, info = CommandView.select(scripting and scripting.views, command) end
    if view then break end
  end
  info = info or { args = {} }
  if info.program == "podman" then info.known_as = "docker" end -- the same commands under another name
  model.info = info
  info.label, info.exit_status = details.label, details.exit_status
  -- A label is one screen row, so a long command may be cut short.
  local from = prompt == "" and start and start.column or region and region.prompt_start and region.prompt_start.column or 0
  local truncated = not options.command and not (command and command.cut) and #details.label >= math.min(CommandView.label_columns, state.columns - from) - 2
  local moved = command and command.moved or not command and label:find("%f[%w]cd%s") ~= nil
  local local_path = require("kiwi.terminal.shell_integration").local_path
  if type(moved) == "string" then -- `cd here && make`, and the shell is still there
    local current = state.shell.current_directory
    local before, now = local_path(directory, options.hostname), local_path(current, options.hostname)
    moved = moved:gsub("^%./", ""):gsub("(.)/$", "%1")
    if before and now and (moved == now or before:gsub("/$", "") .. "/" .. moved == now) then
      directory, moved = current, false
      model.directory = directory_path(current)
    end
  end
  model.unsure = not directory or truncated or moved or nil

  local base = directory and not moved and local_path(directory, options.hostname) or nil
  info.directory = base
  if base and info.folder then base = info.folder:sub(1, 1) == "/" and info.folder or base .. "/" .. info.folder end
  info.locator = Items.locator(base, options.exists)
  text = text:gsub("^\n", "")

  local rows, problem, partial
  if view then
    rows, problem = CommandView.build(view, text, info, scripting)
    if rows then partial = problem
    else model.status = view.title .. ": " .. problem end
    if rows and #rows > 0 then model.view, model.source, model.title, model.rows = view, view, view.title, rows end
  end
  if #model.rows == 0 then
    local parts, more = Items.rows(text, info.locator, CommandView.maximum_rows)
    model.rows, partial = assert(CommandView.build({ parse = function() return parts end }, text, info)), more
  end
  local rerun, explained = require("kiwi.app.git_views").rerun(command, truncated)
  if rerun or explained then
    model.rerun = rerun
    if #model.rows == 0 then
      model.title = "Git"
      model.status = explained or not text:find("%S") and "No output was kept. Git may have shown it in a pager." or "Nothing recognised here. It may be only part of what the pager showed."
      if rerun then
        model.view = { name = "git-pager", title = "Git", keys = {} }
        model.rows = { { text = "Run it again without a pager:  " .. rerun, parts = { { item = rerun, typed = true } }, part = 1 } }
      end
    end
  end
  if #model.rows == 0 then
    if not text:find("%S") then model.status = model.status or "This command printed nothing."
    else -- nothing to act on, but the lines can still be read and copied
      for _, line in ipairs(Items.lines(text)) do
        if #model.rows >= CommandView.maximum_rows then partial = true; break end
        if line:find("%S") then model.rows[#model.rows + 1] = { text = display(line), parts = { { item = Items.trim(line) } }, part = 1 } end
      end
      model.status = model.status or "Nothing in this output was recognised. Lines can still be copied."
    end
  end
  if partial then model.status = "Only the first " .. CommandView.maximum_rows .. " rows are shown." end
  if rerun then
    local keys, confirm = {}, rerun:find("[`$]") and true or nil
    for _, key in ipairs(model.view.keys) do keys[#keys + 1] = key end
    if model.view.name == "git-pager" then keys[1] = { key = "enter", title = "Run again", literal = rerun, follow = true, confirm = confirm } end
    keys[#keys + 1] = { key = "r", title = "Reload in full", literal = rerun, follow = true, confirm = confirm }
    model.view = { name = model.view.name, title = model.view.title, after = model.view.after, keys = keys }
  end
  if region and region.command_text and model.view then
    local keys = {}
    for _, key in ipairs(model.view.keys) do keys[#keys + 1] = key end
    keys[#keys + 1] = { key = "w", title = "Pin", action = "pin" }
    model.view = { name = model.view.name, title = model.view.title, after = model.view.after, keys = keys }
  end
  return model
end

-- A model over rows that Kiwi made itself, with only the keys in `view`.
function CommandView.list(view, rows, status, label)
  view.own_keys = true
  return setmetatable({ view = view, title = view.title, rows = rows, status = status, label = label or "", info = { args = {} } }, Model)
end

-- Bytes that put `text` at the prompt, as one bracketed paste.
function CommandView.bytes(state, prompt, foreground, text, run)
  if not prompt or not foreground or PromptClick.region(state) ~= prompt then return nil, "Go back to an empty shell prompt first" end
  if not state.modes.bracketed_paste then return nil, "This shell needs bracketed paste" end
  local paste = Clipboard.prepare_paste(text, state.modes, CommandView.command_bytes)
  if not paste then return nil, "That command cannot be typed" end
  return run and paste .. "\r" or paste
end

-- Does what a key says for a row. Returns bytes for the shell, or nil and a status; the third
-- value says which command to show when it finishes, and the fourth which command to pin.
function CommandView.perform(model, name, index, context)
  local text, reason, key, confirm = CommandView.command(model, name, index, context.scripting)
  if not key then return nil, reason end
  local data, state = model:data(index), context.state
  if key.action == "pin" then return nil, nil, nil, model.region_id end
  if key.action == "copy" then return nil, context.clipboard:copy_text(data.item) and "Copied " .. data.item or "Nothing copied" end
  if key.action == "open-url" then
    local opened, status = context.hyperlink:activate({ uri = data.url })
    return nil, opened and "Opened" or "Could not open it: " .. tostring(status)
  end
  local current = directory_path(state.shell.current_directory)
  if model.directory and current and model.directory ~= current then return nil, "The shell is in another folder now, so this list no longer applies" end
  if key.action == "open-file" then
    local opened, status = context.hyperlink:activate_path(data.file, state.shell.current_directory)
    return nil, opened and "Opened" or "Could not open it: " .. tostring(status)
  elseif key.action == "insert" then
    local item, problem = one_line(data.typed and data.item or quote(data.file or data.dir or data.item))
    if not item then return nil, problem end
    return CommandView.bytes(state, context.prompt, context.foreground, item, false)
  end
  if CommandView.typed(state) then return nil, "Clear what is typed at the prompt first" end
  local bytes, problem = CommandView.bytes(state, context.prompt, context.foreground, text, not confirm)
  if not bytes then return nil, problem end
  local follow = not confirm and (key.refresh or key.follow) and { command = text, item = key.refresh and data.item or nil, region_id = CommandView.newest(state) } or nil
  return bytes, nil, follow
end

return CommandView
