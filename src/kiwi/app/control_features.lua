-- The control API's actions for Kiwi's features: each entry has its description, its permission and the code
-- that carries it out, so a new feature adds one entry here and gets the command line, Lua, MCP, the
-- documentation and validation with it. kiwi.app.control_schema appends these to its own.
--
-- `run(control, request)` returns a result, or nil, why not and an error code. `poll` instead of `run` makes
-- an action that may wait: it returns "wait" until it has a result. Modules load when first needed, because
-- the command line client reads this file too.
local Features = {}

-- Every product action (kiwi.app.actions) has a permission for `run-action`, or a reason it is not offered.
-- test_control_features fails when one is missing.
local function set(permission, names) for name in names:gmatch("%S+") do Features.product[name] = permission end end
Features.product, Features.refused = {}, {
  ["quit-application"] = "it asks in a dialog that would hold up every window; use close-window",
  ["toggle-secure-input"] = "only the person at the keyboard may turn the password protection on or off",
  ["focus-notch-panel"] = "it takes the keyboard; use toggle-notch-panel to show it",
  ["follow-file"] = "it opens a file dialog; use pin with file",
}
set("control", [[add-output-to-notes add-to-notes browse-command-blocks clear-scrollback close-pane command-palette compare-clipboard
  compare-command-output compare-from compare-texts compare-with compose-command copy copy-command-output copy-url-hints decrease-font-size
  duplicate-session-new-window duplicate-session-next-window duplicate-session-select-window equalize-splits exit-mode focus-pane-down
  focus-pane-left focus-pane-right focus-pane-up fold-all goto-tab-1 goto-tab-2 goto-tab-3 goto-tab-4 goto-tab-5 goto-tab-6 goto-tab-7
  goto-tab-8 goto-tab-9 increase-font-size move-session-new-window move-session-next-window move-session-select-window new-tab new-window
  next-pane next-tab open-configuration open-profile open-project open-result-table open-url-hints page-command-output previous-pane
  previous-tab reconnect-session regex-hints reload-config reset-font-size resize-pane-down resize-pane-left resize-pane-right
  resize-pane-up rewind save-project save-workspace-template scroll-to-bottom scroll-to-top search search-all-tabs search-next
  search-previous search-regex select-all show-agent-changes show-agent-timeline show-command-stats show-inbox show-notes show-overview
  show-settings show-waiting-pane split-down split-right swap-pane-down swap-pane-left swap-pane-right swap-pane-up toggle-fold
  toggle-menu-bar-item toggle-notch-panel toggle-pane-zoom toggle-quick-terminal toggle-vi-mode undo-close view-command-output]])
set("control", "show-browser focus-browser move-browser preview-link show-page-errors keep-page-picture compare-page")
set("input", "paste insert-from-notes pin-command watch-command")

-- Settings through which a file could run programs or Lua: changing these needs `input` as well.
Features.running_settings = { script = true, import = true, profile = true, ["macos-applescript-access"] = true } -- these can start commands, or let others do so

local maximum_text = 128 * 1024

function Features.add(Schema, kit)
  local field, pane_id, window_id = kit.field, kit.pane_id, kit.window_id
  local function state_of(pane) return require("kiwi.session.terminal").state(pane.session.terminal) end
  local function array(value) return require("kiwi.json").array(value) end
  local function clean(text, maximum) return text and Schema.clean_text(text, maximum) or nil end
  local function find(control, request)
    local adapter, pane = control:find_pane(request.pane_id)
    if not pane then return nil, "unknown pane", "not-found" end
    return adapter, pane
  end
  local function window(control, id)
    local controller = control.manager:controller(id)
    if not controller or not controller.adapter or not controller.adapter.control then return nil, "unknown window", "not-found" end
    return controller
  end
  local function missing(what) return nil, what .. " is unavailable", "unavailable" end
  local function each_pane(control, visit)
    for _, controller in ipairs(control.manager.controllers) do
      local adapter = controller.adapter and controller.adapter.control
      if adapter then
        local ids = {}
        for id in pairs(adapter.workspace().panes) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
          local pane = adapter.workspace().panes[id]
          if pane then visit(pane, control:pane_id(pane.session), controller, adapter) end
        end
      end
    end
  end
  local function action(name, permission, summary, params, result, run, more)
    local entry = more or {}
    entry.name, entry.permission, entry.summary, entry.params, entry.result, entry.run = name, permission, summary, params, result, run
    Schema.actions[#Schema.actions + 1] = entry
  end
  local function shown(description) return field("shown", { type = "boolean", description = description }) end
  local function text(name, maximum, description, more)
    local spec = more or {}
    spec.type, spec.max_length, spec.description = "string", maximum, description
    return field(name, spec)
  end

  -- Settings ---------------------------------------------------------------------------------------------
  local function settings(control)
    local found = control.manager.settings_window
    if found and found.configuration then return found end
  end
  local setting_name = text("name", 64, "Setting name, as in the configuration file.", { required = true, min_length = 1, no_control = true })
  local function describe_setting(control, name, file)
    local Keys, Config, Settings = require("kiwi.config_keys"), require("kiwi.config"), require("kiwi.app.settings")
    local key, view = Keys.find(name), settings(control)
    local item = { name = name, applies = key.applies, many = key.many or nil, value = Keys.text(view.configuration, name, Config.lists),
      default = Keys.text(Features.defaults, name, Config.lists), line = Settings.line(file, name) }
    Settings.each(function(entry)
      if entry.key ~= name then return end
      if not entry.part then
        item.title, item.detail, item.minimum, item.maximum = entry.title, entry.detail, entry.minimum, entry.maximum
        if entry.options and not entry.free then
          item.options = array({})
          for index, option in ipairs(entry.options) do item.options[index] = tostring(option[1]) end
        end
      elseif not item.options then
        item.options = array({})
        for index, option in ipairs(entry.kinds or Config.lists[name]) do item.options[index] = option end
        item.list = true
      end
    end)
    if key.many then
      item.lines = array({})
      for line in (file .. "\n"):gmatch("([^\n]*)\n") do
        if line:match("^%s*([%w%-]+)%s*=") == name then item.lines[#item.lines + 1] = clean(line:match("=%s*(.-)%s*$"), 1024) end
      end
    end
    for _, part in ipairs({ "value", "default", "line" }) do item[part] = clean(item[part], 1024) end
    return item
  end
  local function settings_ready(control)
    local view = settings(control)
    if not view then return nil, "settings are unavailable", "unavailable" end
    local file, reason = view:read()
    if not file then return nil, "the settings file cannot be read: " .. tostring(reason), "unavailable" end
    Features.defaults = Features.defaults or require("kiwi.config").parse("", "defaults")
    return view, file
  end
  action("settings-list", "state", "List settings with their values, defaults and how a change applies.", {
      text("query", 64, "Only settings with this word in their name or description, such as cursor or font.", { min_length = 1, no_control = true }),
      field("changed", { type = "boolean", description = "True for only those the settings file sets." }),
      field("brief", { type = "boolean", description = "True for only `name`, `value` and `line`. Use settings-get for the rest." }) },
    "`path` of the settings file and `settings`: each with `name`, `value`, `default`, `applies` (now, new shells or never), and where known `line` (what the file says), `many` and `lines` for a setting with one line per entry, `title`, `detail`, `options`, `minimum` and `maximum`. `list` is true when the value is a comma-separated list of `options`.",
    function(control, request)
      local view, file, code = settings_ready(control)
      if not view then return nil, file, code end
      local list = array({})
      for _, key in ipairs(require("kiwi.config_keys").list) do
        local item = describe_setting(control, key.name, file)
        local words = request.query and (item.name .. " " .. (item.title or "") .. " " .. (item.detail or "")):lower()
        if (not request.changed or item.line) and (not words or words:find(request.query:lower(), 1, true)) then
          list[#list + 1] = request.brief and { name = item.name, value = item.value, line = item.line } or item
        end
      end
      return { path = view:file(), settings = list }
    end, { mcp = function(request) return { brief = not request.query and not request.changed } end })
  action("settings-get", "state", "Read one setting.", { setting_name }, "The setting as `settings-list` describes it.", function(control, request)
    local view, file, code = settings_ready(control)
    if not view then return nil, file, code end
    if not require("kiwi.config_keys").find(request.name) then return nil, "unknown setting: " .. request.name, "not-found" end
    return describe_setting(control, request.name, file)
  end)
  local function change(control, name, value, add)
    local view, file, code = settings_ready(control)
    if not view then return nil, file, code end
    local key = require("kiwi.config_keys").find(name)
    if not key then return nil, "unknown setting: " .. name, "not-found" end
    if add and not key.many then return nil, name .. " has one value; leave out add", "invalid-request" end
    local item
    require("kiwi.app.settings").each(function(entry) if entry.key == name and not entry.part then item = entry end end)
    local done, reason = view:write({ key = name, drops = item and item.drops, kind = item and item.kind }, value, add)
    reason = tostring(reason)
    if not done then return nil, reason:find(name, 1, true) and reason or name .. " " .. reason, "invalid-request" end
    return { name = name, value = value }
  end
  -- A change from outside is answered once it applies, which every window does in its own time.
  local function applied(run)
    return { also = function(request) return Features.running_settings[request.name] and "input" or nil end, destroys = true, seconds = function() return 2 end,
      poll = function(control, request, memory)
        local view, file = settings_ready(control)
        if not memory.result then
          memory.configuration = view and view.configuration
          local result, reason, code = run(control, request)
          if not result then return nil, reason, code end
          local after; view, after = settings_ready(control)
          control.manager.rejection = nil
          memory.result, memory.same = result, view and after == file
        end
        local result = memory.result
        if control.manager.rejection then return nil, "Kiwi did not apply it: " .. tostring(control.manager.rejection):gsub("^.-configuration line", "line"), "refused" end
        result.applied = memory.same or view and view.configuration ~= memory.configuration or false
        memory.finish = function() return result end
        return result.applied and result or "wait"
      end }
  end
  local function set(control, request) return change(control, request.name, request.value, request.add) end
  local function reset(control, request) return change(control, request.name, nil) end
  action("settings-set", "settings", "Change a setting in the configuration file, as the Settings window does. To put it back, set what settings-get gave as `line`, or use settings-reset when it gave none.",
    { setting_name, text("value", 2048, "The value as it stands after the = in the file.", { required = true, no_control = true }),
      field("add", { type = "boolean", description = "Add a line instead of changing the last one, for settings such as keybind that take many." }) },
    "`name`, `value` and `applied`, true once Kiwi uses it. Changing `script`, `import`, `profile` or `macos-applescript-access` also needs the `input` permission.",
    set, applied(set))
  action("settings-reset", "settings", "Take a setting out of the configuration file, so that its default counts again.", { setting_name },
    "`name` and `applied`. All lines go for a setting that takes many.", reset, applied(reset))
  action("themes", "state", "List the built-in themes.", {}, "`themes`: names for the `theme` setting, and `current`.", function(control)
    local view = settings(control)
    if not view then return missing("the configuration") end
    return { themes = array(require("kiwi.config").theme_names()), current = view.configuration.theme_mode == "system" and "system" or view.configuration.theme }
  end)
  action("reload", "settings", "Read the configuration file and its Lua script again.", {}, "`reloading` is true; a settings-changed, script-loaded or settings-rejected event follows.",
    function(control) control.manager:reload_configuration(); return { reloading = true } end)

  -- Product actions ------------------------------------------------------------------------------------------
  local function product_permission(name)
    local Actions = require("kiwi.app.actions")
    if Actions.lua_action(name) then return "input" end -- what it does is up to the script
    if Actions.mode_action(name) then return "control" end
    return Features.product[name]
  end
  action("actions", "state", "List what `run-action` can do: everything a key, the menus or the palette can, and the script's own actions.", {
      text("query", 64, "Only actions with this word in their name, title or description.", { min_length = 1, no_control = true }) },
    "`actions`: each with `name`, `permission` and, where the palette has them, `title` and `description`. `refused`: names that are not offered, each with the reason.",
    function(control, request)
      local Actions = require("kiwi.app.actions")
      local titles, list, refused = {}, array({}), array({})
      local query = request.query and request.query:lower()
      local function add(target, entry)
        local words = query and (entry.name .. " " .. (entry.title or "") .. " " .. (entry.description or "")):lower()
        if not query or words:find(query, 1, true) then target[#target + 1] = entry end
      end
      for _, entry in ipairs(Actions.palette_entries(nil, nil, true, true, true)) do titles[entry.action] = entry end
      for _, name in ipairs(Actions.names()) do
        local entry = titles[name]
        if Features.refused[name] then add(refused, { name = name, reason = Features.refused[name] })
        else add(list, { name = name, permission = Features.product[name], title = entry and entry.title, description = entry and entry.description }) end
      end
      local scripting = control.manager.scripting
      for _, entry in ipairs(scripting and scripting:action_list() or {}) do
        add(list, { name = "lua:" .. entry.name, permission = "input", title = entry.title, description = entry.description })
      end
      return { actions = list, refused = refused }
    end)
  action("run-action", "control", "Run any action that a key can have, on a window's active pane.",
    { window_id(true), text("name", 80, "An action from `actions`, such as scroll-to-top, `lua:NAME` or `enter-mode:NAME`.", { required = true, no_control = true }) },
    "`name`. Actions marked `input` need that permission too. A `lua:` action runs after the reply.",
    function(control, request)
      local controller, reason, code = window(control, request.window_id)
      if not controller then return nil, reason, code end
      if Features.refused[request.name] then return nil, request.name .. " is not offered: " .. Features.refused[request.name], "refused" end
      if not product_permission(request.name) then return nil, "unknown action: " .. request.name, "not-found" end
      local lua = require("kiwi.app.actions").lua_action(request.name)
      if lua and not (control.manager.scripting and control.manager.scripting:has_action(lua)) then return nil, "unknown action: " .. request.name, "not-found" end
      if not controller.adapter.control.run_action then return missing("run-action") end
      local done, problem = controller.adapter.control.run_action(request.name)
      if not done then return nil, problem, "refused" end
      return { name = request.name }
    end, { also = function(request) return product_permission(request.name) end })

  -- Commands -------------------------------------------------------------------------------------------------
  local command_id = field("command", { type = "integer", minimum = 0, description = "Command ID from `commands`. Omit for the last one." })
  local why = { ["no-completed-output"] = "no finished command with output", ["alternate-screen"] = "a full-screen program is running",
    ["output-no-longer-retained"] = "the output has left the history", ["over-limit"] = "the output is over 2 MiB; read it with get-text", ["output-too-short"] = "the output is too short to fold" }
  local function no_output(reason) return nil, why[reason] or tostring(reason), reason == "no-completed-output" and "not-found" or "refused" end
  action("commands", "content", "List a pane's commands that shell integration marked, newest first.",
    { pane_id(), field("limit", { type = "integer", minimum = 1, maximum = 500, description = "At most this many (default 50)." }) },
    "`commands`: each with `id`, `state` (running, succeeded, failed or unknown), and when known `command`, `cwd`, `exit_status`, `seconds`, `folded` and `output` (false once it has left the history).",
    function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local Status, state = require("kiwi.terminal.command_status"), state_of(pane)
      local list, regions, document, now = array({}), state.command_regions.regions, state:document("primary"), require("kiwi.platform.window").clock()
      for index = #regions, 1, -1 do
        local region = regions[index]
        local outcome = Status.outcome(region)
        if outcome then
          local directory = region.cwd_id and state.shell.directories[region.cwd_id]
          list[#list + 1] = { id = region.id, state = outcome, command = clean(region.command_text or state:command_text(region) or nil, 2048), exit_status = region.exit_status,
            cwd = directory and clean(directory.path, 2048), seconds = Status.elapsed(region, now), folded = region.fold == "closed",
            output = region.finish ~= nil and document:position(region.output_start.line_id) ~= nil }
          if #list >= (request.limit or 50) then break end
        end
      end
      return { pane_id = request.pane_id, commands = list }
    end)
  require("kiwi.app.control_commands").add(Schema, { action = action, field = field, text = text, pane_id = pane_id, find = find, state_of = state_of, clean = clean })
  local Commands = require("kiwi.app.control_commands")
  action("command-output", "content", "Read what a finished command printed, all of it, some lines, or the lines with a word.", { pane_id(), command_id,
      field("first_line", { type = "integer", minimum = -1000000, maximum = 1000000, description = "From this line of the output; 1 is the first, -20 the 20th from the end." }),
      field("last_line", { type = "integer", minimum = -1000000, maximum = 1000000, description = "To this line, inclusive. -1 is the last." }),
      text("query", 200, "Only lines with this text, each after its number. Put | between several, as in error|fail. Without capitals it also finds capitals.", { min_length = 1, no_control = true }), Commands.output_params() },
    "`output`, `lines` (how many the whole output has), and when they apply `label`, `exit_status`, `matches` and `truncated`. At most 128 KiB.",
    function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local output, reason, details = state_of(pane):command_output(Commands.maximum_output, request.command, true)
      if not output then return no_output(reason) end
      local total, matches
      output = clean(output, Commands.maximum_output)
      if request.first_line or request.last_line or request.query then output, total, matches = Commands.select(output, request.first_line, request.last_line, request.query) end
      local excerpt, lines, left = Commands.excerpt(output, request.maximum or maximum_text, "first_line, last_line or query, such as error|fail, reads them")
      return { pane_id = request.pane_id, output = excerpt, lines = total or lines, matches = matches, truncated = left > 0 or nil, label = details and clean(details.label, 2048), exit_status = details and details.exit_status }
    end, { mcp = { maximum = 8000 } })
  action("compare-runs", "content", "Compare a command's output with the run before it in the same pane.", { pane_id(), command_id },
    "`text` as Kiwi shows it, and when the two could be compared `added`, `removed`, `exit_status` and `previous_exit_status`.",
    function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local compared, reason, details = require("kiwi.app.command_compare").build(state_of(pane), request.command, maximum_text)
      if not compared then return no_output(reason) end
      return { pane_id = request.pane_id, text = clean(compared, maximum_text), added = details.added, removed = details.removed,
        exit_status = details.exit_status, previous_exit_status = details.previous_exit_status }
    end)
  action("compare-texts", "state", "Compare two texts line by line.",
    { text("old", 24576, "The first text.", { required = true }), text("new", 24576, "The second text.", { required = true }),
      field("context", { type = "integer", minimum = 0, maximum = 1000, description = "Unchanged lines to keep around each change (default 3)." }) },
    "`added`, `removed` and `lines`, each starting with `+ `, `- ` or two spaces.", function(_, request)
      local function lines(value)
        local list = {}
        if value ~= "" then for line in (value:sub(-1) == "\n" and value or value .. "\n"):gmatch("([^\n]*)\n") do list[#list + 1] = line end end
        return list
      end
      local LineDiff = require("kiwi.app.line_diff")
      local operations, stats = LineDiff.compare(lines(request.old), lines(request.new))
      if not operations then return nil, "the texts are too different to compare", "refused" end
      return { added = stats.added, removed = stats.removed, lines = array((LineDiff.render(operations, request.context))) }
    end)
  action("fold", "control", "Fold or open a finished command's output.",
    { pane_id(), command_id, field("folded", { type = "boolean", description = "True to fold, false to open. Omit to toggle." }) }, "`folded` afterwards.",
    function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local Folds, state = require("kiwi.terminal.folds"), state_of(pane)
      local region
      if request.command then
        region = state.command_regions.by_id[request.command]
        if not region then return no_output("no-completed-output") end
      else region = Folds.current(state) end
      local done, reason
      if request.folded == nil then done, reason = Folds.toggle(state, region) else done, reason = Folds.set(state, region, request.folded) end
      if not done then return no_output(reason) end
      return { pane_id = request.pane_id, folded = done == "closed" }
    end)
  action("command-history", "content", "List the commands that finished in any pane, newest first, each once. Commands that look like they hold a secret are never kept.",
    { text("query", 256, "Only commands with this text in them."), field("limit", { type = "integer", minimum = 1, maximum = 500, description = "At most this many (default 50)." }) },
    "`mode` (off, session or saved) and `commands`: `command`, `cwd`, `at` (Unix time), `count` and, when known, `exit_status`.",
    function(control, request)
      local log = control.manager.command_log
      if not log then return missing("command history") end
      local query, list = request.query and request.query:lower(), array({})
      for index, entry in ipairs(log:recent(request.limit or 50, query and function(entry) return entry.command:lower():find(query, 1, true) ~= nil end)) do
        list[index] = { command = clean(entry.command, 2048), cwd = entry.directory ~= "" and clean(entry.directory, 2048) or nil, at = entry.at, exit_status = entry.status, count = entry.count }
      end
      return { mode = log.mode, commands = list }
    end)
  action("command-stats", "content", "Add up the command history, as the Command Stats window does.",
    { text("period", 8, "How far back (default week).", { enum = { "day", "week", "month", "all" } }), text("sort", 8, "What comes first (default used).", { enum = { "used", "slow", "failed", "time" } }),
      text("by", 8, "Whole commands or programs (default command).", { enum = { "command", "program" } }), text("folder", 2048, "Only commands run in or below this folder.", { absolute_path = true }) },
    "`totals` and `rows`: `name`, `count`, `failed`, `seconds` and `typical` (the median).", function(control, request)
      local log = control.manager.command_log
      if not log then return missing("command history") end
      local found = require("kiwi.session.command_stats").compute(log:list(), { period = request.period or "week", sort = request.sort or "used", by = request.by or "command", folder = request.folder }, log.now())
      for _, row in ipairs(found.rows) do row.name = clean(row.name, 2048) end
      return { totals = found.totals, rows = array(found.rows) }
    end)

  -- Screens: search, rewind, widgets ---------------------------------------------------------------------------
  action("search", "content", "Find text on the screens and in the history of every pane, or of one.",
    { text("text", 200, "What to find. Without capitals it also finds capitals.", { required = true, min_length = 1, no_control = true }),
      field("pane_id", { type = "integer", minimum = 0, description = "Only this pane." }) },
    "`panes`: each with `pane_id`, `window_id`, `total` and the newest `matches`: `text` (the line), `start` and `length` in bytes.",
    function(control, request)
      if request.pane_id and not control:find_pane(request.pane_id) then return nil, "unknown pane", "not-found" end
      local searched = setmetatable({}, { __index = require("kiwi.app.search_all") })
      searched.query = request.text
      searched.exact = request.text:find("%u") ~= nil
      local panes = array({})
      each_pane(control, function(pane, id, controller)
        if request.pane_id and id ~= request.pane_id then return end
        local found, total = searched:scan(state_of(pane))
        if total == 0 then return end
        local matches = array({})
        for index, match in ipairs(found) do matches[index] = { text = clean(match.text, 2048), start = match.match, length = match.length } end
        panes[#panes + 1] = { pane_id = id, window_id = controller.id, total = total, matches = matches }
      end)
      return { panes = panes }
    end)
  action("rewind", "content", "Read a pane's screen as it was some seconds ago. Nothing changes on screen.",
    { pane_id(), field("ago", { type = "number", minimum = 0, maximum = 31536000, description = "Seconds back from now. Omit to learn how far back it goes." }) },
    "`oldest`, in seconds ago. With `ago` also `text`, `columns`, `rows` and the `ago` of the last change before it.", function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local recording = pane.session.terminal.rewind
      local oldest = recording and recording:oldest()
      if not oldest then return nil, "nothing is recorded; see rewind-memory", "unavailable" end
      local now = recording.clock()
      local first = recording:describe(oldest)
      local result = { pane_id = request.pane_id, oldest = math.max(0, now - first) }
      if request.ago == nil then return result end
      local position = recording:locate(now - request.ago, "time")
      local viewed = recording.replay -- what the Rewind timeline may be showing stays as it is
      recording.replay = nil
      local then_, at = recording:seek(position, state_of(pane).colors)
      local read = require("kiwi.app.pane_text").read(then_, nil, nil, maximum_text)
      result.text, result.columns, result.rows, result.ago = clean(read.text, maximum_text), then_.columns, then_.rows, math.max(0, now - (recording:describe(at)))
      recording.replay = viewed
      return result
    end)
  action("widgets", "content", "List the widgets programs drew in a pane with `kiwi widget`.", { pane_id() }, "`widgets`: each with `type` and, when given, `id`, `label`, `text`, `unit`, `value`, `min`, `max` and `items`.",
    function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      local list = array({})
      for index, widget in ipairs((state_of(pane).widgets or { list = {} }).list) do
        local item = { type = widget.type }
        for _, name in ipairs({ "id", "label", "text", "unit", "value", "min", "max" }) do
          local value = widget[name]
          if type(value) == "string" then item[name] = clean(value, 1024) elseif type(value) == "number" then item[name] = value end
        end
        if widget.items then item.items = array({}); for place, label in ipairs(widget.items) do item.items[place] = clean(tostring(label), 256) end end
        list[index] = item
      end
      return { pane_id = request.pane_id, widgets = list }
    end)

  -- What needs the user -----------------------------------------------------------------------------------------
  local function items_of(control, items, sessions)
    local list = array({})
    for index, item in ipairs(items) do
      local session = sessions[item.id]
      session = session and session.session or session
      list[index] = { id = item.id, pane_id = session and control:pane_id(session), state = item.state or item.kind, title = clean(item.title, 512), note = clean(item.note, 2048),
        place = clean(item.place, 2048), progress = item.progress, token = item.token, options = item.options and array(item.options) or nil }
    end
    return list
  end
  action("inbox", "content", "List what waits for the user, what works and what has settled: questions, failures, results. The sidebar need not be open.", {},
    "`needs`, `working` and `settled`: each item has `id`, `pane_id`, `state`, `title` and, when known, `note`, `place`, `progress`, and for a question that can be answered here its `token` and `options`.",
    function(control)
      local inbox = control.manager.inbox
      if not inbox then return missing("the inbox") end
      local sections, sessions = inbox:listing()
      inbox.sessions = sessions
      return { needs = items_of(control, sections.needs, sessions), working = items_of(control, sections.working, sessions), settled = items_of(control, sections.settled, sessions) }
    end)
  action("answer", "input", "Answer a program's question, as the inbox and the notification buttons do. Kiwi types it only while that question is still open and no shell would run it.",
    { field("token", { type = "integer", minimum = 1, required = true, description = "The question's `token` from `inbox`." }),
      text("text", 1000, "The answer, or the number of one of its options.", { required = true, min_length = 1 }) }, "`token`.",
    function(control, request)
      if not control.manager.agents then return missing("answering") end
      local sent, reason = control.manager.agents:answer(request.token, request.text)
      if not sent then return nil, tostring(reason), "refused" end
      return { token = request.token }
    end)
  action("settle", "control", "Mark a finished or failed item of the inbox as seen.", { field("id", { type = "integer", minimum = 1, required = true, description = "The item's `id` from `inbox`." }) }, "`id`.",
    function(control, request)
      local inbox = control.manager.inbox
      if not inbox then return missing("the inbox") end
      if not (inbox.sessions or {})[request.id] then return nil, "unknown inbox item", "not-found" end
      inbox:settle(request.id)
      return { id = request.id }
    end)
  local function collected(control, source, name, summary)
    if not source then return missing(name) end
    local items, sessions = source:collect((source.clock or source.api.clock)())
    local result = { shown = source:shown() == true, items = items_of(control, items, sessions) }
    if summary then summary(result, items) end
    return result
  end
  action("notch", "content", "Read what the notch panel shows.", {}, "`shown`, `lead` (the `id` of the item beside the notch) and `items` as in `inbox`.", function(control)
    local notch, seen = control.manager.notch, setmetatable({}, { __mode = "k" })
    for session, entry in pairs(notch and notch.seen or {}) do seen[session] = { bells = entry.bells, event = entry.event } end -- what is news to the panel stays news
    return collected(control, notch and setmetatable({ seen = seen }, { __index = notch }), "the notch panel", function(result, items) result.lead = require("kiwi.app.notch").lead(items) end)
  end)
  action("menu-bar", "content", "Read what the menu bar item shows.", {}, "`shown`, `icon` (idle, running, failed or waiting), `summary` and `items` as in `inbox`.", function(control)
    return collected(control, control.manager.menu_bar, "the menu bar item", function(result, items) result.icon, result.summary = require("kiwi.app.menu_bar").summary(items, control.manager.menu_bar.states) end)
  end)
  action("show", "control", "Show, hide or toggle one of Kiwi's surfaces.",
    { text("name", 32, "Which one.", { required = true, enum = { "overview", "notch", "menu-bar", "quick-terminal", "inbox", "notes", "settings" } }), shown("True to show, false to hide. Omit to toggle."),
      window_id(false, "The window for `overview`, `inbox` and `notes`. Omit for the one used last.") },
    "`name` and `shown`. The quick terminal slides, so `shown` says what was asked for. Settings can only be shown.", function(control, request)
      local manager, name = control.manager, request.name
      local controller
      if name == "overview" or name == "inbox" or name == "notes" then
        if request.window_id then
          local reason, code; controller, reason, code = window(control, request.window_id)
          if not controller then return nil, reason, code end
        else
          for _, candidate in ipairs(manager.controllers) do
            if candidate.adapter and not (candidate.options or {}).quick_terminal and (not controller or candidate == manager.last_used) then controller = candidate end
          end
          if not controller then return nil, "no window is open", "not-found" end
        end
      end
      if name == "settings" then
        if request.shown == false then return nil, "only the user closes Settings", "refused" end
        local done, reason = manager:show_settings()
        if not done then return nil, reason, "unavailable" end
        return { name = name, shown = true }
      end
      local now, toggle
      if name == "overview" then now, toggle = manager:pane_overview().active ~= nil and manager:pane_overview().active ~= false, function() return manager:pane_overview():toggle(controller.id) end
      elseif name == "notch" then if not manager.notch then return missing("the notch panel") end; now, toggle = manager.notch:shown() == true, function() return manager:toggle_notch() end
      elseif name == "menu-bar" then if not manager.menu_bar then return missing("the menu bar item") end; now, toggle = manager.menu_bar:shown() == true, function() return manager:toggle_menu_bar() end
      elseif name == "quick-terminal" then now, toggle = manager.quick ~= nil and manager.quick.visible == true, function() return manager:toggle_quick_terminal() end
      elseif name == "inbox" then if not manager.inbox then return missing("the inbox") end; now, toggle = manager.inbox:shown() == true, function() -- its own toggle would only take the keyboard
          if now then manager.inbox:close(); return true end
          return manager.inbox:toggle(controller.id, controller.window)
        end
      else if not manager.notes then return missing("notes") end; now, toggle = manager.notes.docked == true, function()
          if now then manager.notes.docked, manager.notes.over = false, nil; return true end
          return manager.notes:toggle(controller.id)
        end
      end
      local wanted = request.shown
      if wanted == nil then wanted = not now end
      if wanted ~= now then
        local done, reason = toggle()
        if done == nil then return nil, tostring(reason), "refused" end
      end
      return { name = name, shown = wanted }
    end)
  action("notify", "control", "Show a macOS notification. Clicking it brings the pane's window forward.",
    { pane_id(), text("text", 512, "What it says.", { required = true, min_length = 1, no_control = true }), text("title", 100, "Its title (default Kiwi).", { min_length = 1, no_control = true }) },
    "`pane_id`. macOS decides whether it appears.", function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      if not adapter.notify then return missing("notifications") end
      local sent, reason = adapter.notify(pane.id, request.title or "Kiwi", request.text)
      if not sent then return nil, tostring(reason or "macOS refused it"), "refused" end
      return { pane_id = request.pane_id }
    end)

  -- Notes, pins, projects ---------------------------------------------------------------------------------------
  local note_scope = text("scope", 8, "The project's notes or the shared ones. Omit for the ones Kiwi shows.", { enum = { "project", "shared" } })
  local function note_file(control, request)
    local notes = control.manager.notes
    if not notes then return nil, "notes are unavailable", "unavailable" end
    local controller, reason, code = window(control, request.window_id)
    if not controller then return nil, reason, code end
    if request.scope == "shared" then return notes:shared_file() end
    local file = request.scope == "project" and notes:project_file(controller.id) or not request.scope and notes:current_file(controller.id)
    if not file then return nil, "this window is not in a project", "not-found" end
    return file
  end
  action("notes-read", "content", "Read the notes.", { window_id(true, "The window whose project counts."), note_scope }, "`path` and `text`, at most 128 KiB.", function(control, request)
    local file, reason, code = note_file(control, request)
    if not file then return nil, reason, code end
    return { path = file, text = clean(control.manager.window_api.notes_text(file) or "", maximum_text) }
  end)
  action("notes-add", "control", "Add text at the end of the notes.", { window_id(true, "The window whose project counts."), note_scope, text("text", 24576, "The text.", { required = true, min_length = 1 }) }, "`path`.",
    function(control, request)
      local file, reason, code = note_file(control, request)
      if not file then return nil, reason, code end
      if not control.manager.window_api.notes_add(file, request.text) then return nil, "these notes cannot take more text", "refused" end
      control:record_event({ kind = "notes-added", window_id = request.window_id })
      return { path = file }
    end)
  action("pins", "content", "List the pinned, watched and followed commands.", {}, "`pins`: each with `pane_id`, `command`, `cwd`, `paused`, and when they apply `every` (seconds), `file` and `exit_status`.", function(control)
    local list, Status = array({}), require("kiwi.terminal.command_status")
    each_pane(control, function(pane, id)
      local pin = pane.session.pin
      if not pin then return end
      local state = state_of(pane)
      local last, saved = Status.last(state.command_regions), require("kiwi.app.pin").saved(pin, state.user_vars)
      list[#list + 1] = { pane_id = id, command = not pin.file and clean(pin.command, 1024) or nil, file = clean(pin.file, 2048), cwd = clean(pin.directory, 2048),
        every = saved.every, paused = not saved.automatic, exit_status = last and last.exit_status }
    end)
    return { pins = list }
  end)
  action("pin", "input", "Pin a command in a pane beside this one. It runs at once, and again when files in its folder change, or every so many seconds. With `file`, follow a file instead.",
    { pane_id("The pane to open it beside."), text("command", 1024, "The command.", { min_length = 1 }), text("cwd", 2048, "Its folder. Omit for the pane's.", { absolute_path = true }),
      field("every", { type = "integer", minimum = 1, maximum = 86400, description = "Seconds between runs, instead of watching files." }), text("file", 2048, "A file to follow, instead of a command.", { absolute_path = true }) },
    "`pane_id` of the new pane.", function(control, request)
      if (request.command == nil) == (request.file == nil) then return nil, "give a command or a file", "invalid-request" end
      if request.file and (request.every or request.cwd) then return nil, "a followed file takes neither every nor cwd", "invalid-request" end
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      if not adapter.open_pin then return missing("pinning") end
      local Pin, definition, reason = require("kiwi.app.pin"), nil, nil
      local directory = request.cwd or require("kiwi.process.local_directory").path(state_of(pane).shell.current_directory)
      if request.file then definition, reason = Pin.following(request.file)
      elseif not directory then return nil, "the pane's folder is unknown; give cwd", "invalid-request"
      elseif request.every then definition, reason = Pin.watching(request.command, directory, request.every)
      else definition, reason = Pin.definition(request.command, directory) end
      if not definition then return nil, reason, "invalid-request" end
      local focused; focused, reason = adapter.focus(pane.id)
      if not focused then return nil, reason, "refused" end
      local before, workspace = {}, adapter.workspace()
      for id in pairs(workspace.panes) do before[id] = true end
      local opened; opened, reason = adapter.open_pin(definition) -- the focus stays where it was
      if not opened then return nil, tostring(reason), "refused" end
      for id, new in pairs(workspace.panes) do if not before[id] then return { pane_id = control:pane_id(new.session) } end end
      return nil, "the pane closed at once", "refused"
    end)
  local pin_keys = { run = "r", stop = "q" }
  action("pin-control", "input", "Run a pinned command now, pause or resume it, or stop it and close its pane.",
    { pane_id("The pinned command's pane."), text("operation", 8, "What to do.", { required = true, enum = { "run", "pause", "resume", "stop" } }) }, "`pane_id`.", function(control, request)
      local adapter, pane, code = find(control, request)
      if not adapter then return nil, pane, code end
      if not pane.session.pin then return nil, "that pane holds no pinned command", "not-found" end
      local saved = require("kiwi.app.pin").saved(pane.session.pin, state_of(pane).user_vars)
      local key = pin_keys[request.operation]
      if not key and (request.operation == "pause") == saved.automatic then key = "p" end -- p is one key for both
      if key and not pane.session.pty:enqueue(key) then return nil, "the pin is not reading input", "refused" end
      return { pane_id = request.pane_id }
    end)
  action("projects", "state", "List the saved projects, the last opened first.", {}, "`projects`: `folder`, `tabs`, `panes` and whether it is `open`.", function(control)
    local projects, list = control.manager:projects(), array({})
    for index, space in ipairs((projects.store:list())) do
      list[index] = { folder = clean(space.folder, 2048), tabs = #space.workspace.tabs, panes = #space.panes, open = #projects:members(space.folder) > 0 }
    end
    return { projects = list }
  end)
  action("open-project", "input", "Open a project, or bring it forward when it is open. It may start the commands saved with it.",
    { window_id(true, "The window that shows a message when it cannot be opened."), text("folder", 2048, "The project's folder.", { required = true, absolute_path = true }) }, "`folder`. It opens after the reply.",
    function(control, request)
      local controller, reason, code = window(control, request.window_id)
      if not controller then return nil, reason, code end
      if require("kiwi.platform.filesystem").kind(request.folder) ~= "directory" then return nil, "unknown folder", "not-found" end
      local projects = control.manager:projects()
      projects.queue[#projects.queue + 1] = { kind = "open", folder = request.folder, id = request.window_id }
      return { folder = request.folder }
    end)

  -- Waiting -----------------------------------------------------------------------------------------------------
  action("wait", "content", "Wait until something happens in a pane: its shell is at the prompt, a command ends, text appears or the program exits.",
    { pane_id(), text("for", 8, "What to wait for.", { required = true, enum = { "prompt", "command", "text", "exit" } }),
      text("text", 200, "The text, for `text`. It also counts when it is there already, or was typed; `run-command` with `until` looks at new output only.", { min_length = 1, no_control = true }),
      field("after", { type = "integer", minimum = 0, description = "For `command`: an event cursor from before you started it, so that a quick command is not missed." }),
      field("timeout", { type = "number", minimum = 0, maximum = Schema.maximum_wait_seconds, description = "Seconds to wait (default 30)." }) },
    "`pane_id`, and `exit_status` for `command` and `exit` when known, or the `line` for `text`. Error code `timeout` when it did not happen.", nil, {
    seconds = function(request) return request.timeout or 30 end,
    late = function(control, request)
      local _, pane = control:find_pane(request.pane_id)
      if not pane or request["for"] == "exit" then return end
      local state = state_of(pane)
      local running = require("kiwi.terminal.command_status").running(state.command_regions)
      return "nothing happened within the time: " .. (running and "`" .. (clean(state:command_text(running), 200) or "a program") .. "` is still running"
        or "no command is running. If one was typed, it may lack its Return: use enter with send-text, or send-keys")
    end,
    poll = function(control, request, memory)
      if (request["for"] == "text") ~= (request.text ~= nil) then return nil, "text goes with for=text", "invalid-request" end
      if request.after and request.after > control.sequence then return nil, "invalid event cursor", "invalid-request" end
      local adapter, pane = control:find_pane(request.pane_id)
      local wanted = request["for"]
      memory.sequence = memory.sequence or request.after or control.sequence
      if wanted == "command" or wanted == "exit" then
        for sequence = math.max(memory.sequence + 1, control.sequence - control.event_capacity + 1), control.sequence do
          local event = control:event_at(sequence)
          if event.pane_id == request.pane_id and event.kind == (wanted == "command" and "command-finished" or "process-exited") then return { pane_id = request.pane_id, exit_status = event.exit_status } end
        end
        memory.sequence = control.sequence
      end
      if not pane then
        if memory.seen and wanted == "exit" then return { pane_id = request.pane_id } end
        return nil, memory.seen and "the pane closed" or "unknown pane", "not-found"
      end
      memory.seen = true
      local pty, state = pane.session.pty, state_of(pane)
      if wanted == "exit" then return pty and pty.exited and { pane_id = request.pane_id, exit_status = type(pty.exit_status) == "table" and pty.exit_status.code or nil } or "wait" end
      if pty and pty.exited then return nil, "the program has ended", "refused" end
      if wanted == "prompt" then return require("kiwi.app.command_panel").prompt(state, not pty or pty:is_foreground(), true) and { pane_id = request.pane_id } or "wait" end
      if wanted == "text" then
        local read = require("kiwi.app.pane_text").read(state, nil, nil, maximum_text)
        for line in ((read and read.text or "") .. "\n"):gmatch("([^\n]*)\n") do
          if line:find(request.text, 1, true) then return { pane_id = request.pane_id, line = clean(line:gsub("%s+$", ""), 2048) } end
        end
      end
      return "wait"
    end })

  require("kiwi.app.browser_control").add(Schema, kit)
  for _, entry in ipairs(Schema.actions) do -- these may change or end something, each in its own way
    if entry.name == "run-action" or entry.name == "answer" or entry.name == "pin" or entry.name == "pin-control" or entry.name == "open-project" then entry.destroys = true end
  end

  -- Events ------------------------------------------------------------------------------------------------------
  local item = kit
  local function event(name, summary, fields) Schema.events[#Schema.events + 1] = { name = name, summary = summary, fields = fields or {} } end
  event("settings-changed", "Settings changed and apply now.", { { name = "names", type = "array", items = "string", description = "The settings that changed." } })
  event("settings-rejected", "The configuration was not applied; the old one still counts.", { { name = "message", type = "string", description = "Why, with the line." } })
  event("script-loaded", "The Lua script was loaded or reloaded.")
  event("script-rejected", "The Lua script has a mistake; the earlier one still runs.", { { name = "message", type = "string", description = "Why, with the line." } })
  event("pane-renamed", "A pane's own title was set or removed by the user or this API.", { item.window_field, item.tab_field, item.pane_field })
  event("pane-zoomed", "A tab was zoomed on a pane, or its splits came back.", { item.window_field, item.tab_field, item.pane_field, { name = "zoomed", type = "boolean", description = "Whether it is zoomed now." } })
  event("folds-changed", "A command's output was folded or opened.", { item.window_field, item.pane_field })
  event("widgets-changed", "A program added or removed a widget.", { item.window_field, item.pane_field, { name = "count", type = "integer", description = "How many there are now." } })
  event("notes-added", "Text was added to the notes through this API.", { item.window_field })
  event("surface-changed", "One of Kiwi's surfaces was shown or hidden.", { { name = "name", type = "string", description = "overview, notch, menu-bar, quick-terminal, inbox or notes." }, { name = "shown", type = "boolean", description = "Whether it is shown now." } })
  event("waiting-changed", "How many panes wait for the user or have failed changed. `inbox` has the list.", { { name = "waiting", type = "integer", description = "Programs that ask for something or have finished unseen." }, { name = "failed", type = "integer", description = "Failures not yet seen." } })
end

-- Events for what has no place that reports it: compared once per turn of the main loop. Only runs while
-- the API or a script is in use, and makes no tables when nothing changed.
function Features.observe(control)
  local manager, seen = control.manager, control.surfaces
  local first = seen == nil
  if first then seen = {}; control.surfaces = seen end
  local function surface(name, value)
    value = value and true or false
    if seen[name] ~= value then
      local known = seen[name] ~= nil
      seen[name] = value
      if known or value and not first then control:record_event({ kind = "surface-changed", name = name, shown = value }) end
    end
  end
  surface("overview", manager.overview and manager.overview.active)
  surface("notch", manager.notch and manager.notch:shown())
  surface("menu-bar", manager.menu_bar and manager.menu_bar:shown())
  surface("quick-terminal", manager.quick and manager.quick.visible)
  surface("inbox", manager.inbox and manager.inbox:shown())
  surface("notes", manager.notes and manager.notes.docked)
  local Activity, waiting, failed = require("kiwi.app.activity"), 0, 0
  for _, controller in ipairs(manager.controllers) do
    local adapter = controller.adapter and controller.adapter.control
    if adapter then
      for _, pane in pairs(adapter.workspace().panes) do
        local session = pane.session
        local state = session.terminal and require("kiwi.session.terminal").state(session.terminal)
        if state then
          local folds, widgets = state.folds.count, state.widgets and #state.widgets.list or 0
          local before = control.pane_seen[session]
          if not before then before = { folds = folds, widgets = widgets }; control.pane_seen[session] = before end
          if before.folds ~= folds then before.folds = folds; control:publish("folds-changed", controller.id, session) end
          if before.widgets ~= widgets then before.widgets = widgets; control:publish("widgets-changed", controller.id, session, { count = widgets }) end
          local record = state.program_status:summary(true)
          if record and record.state == "error" then failed = failed + 1 elseif record and (record.state == "blocked" or record.state == "done") then waiting = waiting + 1 end
        end
      end
    end
  end
  if seen.waiting ~= waiting or seen.failed ~= failed then
    seen.waiting, seen.failed = waiting, failed
    if not first or waiting + failed > 0 then control:record_event({ kind = "waiting-changed", waiting = waiting, failed = failed }) end
  end
end

return Features
