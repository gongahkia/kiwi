local Assert = require("tests.assert")
local Control = require("kiwi.app.workspace_control")
local Schema = require("kiwi.app.control_schema")
local Json = require("kiwi.json")
local Dispatcher = require("kiwi.app.product_action_dispatcher")
local Workspace = require("kiwi.session.workspace")
local State = require("kiwi.terminal.state")
local Base64 = require("kiwi.terminal.base64")

local function setup()
  local left, right = Workspace.new(), Workspace.new()
  local original = assert(left:new_tab({ pid = 12, cwd = "/tmp" }))
  local other = assert(right:new_tab({ pid = 13 }))
  local vars = {}
  local function adapter(workspace)
    local actions = Dispatcher.new({
      create_split = function(direction) return workspace:split(direction, { pid = 14 }) end,
      create_tab = function() return workspace:new_tab({ pid = 15 }) end,
      close_active_pane = function() return workspace:close_pane(workspace:active_pane().id) end,
    })
    return {
      control = {
        workspace = function() return workspace end,
        describe_pane = function(session) return { pid = session.pid, cwd = session.cwd, title = session.control_title } end,
        focus = function(id) return workspace:focus_pane(id) end,
        perform = function(action) return actions:perform_window_action(action) end,
        rename = function(id, title) workspace.panes[id].session.control_title = title end,
        user_vars = function(id) return vars[workspace.panes[id].session] end,
        focus_tab = function(id) return workspace:focus_tab(id) end,
        close_tab = function(id) return workspace:close_tab(id) end,
        close_window = function() return true end,
        send_text = function(_, text) return #text end,
        get_text = function() return { text = "", screen = "primary" } end,
      },
    }
  end
  local windows = { { id = 1, adapter = adapter(left) }, { id = 2, adapter = adapter(right) } }
  local control = Control.new({
    controllers = windows,
    controller = function(_, id) return windows[id] end,
    request_window = function() return true, 3 end,
  })
  local now = 100
  control.clock = function() return now end
  return control, left, right, original, other, vars, function(seconds) now = now + seconds end
end

local function request(action, fields)
  fields = fields or {}
  fields.version, fields.action = 1, action
  return fields
end

return {
  schema_covers_every_handled_action_and_only_those = function()
    local control, _, _, original = setup()
    local id = control:pane_id(original.session)
    local seen = {}
    for _, action in ipairs(Schema.actions) do
      Assert.equal(seen[action.name], nil)
      seen[action.name] = true
      -- Build the smallest valid request from the schema itself.
      local fields = {}
      for _, param in ipairs(action.params) do
        if param.required then
          if param.type == "integer" then fields[param.name] = param.name == "pane_id" and id or 1
          elseif param.enum then fields[param.name] = param.enum[1]
          elseif param.type == "array" then fields[param.name] = { "x" }
          elseif param.absolute_path then fields[param.name] = "/"
          else fields[param.name] = "x" end
        end
      end
      -- Those of kiwi.app.control_features hold their own code; test_control_features and the socket test run it.
      local valid, reason = Schema.validate(request(action.name, fields))
      Assert.truthy(valid, action.name .. ": " .. tostring(reason))
      if not action.run and not action.poll then _, reason = control:handle(request(action.name, fields)) end
      Assert.truthy(reason ~= "unknown control action", action.name .. " is described but not handled")
      Assert.truthy(not (reason or ""):find("is required", 1, true), action.name .. ": " .. tostring(reason))
    end
    Assert.equal(select(2, control:handle(request("teleport"))), "unknown control action")
    -- Every action is reachable from the generated Lua API and the CLI's `api call`.
  end,

  schema_validation_rejects_unknown_fields_wrong_types_and_missing_parameters = function()
    local control, _, _, original = setup()
    local id = control:pane_id(original.session)
    local cases = {
      { request("list", { window_id = 1, colour = "red" }), "unknown field for list: colour" },
      { request("focus"), "pane_id is required" },
      { request("focus", { pane_id = "1" }), "pane_id must be an integer" },
      { request("focus", { pane_id = 1.5 }), "pane_id must be an integer" },
      { request("focus", { pane_id = -1 }), "pane_id must be at least 0" },
      { request("split", { pane_id = id, direction = "left" }), "direction must be one of right, down" },
      { request("rename", { pane_id = id, title = "a\nb" }), "title must not contain control characters" },
      { request("new-window", { cwd = "relative" }), "cwd must be an absolute path" },
      { request("new-window", { profile = "-bad" }), "profile has an invalid format" },
      { request("events", { after = 0, wait = 61 }), "wait must be at most 60" },
      { request("events", { after = 0, kinds = "bell" }), "kinds must be an array" },
      { request("events", { after = 0, kinds = { 1 } }), "kinds must contain only strings" },
      { request("events", { after = 0, kinds = { "nope" } }), "unknown event kind: nope" },
      { request("events", { wait = 1 }), "wait needs after" },
      { request("get-text", { pane_id = id, start_line = 0.5 }), "line numbers must be integers within one million of the screen" },
      { { version = 2, action = "list" }, "unsupported control protocol version" },
    }
    for _, case in ipairs(cases) do
      local result, reason = control:handle(case[1])
      Assert.equal(result, nil)
      Assert.equal(reason, case[2])
    end
    -- Valid values must pass every pattern, not only fail invalid ones.
    for _, name in ipairs({ "automation", "Work.2", "a", "x_y-z" }) do
      local ok, reason = Schema.validate(request("new-window", { profile = name }))
      Assert.truthy(ok, name .. ": " .. tostring(reason))
    end
    for _, name in ipairs({ "-bad", ".hidden", "a b", "", "Z" .. ("z"):rep(64) }) do
      Assert.equal(Schema.validate(request("new-window", { profile = name })), nil, name)
    end
  end,

  describe_reports_json_schema_for_actions_and_events = function()
    local control = setup()
    local all = assert(control:handle(request("describe")))
    Assert.equal(all.version, Schema.version)
    Assert.equal(#all.actions, #Schema.actions)
    Assert.equal(#all.events, #Schema.events)
    -- The whole description round-trips through JSON.
    local decoded = Json.decode(Json.encode(all))
    Assert.equal(decoded.actions[1].name, "describe")

    local split = assert(control:handle(request("describe", { name = "split" })))
    Assert.equal(split.kind, "action")
    Assert.equal(split.params.type, "object")
    Assert.equal(split.params.additionalProperties, false)
    Assert.equal(split.params.properties.direction.enum[2], "down")
    Assert.equal(Json.encode(split.params.required), '["pane_id","direction"]')
    Assert.truthy(split.result.description:find("pane_id", 1, true))

    local bell = assert(control:handle(request("describe", { name = "user-var-changed" })))
    Assert.equal(bell.kind, "event")
    Assert.equal(bell.payload.properties.kind.enum[1], "user-var-changed")
    Assert.equal(Json.encode(bell.payload.required), '["sequence","kind","window_id","pane_id","name","value"]')
    Assert.equal(select(2, control:handle(request("describe", { name = "nothing" }))), "no action or event named nothing")
    -- Every action and event describes and encodes.
    for _, spec in ipairs(Schema.actions) do Json.encode(assert(control:handle(request("describe", { name = spec.name })))) end
    for _, spec in ipairs(Schema.events) do Json.encode(assert(control:handle(request("describe", { name = spec.name })))) end
  end,

  event_text_is_bounded_valid_utf8 = function()
    Assert.equal(Schema.clean_text("plain", 10), "plain")
    Assert.equal(Schema.clean_text("a\255b", 10), "a\239\191\189b")
    Assert.equal(Schema.clean_text("\237\160\128", 10), "\239\191\189\239\191\189\239\191\189")
    Assert.equal(Schema.clean_text("é€😀", 5), "é€")
    Assert.equal(Schema.clean_text("\240\159\152", 10), "\239\191\189\239\191\189\239\191\189")
    local control, _, _, original = setup()
    control:pane_id(original.session)
    control:publish("title-changed", 1, original.session, { title = ("é"):rep(200) .. "\255" })
    local event = assert(control:events(0)).events[1]
    Assert.equal(#event.title, 256)
    Json.decode(Json.encode(event))
  end,

  events_filter_kinds_and_report_structural_pane_changes = function()
    local control, left, right, original, other = setup()
    local id = control:pane_id(original.session)
    control:sync_workspace()
    local cursor = control:events().cursor
    control:publish("bell", 1, original.session)
    control:publish("title-changed", 1, original.session, { title = "vim" })
    control:publish("user-var-changed", 1, original.session, { name = "theme", value = "dark" })
    local only = assert(control:events(cursor, { "title-changed", "user-var-changed" }))
    Assert.equal(#only.events, 2)
    Assert.equal(only.events[1].title, "vim")
    Assert.equal(only.events[2].value, "dark")
    Assert.equal(only.cursor, cursor + 3)

    -- Moving a live pane to another window reports where it came from.
    cursor = control:events().cursor
    assert(left:detach_pane(original.id))
    assert(right:split("vertical", original.session, { target_pane_id = other.id }))
    control.workspace_dirty = true
    control:sync_workspace()
    local moved = assert(control:events(cursor, { "pane-moved", "pane-focused", "pane-opened" }))
    Assert.equal(moved.events[1].kind, "pane-moved")
    Assert.equal(moved.events[1].pane_id, id)
    Assert.equal(moved.events[1].window_id, 2)
    Assert.equal(moved.events[1].from_window_id, 1)
    Assert.equal(moved.events[2].kind, "pane-focused")
    Assert.equal(moved.events[2].pane_id, id)
    for _, event in ipairs(moved.events) do Assert.truthy(event.kind ~= "pane-opened") end

    -- A split opens a pane and focuses it.
    cursor = control:events().cursor
    local split = assert(control:handle(request("split", { pane_id = id, direction = "down" })))
    control.workspace_dirty = true
    control:sync_workspace()
    local opened = assert(control:events(cursor, { "pane-opened", "pane-focused" }))
    Assert.equal(opened.events[1].kind, "pane-opened")
    Assert.equal(opened.events[1].pane_id, split.pane_id)
    Assert.equal(opened.events[2].kind, "pane-focused")
    Assert.equal(opened.events[2].pane_id, split.pane_id)
  end,

  user_vars_action_reports_bounded_text = function()
    local control, _, _, original, _, vars = setup()
    local id = control:pane_id(original.session)
    vars[original.session] = { theme = "dark", bad = "\255" }
    local result = assert(control:handle(request("user-vars", { pane_id = id })))
    Assert.equal(result.vars.theme, "dark")
    Assert.equal(result.vars.bad, "\239\191\189")
    control.manager.controllers[1].adapter.control.user_vars = nil
    Assert.equal(select(2, control:handle(request("user-vars", { pane_id = id }))), "this window cannot report user variables")
  end,

  waiting_event_reads_reply_on_the_next_event_or_at_their_deadline = function()
    local control, _, _, original, _, _, advance = setup()
    control:pane_id(original.session)
    control:sync_workspace()
    local cursor = control:events().cursor
    local packet = Json.encode(request("events", { after = cursor, wait = 5, kinds = Json.array({ "bell" }) }))
    local client = {}
    local reply, wake = control:respond(packet, client)
    Assert.equal(reply, nil)
    Assert.equal(wake, 105)
    Assert.equal(control.waiting, 1)
    -- A non-matching event does not answer it.
    control:publish("title-changed", 1, original.session, { title = "x" })
    Assert.equal(control:respond(packet, client), nil)
    control:publish("bell", 1, original.session)
    local answered = Json.decode(assert(control:respond(packet, client)))
    Assert.equal(#answered.result.events, 1)
    Assert.equal(answered.result.events[1].kind, "bell")
    Assert.equal(control.waiting, 0)

    -- With nothing new it answers with an empty batch at the deadline.
    local idle = {}
    cursor = control:events().cursor
    packet = Json.encode(request("events", { after = cursor, wait = 2 }))
    Assert.equal(control:respond(packet, idle), nil)
    advance(2)
    local expired = Json.decode(assert(control:respond(packet, idle)))
    Assert.equal(#expired.result.events, 0)
    Assert.equal(expired.result.cursor, cursor)
    Assert.equal(control.waiting, 0)

    -- Waiting clients are capped and released when the transport drops them.
    local parked = {}
    for index = 1, Control.maximum_waiting do
      parked[index] = {}
      Assert.equal(control:respond(packet, parked[index]), nil)
    end
    local refused = Json.decode(assert(control:respond(packet, {})))
    Assert.equal(refused.error, "too many clients are waiting for events")
    control:forget_waiting(parked[1])
    Assert.equal(control.waiting, Control.maximum_waiting - 1)
    -- A stale cursor is answered at once with what was missed.
    Assert.truthy(control:respond(Json.encode(request("events", { after = 0, wait = 5 })), {}))
  end,

  flush_retries_waiting_clients_only_after_new_events = function()
    local control, _, _, original = setup()
    control:pane_id(original.session)
    local retries = 0
    control.transport = {
      maximum_reply = 192 * 1024,
      drain = function() end,
      retry = function() retries = retries + 1 end,
    }
    control.waiting = 1
    control:flush()
    local after_sync = retries
    control:flush()
    Assert.equal(retries, after_sync)
    control:publish("bell", 1, original.session)
    control:flush()
    Assert.equal(retries, after_sync + 1)
  end,

  osc_1337_sets_bounded_user_variables = function()
    local collected = {}
    local state = State.new(20, 4, { effect_sink = function(kind, value) collected[#collected + 1] = { kind = kind, value = value } end })
    local function pop()
      local result = collected
      collected = {}
      return result
    end
    state:apply_osc({ command = 1337, payload = "SetUserVar=theme=" .. Base64.encode("dark") })
    Assert.equal(state.user_vars.theme, "dark")
    local effects = pop()
    Assert.equal(effects[#effects].kind, "user_var_changed")
    Assert.equal(effects[#effects].value.name, "theme")
    Assert.equal(effects[#effects].value.value, "dark")
    -- Setting the same value again is not a change.
    state:apply_osc({ command = 1337, payload = "SetUserVar=theme=" .. Base64.encode("dark") })
    Assert.equal(#pop(), 0)
    -- An empty value is allowed.
    state:apply_osc({ command = 1337, payload = "SetUserVar=theme=" })
    Assert.equal(state.user_vars.theme, "")
    pop()
    local unknown = state.stats.unknown.osc
    for _, payload in ipairs({
      "SetUserVar=bad name=" .. Base64.encode("x"),
      "SetUserVar==" .. Base64.encode("x"),
      "SetUserVar=x=not base64!",
      "SetUserVar=x=" .. Base64.encode(("v"):rep(1025)),
      "SetUserVar=x=" .. Base64.encode("a\0b"),
      "File=inline=1:AAAA",
      "SetUserVar=" .. ("n"):rep(65) .. "=" .. Base64.encode("x"),
    }) do
      state:apply_osc({ command = 1337, payload = payload })
    end
    Assert.equal(state.stats.unknown.osc, unknown + 7)
    Assert.equal(state.user_vars.x, nil)
    for index = 1, State.maximum_user_vars do
      state:apply_osc({ command = 1337, payload = "SetUserVar=v" .. index .. "=" .. Base64.encode("1") })
    end
    Assert.equal(state.user_vars["v" .. State.maximum_user_vars], nil)
    Assert.equal(state.user_var_count, State.maximum_user_vars)
    state:reset()
    Assert.equal(next(state.user_vars), nil)
  end,

  osc_1337_reaches_the_parser = function()
    local Parser = require("kiwi.terminal.parser")
    local state = State.new(20, 4)
    Parser.new(state):feed("\27]1337;SetUserVar=host=" .. Base64.encode("build-1") .. "\7")
    Assert.equal(state.user_vars.host, "build-1")
  end,
}
