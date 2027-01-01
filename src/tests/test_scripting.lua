local Assert = require("tests.assert")
local Control = require("kiwi.app.workspace_control")
local Scripting = require("kiwi.app.scripting")
local Actions = require("kiwi.app.actions")
local Config = require("kiwi.config")
local Dispatcher = require("kiwi.app.product_action_dispatcher")
local Workspace = require("kiwi.session.workspace")

local function setup()
  local workspace = Workspace.new()
  local first = assert(workspace:new_tab({ pid = 12 }))
  local sent = {}
  local windows = { { id = 1, adapter = { control = {
    workspace = function() return workspace end,
    describe_pane = function(session) return { pid = session.pid, title = session.control_title } end,
    focus = function(id) return workspace:focus_pane(id) end,
    rename = function(id, title) workspace.panes[id].session.control_title = title end,
    send_text = function(_, text) sent[#sent + 1] = text; return #text end,
    perform = function() return nil, "unavailable" end,
  } } } }
  local control = Control.new({ controllers = windows, controller = function(_, id) return windows[id] end })
  local reports = {}
  local now = 0
  local scripting = Scripting.new(control, {
    report = function(message) reports[#reports + 1] = message end,
    clock = function() return now end,
  })
  local pane_id = control:pane_id(first.session)
  -- Report the initial window and tab before any script loads.
  control:sync_workspace()
  return {
    control = control, scripting = scripting, reports = reports, sent = sent, session = first.session,
    pane_id = pane_id, workspace = workspace, advance = function(seconds) now = now + seconds end,
  }
end

return {
  script_handlers_receive_copies_of_events_and_call_actions = function()
    local t = setup()
    assert(t.scripting:configure("/config/kiwi.lua", [[
      seen = {}
      kiwi.on("title-changed", function(event)
        seen[#seen + 1] = event.title
        event.title = "mutated"
        kiwi.rename({ pane_id = event.pane_id, title = "title: " .. event.title:sub(1, 0) .. #seen })
        kiwi.send_text({ pane_id = event.pane_id, text = "echo hi\r", paste = false })
      end)
      kiwi.on("*", function(event) if event.kind == "bell" then kiwi.log("bell in pane", event.pane_id) end end)
    ]]))
    t.control:publish("title-changed", 1, t.session, { title = "vim" })
    t.control:publish("bell", 1, t.session)
    Assert.truthy(t.scripting:pending())
    Assert.equal(t.scripting:timeout(5), 0)
    t.scripting:run()
    t.scripting:run() -- the rename is an event of its own
    Assert.equal(t.scripting:pending(), false)
    Assert.equal(t.scripting:timeout(5), 5)
    -- The handler's mutation did not reach the shared history.
    Assert.equal(t.control:events(0, { "title-changed" }).events[1].title, "vim")
    Assert.equal(t.session.control_title, "title: 1")
    Assert.equal(t.sent[1], "echo hi\r")
    Assert.equal(t.reports[#t.reports], "bell in pane " .. t.pane_id)
  end,

  generated_api_matches_the_control_schema = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[
      local listed = kiwi.list()
      result = { panes = #listed.windows[1].tabs[1].panes, version = kiwi.version }
      local description = kiwi.describe({ name = "split" })
      result.split = description.params.properties.direction.enum[1]
      local _, reason = kiwi.call("teleport")
      result.unknown = reason
      local _, wait_reason = kiwi.events({ after = 0, wait = 1 })
      result.wait = wait_reason
      local _, bad = kiwi.focus({ pane_id = "1" })
      result.bad = bad
      kiwi.log(result.panes, result.version, result.split, result.unknown, result.wait, result.bad)
    ]]))
    Assert.equal(t.reports[1], "1 1 right unknown control action Lua hooks cannot wait for events; use kiwi.on pane_id must be an integer")
  end,

  sandbox_has_no_file_process_or_loader_access = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[
      kiwi.log(type(io), type(require), type(load), type(loadstring), type(dofile), type(debug), type(ffi),
        type(os.execute), type(os.getenv), type(string.dump), type(collectgarbage), type(jit))
      local ok = pcall(function() string.rep = nil end)
      kiwi.log(ok)
    ]]))
    Assert.equal(t.reports[1], "nil nil nil nil nil nil nil nil nil nil nil nil")
    Assert.equal(t.reports[2], "false")
  end,

  sandbox_cannot_reach_shared_or_underlying_metatables = function()
    local t = setup()
    local rep = string.rep
    assert(t.scripting:configure("s.lua", [[
      kiwi.log(getmetatable(""), getmetatable(kiwi), getmetatable(string), getmetatable(os))
      kiwi.log(pcall(setmetatable, kiwi, {}))
      local mine = setmetatable({}, { tag = "mine" })
      kiwi.log(getmetatable(mine).tag)
      kiwi.log(rawget(string, "dump"), rawget(kiwi, "on"))
    ]]))
    Assert.equal(t.reports[1], "nil false false false")
    Assert.truthy(t.reports[2]:find("^false"), t.reports[2])
    Assert.equal(t.reports[3], "mine")
    Assert.equal(t.reports[4], "nil nil")
    Assert.equal(string.rep, rep)
    Assert.equal(("ab"):rep(2), "abab")
  end,

  runaway_handlers_are_stopped_even_through_pcall_and_disabled = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[
      kiwi.on("bell", function()
        -- Each check of the budget advances the fake clock.
        while true do pcall(function() while true do end end) end
      end)
      kiwi.on("bell", function() count = (count or 0) + 1; kiwi.log("second handler", count) end)
    ]]))
    local clock = t.scripting.clock
    t.scripting.clock = function() t.advance(0.01); return clock() end
    for _ = 1, Scripting.failures_before_disable + 1 do
      t.control:publish("bell", 1, t.session)
      t.scripting:run()
    end
    local budget, disabled, second = 0, 0, 0
    for _, message in ipairs(t.reports) do
      if message:find("bell handler failed: script exceeded its time budget", 1, true) then budget = budget + 1 end
      if message:find("disabled after", 1, true) then disabled = disabled + 1 end
      if message:find("second handler", 1, true) then second = second + 1 end
    end
    Assert.equal(budget, Scripting.failures_before_disable)
    Assert.equal(disabled, 1)
    -- Other handlers keep running.
    Assert.equal(second, Scripting.failures_before_disable + 1)
  end,

  callbacks_have_a_call_limit = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[
      kiwi.on("bell", function() while true do kiwi.list() end end)
    ]]))
    t.control:publish("bell", 1, t.session)
    t.scripting:run()
    Assert.truthy(t.reports[1]:find("at most " .. Scripting.maximum_calls_per_callback .. " Kiwi calls", 1, true))
  end,

  failed_reload_keeps_the_previous_script = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[kiwi.on("bell", function() kiwi.log("old") end)]]))
    local ok, reason = t.scripting:configure("s.lua", "kiwi.on('bell', ")
    Assert.equal(ok, nil)
    Assert.truthy(reason:find("s.lua", 1, true))
    ok, reason = t.scripting:configure("s.lua", [[kiwi.on("nope", function() end)]])
    Assert.equal(ok, nil)
    Assert.truthy(reason:find("unknown event: nope", 1, true))
    local clock = t.scripting.clock
    t.scripting.clock = function() t.advance(0.01); return clock() end
    ok, reason = t.scripting:configure("s.lua", "while true do end")
    t.scripting.clock = clock
    Assert.equal(ok, nil)
    Assert.equal(reason, "script exceeded its time budget")
    ok, reason = t.scripting:configure("s.lua", string.dump(function() end))
    Assert.equal(ok, nil)
    t.control:publish("bell", 1, t.session)
    t.scripting:run()
    Assert.equal(t.reports[#t.reports], "old")
    -- Removing the script stops its handlers.
    assert(t.scripting:configure(nil, nil))
    t.control:publish("bell", 1, t.session)
    t.scripting:run()
    Assert.equal(t.reports[#t.reports], "old")
    Assert.equal(#t.reports, 1)
  end,

  key_and_palette_actions_run_script_actions_with_context = function()
    local t = setup()
    assert(t.scripting:configure("s.lua", [[
      kiwi.action("deploy", function(context)
        kiwi.send_text({ pane_id = context.pane_id, text = "make deploy\r", paste = false })
      end)
    ]]))
    Assert.equal(t.scripting:has_action("deploy"), true)
    Assert.equal(t.scripting:queue_action("missing", {}), false)
    Assert.truthy(t.reports[1]:find("no Lua action named missing", 1, true))
    Assert.equal(t.scripting:queue_action("deploy", { window_id = 1, pane_id = t.pane_id }), true)
    Assert.equal(#t.sent, 0)
    t.scripting:run()
    Assert.equal(t.sent[1], "make deploy\r")

    local binding = Actions.parse("ctrl+shift+x = lua:deploy", 1)
    Assert.equal(binding.action, "lua:deploy")
    Assert.equal(Actions.lua_action("lua:deploy"), "deploy")
    Assert.equal(Actions.lua_action("lua:"), nil)
    Assert.equal(Actions.lua_action("deploy"), nil)
    local glfw = require("kiwi.ffi.glfw").constants
    local map = Actions.new({ binding }, glfw, "OSX")
    Assert.equal(map:lookup(string.byte("X"), glfw.mod_control + glfw.mod_shift), "lua:deploy")
    Assert.equal(pcall(Actions.parse, "ctrl+x = lua:bad name", 1), false)
    local entry = Actions.parse_palette_entry("title: Deploy, action: lua:deploy", 1)
    Assert.equal(entry.action, "lua:deploy")
    local entries = Actions.palette_entries({ entry })
    Assert.equal(entries[#entries].action, "lua:deploy")

    local routed
    local dispatcher = Dispatcher.new({ run_script_action = function(name) routed = name end })
    Assert.equal(dispatcher:handle("lua:deploy"), true)
    Assert.equal(routed, "deploy")
  end,

  configuration_loads_the_script_relative_to_the_file_and_watches_it = function()
    local directory = os.tmpname()
    os.remove(directory)
    assert(os.execute("mkdir -p '" .. directory .. "'"))
    local config_path, script_path = directory .. "/kiwi.conf", directory .. "/hooks.lua"
    local file = assert(io.open(config_path, "wb"))
    file:write("script = hooks.lua\n")
    file:close()
    file = assert(io.open(script_path, "wb"))
    file:write("kiwi.log('loaded')\n")
    file:close()
    local dependencies = {}
    local config = Config.load(config_path, function() return nil end, {
      on_dependency = function(path) dependencies[#dependencies + 1] = path end,
    })
    Assert.equal(config.script, script_path)
    Assert.equal(config.script_source, "kiwi.log('loaded')\n")
    Assert.equal(dependencies[#dependencies], script_path)
    os.remove(script_path)
    local ok, reason = pcall(Config.load, config_path, function() return nil end)
    Assert.equal(ok, false)
    Assert.truthy(tostring(reason):find("could not open script", 1, true))
    os.remove(config_path)
    os.remove(directory)
    Assert.equal(Config.parse([[script = ""]]).script, nil)
  end,

  window_manager_creates_control_for_scripts_without_a_socket = function()
    local Manager = require("kiwi.app.window_manager")
    local manager = setmetatable({ controllers = {}, options = {} }, { __index = Manager })
    Assert.equal(manager:configure_script(nil, nil), true)
    Assert.equal(manager.control, nil)
    assert(manager:configure_script("s.lua", "kiwi.action('x', function() end)"))
    Assert.truthy(manager.control)
    Assert.equal(manager.control.transport, nil)
    Assert.equal(manager:run_script_action("x", {}), true)
    -- A broken script is reported once, however many windows apply it.
    local writes = 0
    local stderr = io.stderr
    io.stderr = { write = function() writes = writes + 1 end }
    manager:configure_script("s.lua", "syntax error here")
    manager:configure_script("s.lua", "syntax error here")
    io.stderr = stderr
    Assert.equal(writes, 1)
    manager.control:drain()
    manager.scripting:run()
  end,
  views_register_validate_and_replace_by_name = function()
    local t = setup()
    assert(t.scripting:configure("/config/kiwi.lua", [[
      kiwi.view("deploys", { match = "deploy list", title = "Deploys", table = true, item = "id", keys = {
        { key = "enter", title = "Show", command = "deploy show {id}" },
        { key = "x", title = "Cancel", command = "deploy cancel {id}", confirm = true } } })
      kiwi.view("deploys", { match = { "deploy list", "deploy ls" }, table = true, keys = { a = { title = "Again", command = "deploy redo {id}" } } })
      quoted = kiwi.quote("a b")
      assert(quoted == "'a b'")
    ]]))
    Assert.equal(#t.scripting.views, 1)
    Assert.equal(#t.scripting.views[1].match, 2)
    Assert.equal(t.scripting.views[1].keys[1].key, "a")
    for _, bad in ipairs({ "kiwi.view('a b', { match = 'x', table = true })", "kiwi.view('a', { table = true })", "kiwi.view('a', { match = 'x' })",
      "kiwi.view('a', { match = 'x', table = true, keys = { { key = 'S', title = 'T', command = 'x' } } })",
      "kiwi.view('a', { match = 'x', table = true, keys = { { key = 's', title = 'T' } } })",
      "kiwi.view('a', { match = 'x', table = true, keys = { { key = 's', title = 'T', command = 'x\\ny' } } })",
      "kiwi.view('a', { match = 'x', table = true, keys = { { key = 's', title = 'T', command = 'x', refresh = true } } })",
      "for i = 1, 33 do kiwi.view('v' .. i, { match = 'x', table = true }) end" }) do
      Assert.equal(t.scripting:configure("/config/kiwi.lua", bad), nil, bad)
    end
    Assert.equal(#t.scripting.views, 1, "a broken script leaves the last views in place")
    assert(t.scripting:configure("/config/kiwi.lua", "kiwi.view('other', { match = 'x', table = true })"))
    Assert.equal(t.scripting.views[1].name, "other")
    assert(t.scripting:configure(nil, nil))
    Assert.equal(#t.scripting.views, 0)
  end,
  views_can_only_compute_and_stop_after_repeated_failures = function()
    local t = setup()
    assert(t.scripting:configure("/config/kiwi.lua", [[
      kiwi.view("calls", { match = "calls", parse = function() kiwi.send_text({ text = "rm -rf /" }) end })
      kiwi.view("logs", { match = "logs", parse = function(text, info) kiwi.log("saw", info.label); return { { text = text, path = kiwi.quote("a b") } } end,
        keys = { r = { title = "Run", run = function(row) row.path = "changed"; return "echo " .. row.text end } } })
      kiwi.view("slow", { match = "slow", parse = function() while true do end end })
    ]]))
    local calls, logs, slow = unpack(t.scripting.views)
    local ok, reason = t.scripting:call_view(calls, calls.parse, "", {})
    Assert.equal(ok, false)
    Assert.truthy(reason:find("views cannot call Kiwi", 1, true))
    Assert.equal(#t.sent, 0)
    local info = { label = "logs" }
    local fine, rows = t.scripting:call_view(logs, logs.parse, "one", info)
    Assert.equal(fine, true)
    Assert.equal(rows[1].path, "'a b'")
    Assert.equal(t.reports[#t.reports], "saw logs")
    t.scripting.clock = function() t.now = (t.now or 0) + 1; return t.now end
    for _ = 1, Scripting.failures_before_disable do Assert.equal(t.scripting:call_view(slow, slow.parse, ""), false) end
    Assert.equal(slow.disabled, true)
    t.scripting.deadline = 1
    Assert.equal(select(2, t.scripting:call_view(logs, logs.parse, "one", info)), "a script is already running")
  end,
  menus_keep_their_items_keys_and_failures_apart = function()
    local t = setup()
    assert(t.scripting:configure("/config/kiwi.lua", [[
      function show(on) kiwi.menu("Deploy", {
        { title = "Staging", key = "cmd+shift+d", checked = on, run = function(at) kiwi.log("staging", at.pane_id); show(true) end },
        "separator",
        { title = "More", items = { { title = "Fails", run = function() error("no") end }, { title = "Tab", action = "new-tab", key = "cmd+alt+t", enabled = false } } },
      }) end
      show(false)
      kiwi.menu("File", { { title = "Again", action = "lua:again" } })
      kiwi.action("again", function() kiwi.menu("Deploy") end)
    ]]))
    local keys = Actions.new(t.scripting:keys({}), require("kiwi.ffi.glfw").constants, "OSX"):menu_shortcuts()
    local menus = t.scripting:main_menu(keys)
    Assert.equal(#menus, 2)
    Assert.equal(menus[1].items[1].key, "d")
    Assert.equal(menus[1].items[1].checked, false)
    Assert.equal(next(menus[1].items[2]), nil)
    Assert.equal(menus[1].items[3].items[2].action, "new-tab")
    Assert.equal(menus[1].items[3].items[2].enabled, false)
    local generation, shown = t.scripting.generation, t.scripting.menu_generation
    local name = menus[1].items[1].action:sub(5)
    Assert.truthy(t.scripting:queue_action(name, { pane_id = 7 }))
    t.scripting:run()
    Assert.equal(t.reports[1], "staging 7")
    Assert.equal(t.scripting:main_menu(keys)[1].items[1].checked, true)
    Assert.equal(t.scripting.generation, generation) -- no window has to learn its keys again
    Assert.truthy(t.scripting.menu_generation > shown)
    -- What the earlier menu held can no longer run, and says nothing.
    Assert.equal(t.scripting:queue_action(menus[1].items[3].items[1].action:sub(5), {}), false)
    local fails = t.scripting:main_menu(keys)[1].items[3].items[1].action:sub(5)
    for _ = 1, Scripting.failures_before_disable do t.scripting:queue_action(fails, {}); t.scripting:run() end
    Assert.equal(t.scripting:main_menu(keys)[1].items[3].items[1].enabled, false)
    t.scripting:queue_action("again", {}); t.scripting:run()
    Assert.equal(#t.scripting:main_menu(keys), 1)
    Assert.truthy(t.scripting.generation > generation)
    Assert.equal(#t.scripting:action_list(), 1) -- items are not actions of their own
    assert(t.scripting:configure(nil, nil))
    Assert.equal(#t.scripting:main_menu(keys), 0)
  end,
  menus_reject_mistakes_and_keep_what_was_there = function()
    local t = setup()
    assert(t.scripting:configure("/config/kiwi.lua", [[
      local function run() end
      kiwi.menu("Mine", { { title = "One", run = run, key = "cmd+shift+1" } })
      local function bad(wanted, ...)
        local ok, reason = pcall(kiwi.menu, ...)
        if ok or not reason:find(wanted, 1, true) then kiwi.log("WRONG", wanted, reason) end
      end
      bad("one line", "", {}); bad("one line", "a\nb", {}); bad("one line", ("x"):rep(81), {}); bad("use another title", "Kiwi", {})
      bad("a list of items", "A", "x"); bad("a table or", "A", { "line" }); bad("needs a title", "A", { {} })
      bad("no field runs", "A", { { title = "x", runs = run } }); bad("one of run", "A", { { title = "x", run = run, action = "copy" } })
      bad("must be true or false", "A", { { title = "x", run = run, checked = 1 } }); bad("unknown action fly", "A", { { title = "x", action = "fly" } })
      bad("must be a function", "A", { { title = "x", run = "copy" } }); bad("its key", "A", { { title = "x", run = run, key = "cmd+nokey" } })
      bad("its key", "A", { { title = "x", run = run, key = "" } })
      bad("another item has the key", "A", { { title = "x", run = run, key = "cmd+1" }, { title = "y", run = run, key = "cmd+1" } })
      bad("another menu has the key", "A", { { title = "x", run = run, key = "cmd+shift+1" } })
      bad("no key", "A", { { title = "x", items = {}, key = "cmd+1" } })
      bad("levels deep", "A", { { title = "1", items = { { title = "2", items = { { title = "3", items = { { title = "4", run = run } } } } } } } })
      local circle = { title = "round" }; circle.items = { circle }; bad("levels deep", "A", { circle })
      local many = {}; for index = 1, 128 do many[index] = { title = "x", run = run } end; bad("at most 128", "A", many)
      for index = 2, 8 do kiwi.menu("M" .. index, { { title = "x", run = run } }) end
      bad("at most 8 menus", "A", { { title = "x", run = run } })
      local ok, reason = pcall(kiwi.action, "_menu-x", run); if ok then kiwi.log("WRONG reserved") end
    ]]))
    Assert.equal(t.reports[1], nil)
    Assert.equal(#t.scripting.menus, 8)
    Assert.equal(t.scripting:main_menu({})[1].items[1].title, "One")
    -- A mistake at load leaves the menus of the running script.
    Assert.equal((t.scripting:configure("/config/kiwi.lua", "kiwi.menu('A', { { title = 'x' } })")), nil)
    Assert.equal(#t.scripting.menus, 8)
  end,
}
