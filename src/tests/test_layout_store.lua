local Assert = require("tests.assert")
local Store = require("kiwi.session.layout_store")

return {
  opted_in_history_reopens_as_text_and_completed_blocks_in_a_fresh_terminal = function()
    local Terminal = require("kiwi.session.terminal")
    local History = require("kiwi.session.workspace_history")
    local Workspace = require("kiwi.session.workspace")
    local source = Terminal.new({ columns = 40, rows = 3, scrollback_limit = 16 })
    source:write("stored scrollback\r\n\27]133;A\7$ \27]133;B\7demo\r\n\27]133;C\7résultat\r\n\27]133;D;7\7")
    local policy = { restore_scrollback = true, restore_command_blocks = true }
    local entry = assert(History.capture(Terminal.state(source), policy, History.maximum_bytes))
    Assert.truthy(entry.scrollback:find("stored scrollback", 1, true))
    Assert.equal(entry.commands[1].output, "résultat\n")
    Assert.equal(entry.commands[1].exit_status, 7)
    local workspace = Workspace.new()
    entry.pane_id = workspace:new_tab({}).id
    local saved = { schema_version = Store.history_schema_version, windows = {
      { geometry = { x = 0, y = 0, width = 800, height = 600 }, workspace = workspace:snapshot(), history = { entry } },
    } }
    local path = os.tmpname()
    local ok, reason = pcall(function()
      assert(Store.write(path, saved))
      local disk = assert(Store.load(path)).windows[1].history[1]
      local state = Terminal.state(Terminal.new({ columns = 22, rows = 5, scrollback_limit = 16 }))
      History.restore(state, disk, policy)
      Assert.equal(state.cursor.row, 0)
      Assert.equal(state.primary:get(0, 0).glyph, " ")
      Assert.truthy(state.scrollback:size() >= 3)
      local document = state:document("primary")
      Assert.equal(state:range_text({ scope = "primary", start = { row_index = 1, column = 0 },
        finish = { row_index = 1, column = state.columns } }, 100), "stored scrollback")
      local blocks = assert(state:command_blocks())
      Assert.equal(state:command_output(8192, blocks.region_ids[blocks.rows[1]]), "résultat\n")
      Assert.equal(state:command_output(1), nil)
      state:clear_scrollback()
      Assert.equal(state:command_blocks(), nil)
      History.restore(state, disk, { restore_command_blocks = true })
      Assert.equal(state.scrollback:size(), 0)
      Assert.truthy(state:command_blocks())
      entry.pane_id = 2
      Assert.equal(Store.validate(saved), nil)
      entry.pane_id, entry.scrollback = 1, "\27[2J"
      Assert.equal(Store.validate(saved), nil)
    end)
    os.remove(path)
    assert(ok, reason)
  end,
  layout_store_migrates_v2_and_checks_native_group_membership = function()
    local window = { geometry = { height = 800, width = 1200, x = 0, y = 0 }, workspace = {
      active_tab_id = 1, tabs = { { active_pane_id = 1, id = 1, root = { kind = "leaf", pane_id = 1 } } },
    } }
    local layout, changed = Store.migrate({ schema_version = 2, windows = { window, window, window } })
    Assert.truthy(changed)
    layout.native_groups = { { windows = { 3, 1 }, selected = 2 } }
    Assert.truthy(Store.validate(layout))
    layout.native_groups[2] = { windows = { 1, 2 }, selected = 1 }
    Assert.equal(Store.validate(layout), nil)
    layout.native_groups[2] = nil
    layout.native_groups[1].selected = 3
    Assert.equal(Store.validate(layout), nil)
    layout.native_groups = nil
    layout.windows[1] = false
    Assert.equal(Store.validate(layout), nil)
  end,
  workspace_templates_keep_split_topology_and_validated_launches = function()
    local tree = require("kiwi.session.workspace").new()
    local first = assert(tree:new_tab({}))
    local second = assert(tree:split("vertical", {}, { ratio = 0.6 }))
    assert(tree:new_tab({}))
    assert(tree:focus_pane(second.id))
    local snapshot = tree:snapshot()
    local panes = {
      { id = first.id, directory = "/tmp/a dir", command = { "printf", "%s", "" } },
      { id = second.id, directory = "/var/tmp" },
      { id = tree.tabs[2].active_pane_id },
    }
    local content = assert(Store.encode_template(snapshot, panes))
    local path = os.tmpname() .. "-kiwi-template"
    local filesystem = require("kiwi.platform.filesystem")
    assert(filesystem.write_new_file(path, content))
    local overwritten = filesystem.write_new_file(path, "replace")
    local loaded, reason = Store.load_template(path)
    os.remove(path)
    Assert.equal(overwritten, false)
    assert(loaded, reason)
    Assert.equal(loaded.initial_pane, second.id)
    Assert.equal(loaded.workspace.tabs[1].root.ratio, 0.6)
    Assert.equal(loaded.launches[first.id].command[3], "")
    Assert.equal(loaded.launches[second.id].directory, "/var/tmp")
    panes[2].id = first.id
    Assert.equal(Store.encode_template(snapshot, panes), nil)
    panes[2] = nil
    Assert.equal(Store.encode_template(snapshot, panes), nil)
  end,
  named_workspaces_isolate_saved_topology_and_validate_explicit_startup_tabs = function()
    local environment = function(key) if key == "HOME" then return "/tmp/kiwi-test" end end
    Assert.equal(Store.named_path("project-one", environment, "Linux"), "/tmp/kiwi-test/.local/state/kiwi/workspaces/project-one.json")
    Assert.equal(pcall(Store.named_path, "../escape", environment, "Linux"), false)
    local path = os.tmpname()
    local function load(text)
      local file = assert(io.open(path, "wb"))
      file:write(text); file:close()
      return Store.load_template(path)
    end
    local tabs = assert(load([[{"version":1,"tabs":[{"directory":"/tmp/a dir","command":["printf","%s",""]},{}]}]]))
    Assert.equal(#tabs, 2)
    Assert.equal(tabs[1].command[3], "")
    Assert.equal(tabs[1].directory, "/tmp/a dir")
    for _, payload in ipairs({
      [[{"version":1,"tabs":[{"directory":"relative"}]}]],
      [[{"version":1,"tabs":[{"command":["sh",null,"-i"]}]}]],
      [[{"version":1,"tabs":[{"command":["\u0000"]}]}]],
      [[{"version":1,"tabs":[{"command":[]}]}]],
    }) do Assert.equal(load(payload), nil) end
    os.remove(path)
  end,
  layout_store_accepts_only_bounded_non_sensitive_topology = function()
    local snapshot = {
      schema_version = Store.schema_version,
      windows = {
        { geometry = { height = 800, width = 1200, x = 1, y = 2 }, workspace = {
          active_tab_id = 1,
          tabs = { { active_pane_id = 1, id = 1, root = { kind = "leaf", pane_id = 1 } } },
        } },
      },
    }
    Assert.truthy(Store.validate(snapshot))
    local encoded = Store.encode(snapshot)
    Assert.truthy(encoded:find("workspace", 1, true))
    Assert.truthy(not encoded:find("terminal", 1, true))
    snapshot.windows[1].geometry.width = 1
    Assert.equal(Store.validate(snapshot), nil)
  end,
  layout_store_round_trips_bounded_layout_files_and_rejects_extra_data = function()
    local path = os.tmpname() .. "-kiwi-layout"
    os.remove(path)
    local snapshot = {
      schema_version = Store.schema_version,
      windows = {
        { geometry = { height = 800, width = 1200, x = 1, y = 2 }, workspace = {
          active_tab_id = 1,
          tabs = { { active_pane_id = 1, id = 1, root = { kind = "leaf", pane_id = 1 } } },
        } },
      },
    }
    Assert.truthy(Store.write(path, snapshot))
    local loaded = assert(Store.load(path))
    Assert.equal(loaded.windows[1].geometry.width, 1200)
    snapshot.windows[1].workspace.tabs[1].root.session = { secret = "must not persist" }
    Assert.equal(Store.validate(snapshot), nil)
    local corrupt = assert(io.open(path, "wb"))
    assert(corrupt:write("{\"schema_version\":1,"))
    assert(corrupt:close())
    local invalid, reason = Store.load(path)
    Assert.equal(invalid, nil)
    Assert.equal(reason, "invalid-layout")
    os.remove(path)
  end,
  layout_store_migrates_only_valid_v1_geometry_and_topology = function()
    local legacy = {
      schema_version = 1,
      windows = {
        { id = 7, geometry = { height = 800, width = 1200, x = 1, y = 2 }, workspace = {
          active_tab_id = 4,
          tabs = { { active_pane_id = 5, id = 4, root = { kind = "leaf", pane_id = 5 } } },
        } },
      },
    }
    Assert.equal(Store.validate(legacy), nil)
    local migrated, changed = assert(Store.migrate(legacy))
    Assert.truthy(changed)
    Assert.equal(migrated.schema_version, Store.schema_version)
    Assert.equal(migrated.windows[1].id, nil)
    Assert.equal(migrated.windows[1].workspace.tabs[1].root.pane_id, 5)

    local path = os.tmpname() .. "-kiwi-v1-layout"
    os.remove(path)
    local file = assert(io.open(path, "wb"))
    assert(file:write(require("kiwi.bench.json").encode(legacy)))
    assert(file:close())
    local loaded, _, loaded_changed = assert(Store.load(path))
    Assert.truthy(loaded_changed)
    Assert.equal(loaded.schema_version, Store.schema_version)
    os.remove(path)

    legacy.windows[1].workspace.tabs[1].root.session = { secret = "not layout" }
    Assert.equal(Store.migrate(legacy), nil)
  end,
  layout_store_rejects_malformed_and_future_schema_without_restore = function()
    local malformed = { schema_version = 1, windows = {} }
    local migrated, reason = Store.migrate(malformed)
    Assert.equal(migrated, nil)
    Assert.equal(reason, "invalid-layout")
    migrated, reason = Store.migrate({ schema_version = 999, windows = {} })
    Assert.equal(migrated, nil)
    Assert.equal(reason, "unsupported-layout-version")
    local path = os.tmpname() .. "-kiwi-future-layout"
    os.remove(path)
    local file = assert(io.open(path, "wb"))
    assert(file:write('{"schema_version":999,"windows":[]}'))
    assert(file:close())
    local loaded, load_reason = Store.load(path)
    Assert.equal(loaded, nil)
    Assert.equal(load_reason, "unsupported-layout-version")
    os.remove(path)
  end,
  layout_store_uses_platform_state_paths = function()
    local environment = function(name) return name == "HOME" and "/home/kiwi" or name == "XDG_STATE_HOME" and "/state" or nil end
    Assert.equal(Store.path(environment, "Linux"), "/state/kiwi/workspace-v2.json")
    Assert.equal(Store.path(environment, "OSX"), "/home/kiwi/Library/Application Support/io.github.gongahkia.kiwi/workspace-v2.json")
    Assert.equal(Store.legacy_path(environment, "Linux"), "/state/kiwi/workspace-v1.json")
    Assert.equal(Store.legacy_path(environment, "OSX"), "/home/kiwi/Library/Application Support/io.github.gongahkia.kiwi/workspace-v1.json")
  end,
}
