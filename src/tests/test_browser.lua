local Assert = require("tests.assert")
local Browser = require("kiwi.app.browser")
local Config = require("kiwi.config")
local ContextMenu = require("kiwi.app.context_menu")
local Schema = require("kiwi.app.control_schema")
local Json = require("kiwi.json")
local Terminal = require("kiwi.session.terminal")

local function falsy(value) Assert.equal(not value, true) end
local function same(actual, wanted)
  for key, value in pairs(wanted) do Assert.equal(actual[key], value) end
  for key in pairs(actual) do Assert.truthy(wanted[key] ~= nil, tostring(key)) end
end
local here = io.popen("pwd"):read("*l")
local function url(text, directory) local target, reason = Browser.resolve(text, directory or here, "/Users/somebody"); return target and (target.url or target.path), reason, target end
local function world(settings)
  local w = { opened = {}, placed = {}, choices = {}, notices = {}, loads = 0, events = {}, asked = {} }
  local api = { move = function(_, id, apart) w.moved = { id, apart } end, end_window = function(id) w.ended = id end, open = function(_, text) w.opened[#w.opened + 1] = Json.decode(text); return not w.refuse end, place = function(_, _, inset, width) w.placed = { inset, width } end,
    style = function(text) w.style = Json.decode(text) end, focus = function(window, wanted) window.focused = wanted end, has_focus = function(window) return window.focused == true end,
    facts = function() return w.facts or '{"kind":"web","url":"http://localhost:1/","title":"T"}' end, say = function(_, words) w.notices[#w.notices + 1] = words end,
    take = function() return table.remove(w.choices, 1) end, ask = function(_, id, verb, argument) w.asked = { id, verb, argument }; return true end, reload = function() w.reloaded = true end }
  w.window = { drawable_size = function() return 2400, 1600 end, notice = function(_, words) w.notices[#w.notices + 1] = words end }
  w.controller = { id = 1, window = w.window, adapter = { directory = function() return here end } }
  w.manager = { controller = function(_, id) return id == 1 and w.controller or nil end, control = { record_event = function(_, event) w.events[#w.events + 1] = event end } }
  w.browser = Browser.new(w.manager, { load = function() w.loads = w.loads + 1; return api end, home = "/Users/somebody", requests = function() return w.folder end })
  w.manager.preview = function() return w.browser end
  w.browser:configure(Config.parse(settings or "", "test"))
  function w.room() return w.browser:place(1, w.window, 2) end
  return w
end
local function screen(text, columns) local made = Terminal.new({ columns = columns or 60, rows = 6 }); made:write(text); return Terminal.state(made) end

return {
  browser_reads_addresses_ports_and_files = function()
    for text, wanted in pairs({ ["3000"] = "http://localhost:3000/", ["localhost:8080/a?b#c"] = "http://localhost:8080/a?b#c", ["127.0.0.1:5"] = "http://127.0.0.1:5/", ["[::1]:80/x"] = "http://[::1]:80/x",
      ["example.com"] = "https://example.com/", ["example.com/a b"] = false, ["devbox:3000"] = "http://devbox:3000/", ["HTTPS://x.y/z"] = "HTTPS://x.y/z", ["README.md"] = here .. "/README.md",
      ["file://" .. here .. "/README.md"] = here .. "/README.md", ["70000"] = false, ["javascript:alert(1)"] = false, ["ssh://host"] = false, ["data:text/html,x"] = false, ["file://host/etc/hosts"] = false,
      [""] = false, ["nowhere.html"] = false, ["/dev/zero"] = false, ["a\27b"] = false }) do Assert.equal((url(text)) or false, wanted) end
  end,
  browser_gives_a_page_its_folder_but_never_a_home_folder = function()
    local target = Browser.resolve("README.md", here, "/Users/somebody"); Assert.equal(target.root, here)
    Assert.equal(Browser.resolve("README.md", here, here).root, nil)
    Assert.equal(Browser.resolve("README.md", here, here .. "/src").root, nil) -- a folder above it
    Assert.equal(select(2, Browser.resolve("x.html", nil, here)), "Kiwi does not know which folder this is in")
  end,
  browser_finds_the_address_under_the_pointer = function()
    local state = screen("see http://a.b/c(d), (http://x.y/z). at localhost:3000/q\r\nopen report.html now\r\n\27]8;;https://link.to/\7label\27]8;;\7 mylocalhost:3000")
    local function at(row, column) return Browser.at(state, row, column, function(name) return name == "report.html" end) end
    Assert.equal(at(0, 1), nil); Assert.equal(at(0, 6), "http://a.b/c(d)"); Assert.equal(at(0, 25), "http://x.y/z"); Assert.equal(at(0, 45), "localhost:3000/q")
    Assert.equal(at(1, 6), "report.html"); Assert.equal(at(1, 1), nil); Assert.equal(at(2, 2), "https://link.to/"); Assert.equal(at(2, 8), nil)
    Assert.equal(Browser.at(screen("http://localhost:3000/a/long/one", 12), 1, 3), "http://localhost:3000/a/long/one") -- wrapped
    Assert.equal(Browser.newest("http://a.b old\n  Local: http://localhost:5173/\n done"), "http://localhost:5173/"); Assert.equal(Browser.newest("none"), nil)
  end,
  browser_loads_nothing_before_the_first_page = function()
    local w = world(); w.browser:pump(); Assert.equal(w.room(), 0); Assert.equal(w.browser:facts(1).open, false); Assert.equal(w.loads, 0)
    w.browser:open_text(1, "3000"); Assert.equal(w.loads, 1); Assert.equal(w.room(), 480 * 2); Assert.equal(w.window.focused, nil) -- a page takes no keys
    same(w.style, { device = "fit", reload = true, keep = true, inspector = true, popups = true })
  end,
  browser_keeps_room_for_the_terminal_and_the_notes = function()
    local w = world("browser-width = 800"); w.window.notes_width = 320; w.browser:open_text(1, "3000")
    Assert.equal(w.room(), 600 * 2); same(w.placed, { 320, 600 })
    w.window.drawable_size = function() return 1000, 800 end; w.window.notes_width = 0
    Assert.equal(w.room(), 0); same(w.placed, { 0, 300 }) -- over the terminal
    w.choices[1] = "width 9999"; w.browser:pump(); Assert.equal(w.browser.width, 3000)
  end,
  browser_switches_the_keyboard_and_closes = function()
    local w = world(); w.browser:perform("show-browser", 1); w.room(); Assert.truthy(w.window.focused)
    w.browser:perform("focus-browser", 1); falsy(w.window.focused); w.browser:perform("show-browser", 1); Assert.truthy(w.window.focused)
    w.browser:perform("show-browser", 1); Assert.equal(w.placed[2], 0); Assert.equal(w.room(), 0); Assert.equal(w.events[1].kind, "browser-closed")
    w.browser:perform("preview-link", 1, { state = screen("at http://localhost:9/"), directory = here }); Assert.equal(w.opened[1].url, "http://localhost:9/")
    w.browser:perform("preview-link", 1, { state = screen("nothing"), directory = here }); Assert.equal(w.notices[1], "There is no web address in the output")
    Assert.equal(select(2, world("browser = false").browser:open_text(1, "3000")), "The preview is off: see browser in the settings")
  end,
  browser_page_moves_to_its_own_window_and_back = function()
    local w = world(); falsy(w.browser:move(1))
    w.browser:open_text(1, "3000"); Assert.equal(w.room(), 960); Assert.equal(w.moved, nil)
    w.choices[1] = "move 1"; w.browser:pump(); same(w.moved, { 1, true }); Assert.equal(w.room(), 0)
    w.browser:open_text(1, "4000"); same(w.moved, { 1, true }); w.browser:open_text(1, "4000", nil, false, "sidebar"); same(w.moved, { 1, false }); Assert.equal(w.room(), 960)
    w.choices[1] = "do 1 move-browser"; w.browser:pump(); same(w.moved, { 1, true }) -- a shortcut pressed in the page's window
    w.browser:perform("show-browser", 1); Assert.truthy(w.window.focused); w.browser:perform("show-browser", 1); Assert.equal(w.browser:facts(1).open, false)
    w = world("browser-place = window"); w.browser:perform("show-browser", 1); same(w.moved, { 1, true }); Assert.truthy(w.window.focused)
    w.controller = nil; w.manager.controller = function() end; w.browser:pump(); Assert.equal(w.ended, 1); Assert.equal(next(w.browser.pages), nil)
  end,
  browser_private_page_comes_back_private = function()
    local w = world(); w.browser:open_text(1, "3000", nil, false, nil, true); Assert.equal(w.opened[1].private, true)
    w.choices[1] = "private 1 0"; w.browser:pump(); w.browser:close(1); w.browser:perform("show-browser", 1); Assert.equal(w.opened[2].private, nil)
    w.browser:open_text(1, "README.md", here, false, nil, true); Assert.equal(w.opened[3].private, nil) -- a file never has logins
  end,
  browser_offers_the_address_a_server_moved_to = function()
    local w = world(); local offers, now = {}, 10
    w.browser.clock = function() return now end
    w.browser.printed = function() return w.printed or "" end
    w.browser:open_text(1, "5173"); w.browser.api.offer = function(_, url) offers[#offers + 1] = url end
    w.printed = "ready\n  Local: http://localhost:5174/\n"; w.browser:pump(); Assert.equal(#offers, 0) -- it does not wait
    w.choices[1] = "waiting 1 http://localhost:5173/"; w.printed = "http://localhost:5173/ https://example.com:5174/"; w.browser:pump(); Assert.equal(#offers, 0) -- the same one, and one elsewhere
    Assert.equal(w.browser:timeout(60), 1); w.printed = "Local: http://localhost:5174/"; w.browser:pump(); Assert.equal(#offers, 0) -- once a second
    now = 11; w.browser:pump(); same(offers, { "http://localhost:5174/" }); Assert.equal(#w.opened, 1) -- only offered
    w.choices[1] = "loaded 1"; w.browser:pump(); now = 20; w.browser:pump(); Assert.equal(#offers, 1); Assert.equal(w.browser:timeout(60), 60)
  end,
  browser_page_errors_are_cleaned_and_marked = function()
    local PageErrors = require("kiwi.app.page_errors")
    Assert.equal(PageErrors.clean("a\27[2J\r\nb\t c\226\128\174d\243\160\129\129e\194\155f\255g \226\128\139", 100), "a[2J b cdefg")
    Assert.equal(PageErrors.clean(("é"):rep(20), 11), "éééé…"); Assert.equal(PageErrors.clean(nil, 9), "")
    local url = "https://me:secret@shop.test/cart?token=1#x"
    same({ PageErrors.text(url, { { kind = "error", text = "x\n- error: y", file = "https://me:secret@shop.test/js/a.js?v=2", line = 9 }, { kind = "warn", text = "w", file = "", line = 0 } }, 5) },
      { "Errors from the page https://shop.test/cart. The page wrote these lines:\n- error: x - error: y (js/a.js:9)\n- warning: w\n- and 3 before these" })
    local many = {}; for index = 1, 30 do many[index] = { kind = "error", text = "e" .. index } end
    local text = PageErrors.text("", many); Assert.truthy(text:find("e30", 1, true) and not text:find("e10\n", 1, true) and text:find("and 10 before", 1, true)); Assert.equal(PageErrors.text("x", {}), "")
    Assert.equal(PageErrors.quoted("it's \\"), "'it’s \\ '")
    local file = os.tmpname() -- what real shells make of it
    for _, words in ipairs({ "a'; touch " .. file .. ".ran; '", "$(touch " .. file .. ".ran)", "`touch " .. file .. ".ran`\\", "a\nb" }) do
      for _, shell in ipairs({ "/bin/sh", "/bin/bash", "/bin/zsh" }) do
        local script = assert(io.open(file, "wb")); script:write("printf %s " .. PageErrors.quoted(words)); script:close()
        local pipe = io.popen(shell .. " " .. file); local got = pipe:read("*a"); pipe:close()
        Assert.equal(got, PageErrors.quoted(words):sub(2, -2)); Assert.equal(io.open(file .. ".ran"), nil)
      end
    end
    os.remove(file)
  end,
  browser_pages_of_a_project = function()
    local w = world(); local b = w.browser
    Assert.equal(b:remembered(1), nil); b:open_text(1, "3000")
    w.facts = '{"kind":"web","url":"http://me:pw@localhost:3000/a?b=1#c","page_width":"phone"}'; same(b:remembered(1), { url = "http://localhost:3000/a?b=1#c", place = "sidebar", device = "phone", width = b.width })
    w.facts = '{"kind":"web","url":"https://shop.test/cart?session=secret#x","page_width":"fit"}'; Assert.equal(b:remembered(1).url, "https://shop.test/cart")
    w.facts = '{"kind":"stream","url":""}'; Assert.equal(b:remembered(1), nil)
    b:open_text(1, "README.md", here); w.facts = '{"kind":"file","url":"file://' .. here .. '/docs/a%20b.html","page_width":"fit"}'; Assert.equal(b:remembered(1).path, here .. "/docs/a b.html")
    b:open_text(1, "https://shop.test/", nil, false, nil, true); w.facts = '{"kind":"web","url":"https://shop.test/"}'; Assert.equal(b:remembered(1), nil); w.facts = nil
    b:restore(1, { url = "http://localhost:3000/", place = "window", device = "phone", width = 612 }); same(w.opened[#w.opened], { kind = "web", url = "http://localhost:3000/", device = "phone", window = 1 }); same(w.moved, { 1, true }); Assert.equal(w.window.focused, nil)
    b:restore(1, { url = "https://shop.test/", place = "sidebar", device = "fit", width = 612 }); Assert.equal(w.opened[#w.opened].ask, true); w.room(); Assert.equal(w.placed[2], 612)
    w.facts = '{"kind":"web","url":"","page_width":"fit"}'; same(b:remembered(1), { url = "https://shop.test/", place = "sidebar", device = "fit", width = 612 }) -- nobody opened it, and it stays
    w.choices[1] = "width 500"; b:pump(); w.room(); Assert.equal(w.placed[2], 500)
    b:restore(1, { path = here .. "/README.md", place = "sidebar", device = "fit", width = 480 }); Assert.equal(w.opened[#w.opened].path, here .. "/README.md")
    b:restore(1, { path = here .. "/gone.html", place = "sidebar", device = "fit", width = 480 }); Assert.equal(w.opened[#w.opened].kind, "missing"); w.facts = '{"kind":"missing"}'; Assert.equal(b:remembered(1).path, here .. "/gone.html")
    local off = world("browser-in-projects = false"); off.browser:open_text(1, "3000"); Assert.equal(off.browser:remembered(1), nil); off.browser:restore(1, { url = "http://localhost:1/", place = "sidebar", device = "fit", width = 480 }); Assert.equal(#off.opened, 1)
  end,
  browser_takes_clicked_links_only_when_asked = function()
    falsy(world("browser-links = never").browser:takes("http://localhost:1/"))
    local own = world().browser; -- servers on this Mac, unless told otherwise
    Assert.truthy(own:takes("http://localhost:1/")); Assert.truthy(own:takes("http://[::1]:1/")); falsy(own:takes("https://example.com/")); falsy(own:takes("http://localhost.evil.com/"))
    local all = world("browser-links = all").browser; Assert.truthy(all:takes("https://example.com/")); falsy(all:takes("mailto:a@b"))
  end,
  browser_printed_text_alone_opens_nothing = function()
    local state, seen = screen(""), {}
    local made = Terminal.new({ columns = 20, rows = 3 }); made:write("\27]5495;" .. ("ab"):rep(16) .. "\7\27]5495;http://a.b\7")
    for _, effect in ipairs(made:pop_effects()) do if effect.kind == "browse_requested" then seen[#seen + 1] = effect.value.name end end
    Assert.truthy(#seen >= 1); Assert.truthy(state)
    local w = world(); w.folder = os.tmpname(); os.remove(w.folder); os.execute("mkdir '" .. w.folder .. "'")
    for _, name in ipairs(seen) do falsy(w.browser:from_shell(1, name)) end
    Assert.equal(w.loads, 0)
    local function ask(name, text) local file = io.open(w.folder .. "/" .. name .. ".json", "wb"); file:write(text); file:close(); local taken = w.browser:from_shell(1, name); local reply = io.open(w.folder .. "/" .. name .. ".reply"); return taken, reply and reply:read("*a") end
    local name = ("c"):rep(32)
    same({ ask(name, '{"address":"3000"}') }, { true, "ok" }); Assert.equal(w.opened[1].url, "http://localhost:3000/"); falsy(w.browser:from_shell(1, name)) -- once
    Assert.equal(select(2, ask(name, "not json")), "the request cannot be read")
    Assert.equal(select(2, ask(name, '{"pipe":true,"title":"x"}')), "ok"); Assert.equal(w.opened[2].network, false); Assert.equal(w.opened[2].pipe, w.folder .. "/" .. name .. ".pipe")
    w.browser:configure(Config.parse("browser-from-shell = false", "test")); Assert.truthy(select(2, ask(name, '{"address":"3000"}')):find("is off"))
    os.execute("rm -r '" .. w.folder .. "'")
  end,
  browser_answers_scripts_later = function()
    local w = world()
    local control = { manager = w.manager }
    local function poll(name, fields, memory) local request = { window_id = 1 }; for key, value in pairs(fields or {}) do request[key] = value end; return Schema.by_name[name].poll(control, request, memory or {}) end
    Assert.equal(select(2, poll("browser-text")), "no preview is open in this window")
    same(poll("browser-open", { url = "3000" }), { window_id = 1 })
    local memory = {}; Assert.equal(poll("browser-text", nil, memory), "wait")
    w.choices[1] = "answer " .. w.asked[1] .. '\n{"text":"hi\\u001b[2J"}'; w.browser:pump()
    same(poll("browser-text", nil, memory), { window_id = 1, text = "hi[2J", truncated = false }) -- nothing that steers a terminal
    memory = {}; Assert.equal(poll("browser-open", { url = "3000", wait = 5 }, memory), "wait"); w.choices[1] = "loaded 1"; w.browser:pump()
    same(poll("browser-open", nil, memory), { window_id = 1, failed = false }); Assert.equal(w.events[#w.events].url, nil) -- events tell no addresses
    poll("browser-text"); collectgarbage(); collectgarbage(); Assert.equal(next(w.browser.jobs), nil) -- nobody waits for it
    Assert.equal(select(3, poll("browser-run", { script = "1" })), "unavailable"); Assert.equal(select(3, poll("browser-screenshot", { path = "/tmp/x.txt" })), "invalid-request")
  end,
  browser_pages_are_read_only_with_the_content_permission = function()
    local function needs(name) return table.concat({ Schema.needs(Schema.by_name[name], {}) }, " ") end
    for name, wanted in pairs({ ["browser-open"] = "control", ["browser-state"] = "content", ["browser-text"] = "content", ["browser-errors"] = "content", ["browser-screenshot"] = "content control",
      ["browser-run"] = "input content", ["browser-move"] = "control", ["browser-reload"] = "control", ["browser-close"] = "control" }) do Assert.equal(needs(name), wanted) end
  end,
  browser_gets_its_settings_from_the_application = function()
    local Manager = require("kiwi.app.window_manager")
    local manager = setmetatable({ window_api = {} }, Manager)
    manager:configure_text(Config.parse("browser-width = 700", "test")); Assert.equal(manager:preview().width, 700)
    manager:configure_text(Config.parse("browser-width = 500", "test")); Assert.equal(manager:preview().width, 500) -- and again at a reload
  end,
  browser_settings_are_checked = function()
    for _, line in ipairs({ "browser-width = 100", "browser-links = some", "browser-page-width = watch", "browser-place = tab", "browser-scripts = maybe" }) do falsy((pcall(Config.parse, line, "test"))) end
  end,
  browser_is_offered_in_the_menu_over_a_link = function()
    Assert.equal(ContextMenu.items(false, nil, "http://a.b")[1].action, "preview-link"); Assert.truthy(ContextMenu.items(false)[1].action ~= "preview-link")
  end,
}
