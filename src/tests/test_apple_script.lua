local AppleScript = require("kiwi.app.apple_script")
local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Schema = require("kiwi.app.control_schema")

local function code(value) return { code = value } end
local function object(want, form, key, from) return { object = { want = code(want), form = code(form), seld = key, from = from } } end
local function pane(key, from) return object("Kpan", "indx", key, from) end
local function property(name, from) return object("prop", "prop", code(name), from) end

-- Two windows: window 1 with tabs 1 (panes 1, 2) and 2 (pane 3), window 2 with pane 4. Window 2 was used last.
local function setup(access)
  local asked, now = {}, 0
  local windows = { { id = 1, tabs = { { id = 1, active = true, zoomed = false, panes = { { id = 1, title = "one", cwd = "/a" }, { id = 2, title = "Two", active = true } } }, { id = 2, panes = { { id = 3, active = true } } } } },
    { id = 2, tabs = { { id = 1, active = true, panes = { { id = 4, active = true, title = "four" } } } } } }
  local control = { respond = function(_, packet, client)
    local request = Json.decode(packet)
    asked[#asked + 1] = request
    for _, permission in pairs({ Schema.needs(Schema.by_name[request.action], request) }) do
      if not client.access[permission] then return Json.encode({ error = request.action .. " needs the " .. permission .. " permission, and this Kiwi was started without it", code = "denied" }) end
    end
    local valid, reason, problem = Schema.validate(request)
    if not valid then return Json.encode({ error = reason, code = problem }) end
    if request.action == "list" then return Json.encode({ result = { windows = windows } }) end
    if request.action == "run-command" and now < 1 then return nil, 9 end
    return Json.encode({ result = { pane_id = request.pane_id, output = "ok", name = request.name, settings = {}, commands = {} } })
  end, forget_waiting = function(_, client) client.forgotten = true end }
  local queue, replies = {}, {}
  local script = AppleScript.new({ access = access or "full", control = function() return control end, front = function() return 2 end, clock = function() return now end, version = "9",
    take = function() return table.remove(queue, 1) end, reply = function(answer) replies[#replies + 1] = Json.decode(answer) end })
  local function send(event, parameters, subject) return script:handle({ id = 1, event = event, parameters = parameters or {}, subject = subject }) end
  local function get(reference) local answer = send("coregetd", { ["----"] = reference }); return answer.value, answer.number, answer.error end
  return { script = script, send = send, get = get, asked = asked, queue = queue, replies = replies, later = function(time) now = time end }
end

return {
  apple_script_dictionary_is_current_and_its_codes_are_unique = function()
    local file = assert(io.open("packaging/macos/Kiwi.sdef", "rb"))
    local text = file:read("*a"); file:close()
    Assert.truthy(text == AppleScript.dictionary(), "run script/control-api-docs")
    local seen = {}
    for name, event in text:gmatch('<command name="([^"]+)" code="([^"]+)"') do Assert.equal(#event, 8, name); Assert.equal(seen[event], nil, name); seen[event] = name end
    -- Compiled scripts hold these for ever.
    for event, name in pairs({ KiwiNWdw = "new terminal window", KiwiNTab = "new terminal tab", KiwiNTxt = "next terminal tab", KiwiCPne = "close terminal pane", KiwiSRgt = "split terminal right",
      KiwiSDwn = "split terminal down", KiwiRcfg = "reload Kiwi configuration", KiwiOcfg = "open Kiwi configuration", KiwiKRun = "run command", KiwiKTxt = "send text", KiwiKKey = "press keys",
      KiwiKWai = "wait until", KiwiKOut = "get output", KiwiKFnd = "search panes", KiwiKOWd = "open window", KiwiKOTb = "open tab", KiwiKSpl = "split", KiwiKFoc = "focus", coreclos = "close",
      KiwiKNot = "notify", KiwiKNRd = "read notes", KiwiKNAd = "add note", KiwiKAct = "run action", KiwiKCtl = "control" }) do Assert.equal(seen[event], name) end
    for _, command in ipairs(AppleScript.commands) do
      local spec = assert(Schema.by_name[command[3]], command[1])
      local codes = {}
      for index = 4, #command do local param = command[index]; Assert.truthy(#param[2] == 4 and not codes[param[2]] and spec.by_name[param[3]], command[1] .. " " .. param[1]); codes[param[2]] = true end
      for _, param in ipairs(spec.params) do -- what an action must have can be given
        local offered = not param.required or command.direct == param.name or command.direct == "object" or type(command.direct) == "table" and command.direct[3] == param.name
        for index = 4, #command do offered = offered or command[index][3] == param.name end
        Assert.truthy(offered, command[1] .. " cannot give " .. param.name)
      end
    end
    for _, class in ipairs(AppleScript.classes) do for _, item in ipairs(class.properties) do Assert.equal(#item[2], 4, item[1]) end end
  end,

  apple_script_finds_objects_by_every_kind_of_reference = function()
    local t = setup()
    local function id(reference) return (t.get(property("ID  ", reference))) end
    local function ids(reference) return table.concat(id(reference), " ") end
    Assert.equal(id(object("cwin", "indx", 1)), 2) -- the one used last comes first
    Assert.equal(id(pane(2, object("Ktab", "indx", 1, object("cwin", "ID  ", 1)))), 2)
    Assert.equal(id(pane(-1, object("cwin", "ID  ", 1))), 3); Assert.equal(id(pane({ place = "last" })), 3); Assert.equal(id(pane({ place = "firs" })), 4)
    Assert.equal(ids(pane({ place = "all " })), "4 1 2 3"); Assert.equal(ids(pane({ place = "all " }, object("Ktab", "indx", { place = "all " }, object("cwin", "ID  ", 1)))), "1 2 3")
    Assert.equal(ids(pane(1, object("cwin", "indx", { place = "all " }))), "4 1")
    Assert.equal(id(object("Kpan", "name", "Two")), 2)
    Assert.equal(ids(object("Kpan", "rang", { range = { first = pane(2, { place = "ccnt" }), last = 3 } })), "1 2")
    Assert.equal(id(object("Kpan", "rele", code("next"), object("Kpan", "ID  ", 1))), 2); Assert.equal(id(object("Kpan", "rele", code("prev"), object("Kpan", "ID  ", 2))), 1)
    local function test(operator, left, right) return { compare = { operator = code(operator), left = left, right = right } } end
    local named = property("pnam", { place = "exmn" })
    Assert.equal(ids(object("Kpan", "test", test("bgwt", named, "TW"))), "2")
    Assert.equal(ids(object("Kpan", "test", { logic = { operator = code("OR  "), terms = { test("=   ", named, "one"), test(">   ", property("ID  ", { place = "exmn" }), 3) } } })), "4 1")
    Assert.equal(ids(object("Kpan", "test", { logic = { operator = code("NOT "), terms = { property("Kact", { place = "exmn" }) } } })), "1")
    Assert.equal(id(pane(1, object("Kpan", "test", test("=   ", named, "two")))), 2)
    local value = t.get(pane(1))
    Assert.equal(value.object.want, "Kpan"); Assert.equal(value.object.seld, 4); Assert.equal(value.object.from, nil)
    value = t.get(object("Ktab", "ID  ", 2, object("cwin", "ID  ", 1)))
    Assert.equal(value.object.from.object.seld, 1) -- a tab's number counts within its window
    Assert.equal(t.get(property("Kcwd", object("Kpan", "ID  ", 2))).code, "msng")
    for _, reference in ipairs({ pane(0), pane(9), pane(1.5), pane("x"), object("Kpan", "ID  ", 77), object("zzzz", "indx", 1), pane(1, pane(1)), property("zzzz", pane(1)), object("Kpan", "zzzz", 1), property("pnam", "text"),
      object("Kpan", "rang", 4), object("Kpan", "rele", 4, pane(1)), object("Kpan", "test", 4) }) do Assert.truthy(select(2, t.get(reference)) ~= nil, Json.encode(reference)) end
    Assert.equal(t.send("coredoex", { ["----"] = pane(9) }).value, false); Assert.equal(t.send("coredoex", { ["----"] = pane(4) }).value, true)
    Assert.equal(t.send("corecnte", { kocl = code("Kpan") }).value, 4); Assert.equal(t.send("corecnte", { ["----"] = object("cwin", "ID  ", 1), kocl = code("Ktab") }).value, 2)
  end,

  apple_script_commands_reach_the_pane_that_is_meant = function()
    local t = setup()
    local function last() return t.asked[#t.asked] end
    t.later(5)
    t.send("KiwiKTxt", { ["----"] = "x" }); Assert.equal(last().pane_id, 4) -- none named: the current one
    t.send("KiwiKTxt", { ["----"] = "x" }, object("Ktab", "ID  ", 2, object("cwin", "ID  ", 1))); Assert.equal(last().pane_id, 3) -- tell tab 2 of window id 1
    t.send("KiwiKTxt", { ["----"] = 7, Kinp = object("Kpan", "ID  ", 1), Kret = true }); Assert.equal(last().pane_id, 1); Assert.equal(last().text, "7"); Assert.equal(last().enter, true)
    t.send("KiwiKKey", { ["----"] = "enter" }); Assert.equal(last().keys[1], "enter")
    t.send("KiwiKFnd", { ["----"] = "x" }); Assert.equal(last().pane_id, nil)
    Assert.equal(t.send("KiwiKSpl", { ["----"] = pane(1), Kdir = code("KeDn") }).value.object.want, "Kpan"); Assert.equal(last().direction, "down")
    t.send("coreclos", { ["----"] = object("Ktab", "indx", 1, object("cwin", "ID  ", 1)) }); Assert.equal(last().action, "close-tab"); Assert.equal(last().window_id, 1)
    Assert.truthy(t.send("coreclos", {}).error); Assert.truthy(t.send("coreclos", { ["----"] = pane({ place = "all " }) }).error) -- never by accident
    t.send("coresetd", { ["----"] = property("pnam", object("Kpan", "ID  ", 2)), data = "New" }); Assert.equal(last().title, "New")
    Assert.equal(t.send("coresetd", { ["----"] = property("Kpid", pane(1)), data = 1 }).number, -10006)
    t.send("KiwiKCtl", { ["----"] = "search", Kdat = { record = { ctxt = "a", usrf = { Pane_ID = object("Kpan", "ID  ", 2) } } } }); Assert.equal(last().text, "a"); Assert.equal(last().pane_id, 2)
    Assert.equal(t.send("KiwiXXXX").number, -1708)
    Assert.equal(setup("state,control").send("KiwiKTxt", { ["----"] = "x" }).number, -10004)
    Assert.equal(setup("state,control").send("KiwiKRun", { ["----"] = "x" }).number, -10004)
  end,

  apple_script_answers_a_waiting_event_once_and_survives_broken_ones = function()
    local t = setup()
    t.queue[1] = "{"
    t.queue[2] = Json.encode({ id = 3, event = "KiwiKRun", parameters = { ["----"] = "make" } })
    t.queue[3] = Json.encode({ id = 4, event = "coregetd", parameters = { ["----"] = property("pnam") } })
    t.script:pump(); Assert.equal(#t.replies, 1); Assert.equal(t.replies[1].id, 4); Assert.equal(t.replies[1].value, "Kiwi")
    t.later(2); t.script:pump(); t.script:pump()
    Assert.equal(#t.replies, 2); Assert.equal(t.replies[2].id, 3); Assert.equal(t.replies[2].value.record.output, "ok"); Assert.equal(#t.script.waiting, 0)
    t = setup(); t.queue[1] = Json.encode({ id = 5, event = "KiwiKRun", parameters = { ["----"] = "make" } }); t.script:pump()
    local waiting = t.script.waiting[1]; t.script:stop(); Assert.truthy(waiting.client.forgotten); Assert.equal(#t.script.waiting, 0)
    -- Whatever a program puts together, there is an answer and no Lua error.
    local seed = 11
    local function pick(count) seed = (seed * 16807) % 2147483647; return seed % count + 1 end
    local events = {}; for name in AppleScript.events():gmatch("[^\n]+") do events[#events + 1] = name end
    local names = { "Kpan", "Ktab", "cwin", "Kset", "prop", "indx", "ID  ", "name", "rang", "test", "rele", "next", "pnam", "KcPn", "KcTb", "pALL", "=   ", "cont", "AND ", "NOT ", "KeDn" }
    local function any(depth)
      local kind = pick(depth > 4 and 5 or 12)
      if kind == 1 then return pick(5) - 2 elseif kind == 2 then return "x" elseif kind == 3 then return true elseif kind == 4 then return code(names[pick(#names)]) elseif kind == 5 then return { place = ({ "all ", "last", "exmn", "ccnt", "any " })[pick(5)] }
      elseif kind == 6 then return { any(depth + 1), any(depth + 1) } elseif kind == 7 then return { range = { first = any(depth + 1), last = any(depth + 1) } } elseif kind == 8 then return { compare = { operator = any(5), left = any(depth + 1), right = any(depth + 1) } }
      elseif kind == 9 then return { logic = { operator = any(5), terms = any(depth + 1) } } elseif kind == 10 then return { record = { pnam = any(depth + 1), usrf = { text = any(depth + 1) } } } end
      return { object = { want = code(names[pick(#names)]), form = code(names[pick(#names)]), seld = any(depth + 1), from = pick(3) > 1 and any(depth + 1) or nil } }
    end
    t = setup(); t.later(2)
    for round = 1, 4000 do
      local event, parameters = events[pick(#events)], {}
      for _, key in ipairs({ "----", "data", "kocl", "Kinp", "Kdat", "Kdir" }) do if pick(3) > 1 then parameters[key] = any(0) end end
      local answer = t.send(event, parameters, pick(3) == 1 and any(0) or nil)
      Assert.truthy(answer and answer.id == 1 and answer.error ~= "Kiwi could not do this.", round .. " " .. event .. " " .. Json.encode(parameters))
      Json.encode(answer)
    end
  end,
}
