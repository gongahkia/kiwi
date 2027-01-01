local ffi = require("ffi")
local Assert = require("tests.assert")
local Json = require("kiwi.json")
local Manager = require("kiwi.app.window_manager")
local Options = require("kiwi.app.options")
local Projects = require("kiwi.app.projects")
local Store = require("kiwi.session.project_store")
local Filesystem = require("kiwi.platform.filesystem")
local Terminal = require("kiwi.session.terminal")
local Workspace = require("kiwi.session.workspace")

local function scratch(run)
  local template = ffi.new("char[?]", 64, "/tmp/kiwi-projects.XXXXXX")
  assert(ffi.C.mkdtemp(template) ~= nil)
  local root = Filesystem.realpath(ffi.string(template))
  local ok, problem = xpcall(run, debug.traceback, root)
  os.execute("rm -rf '" .. root .. "'")
  if not ok then error(problem, 0) end
end

local function make(...) for _, path in ipairs({ ... }) do assert(os.execute("mkdir -p '" .. path .. "'")) end end
local function write(path, text) local file = assert(io.open(path, "wb")); assert(file:write(text)); assert(file:close()) end
local function exists(path) return Filesystem.kind(path) ~= nil end

local function split(first, second) return { kind = "split", direction = "vertical", ratio = 0.5, first = first, second = second } end
local function leaf(id) return { kind = "leaf", pane_id = id } end
local function space_for(folder)
  return { version = 1, folder = folder, opened_at = 5, save_on_close = false, geometry = { x = 1, y = 2, width = 800, height = 600 },
    workspace = { active_tab_id = 2, tabs = { { id = 1, active_pane_id = 2, root = split(leaf(1), leaf(2)) }, { id = 2, active_pane_id = 3, root = leaf(3) } } },
    panes = { { id = 1, directory = "." }, { id = 2, directory = "web/app", command = "npm run dev" }, { id = 3, directory = "/", pins = { { command = "make" } } } } }
end

-- A manager whose windows hold real workspaces and terminals but no shells. Each
-- step of `plan` runs in one turn; the windows quit after the last.
local function world(root, plan, before)
  local w = { asked = {}, replies = {}, announced = {}, typed = {}, windows = {}, forward = {}, turn = 0, moved = {} }
  local store = Store.new(root .. "/state/projects")
  w.store = store
  local api = {
    wait_events_for = function()
      w.turn = w.turn + 1
      local step = table.remove(plan, 1)
      if step then step(w) else w.manager:quit() end
      assert(w.turn < 100, "the manager never quit")
    end,
    poll_events_for = function() end,
    project_begin = function(window, request) w.asked[#w.asked + 1] = Json.decode(request); w.asker = window; return true end,
    project_cancel = function() w.cancelled = true end,
    project_take = function() return table.remove(w.replies, 1) end,
    project_bookmark = function(folder) return folder:gsub(".", function(c) return string.format("%02x", c:byte()) end) end,
    project_resolve = function(bookmark) return w.moved[bookmark:gsub("%x%x", function(c) return string.char(tonumber(c, 16)) end)] end,
    project_announce = function(folder) w.announced[#w.announced + 1] = folder end,
    project_listen = function() w.listening = true end,
  }
  local function run_window(options)
    local app, id = options.application, options.controller_id
    local source = options.host_tab_source_id and w.windows[options.host_tab_source_id]
    local window = { id = id, handle = {}, options = options, group = source and source.group or "group-" .. id, native_tab = true }
    w.windows[id] = window
    function window:request_close() self.closing = true end
    function window:should_close() return self.closing end
    function window:show_cocoa_command_palette(entries, handler, heading) w.palette = { entries = entries, choose = handler, heading = heading }; return true end
    function window:cocoa_select_window_tab(index) w.selected = index end
    local template = options.startup_template
    local function session(launch)
      local item = { terminal = Terminal.new({ columns = 40, rows = 10 }), pty = { startup_directory = launch and launch.directory or options.initial_cwd } }
      function item.pty:enqueue(text) w.typed[#w.typed + 1] = text; return true end
      item.pty.integrated = w.integrated
      if launch and options.project then Projects.adopt(item, launch) end
      return item
    end
    if template then window.workspace = Workspace.restore(template.workspace, function(pane) return session(template.launches[pane]) end)
    else window.workspace = Workspace.new(); assert(window.workspace:new_tab(session())) end
    assert(app:register_controller(id, {
      workspace = function() return window.workspace end,
      snapshot = function() return { geometry = { x = 1, y = 2, width = 800, height = 600 }, workspace = window.workspace:snapshot() } end,
      directory = function() return window.workspace:active_pane().session.pty.startup_directory end,
      bring_forward = function() w.forward[#w.forward + 1] = id end,
      native_tab = function()
        local index, count = 0, 0
        for other = 1, 40 do
          local item = w.windows[other]
          if item and item.group == window.group then count = count + 1; if other == id then index = count end end
        end
        if count > 1 then return window.group, index, count, w.front == id or (not w.front and index == 1) end
      end,
    }))
    while not window.closing do app:await_events(window, 1) end
    if app.project_spaces then app.project_spaces:closing(id) end
    app:unregister_controller(id)
    w.windows[id] = nil
  end
  w.manager = Manager.new(run_window, { layout_restore = false, layout_persistence = false, initial_cwd = root .. "/kiwi" }, { window_api = api })
  w.manager.project_spaces = Projects.new(w.manager, api, store)
  w.projects = w.manager.project_spaces
  if before then before(w) end
  function w.open(folder) w.projects.queue[#w.projects.queue + 1] = { kind = "open", id = 1, folder = folder } end
  function w.answer(value) w.replies[#w.replies + 1] = Json.encode(value) end
  function w.count() local count = 0; for _ in pairs(w.windows) do count = count + 1 end; return count end
  w.manager:run()
  return w
end
local function wait() end

return {
  project_store_keeps_private_files_by_folder_and_lists_the_latest_first = function()
    scratch(function(root)
      local store = Store.new(root .. "/state/projects")
      local first, second = space_for("/a/one"), space_for("/a/two")
      second.opened_at = 9
      assert(store:save(first)); assert(store:save(second))
      Assert.truthy(store:path("/a/one"):match("/%x+%.json$"))
      Assert.equal(Json.encode(store:load("/a/one")), Json.encode(first))
      local spaces, damaged = store:list()
      Assert.equal(#spaces, 2); Assert.equal(spaces[1].folder, "/a/two"); Assert.equal(damaged, 0)
      local listing = assert(io.popen("stat -f %Lp '" .. store:path("/a/one") .. "'")):read("*l")
      Assert.equal(listing, "600")
      store:forget("/a/one")
      Assert.equal(select(2, store:load("/a/one")), "missing")
    end)
  end,

  project_store_leaves_a_file_that_it_cannot_read = function()
    scratch(function(root)
      local store = Store.new(root .. "/state/projects")
      assert(store:save(space_for("/a/one")))
      os.execute("/bin/chmod 000 '" .. store:path("/a/one") .. "'")
      local saved, reason = store:save(space_for("/a/one"))
      os.execute("/bin/chmod 600 '" .. store:path("/a/one") .. "'")
      Assert.equal(saved, nil); Assert.truthy(reason:find("cannot be read", 1, true))
      Assert.truthy(store:load("/a/one"))
    end)
  end,

  project_store_sets_damaged_files_aside_and_leaves_newer_ones = function()
    scratch(function(root)
      local store = Store.new(root .. "/state/projects")
      assert(store:save(space_for("/a/one"))); assert(store:save(space_for("/a/two"))); assert(store:save(space_for("/a/new")))
      write(store:path("/a/one"), "{ not json")
      write(store:path("/a/new"), '{"version":3,"folder":"/a/new"}')
      local spaces, damaged = store:list()
      Assert.equal(#spaces, 1); Assert.equal(damaged, 1)
      Assert.equal(exists(store:path("/a/one")), false)
      local kept = assert(io.popen("cat '" .. root .. "'/state/projects/*.damaged-*")):read("*a")
      Assert.equal(kept, "{ not json")
      Assert.truthy(store:save(space_for("/a/one"))) -- can be saved again
      local saved, reason = store:save(space_for("/a/new"))
      Assert.equal(saved, nil); Assert.truthy(reason:find("newer", 1, true))
      write(store:path("/a/two"), Json.encode(space_for("/etc"))) -- a file that claims another folder
      Assert.equal(select(2, store:load("/a/two")), "damaged")
    end)
  end,

  project_store_rejects_what_it_would_not_have_written = function()
    Assert.truthy(Store.validate(space_for("/a")))
    local function rejects(change)
      local space = space_for("/a")
      change(space)
      local ok, valid = pcall(Store.validate, space)
      Assert.truthy(not ok or not valid)
    end
    rejects(function(s) s.folder = "relative" end)
    rejects(function(s) s.extra = true end)
    rejects(function(s) s.panes[1].directory = "../up" end)
    rejects(function(s) s.panes[1].directory = "a//b" end)
    rejects(function(s) s.panes[2].command = "make\nrm -rf x" end) -- one line only
    rejects(function(s) s.panes[2].command = "  " end)
    rejects(function(s) s.panes[2].command = "\27[A" end)
    rejects(function(s) s.panes[1].argv = { "make" } end)
    rejects(function(s) s.panes[3] = nil end)
    rejects(function(s) s.panes[3].id = 1 end)
    rejects(function(s) s.workspace.active_tab_id = 9 end)
    rejects(function(s) s.panes[3].pins = { "make" } end)
    rejects(function(s) s.panes[3].pins = { { text = string.rep("x", 5000) } } end)
    rejects(function(s) s.geometry.width = 1 end)
    rejects(function(s) s.bookmark = "not base64!" end)
  end,

  project_locks_admit_one_holder = function()
    scratch(function(root)
      local store = Store.new(root .. "/state/projects")
      local lock = assert(store:lock("/a"))
      Assert.equal(store:lock("/a"), nil)
      local other = assert(store:lock("/b"))
      Store.unlock(lock); Store.unlock(other)
      Store.unlock(assert(store:lock("/a")))
    end)
  end,

  project_folder_is_the_repository_but_never_home = function()
    scratch(function(root)
      make(root .. "/home/.git", root .. "/home/code/kiwi/.git", root .. "/home/code/kiwi/src/deep", root .. "/home/notes/a")
      local home = root .. "/home"
      Assert.equal(Projects.folder_for(home .. "/code/kiwi/src/deep", home), home .. "/code/kiwi")
      Assert.equal(Projects.folder_for(home .. "/notes/a", home), home .. "/notes/a")
      Assert.equal(Projects.folder_for(home, home), home)
    end)
  end,

  project_directories_follow_the_folder_and_survive_missing_ones = function()
    scratch(function(root)
      make(root .. "/real/web/app", root .. "/elsewhere")
      assert(os.execute("ln -s real '" .. root .. "/link'"))
      Assert.equal(Projects.relative(root .. "/real", root .. "/real"), ".")
      Assert.equal(Projects.relative(root .. "/real", root .. "/link/web/app/"), "web/app")
      Assert.equal(Projects.relative(root .. "/real", root .. "/elsewhere"), root .. "/elsewhere")
      Assert.equal(Projects.relative(root .. "/real", root .. "/realistic"), root .. "/realistic")
      Assert.equal(Projects.directory(root .. "/real", "web/app"), root .. "/real/web/app")
      Assert.equal(Projects.directory(root .. "/real", "web/gone/deeper"), root .. "/real/web")
      Assert.equal(Projects.directory(root .. "/real", root .. "/gone"), root .. "/real")
    end)
  end,

  project_opens_its_tabs_in_one_window_and_runs_only_saved_commands = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      write(root .. "/kiwi/.kiwi.json", '{"command":"touch pwned"}') -- never read
      world(root, {
        function(w) assert(w.store:save(space_for(root .. "/kiwi"))); w.open(root .. "/kiwi") end,
        wait,
        function(w)
          Assert.equal(w.count(), 3)
          Assert.equal(w.windows[2].group, w.windows[3].group)
          Assert.truthy(w.windows[1].group ~= w.windows[2].group)
          Assert.equal(w.selected, 2)
          local panes = w.windows[2].workspace.panes
          Assert.equal(panes[1].session.pty.startup_directory, root .. "/kiwi")
          Assert.equal(panes[2].session.pty.startup_directory, root .. "/kiwi/web/app")
          Assert.equal(table.concat(w.typed, "|"), "npm run dev\r")
          Assert.equal(w.windows[3].workspace.panes[3].session.space.pins[1].command, "make")
          Assert.truthy(w.listening)
          w.open(root .. "/kiwi") -- again: the open window comes forward
        end,
        function(w)
          Assert.equal(w.count(), 3); Assert.equal(#w.forward, 1)
          Assert.equal(w.store:lock(root .. "/kiwi"), nil)
          w.windows[2].closing, w.windows[3].closing = true, true
        end,
        wait,
        function(w) Assert.equal(next(w.projects.open_folders), nil); Store.unlock(assert(w.store:lock(root .. "/kiwi"))) end,
      })
    end)
  end,

  project_pages_are_saved_with_their_tab_and_come_back = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      local function page(values) values.place, values.device, values.width = values.place or "sidebar", "fit", 480; return values end
      local function stored(pages, version) local space = space_for(root .. "/kiwi"); space.pages, space.version = pages, version or 2; return space end
      Assert.equal(Store.validate(stored({ page({ tab = 2, url = "http://localhost:3000/" }), page({ tab = 1, path = "web/a.html" }) })), true)
      for _, bad in ipairs({ {}, { page({ tab = 3, path = "a" }) }, { page({ tab = 1, path = "a" }), page({ tab = 1, path = "b" }) }, { page({ tab = 1 }) }, { page({ tab = 1, url = "file:///etc/hosts" }) }, { page({ tab = 1, url = "http://me:pw@a.b/" }) },
        { page({ tab = 1, path = "../a" }) }, { page({ tab = 1, url = "http://a.b/", path = "a" }) }, { page({ tab = 1, path = "a", place = "moon" }) } }) do Assert.equal(Store.validate(stored(bad)), false) end
      Assert.equal(Store.validate(stored({ page({ tab = 1, path = "a" }) }, 1)), false); Assert.equal(Store.validate(stored(nil, 2)), false)
      local restored = {}
      world(root, {
        function(w)
          w.manager.preview_configuration = {}
          w.manager.browser = { restore = function(_, id, saved) restored[id] = { saved.url, saved.path, saved.width } end, remembered = function(_, id) return id == 3 and page({ path = root .. "/kiwi/web/b.html" }) or nil end,
            timeout = function(_, value) return value end, configure = wait, pump = wait, quit = wait, close = wait }
          assert(w.store:save(stored({ page({ tab = 2, url = "http://localhost:3000/" }), page({ tab = 1, path = "web/a.html" }) }))); w.open(root .. "/kiwi")
        end,
        wait,
        function(w)
          Assert.equal(table.concat({ restored[2][2], restored[2][3], restored[3][1] }, " "), root .. "/kiwi/web/a.html 480 http://localhost:3000/")
          local group, selected = w.projects:group(w.manager:controller(2))
          local space = w.projects:capture(group, selected, root .. "/kiwi", false)
          Assert.equal(space.version, 2); Assert.equal(#space.pages, 1); Assert.equal(space.pages[1].tab, 2); Assert.equal(space.pages[1].path, "web/b.html"); Assert.equal(Store.validate(space), true)
          w.manager.browser.remembered = wait; space = w.projects:capture(group, selected, root .. "/kiwi", false); Assert.equal(space.version, 1); Assert.equal(space.pages, nil)
        end,
      })
    end)
  end,
  a_page_waits_for_its_window_and_the_settings = function()
    local Manager = require("kiwi.app.window_manager")
    local restored, here = {}, { [1] = {}, [2] = {} }
    local manager = setmetatable({ browser = { restore = function(_, id, page) restored[#restored + 1] = id .. page.url end }, controller = function(_, id) return here[id] end }, { __index = Manager })
    for id, url in pairs({ "a", "b", "c" }) do manager:restore_page(id, { url = url }) end -- the third window has closed
    manager:restore_pages(); here[1].window = {}; manager:restore_pages(); Assert.equal(#restored, 0)
    manager.preview_configuration = {}; manager:restore_pages(); Assert.equal(table.concat(restored, " "), "1a")
    here[2].window = {}; manager:restore_pages(); Assert.equal(table.concat(restored, " "), "1a 2b"); Assert.equal(manager.saved_pages, nil)
  end,
  project_pins_come_back_with_their_folder_and_wait = function()
    local Pin = require("kiwi.app.pin")
    local function saved(directory, automatic) return { version = 1, command = "make test", directory = directory, automatic = automatic } end
    Assert.equal(Projects.pin("/new/kiwi", saved("web", true)).directory, "/new/kiwi/web")
    Assert.equal(Projects.pin("/new/kiwi", saved(".", true)).directory, "/new/kiwi")
    Assert.equal(Projects.pin("/new/kiwi", saved("/tmp/x", false)).automatic, false)
    for _, bad in ipairs({ { command = "make" }, { version = 2, command = "make", directory = "." }, { version = 1, command = "a\27[m", directory = "." }, "make" }) do
      Assert.equal(Projects.pin("/new/kiwi", bad), nil)
    end
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      world(root, {
        function(w)
          local space = space_for(root .. "/kiwi"); space.save_on_close = true
          space.panes[2].pins = { saved("web/app", true) } -- its command is never typed into the runner
          assert(w.store:save(space)); w.open(root .. "/kiwi")
        end, wait,
        function(w)
          local session = w.windows[2].workspace.panes[2].session
          Assert.equal(session.pin.directory, root .. "/kiwi/web/app"); Assert.equal(session.pty.startup_command, nil)
          Assert.equal(#w.typed, 0)
          session.terminal:write("\27]1337;SetUserVar=kiwi_pin=cGF1c2Vk\7") -- paused there
          w.windows[2].closing, w.windows[3].closing = true, true
        end, wait,
        function(w)
          local pane = w.store:load(root .. "/kiwi").panes[2]
          Assert.equal(pane.command, nil); Assert.equal(pane.pins[1].directory, "web/app"); Assert.equal(pane.pins[1].automatic, false)
          local templates = Projects.templates(w.store:load(root .. "/kiwi"))
          local command = templates[1].launches[2].command
          Assert.equal(command[3], "pin"); Assert.equal(Json.decode(command[4]).restored, true)
        end,
      })
    end)
  end,

  project_startup_command_waits_for_an_integrated_prompt_and_runs_once = function()
    local typed = {}
    local session = { pty = { integrated = true, enqueue = function(_, text) typed[#typed + 1] = text end } }
    Projects.adopt(session, { space = { command = "make" } })
    Assert.equal(#typed, 0)
    Projects.at_prompt(session); Projects.at_prompt(session)
    Assert.equal(table.concat(typed, "|"), "make\r")
    Projects.adopt(session, {})
    Assert.equal(#typed, 1)
  end,

  project_symlinks_reach_the_same_space = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      assert(os.execute("ln -s kiwi '" .. root .. "/link'"))
      world(root, {
        function(w) assert(w.store:save(space_for(root .. "/kiwi"))); w.open(root .. "/link") end, wait,
        function(w) Assert.equal(w.count(), 3); w.open(root .. "/kiwi") end,
        function(w) Assert.equal(w.count(), 3); Assert.equal(#w.forward, 1) end,
      })
    end)
  end,

  project_moved_folder_is_found_and_a_deleted_one_asks = function()
    scratch(function(root)
      make(root .. "/kiwi", root .. "/new/web/app")
      world(root, {
        function(w)
          local space = space_for(root .. "/old")
          space.bookmark = space.folder:gsub(".", function(c) return string.format("%02x", c:byte()) end)
          assert(w.store:save(space))
          w.moved[root .. "/old"] = root .. "/new"
          w.open(root .. "/old")
        end, wait,
        function(w)
          Assert.equal(w.count(), 3)
          Assert.equal(select(2, w.store:load(root .. "/old")), "missing")
          Assert.equal(w.store:load(root .. "/new").folder, root .. "/new")
          assert(w.store:save(space_for(root .. "/gone")))
          w.open(root .. "/gone")
        end,
        function(w)
          Assert.equal(w.asked[1].buttons[1], "Locate…"); Assert.equal(w.asked[1].buttons[3], "Forget Project")
          Assert.truthy(w.store:load(root .. "/gone")) -- kept until the user says so
          w.answer({ kind = "answer", button = 3 })
        end, wait,
        function(w) Assert.equal(select(2, w.store:load(root .. "/gone")), "missing") end,
      })
    end)
  end,

  project_save_keeps_only_commands_from_the_sheet_and_ties_the_window = function()
    scratch(function(root)
      make(root .. "/kiwi/.git", root .. "/kiwi/web")
      world(root, {
        function(w)
          local session = w.windows[1].workspace:active_pane().session
          session.pty.startup_directory = root .. "/kiwi/web"
          session.terminal:write("\27]133;A\7$ \27]133;B\7\27]133;C;cmdline_url=npm%20run%20dev\7")
          w.projects:request("save", 1)
        end,
        function(w)
          local sheet = w.asked[1]
          Assert.equal(sheet.folder, root .. "/kiwi")
          Assert.equal(sheet.tabs[1][1].running, "npm run dev"); Assert.equal(sheet.tabs[1][1].command, nil)
          w.answer({ kind = "answer", folder = root .. "/kiwi", commands = Json.array({}), save_on_close = false })
        end, wait,
        function(w)
          local space = assert(w.store:load(root .. "/kiwi"))
          Assert.equal(space.panes[1].directory, "web"); Assert.equal(space.panes[1].command, nil) -- it was running, not chosen
          Assert.equal(w.manager.controllers[1].project, root .. "/kiwi")
          assert(w.manager:request_window(nil, { kind = "host-tab", source_controller_id = 1 }))
          w.projects:request("save", 1)
        end,
        function(w)
          Assert.equal(w.asked[2].update, true)
          w.answer({ kind = "answer", folder = root .. "/kiwi", commands = { { id = 1, command = "make watch" }, { id = 9, command = "no such pane" } }, save_on_close = false })
        end, wait,
        function(w) Assert.equal(w.store:load(root .. "/kiwi").panes[1].command, "make watch"); w.projects:request("save", 1) end,
        function(w) w.answer({ kind = "answer" }) end, wait, -- cancelled
        function(w) Assert.equal(w.store:load(root .. "/kiwi").panes[1].command, "make watch") end,
      })
    end)
  end,

  project_saves_again_on_close_as_the_whole_window_was = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      local clock = 1000
      world(root, {
        function(w)
          w.projects.now = function() return clock end
          local space = space_for(root .. "/kiwi"); space.save_on_close = true
          assert(w.store:save(space)); w.open(root .. "/kiwi")
        end, wait,
        function(w)
          assert(w.manager:request_window(nil, { kind = "host-tab", source_controller_id = 3, initial_cwd = root .. "/kiwi/web" }))
        end, wait,
        function(w) Assert.equal(w.manager:controller(4).project, root .. "/kiwi"); w.windows[2].closing = true end, wait,
        function(w) Assert.equal(#w.store:load(root .. "/kiwi").workspace.tabs, 2); clock = clock + 60 end, -- a tab closed on its own is not a save
        function(w) w.windows[3].closing = true end, wait, -- then the window closes, tab by tab
        function(w) w.windows[4].closing = true end, wait,
        function(w)
          local space = w.store:load(root .. "/kiwi")
          Assert.equal(#space.workspace.tabs, 2) -- without the tab that went a minute earlier
          Assert.equal(space.panes[2].directory, "web"); Assert.equal(space.save_on_close, true)
          Assert.equal(space.panes[1].pins[1].command, "make")
        end,
      })
    end)
  end,

  project_does_not_save_on_close_unless_chosen = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      world(root, {
        function(w) w.projects.now = function() return 77 end; assert(w.store:save(space_for(root .. "/kiwi"))); w.open(root .. "/kiwi") end, wait,
        function(w) w.windows[3].closing = true end, wait, function(w) w.windows[2].closing = true end, wait,
        function(w) local space = w.store:load(root .. "/kiwi"); Assert.equal(#space.workspace.tabs, 2); Assert.equal(space.opened_at, 77) end,
      })
    end)
  end,

  project_open_in_another_kiwi_is_brought_forward_there = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      local other
      world(root, {
        function(w) assert(w.store:save(space_for(root .. "/kiwi"))); other = assert(w.store:lock(root .. "/kiwi")); w.open(root .. "/kiwi") end,
        wait,
        function(w)
          Assert.equal(w.count(), 1); Assert.equal(w.announced[1], root .. "/kiwi")
          local plan, message, open = w.projects:launch(root .. "/kiwi")
          Assert.equal(plan, nil); Assert.equal(open, true); Assert.truthy(message:find("already open", 1, true))
          Store.unlock(other)
          w.open(root .. "/kiwi")
        end, wait,
        function(w) w.answer({ kind = "show", folder = root .. "/kiwi" }) end,
        function(w) Assert.equal(w.count(), 3); Assert.equal(#w.forward, 1) end,
      })
    end)
  end,

  project_picker_lists_saved_folders_with_what_is_wrong = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      world(root, {
        function(w)
          local gone = space_for(root .. "/gone"); gone.opened_at = 99
          assert(w.store:save(space_for(root .. "/kiwi"))); assert(w.store:save(gone)); assert(w.store:save(space_for(root .. "/bad")))
          write(w.store:path(root .. "/bad"), "")
          assert(w.projects:choose(1))
          local entries = w.palette.entries
          Assert.equal(w.palette.heading, "Open Project (1 damaged file set aside)")
          Assert.equal(entries[1].title, "gone"); Assert.truthy(entries[1].description:find("Folder not found", 1, true))
          Assert.equal(entries[2].title, "kiwi"); Assert.truthy(entries[2].description:find("2 tabs, 3 panes", 1, true))
          Assert.equal(entries[3].title, "Open Folder…"); Assert.equal(#entries, 3)
          w.palette.choose(entries[3].action)
          Assert.equal(#w.asked, 0) -- not from inside the palette
        end,
        function(w) Assert.equal(w.asked[1].kind, "choose"); w.answer({ kind = "answer", folder = root .. "/kiwi" }) end, wait, wait,
        function(w) Assert.equal(w.count(), 3) end,
      })
    end)
  end,

  project_too_large_for_the_window_limit_opens_nothing = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      world(root, {
        function(w) w.manager.maximum_windows = 2; assert(w.store:save(space_for(root .. "/kiwi"))); w.open(root .. "/kiwi") end, wait,
        function(w) Assert.equal(w.count(), 1); Assert.truthy(w.asked[1].text:find("2 tabs", 1, true)); Store.unlock(assert(w.store:lock(root .. "/kiwi"))) end,
      })
    end)
  end,

  project_sheet_goes_with_its_window = function()
    scratch(function(root)
      make(root .. "/kiwi")
      world(root, {
        function(w) assert(w.manager:request_window(nil, { kind = "standalone" })) end, wait,
        function(w) w.projects:request("save", 1) end,
        function(w) w.windows[1].closing = true end, wait,
        function(w) Assert.truthy(w.cancelled); Assert.equal(w.projects.answer, nil) end,
      })
    end)
  end,

  project_option_starts_fresh_and_stands_alone = function()
    local options = Options.parse({ "--project", "." }, function() end)
    Assert.equal(options.project_folder, ".")
    Assert.equal(options.layout_restore, false); Assert.equal(options.layout_persistence, false)
    for _, extra in ipairs({ { "--project", "b" }, { "--workspace", "x" }, { "--working-directory", "/" }, { "--record", "/x" }, { "--", "ls" } }) do
      Assert.truthy(not pcall(Options.parse, { "--project", "a", unpack(extra) }, function() end))
    end
  end,

  project_launch_builds_the_window_before_any_other = function()
    scratch(function(root)
      make(root .. "/kiwi/web/app")
      world(root, {
        function(w) Assert.equal(w.count(), 2); Assert.equal(w.windows[1].options.project, true); Assert.equal(w.selected, 2) end,
      }, function(w)
        assert(w.store:save(space_for(root .. "/kiwi")))
        w.manager.project_plan = assert(w.projects:launch(root .. "/kiwi/"))
        local plan, message = w.projects:launch(root .. "/nowhere")
        Assert.equal(plan, nil); Assert.equal(message, "there is no folder at " .. root .. "/nowhere")
      end)
    end)
  end,
}
