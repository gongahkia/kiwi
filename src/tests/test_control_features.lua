local Actions = require("kiwi.app.actions")
local Assert = require("tests.assert")
local Cli = require("kiwi.app.control_cli")
local Client = require("kiwi.control")
local Control = require("kiwi.app.workspace_control")
local Features = require("kiwi.app.control_features")
local Json = require("kiwi.json")
local Mcp = require("kiwi.app.control_mcp")
local Schema = require("kiwi.app.control_schema")
local Scripting = require("kiwi.app.scripting")

local Commands = require("kiwi.app.control_commands")

local function set(list) local found = {}; for _, item in ipairs(list) do found[item.name] = true end; return found end
local function control_with(access)
  local control = Control.new({ controllers = {}, controller = function() end, reload_configuration = function() end })
  control.access = assert(Schema.access(access))
  return control
end
local function respond(control, action, fields)
  fields = fields or {}; fields.version, fields.action = 1, action
  return Json.decode(control:respond(Json.encode(fields), {}))
end

return {
  control_every_product_action_is_offered_or_has_a_reason = function()
    local known, permissions = {}, set(Schema.permissions)
    for _, name in ipairs(Actions.names()) do
      known[name] = true
      Assert.truthy((Features.product[name] ~= nil) ~= (Features.refused[name] ~= nil), name .. " needs a permission or a reason in kiwi.app.control_features")
    end
    for name, permission in pairs(Features.product) do Assert.truthy(known[name] and permissions[permission], name) end
    for name in pairs(Features.refused) do Assert.truthy(known[name], name) end
  end,

  control_every_entry_has_a_permission_and_words = function()
    local permissions = set(Schema.permissions)
    for _, action in ipairs(Schema.actions) do
      Assert.truthy(permissions[action.permission], action.name .. " has no permission")
      Assert.truthy(#action.summary > 0 and #action.result > 0, action.name)
      for _, param in ipairs(action.params) do Assert.truthy(param.description, action.name .. " " .. param.name) end
      Assert.truthy(type(Client[(action.name:gsub("%-", "_"))]) == "function", action.name .. " has no client method")
    end
    for _, event in ipairs(Schema.events) do for _, field in ipairs(event.fields) do Assert.truthy(field.description, event.name .. " " .. field.name) end end
  end,

  control_the_reference_is_current = function()
    local file = assert(io.open("docs/CONTROL_API.md", "rb"))
    local text = file:read("*a"); file:close()
    Assert.truthy(text == require("kiwi.app.control_docs")(), "run script/control-api-docs")
  end,

  control_access_is_enforced_before_anything_runs = function()
    local control = control_with("read-only")
    for _, action in ipairs(Schema.actions) do
      if action.permission ~= "state" and action.permission ~= "content" then
        local fields = {}
        for _, param in ipairs(action.params) do
          if param.required then fields[param.name] = param.type == "integer" and 1 or param.type == "array" and { "x" } or param.enum and param.enum[1] or param.absolute_path and "/" or "x" end
        end
        Assert.equal(respond(control, action.name, fields).code, "denied", action.name)
      end
    end
    Assert.truthy(respond(control, "list").result)
    Assert.equal(respond(control_with("settings"), "settings-set", { name = "script", value = "/x" }).code, "denied")
    Assert.equal(respond(control_with("settings"), "settings-set", { name = "font-size", value = "9" }).code, "unavailable")
    Assert.equal(respond(control_with("control"), "run-action", { window_id = 1, name = "paste" }).code, "denied")
    Assert.equal(respond(control_with("control"), "run-action", { window_id = 1, name = "lua:anything" }).code, "denied")
    Assert.equal(Schema.access("everything"), nil)
    Assert.equal(Schema.access(""), nil)
  end,

  control_errors_have_a_documented_code = function()
    local control, codes = control_with("full"), set(Schema.errors)
    for _, case in ipairs({ { "focus", { pane_id = 1 }, "not-found" }, { "focus", {}, "invalid-request" }, { "teleport", {}, "unknown-action" },
      { "events", { wait = 1 }, "invalid-request" }, { "inbox", {}, "unavailable" }, { "describe", { name = "x" }, "not-found" } }) do
      local code = respond(control, case[1], case[2]).code
      Assert.equal(code, case[3], case[1]); Assert.truthy(codes[code])
    end
    Assert.equal(Json.decode(control:respond("{", {})).code, "invalid-request")
    Assert.equal(Json.decode(control:respond('{"version":9,"action":"list"}', {})).code, "unsupported-version")
  end,

  control_command_line_is_read_from_the_schema = function()
    local spec = Schema.by_name["settings-set"]
    Assert.equal(Cli.usage(spec), "settings-set NAME VALUE [--add | --no-add]")
    local params = assert(Cli.params(spec, { "font-size", "13", "--add" }, 1))
    Assert.equal(params.name, "font-size"); Assert.equal(params.value, "13"); Assert.equal(params.add, true)
    Assert.equal(assert(Cli.params(spec, { "--", "a", "--b" }, 1)).value, "--b")
    for _, words in ipairs({ { "a" }, { "a", "b", "c" }, { "a", "b", "--nope" } }) do Assert.equal(Cli.params(spec, words, 1), nil) end
    Assert.equal(Cli.usage(Schema.by_name["send-keys"]), "send-keys PANE_ID KEY...")
    Assert.equal(table.concat(assert(Cli.params(Schema.by_name["send-keys"], { "1", "up", "up", "enter" }, 1)).keys, " "), "up up enter")
    Assert.equal(Cli.near("run-comand")[1], "run-command"); Assert.equal(Cli.near("setting-list")[1], "settings-list"); Assert.equal(#Cli.near("teleport"), 0)
    Assert.truthy(Cli.welcome({}):find("kiwi --control dev", 1, true))
    Assert.truthy(Cli.welcome({ { name = "x", windows = { { tabs = { { panes = { {}, {} } } } } } }, { name = "y" } }):find("x +1 window, 2 panes\n  y +its panes may not be listed"))
    Assert.equal(Cli.tree({ { id = 1, tabs = { { id = 2, active = true, panes = { { id = 3, active = true, title = "a\27[31mb", cwd = "/h/me/x" }, { id = 4 } } } } } }, "/h/me"), "Window 1\n  Tab 2 (shown)\n   * pane 3    a [31mb  ~/x\n     pane 4\n")
    Assert.equal(assert(Cli.params(Schema.by_name.rewind, { "3", "--ago", "1.5" }, 1)).ago, 1.5)
    Assert.equal(Cli.params(Schema.by_name.rewind, { "three" }, 1), nil)
  end,

  mcp_offers_only_what_the_access_allows = function()
    local all, reading = Mcp.tools(assert(Schema.access("full"))), Mcp.tools(assert(Schema.access("read-only")))
    Assert.equal(#all, #Schema.actions - 1) -- describe is what tools/list is for
    for _, tool in ipairs(all) do for word in tool.description:gmatch("%l+%-[%l%-]+") do Assert.equal(Schema.by_name[word], nil, tool.name) end end
    Assert.truthy(#reading < #all)
    for _, tool in ipairs(reading) do Assert.equal(tool.annotations.readOnlyHint, true) end
    Assert.equal(Mcp.answer(nil, {}, '{"jsonrpc":"2.0","method":"notifications/initialized"}'), nil)
  end,

  mcp_answers_every_malformed_message_with_one_error = function()
    local full = assert(Schema.access("full"))
    local function code(line) local answer = Json.decode(Mcp.answer(nil, full, line)); return answer.error and answer.error.code or answer.result, answer.id end
    for line, wanted in pairs({ ["{"] = -32700, ["nul"] = -32700, ["[]"] = -32600, ["7"] = -32600, ['"x"'] = -32600, ["{}"] = -32600, ['{"id":1}'] = -32600, ['{"id":{},"method":"ping"}'] = -32600,
      ['{"id":true,"method":"ping"}'] = -32600, ['{"id":1,"method":{}}'] = -32600, ['{"id":1,"method":"nope"}'] = -32601, ['{"id":1,"method":"tools/call"}'] = -32602,
      ['{"id":1,"method":"tools/call","params":{"name":{}}}'] = -32602, [("["):rep(400)] = -32700 }) do Assert.equal(code(line), wanted, line:sub(1, 60)) end
    Assert.equal(select(2, code('{"id":"a\\u0000b","method":"nope"}')), "a\0b")
    for _, line in ipairs({ '{"method":"notifications/cancelled","params":{"requestId":1}}', '{"id":1,"result":{}}', '[{"method":"notifications/initialized"}]' }) do Assert.equal(Mcp.answer(nil, full, line), nil) end
    -- Several at once, as clients before 2025-06-18 may send.
    local batch = Json.decode(Mcp.answer(nil, full, '[{"id":1,"method":"ping"},{"method":"notifications/initialized"},5,{"id":2,"method":"ping"}]'))
    Assert.equal(#batch, 3); Assert.equal(batch[1].id, 1); Assert.equal(batch[2].error.code, -32600); Assert.equal(batch[3].id, 2)
    local many = {}; for index = 1, 40 do many[index] = '{"id":' .. index .. ',"method":"ping"}' end
    batch = Json.decode(Mcp.answer(nil, full, "[" .. table.concat(many, ",") .. "]"))
    Assert.equal(#batch, Mcp.maximum_batch + 1); Assert.equal(batch[#batch].error.code, -32600)
    -- Wrong arguments and missing permissions come back as the tool's own error, in the tools' words.
    local sent
    local client = { call = function(_, name, arguments) sent = { name = name, arguments = arguments }; return { ok = true } end }
    local function tool(access, name, arguments)
      local result = Json.decode(Mcp.answer(client, assert(Schema.access(access)), '{"id":1,"method":"tools/call","params":{"name":"' .. name .. '","arguments":' .. arguments .. '}}')).result
      return Json.decode(result.content[1].text), result.isError
    end
    Assert.equal(tool("full", "list", "[1]").error, "arguments must be an object")
    Assert.equal(tool("full", "list", '{"action":"close"}').code, "invalid-request")
    Assert.equal(tool("full", "send_text", '{"pane_id":1,"text":""}').error, "text must be 1 to 24576 bytes; for Return or Ctrl-C alone use send_keys")
    Assert.equal(tool("state", "run_command", '{"pane_id":1,"command":"x"}').code, "denied")
    Assert.equal(tool("state,input", "run_command", '{"pane_id":1,"command":"x"}').code, "denied") -- it also reads
    Assert.equal(sent, nil)
    Assert.equal(tool("full", "run_command", '{"pane_id":1,"command":"x"}').ok, true)
    Assert.equal(sent.name, "run-command"); Assert.equal(sent.arguments.maximum, 8000)
    tool("full", "settings_list", "null"); Assert.equal(sent.arguments.brief, true)
    tool("full", "settings_list", '{"query":"cursor"}'); Assert.equal(sent.arguments.brief, false)
  end,

  mcp_lines_survive_any_cut_and_never_keep_a_huge_one = function()
    local function read(pieces) local at = 0; return function() at = at + 1; return pieces[at] end end
    local function lines(pieces) local found = {}; Mcp.lines(read(pieces), function(line) found[#found + 1] = line or "LONG" end); return table.concat(found, "|") end
    Assert.equal(lines({ "a\nb", "c\n", "\n  \n", "d" }), "a|bc|d")
    local block = ("x"):rep(65536)
    Assert.equal(lines({ "a\n", block, block, block, block, block, "\nb\n" }), "a|LONG|b")
    Assert.equal(lines({ block, block, block, block, block }), "LONG")
    Assert.equal(lines({}), "")
  end,

  commands_shorten_output_to_its_start_and_end = function()
    local lines = {}
    for index = 1, 1000 do lines[index] = "line " .. index end
    local text = table.concat(lines, "\n") .. "\n"
    local short, total, left = Commands.excerpt(text, 2000)
    Assert.equal(total, 1000)
    Assert.truthy(#short <= 2000 and short:find("^line 1\n") and short:find("line 1000\n$"))
    local _, shown = short:gsub("line ", "")
    Assert.equal(shown + left, 1000)
    Assert.equal(Commands.excerpt("abc", 200), "abc")
    Assert.equal(select(2, Commands.excerpt("", 200)), 0)
    Assert.truthy(#Commands.excerpt(("é"):rep(5000), 500) <= 560) -- one endless line
    Assert.equal(Schema.clean_text(Commands.excerpt(("é"):rep(5000), 501), 9999):find("\239\191\189"), nil)
    Assert.equal(Commands.select(text, -2), "line 999\nline 1000\n")
    Assert.equal(Commands.select(text, 3, 4), "line 3\nline 4\n")
    local found, _, matches = Commands.select("Ok\nERROR one\nerror two\n", nil, nil, "error")
    Assert.equal(found, "2: ERROR one\n3: error two\n"); Assert.equal(matches, 2)
    Assert.equal(Commands.select("ERROR one\nerror two", nil, nil, "ERROR"), "1: ERROR one\n")
    Assert.equal(Commands.select("one\ntwo\nthree\n", nil, nil, "two|thr"), "2: two\n3: three\n")
    Assert.equal(Commands.select("one\n", nil, nil, "|"), "")
    Assert.equal(Commands.select("", 1, 5), "")
  end,

  commands_press_keys_by_name = function()
    local modes = {}
    for name, bytes in pairs({ enter = "\r", ["ctrl+c"] = "\3", ["Ctrl-C"] = "\3", ["c-c"] = "\3", esc = "\27", up = "\27[A", tab = "\t", ["shift+tab"] = "\27[Z", a = "a", A = "A", ["shift+a"] = "A",
      ["alt+b"] = "\27b", space = " ", ["ctrl+space"] = "\0", ["ctrl+\\"] = "\28", ["ctrl+["] = "\27", ["-"] = "-", ["+"] = "+", f5 = "\27[15~", ["ctrl+right"] = "\27[1;5C", ["alt+left"] = "\27b", page_up = "\27[5~" }) do
      Assert.equal(Commands.key(name, modes), bytes, name)
    end
    Assert.equal(Commands.key("up", { application_cursor = true }), "\27OA")
    for _, name in ipairs({ "", "cmd+c", "return!", "f99", "ctrl+9", "é", "ctrl+", "enter enter" }) do Assert.equal(Commands.key(name, modes), nil, name) end
  end,

  lua_scripts_add_actions_keys_menu_items_timers_and_status = function()
    local control, now = control_with("full"), 100
    control.clock = function() return now end
    local reports = {}
    local scripting = Scripting.new(control, { report = function(message) reports[#reports + 1] = message end, clock = function() return 0 end })
    assert(scripting:configure("a.lua", [[
      local ticks = 0
      kiwi.action("hello", { title = "Say Hello", key = "ctrl+shift+h", menu = true, run = function() kiwi.log("hello") end })
      kiwi.action("plain", function() end)
      kiwi.bind("ctrl+shift+j", "new-tab")
      kiwi.every(5, function() ticks = ticks + 1; kiwi.status("tick " .. ticks) end)
      kiwi.status("here", { name = "b", pane_id = 7 })
    ]]))
    local map = { mod_shift = 1, mod_control = 2, mod_alt = 4, mod_super = 8 }
    setmetatable(map, { __index = function(_, name) return name:find("^key_") and #name + name:byte(-1) or nil end })
    local keys = scripting:keys({ Actions.parse("ctrl+shift+j=close-pane", 1) })
    Assert.equal(#keys, 3); Assert.equal(keys[1].action, "lua:hello"); Assert.equal(keys[3].action, "close-pane") -- the configuration comes last and wins
    local entries = scripting:palette({ { action = "new-tab" } }, { ["lua:hello"] = "^H" })
    Assert.equal(#entries, 2); Assert.equal(entries[2].title, "Say Hello"); Assert.equal(entries[2].shortcut, "^H")
    local items = scripting:menu({ { action = "copy", title = "Copy", enabled = true } })
    local Menu = require("kiwi.app.context_menu")
    local spec = Menu.spec(items, { copy = 5 })
    Assert.equal(Menu.chosen(items, tonumber(spec:match("\n(%d+)\t1\tSay Hello$")), {}), "lua:hello")
    Assert.equal(Menu.chosen(items, 5, { [5] = "copy" }), "copy"); Assert.equal(Menu.chosen(items, 0, {}), nil)
    Assert.equal(scripting:title("zsh", 7), "here — zsh"); Assert.equal(scripting:title("zsh", 8), "zsh")
    Assert.equal(scripting:timeout(60), 5)
    now = 105; scripting:run()
    Assert.equal(scripting:title("zsh", 8), "tick 1 — zsh")
    Assert.equal(scripting:timeout(60), 5)
    -- A new version replaces everything; one with a mistake changes nothing.
    Assert.equal(scripting:configure("a.lua", "kiwi.action('x', { run = function() end, key = 'nonsense+' })"), nil)
    Assert.equal(#scripting.bindings, 2)
    Assert.equal(#scripting.timers, 1)
    assert(scripting:configure("a.lua", "kiwi.on('bell', function() end)"))
    Assert.equal(#scripting.timers + #scripting.bindings + #scripting.status + #scripting:action_list(), 0)
  end,

  lua_extensions_refuse_what_is_out_of_bounds = function()
    for _, source in ipairs({ "kiwi.every(0.1, function() end)", "kiwi.every(5)", "kiwi.bind('ctrl+x', 'no-such-action')", "kiwi.bind('ctrl+x')", "kiwi.status(5)",
      "kiwi.action('a', { title = 'x\\ny', run = function() end })", "kiwi.action('a', { run = function() end, colour = 1 })", "kiwi.action('a', { title = 'x' })",
      "for i = 1, 17 do kiwi.every(5, function() end) end", "for i = 1, 9 do kiwi.status('x', { name = tostring(i) }) end", "kiwi.status('x', { name = ('n'):rep(33) })" }) do
      Assert.equal(Scripting.new(control_with("full"), { report = function() end }):configure("b.lua", source), nil, source)
    end
  end,

  lua_timers_that_fail_are_turned_off = function()
    local control, now, reports = control_with("full"), 0, 0
    control.clock = function() return now end
    local scripting = Scripting.new(control, { report = function() reports = reports + 1 end })
    assert(scripting:configure("c.lua", "kiwi.every(1, function() error('no') end)"))
    for _ = 1, 9 do now = now + 1; scripting:run() end
    Assert.equal(scripting.timers[1].disabled, true); Assert.equal(reports, Scripting.failures_before_disable + 1)
    Assert.equal(scripting:timeout(60), 60)
  end,

  the_production_example_marks_the_title = function()
    local control = control_with("full")
    local scripting = Scripting.new(control, { report = error })
    local file = assert(io.open("examples/automation/production-warning.lua", "rb"))
    assert(scripting:configure("production.lua", file:read("*a"))); file:close()
    local session = {}
    local id = control:pane_id(session)
    control:publish("cwd-changed", 1, session, { cwd = "/srv/prod-eu" }); scripting:run()
    Assert.equal(scripting:title("zsh", id), "⚠ PRODUCTION — zsh")
    control:publish("cwd-changed", 1, session, { cwd = "/srv/test" }); scripting:run()
    Assert.equal(scripting:title("zsh", id), "zsh")
  end,
}
