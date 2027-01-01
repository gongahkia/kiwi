-- AppleScript and Shortcuts: windows, tabs, panes and settings as objects, and commands that are the control API's
-- actions. Types, choices and descriptions come from kiwi.app.control_schema, and so do the permissions. The native
-- part (apple_script.swift) hands over each Apple event as JSON and waits for the answer. `script/control-api-docs`
-- writes packaging/macos/Kiwi.sdef, which tells AppleScript the words, from the tables here.
local Json = require("kiwi.json")
local Schema = require("kiwi.app.control_schema")

local Script = {}
Script.__index = Script

-- Word, four-letter code, type, description and, for what can be set, true. Codes must never change: scripts keep them.
local id = { "id", "ID  ", "integer", "Its number, which stays the same while it exists." }
Script.classes = {
  { name = "window", code = "cwin", description = "A Kiwi window. Window 1 is the one used last.", elements = { "tab", "pane" }, properties = {
    id, { "name", "pnam", "text", "The title of its active pane." }, { "current tab", "KcTb", "tab", "The tab that it shows." }, { "current pane", "KcPn", "pane", "The active pane of that tab." } } },
  { name = "tab", code = "Ktab", description = "A tab, with one pane or several.", elements = { "pane" }, properties = {
    id, { "name", "pnam", "text", "The title of its active pane." }, { "selected", "Ksel", "boolean", "Whether its window shows it." }, { "zoomed", "Kzoo", "boolean", "Whether one pane fills it." },
    { "current pane", "KcPn", "pane", "Its active pane." } } },
  { name = "pane", code = "Kpan", description = "A terminal with its shell.", elements = {}, properties = {
    id, { "name", "pnam", "text", "Its title. Set it to give it one of your own; empty gives the program's back.", true }, { "active", "Kact", "boolean", "Whether it is the active pane of its tab." },
    { "working folder", "Kcwd", "text", "The folder its shell is in." }, { "process id", "Kpid", "integer", "The process number of its shell." }, { "profile name", "Kprf", "text", "The profile it was opened with." },
    { "screen text", "Kscr", "text", "What it shows now. Needs the content permission." }, { "busy", "Kbsy", "boolean", "Whether a command runs in it. Needs the content permission." },
    { "last command", "Klcm", "text", "The command that ran last or runs now. Needs the content permission." },
    { "last exit status", "Klex", "integer", "How the last command ended, 0 for success. Needs the content permission." } } },
  { name = "setting", code = "Kset", description = "A setting of Kiwi, named as in its configuration file.", elements = {}, properties = {
    { "name", "pnam", "text", "Its name, such as font-size." }, { "value", "valL", "text", "What it is now. Setting it writes your configuration file and needs the settings permission.", true },
    { "default value", "Kdef", "text", "What it is without a line in the file." } } },
}

local function window(word) return { word or "in", "Kinw", "window_id", object = "window" } end
local function pane(word) return { word or "in", "Kinp", "pane_id", object = "pane" } end
local function folder() return { "in folder", "Kfol", "cwd" } end
local function profile() return { "with profile", "Kwpr", "profile" } end
-- `direct` is what follows the command's name. An object left out is the one of the surrounding `tell`, or the current one.
Script.commands = {
  { "run command", "KiwiKRun", "run-command", direct = "command", { "waiting", "Ktim", "timeout" }, { "until", "Kunt", "until" }, { "showing at most", "Kmax", "maximum" }, pane() },
  { "send text", "KiwiKTxt", "send-text", direct = "text", { "pressing return", "Kret", "enter" }, pane() },
  { "press keys", "KiwiKKey", "send-keys", direct = "keys", pane() },
  { "wait until", "KiwiKWai", "wait", direct = "for", { "showing", "Kwtx", "text" }, { "since", "Kaft", "after" }, { "waiting", "Ktim", "timeout" }, pane() },
  { "get output", "KiwiKOut", "command-output", direct = pane(), result = "output", { "of command", "Kcmd", "command" }, { "matching", "Kmat", "query" }, { "from line", "Klfr", "first_line" }, { "to line", "Klto", "last_line" } },
  { "search panes", "KiwiKFnd", "search", direct = "text", result = "panes", { "in", "Kinp", "pane_id", object = "pane", all = true } },
  { "open window", "KiwiKOWd", "new-window", result = "window", folder(), profile() },
  { "open tab", "KiwiKOTb", "new-tab", result = "pane", window(), folder(), profile() },
  { "split", "KiwiKSpl", "split", direct = pane(), result = "pane", { "toward", "Kdir", "direction" }, folder(), profile() },
  { "focus", "KiwiKFoc", "focus", direct = "object", description = "Show a window, tab or pane and make it the active one." },
  { "close", "coreclos", "close", direct = "object", description = "Close a window, tab or pane. What runs in it ends." },
  { "notify", "KiwiKNot", "notify", direct = "text", { "with title", "Ktit", "title" }, pane("for") },
  { "read notes", "KiwiKNRd", "notes-read", result = "text", { "from", "Kscp", "scope" }, window() },
  { "add note", "KiwiKNAd", "notes-add", direct = "text", { "to", "Kscp", "scope" }, window() },
  { "run action", "KiwiKAct", "run-action", direct = "name", window() },
}
Script.choices = { ["for"] = { code = "KeWt", name = "moment", prompt = { "shell prompt", "KePr" }, command = { "command end", "KeCm" }, text = { "shown text", "KeTx" }, exit = { "program exit", "KeEx" } },
  direction = { code = "KeDr", name = "direction", right = { "right side", "KeRt" }, down = { "bottom side", "KeDn" } },
  scope = { code = "KeSc", name = "notes kind", project = { "project notes", "KePj" }, shared = { "shared notes", "KeSh" } } }
Script.control_event = "KiwiKCtl"
-- The eight commands from before, which native code handles for the active window.
Script.fixed = { { "new terminal window", "KiwiNWdw", "Open a new Kiwi terminal window." }, { "new terminal tab", "KiwiNTab", "Create a tab in the front Kiwi window." },
  { "next terminal tab", "KiwiNTxt", "Focus the next tab in the front Kiwi window." }, { "close terminal pane", "KiwiCPne", "Close the active pane in the front Kiwi window." },
  { "split terminal right", "KiwiSRgt", "Split the active pane to the right." }, { "split terminal down", "KiwiSDwn", "Split the active pane below." },
  { "reload Kiwi configuration", "KiwiRcfg", "Reload the active Kiwi configuration." }, { "open Kiwi configuration", "KiwiOcfg", "Open the active Kiwi text configuration." } }
Script.application = { { "name", "pnam", "text", "Kiwi." }, { "frontmost", "pisf", "boolean", "Whether Kiwi is the active app." }, { "version", "vers", "text", "The version of Kiwi." }, { "current window", "KcWn", "window", "The window used last." },
  { "current pane", "KcPn", "pane", "The active pane of that window." } }

local class_of, command_of, choice_word, words = {}, {}, {}, { ["pnam"] = "name", ["ID  "] = "id", ["ctxt"] = "text", ["pcls"] = "class" }
for _, class in ipairs(Script.classes) do
  class_of[class.code], class_of[class.name] = class, class
  class.by_code = {}
  for _, property in ipairs(class.properties) do class.by_code[property[2]] = property; words[property[2]] = property[1]:gsub(" ", "_") end
end
for _, command in ipairs(Script.commands) do command_of[command[2]] = command; for _, param in ipairs(command) do if type(param) == "table" then words[param[2]] = param[1]:gsub(" ", "_") end end end
for param, set in pairs(Script.choices) do for value, pair in pairs(set) do if type(pair) == "table" then choice_word[pair[2]] = value end end end

-- Every event that the native part should hand over.
function Script.events()
  local names = { "coregetd", "coresetd", "corecnte", "coredoex", Script.control_event }
  for _, command in ipairs(Script.commands) do names[#names + 1] = command[2] end
  return table.concat(names, "\n")
end

local no_object, bad_type, cannot_set, denied, timed_out, failed, unknown_event = -1728, -1700, -10006, -10004, -1712, -10000, -1708
local function stop(message, number) error({ message = message, number = number or failed }, 0) end

-- `control()` returns the workspace control, `front()` the ID of the window used last, `native` takes and answers events.
function Script.new(options)
  return setmetatable({ control = options.control, front = options.front or function() end, take = options.take, reply = options.reply, frontmost = options.frontmost or function() return false end,
    clock = options.clock or require("kiwi.bench.process_metrics").monotonic_seconds, version = options.version or "0", access = assert(Schema.access(options.access or "state,control")), waiting = {} }, Script)
end

function Script:configure(access) self.access = assert(Schema.access(access)) end

-- One action of the control API. Returns its result, or nothing when it has to wait.
function Script:ask(action, fields, client)
  client = client or {}
  client.access = self.access
  local request = { version = Schema.version, action = action }
  for key, value in pairs(fields or {}) do request[key] = value end
  local reply = self.control():respond(client.packet or Json.encode(request), client)
  client.packet = client.packet or Json.encode(request)
  if not reply then return nil end
  reply = Json.decode(reply)
  if reply.code == "denied" then
    stop(reply.error:gsub(", and this Kiwi.*$", "") .. ". Allow it with macos-applescript-access in Kiwi's settings.", denied)
  elseif reply.code then stop(reply.error, reply.code == "not-found" and no_object or reply.code == "timeout" and timed_out or reply.code == "invalid-request" and bad_type or failed) end
  return reply.result
end

-- Objects ------------------------------------------------------------------------------------------------------
-- An object is { class, id, data, parent }. The application has no class.
local function text_of(value)
  if type(value) == "number" then return value % 1 == 0 and ("%d"):format(value) or ("%.14g"):format(value) end
  if type(value) == "boolean" then return tostring(value) end
  return value
end
local function is_list(value) return type(value) == "table" and (#value > 0 or next(value) == nil) end
local function missing(value) return value == nil or type(value) == "table" and value.code == "msng" end

local function specifier(object)
  if not object.class then return nil end
  local parent = object.parent
  return { object = { want = object.class.code, form = object.class.name == "setting" and "name" or "ID  ", seld = object.id, from = parent and specifier(parent) or nil } }
end
Script.specifier = specifier

function Script:tree()
  if self.known then return self.known end -- once for each event
  local windows, front = {}, self.front()
  for _, data in ipairs(self:ask("list").windows) do
    local item = { class = class_of.window, id = data.id, data = data, tabs = {}, panes = {} }
    for _, tab_data in ipairs(data.tabs) do
      local tab = { class = class_of.tab, id = tab_data.id, data = tab_data, parent = item, panes = {} }
      for _, pane_data in ipairs(tab_data.panes) do
        local found = { class = class_of.pane, id = pane_data.id, data = pane_data, tab = tab, window = item } -- its number is enough to find it
        tab.panes[#tab.panes + 1], item.panes[#item.panes + 1] = found, found
        if pane_data.active then tab.current = found end
      end
      tab.current = tab.current or tab.panes[1]
      item.tabs[#item.tabs + 1] = tab
      if tab_data.active then item.current = tab end
    end
    item.current = item.current or item.tabs[1]
    if data.id == front then table.insert(windows, 1, item) else windows[#windows + 1] = item end
  end
  self.known = windows
  return windows
end

function Script:elements(container, class)
  if class.name == "setting" and not container.class then
    local found = {}
    for _, item in ipairs(self:ask("settings-list", { brief = true }).settings) do found[#found + 1] = { class = class, id = item.name, data = item } end
    return found
  end
  if not container.class then
    local found = {}
    for _, item in ipairs(self:tree()) do
      if class.name == "window" then found[#found + 1] = item else for _, child in ipairs(item[class.name .. "s"]) do found[#found + 1] = child end end
    end
    return found
  end
  local found = container[class.name .. "s"]
  if not found or class.name == "setting" then stop("A " .. container.class.name .. " has no " .. class.name .. "s.", no_object) end
  return found
end

function Script:property(object, code)
  if type(object) ~= "table" or not object.record and not object.class and next(object) ~= nil then stop("This has no properties.", no_object) end
  if object.record then return object.record["=" .. tostring(code)] or stop("These properties have no such part.", no_object) end
  if code == "pALL" then
    local all = {}
    for _, property in ipairs(object.class and object.class.properties or Script.application) do
      if not property[4]:find("Needs the content permission", 1, true) or self.access.content then all["=" .. property[2]] = self:value(self:property(object, property[2])) end
    end
    return { record = all }
  end
  if code == "pcls" then return { type = object.class and object.class.code or "capp" } end
  if not object.class then
    if code == "pnam" then return "Kiwi" elseif code == "vers" then return self.version elseif code == "pisf" then return self.frontmost() end
    local first = self:tree()[1]
    if code == "KcWn" then return first or stop("Kiwi has no window.", no_object) end
    if code == "KcPn" then return first and first.current.current or stop("Kiwi has no window.", no_object) end
    stop("Kiwi has no such property.", no_object)
  end
  local property, data, name = object.class.by_code[code], object.data, object.class.name
  if not property then stop("A " .. name .. " has no such property.", no_object) end
  if code == "ID  " then return object.id end
  if name == "setting" then
    if code == "pnam" then return object.id end
    local read = self:ask("settings-get", { name = object.id })
    return code == "valL" and read.value or code == "Kdef" and read.default or nil
  end
  if code == "KcTb" then return object.current end
  if code == "KcPn" then return name == "window" and object.current.current or object.current end
  if name == "window" or name == "tab" then
    if code == "pnam" then return ((name == "window" and object.current or object).current.data.title) or "" end
    return data[code == "Ksel" and "active" or "zoomed"] == true
  end
  if code == "pnam" then return data.title or "" elseif code == "Kact" then return data.active == true elseif code == "Kcwd" then return data.cwd
  elseif code == "Kpid" then return data.pid elseif code == "Kprf" then return data.profile
  elseif code == "Kscr" then return self:ask("get-text", { pane_id = object.id }).text end
  local last = self:ask("commands", { pane_id = object.id, limit = 1 }).commands[1]
  if code == "Kbsy" then return last ~= nil and last.state == "running" end
  return last and (code == "Klcm" and last.command or code == "Klex" and last.exit_status) or nil
end

-- The application is an empty table, every other object has a class.
local function is_object(value) return type(value) == "table" and (value.class ~= nil or next(value) == nil) end
local function code_of(value) return type(value) == "table" and value.code or nil end

-- What a reference means: one object, a list (`every pane`), or the value of a property.
function Script:resolve(value, it)
  if value == nil then return { } end -- the application
  if type(value) ~= "table" then return value end
  if value.place == "exmn" then return it or stop("There is no it here.", no_object) end
  if value.place == "ccnt" then return it and it.parent or {} end
  if is_list(value) then
    local all = {}
    for index, item in ipairs(value) do all[index] = self:resolve(item, it) end
    return all, true
  end
  local wanted = value.object
  if not wanted then return value end
  local container, many = self:resolve(wanted.from, it)
  local want, form, key = code_of(wanted.want), code_of(wanted.form), wanted.seld
  local function each(action)
    if not many then return action(container) end
    local all = {}
    for _, item in ipairs(container) do
      local found, several = action(item, nil)
      if several then for _, one in ipairs(found) do all[#all + 1] = one end else all[#all + 1] = found == nil and { code = "msng" } or found end
    end
    return all, true
  end
  if want == "prop" then
    local code = type(key) == "table" and key.code
    return each(function(object) return self:property(object, code) end)
  end
  local class = class_of[want]
  if not class then stop("Kiwi has windows, tabs, panes and settings.", no_object) end
  local function pick(object, all)
    if not is_object(object) then stop("This has no " .. class.name .. "s.", no_object) end
    if form == "name" and class.name == "setting" and not object.class then return { class = class, id = self:ask("settings-get", { name = text_of(key) }).name } end
    local function none(what) stop("There is no " .. class.name .. " " .. what .. ".", no_object) end
    if form == "rele" then -- `pane after pane 1`
      if object.class ~= class or class.name == "setting" then none("there") end
      local beside = object.tab and object.tab.panes or object.parent and object.parent.tabs or self:tree()
      for index, item in ipairs(beside) do if item == object then return beside[index + (type(key) == "table" and key.code == "next" and 1 or -1)] or none("there") end end
    end
    all = all or self:elements(object, class)
    local function at(index)
      if type(index) ~= "number" or index % 1 ~= 0 or index == 0 then stop("Number the " .. class.name .. "s from 1.", no_object) end
      return index > 0 and index or #all + index + 1
    end
    if form == "ID  " then
      for _, item in ipairs(all) do if item.id == key or text_of(item.id) == text_of(key) then return item end end
      return none("with the number " .. tostring(text_of(key)))
    elseif form == "name" then
      for _, item in ipairs(all) do if self:property(item, "pnam") == key then return item end end
      return none("named " .. tostring(text_of(key)))
    elseif form == "indx" then
      if type(key) == "table" then
        local place = key.place or key.code
        if place == "all " then return all, true end
        local index = place == "firs" and 1 or place == "last" and #all or place == "midd" and math.ceil(#all / 2) or place == "any " and math.random(math.max(1, #all))
        return all[index or 0] or none("there")
      end
      return all[at(key)] or none(key < 0 and "there" or text_of(key))
    elseif form == "rang" and type(key) == "table" and key.range then
      local function edge(which)
        local found = self:resolve(key.range[which], object)
        if type(found) == "number" then return at(found) end
        for index, item in ipairs(all) do if type(found) == "table" and item.id == found.id then return index end end
        return none("there")
      end
      local first, last, found = edge("first"), edge("last"), {}
      if first > last then first, last = last, first end
      if not all[first] or not all[last] then none("there") end
      for index = first, last do found[#found + 1] = all[index] end
      return found, true
    elseif form == "test" then
      local found = {}
      for _, item in ipairs(all) do if self:test(key, item) then found[#found + 1] = item end end
      return found, true
    end
    return stop("Kiwi cannot find a " .. class.name .. " this way.", no_object)
  end
  if many and (#container == 0 or type(container[1]) == "table" and container[1].class == class) then return pick({}, container) end -- one of those found, as in `first pane whose`
  return each(pick)
end

-- Whether `it` passes a `whose` test.
function Script:test(test, it)
  if type(test) ~= "table" then stop("Kiwi cannot read this test.", bad_type) end
  if test.logic then
    local operator, terms = code_of(test.logic.operator), test.logic.terms
    if type(terms) ~= "table" then stop("Kiwi cannot read this test.", bad_type) end
    if operator == "NOT " then return not self:test(is_list(terms) and terms[1] or terms, it) end
    for _, term in ipairs(terms) do
      local passed = self:test(term, it)
      if operator == "OR  " and passed then return true elseif operator == "AND " and not passed then return false end
    end
    return operator == "AND "
  end
  if not test.compare then
    local value = self:resolve(test, it)
    if type(value) ~= "boolean" then stop("Kiwi cannot read this test.", bad_type) end
    return value
  end
  local operator = code_of(test.compare.operator)
  local left, right = self:resolve(test.compare.left, it), self:resolve(test.compare.right, it)
  if type(left) == "table" and left.class and type(right) == "table" then return operator == "=   " and left.id == right.id and left.class == right.class end
  if missing(left) or missing(right) then return operator == "=   " and missing(left) and missing(right) end
  if type(left) ~= type(right) then left, right = text_of(left), text_of(right) end
  if type(left) == "string" and type(right) == "string" then left, right = left:lower(), right:lower() end -- as AppleScript compares
  if operator == "=   " then return left == right end
  if type(left) ~= type(right) or type(left) ~= "string" and type(left) ~= "number" then stop("These cannot be compared.", bad_type) end
  if operator == ">   " then return left > right elseif operator == ">=  " then return left >= right elseif operator == "<   " then return left < right elseif operator == "<=  " then return left <= right end
  left, right = tostring(left), tostring(right)
  if operator == "cont" then return left:find(right, 1, true) ~= nil elseif operator == "bgwt" then return left:sub(1, #right) == right elseif operator == "ends" then return right == "" or left:sub(-#right) == right end
  return stop("Kiwi does not know this comparison.", bad_type)
end

-- An answer as the native part writes it.
function Script:value(value)
  if value == nil then return { code = "msng" } end
  if type(value) ~= "table" then return value end
  if value.class then return specifier(value) end
  if value.code or value.type or value.object or value.record then return value end
  if is_list(value) then
    local all = {}
    for index, item in ipairs(value) do all[index] = self:value(item) end
    return Json.array(all)
  end
  local record = {}
  for key, item in pairs(value) do record[key == "name" and "=pnam" or key == "id" and "=ID  " or key == "text" and "=ctxt" or key] = self:value(item) end
  return { record = record }
end

-- Commands -----------------------------------------------------------------------------------------------------
-- A value from a script as the schema wants it.
function Script:argument(value, param)
  if type(value) == "table" and value.object then value = self:resolve(value) end
  if type(value) == "table" and value.class then value = value.id end
  if type(value) == "table" and value.file then value = value.file end
  if type(value) == "table" and value.code then value = choice_word[value.code] or words[value.code] or stop("Kiwi does not know this word here.", bad_type) end
  if type(value) == "table" and value.place then value = choice_word[value.place] or stop("Kiwi does not know this word here.", bad_type) end
  if not param then return value end
  if param.type == "string" then value = text_of(value)
  elseif param.type == "array" then
    value = is_list(value) and value or { value }
    for index, item in ipairs(value) do value[index] = text_of(item) end
    return Json.array(value)
  elseif (param.type == "integer" or param.type == "number") and type(value) == "string" then value = tonumber(value) or value end
  return value
end

-- The window, tab or pane that a command means: the one given, that of the `tell` around it, or the current one.
function Script:target(given, subject, class)
  local object, many
  if not missing(given) then object, many = self:resolve(given)
  elseif type(subject) == "table" and subject.object then object, many = self:resolve(subject) end
  if many and #object == 1 then object, many = object[1], false end
  if many then stop("Give one " .. class .. " at a time.", bad_type) end
  if type(object) == "number" then stop("Write " .. class .. " id " .. text_of(object) .. ".", bad_type) end
  if object ~= nil and not is_object(object) then stop("This is no " .. class .. ".", bad_type) end
  if object == nil or not object.class then
    object = self:property({}, "KcWn")
  end
  local name = object.class.name
  if name == class then return object end
  if class == "pane" then return name == "window" and object.current.current or name == "tab" and object.current or stop("This needs a pane.", bad_type) end
  return name == "tab" and object.parent or name == "pane" and object.window or stop("This needs a window.", bad_type)
end

local function perform(self, message)
  local event, given, subject = message.event, message.parameters, message.subject
  local direct = given["----"]
  if event == "coregetd" then return self:resolve(direct) end
  if event == "coredoex" then
    local ok, found, many = pcall(self.resolve, self, direct)
    if ok then return found ~= nil and not (many and #found == 0) end
    if type(found) == "table" and found.number ~= no_object then error(found, 0) end
    return false
  end
  if event == "corecnte" then
    local class = type(given.kocl) == "table" and class_of[given.kocl.code]
    local object, many = self:resolve(direct)
    if class and (not many or #object == 0 or object[1].class ~= class) then
      local total = 0
      for _, item in ipairs(many and object or { object }) do total = total + #self:elements(item, class) end
      return total
    end
    return many and #object or 1
  end
  if event == "coresetd" then
    local reference = type(direct) == "table" and direct.object
    local code = reference and type(reference.want) == "table" and reference.want.code == "prop" and type(reference.seld) == "table" and reference.seld.code
    if not code then stop("Only properties can be set.", cannot_set) end
    local object, many = self:resolve(reference.from)
    local property = not many and object.class and object.class.by_code[code]
    if not property or not property[5] then stop(many and "Set them one at a time." or "This cannot be set.", cannot_set) end
    local value = self:argument(given.data)
    if type(value) == "table" then stop("This needs text.", bad_type) end
    if object.class.name == "pane" then return "rename", { pane_id = object.id, title = text_of(value) or "" }, function() return nil, true end end
    return "settings-set", { name = object.id, value = text_of(value) }, function() return nil, true end
  end
  if event == Script.control_event then
    local action, fields = Schema.by_name[type(direct) == "string" and direct or ""], {}
    if not action then stop("Kiwi has no action named " .. tostring(text_of(direct)) .. ". kiwi ctl help lists them.", bad_type) end
    for code, value in pairs(type(given.Kdat) == "table" and given.Kdat.record or {}) do
      if code ~= "usrf" then value = { [words[code] or code] = value } end
      for name, item in pairs(value) do
        local param = action.by_name[name:lower():gsub("[ %-]", "_")]
        if not param then stop(action.name .. " has no field named " .. name .. ".", bad_type) end
        fields[param.name] = self:argument(item, param)
      end
    end
    return action.name, fields
  end
  local command = command_of[event] or stop("Kiwi does not know this command.", unknown_event)
  local action, fields = command[3], {}
  if command.direct == "object" then
    local object, many = self:resolve(not missing(direct) and direct or subject)
    if many and #object == 1 then object, many = object[1], false end
    if many or type(object) ~= "table" or not object.class or object.class.name == "setting" then stop("Give one window, tab or pane.", bad_type) end
    local name = object.class.name
    if name == "pane" then return action, { pane_id = object.id }, function() return nil, true end end
    if name == "tab" then return action == "close" and "close-tab" or "focus-tab", { window_id = object.parent.id, tab_id = object.id }, function() return nil, true end end
    if action == "close" then return "close-window", { window_id = object.id }, function() return nil, true end end
    return "focus", { pane_id = object.current.current.id }, function() return nil, true end
  end
  local spec = Schema.by_name[action]
  local function set(param, value)
    if param.object then
      if param.all and missing(value) then return end
      fields[param[3]] = self:target(value, subject, param.object).id
    elseif not missing(value) then fields[param[3]] = self:argument(value, spec.by_name[param[3]]) end
  end
  if type(command.direct) == "string" then set({ nil, nil, command.direct }, direct) elseif command.direct then set(command.direct, direct) end
  for index = 4, #command do set(command[index], given[command[index][2]]) end
  return action, fields, function(result)
    if type(result.output) == "string" then result.output = result.output:gsub("\n$", "") end -- as `do shell script` does
    if command.result == "window" then return { object = { want = "cwin", form = "ID  ", seld = result.window_id } }
    elseif command.result == "pane" then
      if result.pane_id then return { object = { want = "Kpan", form = "ID  ", seld = result.pane_id } } end
      return { object = { want = "cwin", form = "ID  ", seld = result.window_id } } -- a tab of AppKit's is a window here
    elseif command.result then return result[command.result] end
    return result
  end
end

-- Answers `message`, an event from the native part. Returns the reply, or nil when it has to wait.
function Script:handle(message)
  self.known = nil
  local function guarded(action, ...)
    local result = { pcall(action, ...) }
    if result[1] then return unpack(result, 2, 5) end
    local problem = result[2]
    if type(problem) ~= "table" or not problem.message then
      io.stderr:write("Kiwi AppleScript failed: ", tostring(problem), "\n")
      problem = { message = "Kiwi could not do this.", number = failed }
    end
    return { failed = { id = message.id, error = problem.message, number = problem.number } }
  end
  if not message.client then
    local action, fields, shape = guarded(perform, self, message)
    if type(action) == "table" and action.failed then return action.failed end
    if type(fields) ~= "table" or not Schema.by_name[action] then
      local value = guarded(self.value, self, action)
      return type(value) == "table" and value.failed or { id = message.id, value = value }
    end
    message.client, message.action, message.fields, message.shape = {}, action, fields, shape or function(result) return result end
  end
  local result = guarded(self.ask, self, message.action, message.fields, message.client)
  if result == nil then return nil end
  if result.failed then return result.failed end
  local value, silent = message.shape(result)
  return silent and { id = message.id } or { id = message.id, value = self:value(value) }
end

-- Takes new events and looks again at those that wait.
function Script:pump()
  local now
  for event in self.take do
    local ok, message = pcall(Json.decode, event)
    if ok then
      local reply = self:handle(message)
      if reply then self.reply(Json.encode(reply)) else self.waiting[#self.waiting + 1] = message end
    end
  end
  if #self.waiting == 0 then return end
  now = self.clock()
  if self.looked and now - self.looked < 0.05 then return end
  self.looked = now
  for index = #self.waiting, 1, -1 do
    local reply = self:handle(self.waiting[index])
    if reply then table.remove(self.waiting, index); self.reply(Json.encode(reply)) end
  end
end

-- Forgets what waits; the native part has told the scripts.
function Script:stop()
  for _, message in ipairs(self.waiting) do self.control():forget_waiting(message.client) end
  self.waiting = {}
end

-- The dictionary -----------------------------------------------------------------------------------------------
function Script.dictionary()
  local lines = { '<?xml version="1.0" encoding="UTF-8"?>', '<!DOCTYPE dictionary SYSTEM "file://localhost/System/Library/DTDs/sdef.dtd">', "<!-- Written by script/control-api-docs from src/kiwi/app/apple_script.lua. -->", '<dictionary title="Kiwi Automation">' }
  local function put(depth, text) lines[#lines + 1] = ("  "):rep(depth) .. text end
  local function safe(text) return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"):gsub("`", "")) end
  local types = { string = "text", integer = "integer", number = "real", boolean = "boolean" }
  local function parameter(tag, head, param, schema, optional)
    local set = schema and schema.enum and Script.choices[schema.name]
    local kind = param.object or set and set.name or schema and types[schema.type]
    local words = param.object and (param.all and "Only this " or "The ") .. param.object .. (param.all and "." or ". Without it the one of the tell block, or the current one.") or schema.description
    local open = "<" .. tag .. head .. (kind and ' type="' .. kind .. '"' or "") .. (optional and ' optional="yes"' or "") .. ' description="' .. safe(words) .. '"'
    if kind then return put(3, open .. "/>") end
    put(3, open .. ">"); put(4, '<type type="text" list="yes"/>'); put(4, '<type type="text"/>'); put(3, "</" .. tag .. ">")
  end
  put(1, '<suite name="Kiwi Automation" code="Kiwi" description="Kiwi\'s windows, tabs, panes and settings, and what can be done with them.">')
  put(2, '<command name="count" code="corecnte" description="Count windows, tabs, panes or settings.">')
  put(3, '<direct-parameter type="specifier" description="Where to count."/>'); put(3, '<parameter name="each" code="kocl" type="type" optional="yes" description="What to count."/>')
  put(3, '<result type="integer" description="How many there are."/>'); put(2, "</command>")
  put(2, '<command name="exists" code="coredoex" description="Whether something exists.">'); put(3, '<direct-parameter type="any" description="What to look for."/>')
  put(3, '<result type="boolean" description="Whether it exists."/>'); put(2, "</command>")
  for _, command in ipairs(Script.commands) do
    local spec = Schema.by_name[command[3]]
    put(2, '<command name="' .. command[1] .. '" code="' .. command[2] .. '" description="' .. safe(command.description or spec.summary) .. " Needs the " .. spec.permission .. (command[3] == "run-command" and " and content permissions" or " permission") .. '.">')
    if command.direct == "object" then put(3, '<direct-parameter type="specifier" description="The window, tab or pane."/>')
    elseif type(command.direct) == "string" then parameter("direct-parameter", "", {}, spec.by_name[command.direct])
    elseif command.direct then parameter("direct-parameter", "", command.direct, nil, true) end
    for index = 4, #command do
      local param, schema = command[index], spec.by_name[command[index][3]]
      parameter("parameter", ' name="' .. param[1] .. '" code="' .. param[2] .. '"', param, schema, param.object or not schema.required)
    end
    if command.direct ~= "object" then
      local kind = command.result == "window" and "window" or command.result == "pane" and "pane" or (command.result == "output" or command.result == "text") and "text" or command.result == "panes" and "any" or "record"
      put(3, '<result type="' .. kind .. '" description="' .. safe((kind == "window" or kind == "pane") and "The new " .. kind .. "." or spec.result) .. '"/>')
    end
    put(2, "</command>")
  end
  put(2, '<command name="control" code="' .. Script.control_event .. '" description="Any other action of Kiwi\'s control API, which docs/CONTROL_API.md lists. It needs the permission named there.">')
  put(3, '<direct-parameter type="text" description="The action, such as settings-list."/>'); put(3, '<parameter name="with data" code="Kdat" type="record" optional="yes" description="Its fields, such as {query:&quot;font&quot;}."/>')
  put(3, '<result type="any" description="What it returns."/>'); put(2, "</command>")
  for _, param in ipairs({ "for", "direction", "scope" }) do
    local set = Script.choices[param]
    put(2, '<enumeration name="' .. set.name .. '" code="' .. set.code .. '">')
    for _, value in ipairs(({ ["for"] = { "prompt", "command", "text", "exit" }, direction = { "right", "down" }, scope = { "project", "shared" } })[param]) do
      put(3, '<enumerator name="' .. set[value][1] .. '" code="' .. set[value][2] .. '" description="' .. value .. '"/>')
    end
    put(2, "</enumeration>")
  end
  local function class(name, code, description, properties, elements)
    put(2, '<class name="' .. name .. '" code="' .. code .. '" description="' .. description .. '">')
    for _, property in ipairs(properties) do
      put(3, '<property name="' .. property[1] .. '" code="' .. property[2] .. '" type="' .. property[3] .. '"' .. (property[5] and "" or ' access="r"') .. ' description="' .. safe(property[4]) .. '"/>')
    end
    for _, element in ipairs(elements) do put(3, '<element type="' .. element .. '" access="r"/>') end
    put(2, "</class>")
  end
  class("application", "capp", "Kiwi.", Script.application, { "window", "tab", "pane", "setting" })
  for _, item in ipairs(Script.classes) do class(item.name, item.code, item.description, item.properties, item.elements) end
  put(1, "</suite>")
  put(1, '<suite name="Kiwi Actions" code="KiwA" description="Simple commands for the active window, from before Kiwi had objects.">')
  for _, command in ipairs(Script.fixed) do
    put(2, '<command name="' .. command[1] .. '" code="' .. command[2] .. '" description="' .. command[3] .. '">')
    put(3, '<result type="boolean" description="Whether Kiwi accepted the action."/>'); put(2, "</command>")
  end
  put(1, "</suite>"); lines[#lines + 1] = "</dictionary>"
  return table.concat(lines, "\n") .. "\n"
end

return Script
