-- Run by script/test-browser with a folder to work in, and with a second one to draw pictures into.
local ffi = require("ffi")
local Browser = require("kiwi.app.browser")
local BrowserControl = require("kiwi.app.browser_control")
local Config = require("kiwi.config")
local Control = require("kiwi.app.workspace_control")
local Json = require("kiwi.json")
local Metrics = require("kiwi.bench.process_metrics")
local Native = require("kiwi.platform.browser")
local Schema = require("kiwi.app.control_schema")
local work, pictures = arg[1], arg[2]
local now = Metrics.monotonic_seconds

local function equal(actual, wanted) if actual ~= wanted then error("expected " .. tostring(wanted) .. "\ngot " .. tostring(actual), 2) end end
local function has(text, part) if not tostring(text):find(part, 1, true) then error("expected " .. part .. "\nin " .. tostring(text), 2) end end
local function read(path) local file = io.open(path, "rb"); if not file then return "" end local text = file:read("*a"); file:close(); return text end
local function write(path, text) local file = assert(io.open(path, "wb")); file:write(text); file:close() end
local function shell(command) assert(os.execute(command) == 0, command) end
local function output(command) local pipe = io.popen(command); local text = pipe:read("*a"); pipe:close(); return text end

local api
assert(Native.library().kiwi_browser_test_stay_behind() == 1)
local windows, controllers, notices = {}, {}, {}
local manager = { controllers = controllers }
function manager:controller(id) return controllers[id] end
local function native() api = api or Native.new(function(window) return window.pointer end); return api end
manager.browser = Browser.new(manager, { load = native, requests = function() return Native.requests() end })
function manager:preview() return self.browser end
local browser = manager.browser
local function configure(text) browser:configure(Config.parse(text or "", "test")) end
configure()
local control = Control.new(manager)
manager.control = control
local function window(width, height, dark)
  local id = #windows + 1
  local made = { pointer = Native.library().kiwi_browser_test_window(width or 900, height or 600, dark and 1 or 0), width = width or 900, height = height or 600,
    drawable_size = function(self) return self.width * 2, self.height * 2 end, notice = function(_, words) notices[#notices + 1] = words end }
  windows[id] = made
  controllers[id] = { id = id, window = made, adapter = { directory = function() return work end } }
  return id, made
end
local function test(id, request) native(); return api.test(windows[id], request) end
local function spin(seconds) api.test(windows[1], "spin " .. (seconds or 0.02)); browser:pump() end
local function until_(what, check, seconds)
  local deadline = now() + (seconds or 15)
  repeat local found = check(); if found then return found end; spin() until now() > deadline
  for id in ipairs(windows) do io.stderr:write(id, " ", test(id, "strip"), "|", test(id, "notice"), "|", Json.encode(browser:facts(id)), "\n") end
  error("waited in vain for " .. what, 2)
end
local function place(id) return browser:place(id, windows[id], 2) end
local function ask(id, verb, argument)
  local job = assert(browser:ask(id, verb, argument))
  until_(verb, function() return job.answer end)
  return job.answer
end
local function loaded(id) until_("the page", function() return not browser:facts(id).loading end); return browser:facts(id) end
local function open(id, text) assert(browser:open_text(id, text, work)); place(id); return loaded(id) end
local function title(id, wanted) until_("title " .. wanted, function() return browser:facts(id).title == wanted end) end
local function strip(id, wanted) until_("the words " .. wanted, function() return test(id, "strip"):find(wanted, 1, true) end) end

local base = 20000 + ffi.new("uint32_t[1]", math.floor(now() * 1000))[0] % 20000
local servers = {}
local function serve(name, port, certificate)
  shell(("python3 script/browser-test-server %d '%s/%s.log' %s >/dev/null 2>'%s/%s.err' & echo $! > '%s/%s.pid'"):format(port, work, name, certificate and "'" .. work .. "/pem'" or "", work, name, work, name))
  servers[name] = port
end
local function answers(port) return output("nc -z 127.0.0.1 " .. port .. " 2>/dev/null && echo yes") ~= "" end
local function stop(name) shell("kill $(cat '" .. work .. "/" .. name .. ".pid')"); os.remove(work .. "/" .. name .. ".pid") end
local function stream(id, script, options)
  local pipe = Native.requests():gsub("/[^/]*$", "") .. "/kb" .. math.floor(now() * 1e6)
  shell("( " .. script .. " ) 2>/dev/null | \"$LUA\" -e 'local cli = require(\"kiwi.app.browse_cli\"); cli.copy(cli.listen(\"" .. pipe .. "\"))' &")
  until_("the command", function() return output("ls '" .. pipe .. "' 2>/dev/null") ~= "" end)
  local target = { kind = "stream", pipe = pipe, title = options and options.title, network = options and options.network }
  assert(browser:open(id, target)); place(id); os.remove(pipe)
end
local only, failures = os.getenv("KIWI_BROWSER_TESTS"), 0
local system = tonumber(output("sw_vers -productVersion"):match("^%d+")) -- WebKit differs between versions of macOS
local function part(name, run)
  if only and not name:find(only) then return end
  local started = now()
  local ok, reason = xpcall(run, debug.traceback)
  io.stdout:flush()
  if not ok then io.stderr:write("FAIL ", name, "\n", reason, "\n"); failures = failures + 1; return end -- the rest still runs: another Mac can have several
  if windows[1] then assert(api.test(windows[1], "active") == "no", name .. ": the test became the active app") end
  io.stdout:write(("PASS %s (%.1f s)\n"):format(name, now() - started)); io.stdout:flush()
end

if pictures == "--again" then
  window(900, 600)
  local port = tonumber(read(work .. "/port"))
  if port and (not only or ("kept logins"):find(only)) then
    part("kept logins are there after a restart", function()
      serve("after", port); until_("the server", function() return answers(port) end)
      open(1, "localhost:" .. port .. "/cookie"); title(1, "seen=yes")
    end)
  end
  os.exit(failures > 0 and 1 or 0)
end
if pictures == "--clear" then -- from Settings, before any page has opened
  window(900, 600); equal(test(1, "clear"), ""); os.exit(0)
end
if pictures == "--forget" then -- in a process that never used it, as WebKit asks
  window(900, 600); equal(test(1, "forget-store " .. os.getenv("KIWI_BROWSER_STORE")), ""); os.exit(0)
end

local port = base
native(); window(900, 600)
if pictures == "--dev-servers" then require("kiwi.test_browser_servers")({ part = part, equal = equal, has = has, write = write, shell = shell, output = output, until_ = until_, ask = ask, open = open, loaded = loaded, title = title,
  strip = strip, spin = spin, test = test, configure = configure, browser = browser, base = base, work = work, now = now, answers = answers, controllers = controllers }); os.exit(failures > 0 and 1 or 0) end
serve("web", port)
until_("the server", function() return answers(port) end)

part("a local file with its folder, and nothing outside it", function()
  shell("mkdir -p '" .. work .. "/site/sub' '" .. work .. "/else'")
  write(work .. "/site/style.css", "body { color: rgb(1, 2, 3) }")
  write(work .. "/site/note.txt", "secret")
  write(work .. "/else/out.js", "window.outside = true")
  write(work .. "/site/in.js", "window.inside = true")
  write(work .. "/site/index.html", [[<title>Site</title><link rel=stylesheet href=style.css><script src=in.js></script><script src=../else/out.js></script><p>file text</p><iframe src=../else/frame.html></iframe><iframe src=sub/frame.html></iframe><a id=out href=../else/other.html>out</a><a id=sub href=sub/two.html>in</a>]])
  write(work .. "/else/other.html", "<title>Outside</title>")
  write(work .. "/else/frame.html", "<img src=http://127.0.0.1:" .. port .. "/outerframe>")
  shell("mkdir -p '" .. work .. "/site/sub'"); write(work .. "/site/sub/frame.html", "<img src=http://127.0.0.1:" .. port .. "/innerframe>")
  write(work .. "/site/sub/two.html", "<title>Two</title>")
  configure("browser-scripts = true")
  equal(open(1, "site").title, "Site")
  has(ask(1, "text").text, "file text")
  equal(ask(1, "run", "return getComputedStyle(document.body).color").value, "rgb(1, 2, 3)")
  equal(ask(1, "run", "return [window.inside === true, window.outside === true].join()").value, "true,false")
  equal(ask(1, "run", "try { return await (await fetch('note.txt')).text() } catch (e) { return 'refused' }").value, "refused")
  ask(1, "run", "document.getElementById('out').click()"); if system >= 26 then strip(1, "outside the folder") else spin(1) end -- older ones refuse it without telling Kiwi
  equal(browser:facts(1).title, "Site")
  ask(1, "run", "document.getElementById('sub').click()"); title(1, "Two")
  has(read(work .. "/web.log"), "/innerframe"); assert(not read(work .. "/web.log"):find("outerframe"))
  write(work .. "/else/alone.html", "x") -- a file in the home folder may load nothing beside it
  local home = browser.home; browser.home = work .. "/site"; equal(open(1, "site/index.html").title, "Site")
  equal(ask(1, "run", "return [window.inside === true, window.outside === true].join()").value, "false,false"); browser.home = home
end)

part("a saved file loads again", function()
  open(1, "site/index.html")
  write(work .. "/site/index.html", "<title>Changed</title>new text"); title(1, "Changed")
  write(work .. "/site/.next", "<title>Swapped</title>"); os.rename(work .. "/site/.next", work .. "/site/index.html"); title(1, "Swapped") -- as editors do it
  ask(1, "run", "window.kept = 1"); write(work .. "/site/build.log", "x"); spin(0.5); equal(ask(1, "run", "return window.kept").value, 1) -- not a page's file
  configure("browser-scripts = true\nbrowser-live-reload = false")
  write(work .. "/site/index.html", "<title>Quiet</title>"); spin(0.6); equal(browser:facts(1).title, "Swapped")
  configure("browser-scripts = true")
end)

part("HTML from a command shows as it comes", function()
  stream(1, "printf '<title>Live</title><p>one</p>'; while [ ! -e '" .. work .. "/more' ]; do sleep 0.05; done; printf '<p>two</p>'", { title = "make report" })
  until_("the first bytes", function() local job = browser:ask(1, "text"); return job and (function() until_("text", function() return job.answer end); return (job.answer.text or ""):find("one") end)() end)
  local text = ask(1, "text").text
  assert(not text:find("two"), text); equal(browser:facts(1).loading, true); equal(test(1, "address"), "make report"); write(work .. "/more", "")
  local all = loaded(1); has(ask(1, "text").text, "two"); equal(all.title, "Live"); equal(all.network, false); equal(all.url, "")
  api.reload(windows[1]); loaded(1); has(ask(1, "text").text, "two") -- from memory
end)

part("a command learns that its preview is closed", function()
  stream(1, "trap '' PIPE; while printf 'x%.0s' {1..2000}; do :; done; echo over > '" .. work .. "/over'")
  spin(0.3); browser:close(1)
  until_("the end of the command", function() return read(work .. "/over") ~= "" end, 5)
end)

part("piped HTML reaches no network", function()
  write(work .. "/web.log", "")
  local address = "http://127.0.0.1:" .. port
  local page = ([[<title>Busy</title><meta http-equiv=refresh content="1;url=A/refresh"><link rel=stylesheet href="A/css"><link rel=preload as=fetch href="A/preload"><link rel=prefetch href="A/prefetch"><link rel=preconnect href="A">
<img src="A/img"><iframe src="A/frame"></iframe><iframe srcdoc="<img src='A/inner'><script>fetch('A/innerfetch')</script>"></iframe><video src="A/video" autoplay></video><object data="A/object"></object>
<form id=f method=post action="A/form"><input name=a></form><a id=l href="A/link">l</a><style>@import "A/import"; body { background: url(A/background) } @font-face { font-family: x; src: url(A/font) } p { font-family: x }</style><p>text</p>
<script src="A/script"></script><script>
const all = [() => fetch('A/fetch'), () => fetch('A/opaque', {mode: 'no-cors'}), () => navigator.sendBeacon('A/beacon', 'x'), () => { const r = new XMLHttpRequest(); r.open('GET', 'A/xhr'); r.send() },
 () => new WebSocket('ws://127.0.0.1:P/socket'), () => new EventSource('A/events'), () => { new Image().src = 'A/image' }, () => document.getElementById('f').submit(), () => document.getElementById('l').click(),
 () => { const c = new RTCPeerConnection({iceServers: [{urls: 'stun:127.0.0.1:P'}]}); c.createDataChannel('x'); c.createOffer().then(o => c.setLocalDescription(o)) },
 () => { const w = new Worker(URL.createObjectURL(new Blob(["fetch('A/worker').catch(()=>{}); importScripts('A/import-script')"]))) },
 () => { const f = document.createElement('iframe'); document.body.append(f); new f.contentWindow.Image().src = 'A/blank'; if (f.contentWindow.RTCPeerConnection) new f.contentWindow.RTCPeerConnection({iceServers: [{urls: 'stun:127.0.0.1:P'}]}).createDataChannel('x') },
 () => window.open('A/window'), () => { location.href = 'A/location' }];
for (const one of all) try { const p = one(); if (p && p.catch) p.catch(() => {}) } catch (e) {}
window.tried = all.length</script>]]):gsub("A/", address .. "/"):gsub('"A"', '"' .. address .. '"'):gsub("127.0.0.1:P", "127.0.0.1:" .. port)
  write(work .. "/busy.html", page)
  stream(1, "cat '" .. work .. "/busy.html'")
  loaded(1); equal(ask(1, "run", "return window.tried").value, 14); equal(ask(1, "run", "return typeof RTCPeerConnection").value, "undefined")
  spin(2.5)
  equal(read(work .. "/web.log"), ""); equal(browser:facts(1).title, "Busy")
  strip(1, "network is off")
  equal(test(1, "press Allow"), "pressed")
  until_("the network", function() return read(work .. "/web.log"):find("/img", 1, true) end)
  equal(browser:facts(1).network, true)
end)

part("a page from a server, its errors and its picture", function()
  local facts = open(1, tostring(port))
  title(1, "Home"); equal(facts.status, 200); equal(facts.url, "http://localhost:" .. port .. "/")
  until_("two errors", function() return browser:facts(1).errors >= 2 end)
  local errors = ask(1, "errors").errors
  equal(errors[1].text, 'first {"a":1}'); has(errors[2].text, "late")
  local answer = ask(1, "screenshot", work .. "/page.png"); assert(answer.width > 100 and read(work .. "/page.png"):find("PNG", 1, true))
  has(ask(1, "screenshot", "/nowhere/x.png").error, "could not be written"); has(ask(1, "run", "nope()").error, "nope")
  equal(open(1, "localhost:" .. port .. "/missing").status, 404)
end)

part("what a page may not do", function()
  local address = "http://localhost:" .. port
  open(1, address); ask(1, "run", "document.getElementById('a').click()"); strip(1, "no other apps")
  ask(1, "run", "document.getElementById('n').click()"); title(1, "New") -- a link for a new window stays here
  open(1, address .. "/rights"); spin(2); equal(ask(1, "run", "return tried + got.join()").value, "4") -- no camera, microphone, place or window
  open(1, address .. "/say"); title(1, "falsenull")
  open(1, address .. "/tofile"); spin(0.4); has(ask(1, "text").text, "still here")
  open(1, address); ask(1, "run", "location.href = '/download'"); strip(1, "downloads nothing"); equal(browser:facts(1).title, "Home")
  equal(test(1, "press Open in Browser"), "pressed"); has(test(1, "outside"), address)
  equal(output("ls ~/Downloads/x.zip 2>/dev/null"), "")
end)

part("kept logins and private pages", function()
  local address = "http://localhost:" .. port .. "/cookie"
  local function seen(text, private) assert(browser:open_text(1, text, work, false, nil, private)); place(1); loaded(1); until_("its title", function() return browser:facts(1).title ~= "" end); return browser:facts(1).title end
  equal(seen(address), "none"); equal(seen(address), "seen=yes"); equal(browser:facts(1).private, false)
  equal(seen(address, true), "none"); equal(seen(address, true), "none"); equal(browser:facts(1).private, true); equal(seen(address), "seen=yes")
  has(test(1, "menu"), "|Private Page|Clear Website Data"); equal(test(1, "choose Private Page"), "chosen"); title(1, "none"); has(test(1, "menu"), "*Private Page"); browser:pump()
  browser:close(1); browser:perform("show-browser", 1); place(1); title(1, "none"); equal(browser:facts(1).private, true) -- it comes back as it was
  test(1, "open " .. address); browser:pump(); title(1, "none"); equal(browser:facts(1).private, true) -- an address typed in its bar stays private
  test(1, "choose Private Page"); title(1, "seen=yes"); browser:pump()
  -- A file and piped HTML never see them, also not on the pages they lead to.
  write(work .. "/to.html", "<script>location = '" .. address .. "'</script>"); assert(browser:open_text(1, work .. "/to.html")); title(1, "none")
  stream(1, "printf '<script>location = \"" .. address .. "\"</script>'", { network = true }); title(1, "none")
  configure("browser-keep-data = false"); equal(seen(address), "none"); equal(seen(address), "none"); equal(test(1, "choose Private Page"), "no item"); configure("browser-scripts = true")
  equal(seen(address), "seen=yes"); test(1, "clear"); title(1, "none"); equal(seen(address), "seen=yes")
  write(work .. "/port", tostring(port))
end)

part("find in the page", function()
  local function found(wanted) until_("found " .. wanted, function() return test(1, "found") == wanted end) end
  write(work .. "/find.html", "<title>Find</title><style>p{margin:0 0 900px} .x::before{content:'apple'}</style><p>An Apple, an <b>app</b>le and\n an  apple pie.</p><p>app</p><p>le</p><p style='display:none'>apple</p><p class=x>Last: APPLE (1.5)</p><script>window.before = document.body.innerHTML; /* apple */</script>")
  open(1, work .. "/find.html"); browser.api.focus(windows[1], true)
  equal(test(1, "edit search"), "taken"); equal(test(1, "found"), ""); test(1, "find apple"); found("1/4") -- across elements, but not across paragraphs, and not what is hidden
  test(1, "find-key insertNewline:"); found("2/4"); equal(test(1, "edit search-next"), "taken"); found("3/4"); test(1, "edit search-next"); found("4/4")
  equal(ask(1, "run", "return scrollY > 500").value, true); test(1, "edit search-next"); found("1/4"); equal(ask(1, "run", "return scrollY < 500").value, true)
  test(1, "edit search-previous"); found("4/4"); test(1, "find (1.5)"); found("1/1"); test(1, "find an apple"); found("1/3"); test(1, "find pear"); found("No matches")
  equal(ask(1, "run", "return document.body.innerHTML === before").value, true) -- the page itself is untouched
  test(1, "find pie"); found("1/1"); test(1, "find-key cancelOperation:"); equal(test(1, "found"), "closed"); equal(api.has_focus(windows[1]), true)
  until_("the selection", function() return ask(1, "run", "return String(getSelection())").value == "pie" end)
  equal(ask(1, "run", "return CSS.highlights.size").value, 0); test(1, "edit search-next"); found("1/1"); browser.api.reload(windows[1]); loaded(1); found("1/1") -- again after a reload
  write(work .. "/many.html", "<p>" .. ("a "):rep(1500)); open(1, work .. "/many.html"); equal(test(1, "found"), "closed"); test(1, "find a"); found("1/1000+")
end)

part("errors of the page, and who gets them", function()
  local sent, added, agent = {}, {}, { id = 7, app = "claude-code", phase = "done", directory = { path = "/work/shop" } }
  local taken = { insert_page_words = function(text, quoted) sent[#sent + 1] = { text, quoted }; return true end }
  controllers[1].adapter.insert_page_words = function(text, quoted) sent[#sent + 1] = { text, quoted }; return true end
  manager.notes = { add = function(_, id, text) added[#added + 1] = { id, text }; return true end }
  manager.agents = { tracks = { agent }, find = function(_, matches) return matches(agent) and { track = agent, adapter = taken } end, show_track = function() return true end }
  write(work .. "/bad.html", "<script>\nthrow new Error('mine')</script>"); open(1, work .. "/bad.html"); until_("the error", function() return browser:facts(1).errors == 1 end)
  has(ask(1, "errors").errors[1].text, "WebKit hides the details") -- of every uncaught error on a page that is a file
  local bad = "http://localhost:" .. port .. "/bad"
  open(1, bad); until_("the errors", function() return browser:facts(1).errors == 2 end)
  local errors = ask(1, "errors").errors; local late = errors[#errors]; equal(late.line, 3); equal(late.file, bad .. ".js"); has(late.text, "no such thing"); equal(errors[1].kind .. errors[1].line, "warn4")
  test(1, "errors 1"); until_("the text", function() return test(1, "handover"):find("no such thing", 1, true) end)
  local text = test(1, "handover"); has(text, "The page wrote these lines:\n- warning: careful ("); has(text, "(bad.js:4)"); has(text, "it's; rm -rf ~ [201~evil $(touch /tmp/x)"); equal(text:find("[%z\1-\9\11-\31\127]"), nil)
  if pictures then for _, mode in ipairs({ "light", "dark" }) do local id = window(620, 640, mode == "dark"); browser.width = 560; open(id, bad); test(id, "errors 1"); until_("the text", function() return test(id, "handover"):find("no such", 1, true) end); spin(0.3); equal(test(id, "picture " .. pictures .. "/errors-" .. mode .. ".png"), "drawn"); browser.width = 320; browser:place(id, browser:window(id), 2); spin(0.3); equal(test(id, "picture " .. pictures .. "/errors-narrow-" .. mode .. ".png"), "drawn"); browser:close(id) end; browser.width = 480 end
  equal(test(1, "give At the Prompt"), "given"); browser:pump(); equal(sent[1][1], nil); equal(sent[1][2], "'" .. text:gsub("'", "’") .. "'")
  test(1, "error-rows 0"); until_("the choice", function() return not test(1, "handover"):find("no such thing", 1, true) end); text = test(1, "handover")
  equal(test(1, "give Add to Notes"), "given"); browser:pump(); equal(added[1][2], text); equal(test(1, "give Claude Code, shop"), "given"); browser:pump(); equal(sent[2][1], text)
  agent.phase = "blocked"; test(1, "give Claude Code, shop"); browser:pump(); equal(#sent, 2); strip(1, "Answer it first"); equal(test(1, "give Copy"), "given"); equal(test(1, "pasteboard"), text)
  test(1, "errors 0"); equal(test(1, "handover"), "closed"); manager.agents, manager.notes = nil, nil
end)

part("before and after", function()
  local function css(color, more) write(work .. "/look.html", "<!doctype html><title>Look</title><style>body{margin:0;background:#fff;color:#111;font:16px -apple-system}div{height:900px}b{position:absolute;top:560px;left:40px;width:120px;height:40px;background:" .. color .. "}</style><div><h1>Kiwi Shop</h1></div><b></b>" .. (more or "<div>end</div>")) end
  local reports = {}; local function compared(wanted) until_("the comparison " .. wanted, function() return test(1, "compare"):find(wanted, 1, true) end) end
  configure("browser-scripts = true\nbrowser-live-reload = false"); css("#1f8f4e"); open(1, work .. "/look.html")
  has(ask(1, "compare", "").error, "No picture"); browser:perform("compare-page", 1); strip(1, "No picture of the page is kept yet"); equal(test(1, "press Keep One Now"), "pressed"); strip(1, "Kept this page")
  ask(1, "run", "scrollTo(0, 300)"); local kept = ask(1, "keep"); equal(kept.width, 479); reports.same = ask(1, "compare", ""); equal(reports.same.changed, 0); equal(reports.same.total, 0)
  css("#c0392b"); browser.api.reload(windows[1]); loaded(1); ask(1, "run", "scrollTo(0, 0)"); browser.width = 360; browser:place(1, browser:window(1), 2); spin(0.1)
  local now = ask(1, "compare", work .. "/compare.png"); equal(now.total, 1); equal(now.width, 479); equal(now.same_address, true); equal(now.note, nil)
  local area = now.areas[1]; assert(area.x <= 40 and area.x + area.width >= 160 and area.y <= 260 and area.y + area.height >= 300 and area.width < 160 and area.height < 80, Json.encode(area)) -- the box, where it was at that scroll position
  assert(now.changed > 0.005 and now.changed < 0.05, now.changed); assert(io.open(now.path, "rb")):close()
  local back = ask(1, "run", "return [scrollY, innerWidth]").value; equal(back[1], 0); equal(back[2], 359) -- the page is as it was
  browser:perform("compare-page", 1); compared("in 1 place"); for mode = 0, 2 do test(1, "compare " .. mode); spin(0.05) end
  if pictures then for _, dark in ipairs({ false, true }) do
    css("#1f8f4e"); local id = window(1100, 640, dark); browser.width = dark and 400 or 900; open(id, work .. "/look.html"); ask(id, "run", "scrollTo(0, 300)"); ask(id, "keep"); css("#c0392b"); browser.api.reload(windows[id]); loaded(id)
    browser:perform("compare-page", id); until_("the comparison", function() return test(id, "compare"):find("place", 1, true) end)
    for mode, name in ipairs({ "beside", "slider", "changes" }) do test(id, "compare " .. mode - 1); spin(0.1); equal(test(id, "picture " .. pictures .. "/compare-" .. name .. (dark and "-dark" or "-light") .. ".png"), "drawn") end
    browser:close(id)
  end browser.width = 480 end
  css("#c0392b", "<style>div{height:400px}</style>"); browser.api.reload(windows[1]); loaded(1); compared("the page is shorter now"); browser:perform("compare-page", 1); equal(test(1, "compare"), "closed")
  open(1, tostring(port)); equal(ask(1, "compare", "").same_address, false); browser:close(1); open(1, tostring(port)); has(ask(1, "compare", "").error, "No picture"); configure("browser-scripts = true"); browser.width = 480
end)

part("pages of a project", function()
  browser:restore(1, { url = "https://shop.invalid/cart", place = "sidebar", device = "phone", width = 420 }); browser:place(1, browser:window(1), 2); spin(0.3)
  has(test(1, "notice"), "shop.invalid"); equal(browser:facts(1).url:find("invalid", 1, true) ~= nil or browser:facts(1).url == "", true); equal(ask(1, "text").error ~= nil, true); equal(browser:facts(1).page_width, "phone"); equal(api.has_focus(windows[1]), false)
  if pictures then for _, mode in ipairs({ "light", "dark" }) do local id = window(900, 560, mode == "dark"); browser:restore(id, { url = "https://shop.example/", place = "sidebar", device = "fit", width = 420 }); browser:place(id, browser:window(id), 2); spin(0.1); equal(test(id, "picture " .. pictures .. "/project-" .. mode .. ".png"), "drawn"); browser:close(id) end end
  browser:restore(1, { url = "http://localhost:" .. port .. "/new", place = "sidebar", device = "fit", width = 420 }); title(1, "New"); local kept = browser:remembered(1); equal(kept.url, "http://localhost:" .. port .. "/new"); equal(kept.width, 420)
  browser:restore(1, { path = work .. "/gone.html", place = "sidebar", device = "fit", width = 420 }); browser:place(1, browser:window(1), 2); has(test(1, "notice"), "gone.html"); equal(browser:remembered(1).path, work .. "/gone.html"); browser:close(1)
end)

part("windows that a page asks for", function()
  serve("bank", base + 4); until_("the other server", function() return answers(base + 4) end)
  local other = "http://127.0.0.1:" .. base + 4
  local app = "http://localhost:" .. port .. "/app?with=" .. other
  local function popup(wanted) until_("the pop-up " .. wanted, function() return test(1, "popup"):find(wanted, 1, true) end) end
  local function value(script) return ask(1, "run", "return " .. script).value end
  open(1, app); equal(test(1, "click #sign"), "clicked"); popup("Pop-up from 127.0.0.1|" .. other .. "/login"); if pictures then equal(test(1, "popup-picture " .. pictures .. "/popup.png"), "drawn") end
  test(1, "popup-go http://127.0.0.1.accounts.bank.example." .. ("very-long-name."):rep(6) .. "localhost:" .. base + 4 .. "/new"); 
  if system >= 26 then until_("the end of a long name", function() return test(1, "popup-address"):sub(-25) == ".very-long-name.localhost" end)
  else popup("very-long-name.localhost cannot be opened") end -- older ones do not know such names
  if pictures then test(1, "popup-picture " .. pictures .. "/popup-long.png") end
  equal(test(1, "popup-close"), "closed"); test(1, "click #sign"); popup("/login")
  equal(browser:facts(1).popup, true) -- the address, and not the title it claims
  equal(test(1, "popup-click #save"), "clicked"); spin(0.4); popup("/login"); equal(test(1, "popup-click #yes"), "clicked")
  until_("the answer", function() return value("got") == "signed in who=me" end); popup("none"); equal(value("pop.closed"), true)
  ask(1, "run", "document.getElementById('sign').click()"); strip(1, "no click of yours"); equal(test(1, "popup"), "none") -- a script, here one from the control API
  ask(1, "run", "window.direct = !!window.open('/new')"); equal(value("direct"), false)
  test(1, "click #late"); until_("the timer", function() return value("window.tries") == 1 end, 20); equal(value("early"), false); equal(test(1, "popup"), "none")
  test(1, "click #two"); until_("both", function() return value("window.pair") ~= Json.null and value("window.pair") ~= "<null>" end); equal(value("pair"), "true,false"); popup("/new")
  equal(test(1, "popup-close"), "closed"); popup("none"); test(1, "click #blank"); title(1, "New"); equal(test(1, "popup"), "none") -- a plain link stays in the preview
  open(1, app); test(1, "click #sign"); popup("/login"); equal(test(1, "keyed"), "popup"); equal(test(1, "popup-close"), "closed"); equal(test(1, "keyed"), "terminal"); equal(api.has_focus(windows[1]), true)
  test(1, "click #sign"); popup("/login"); open(1, tostring(port)); equal(test(1, "popup"), "none"); equal(test(1, "keyed"), "terminal") -- it closes with its page
  browser:move(1, "window"); open(1, app); test(1, "click #sign"); popup("/login"); equal(test(1, "popup-close"), "closed"); equal(test(1, "keyed"), "page"); browser:move(1, "sidebar")
  assert(browser:open_text(1, app, work, false, nil, true)); loaded(1); test(1, "click #sign"); popup("/login"); test(1, "popup-click #yes"); until_("the answer", function() return value("got") == "signed in who=me" end)
  open(1, other .. "/cookie"); title(1, "who=me"); assert(browser:open_text(1, other .. "/cookie", work, false, nil, true)); title(1, "none") -- the private one kept nothing
  configure("browser-popups = false\nbrowser-scripts = true"); open(1, app); test(1, "click #sign"); strip(1, "Kiwi blocks those"); equal(test(1, "popup"), "none"); configure("browser-scripts = true")
  write(work .. "/pop.html", "<button id=b onclick=\"window.w = String(window.open('" .. other .. "/new'))\">x</button>")
  for _, network in ipairs({ false, true }) do
    stream(1, "cat '" .. work .. "/pop.html'", { network = network }); until_("the page", function() return ask(1, "text").text == "x" end)
    test(1, "click #b"); until_("the click", function() return tostring(value("window.w")) == "null" end); equal(test(1, "popup"), "none")
  end
end)

part("a window of its own, and back", function()
  open(1, tostring(port)); ask(1, "run", "document.body.style.height = '4000px'; window.kept = 7; history.pushState(1, '', '/second'); scrollTo(0, 900)")
  local function same() equal(ask(1, "run", "return [window.kept, history.length > 1, scrollY, location.pathname].join()").value, "7,true,900,/second") end
  write(work .. "/web.log", ""); same()
  browser:perform("move-browser", 1); equal(place(1), 0); local facts = browser:facts(1); equal(facts.place, "window"); equal(facts.focused, false); same()
  until_("its title", function() return test(1, "title") == "Home" end); equal(test(1, "frame"), "(80.0, 120.0, 700.0, 500.0)"); same(); has(test(1, "menu"), "Move to the Sidebar")
  browser:perform("focus-browser", 1); equal(api.has_focus(windows[1]), true); browser:perform("focus-browser", 1); equal(api.has_focus(windows[1]), false)
  browser:perform("focus-browser", 1); equal(test(1, "choose Move to the Sidebar"), "chosen"); browser:pump(); place(1)
  facts = browser:facts(1); equal(facts.place, "sidebar"); equal(facts.focused, true); same(); equal(read(work .. "/web.log"), "") -- it never loaded again
  browser:move(1, "window"); open(1, "localhost:" .. port .. "/new"); equal(browser:facts(1).place, "window"); until_("its title", function() return test(1, "title") == "New" end) -- a new address stays there
  browser:close(1); equal(browser:facts(1).open, false); equal(test(1, "live"), "0")
  configure("browser-place = window\nbrowser-scripts = true"); open(1, tostring(port)); equal(browser:facts(1).place, "window"); browser:close(1)
  browser:perform("show-browser", 1); equal(browser:facts(1).focused, true); browser:close(1); configure("browser-scripts = true")
end)

part("the page's window comes back where it was", function()
  test(1, "remember 1"); open(1, tostring(port)); browser:move(1, "window"); local frame = test(1, "frame")
  browser:move(1, "sidebar"); browser:move(1, "window"); equal(test(1, "where"), frame)
  local id = window(800, 600); assert(browser:open_text(id, tostring(port), work, false, "window")); loaded(id)
  equal(test(id, "where") ~= frame, true) -- a second one lies beside it
  browser:close(1); browser:close(id); test(1, "remember 0")
end)

part("the page's window closes with its terminal window", function()
  local id = window(800, 600)
  assert(browser:open_text(id, tostring(port), work, false, "window")); loaded(id)
  local process = tonumber(test(id, "process"))
  test(id, "end"); controllers[id] = nil; browser:pump(); equal(browser.pages[id], nil); equal(test(1, "live"), "0")
  until_("the end of its process", function() return output("ps -p " .. process .. " -o pid=") == "" end, 20)
end)

part("a certificate nobody vouches for is refused", function()
  serve("tls", base + 1, true)
  until_("the server", function() return answers(base + 1) end)
  local facts = open(1, "https://localhost:" .. base + 1)
  has(facts.problem, "never skips"); equal(facts.title, ""); equal(read(work .. "/tls.log"), "")
end)

part("waiting for a server, and its restart", function()
  local own = base + 2
  has(open(1, tostring(own)).problem, "Nothing answers"); has(test(1, "notice"), "Nothing answers")
  serve("late", own); until_("the late server to start", function() return answers(own) end, 30); title(1, "Home")
  equal(test(1, "holders " .. own), (read(work .. "/late.pid"):gsub("%s", "")))
  local first = ask(1, "text").text
  spin(0.5); local before = #read(work .. "/late.log"); spin(1.5); equal(#read(work .. "/late.log"), before) -- a running server is left alone
  stop("late"); strip(1, "server stopped"); spin(0.5); serve("late", own)
  until_("the page of the new server", function() local text = ask(1, "text").text; return text and text ~= first and text:find("Hello") end)
  equal(test(1, "strip"), "")
end)

part("page widths", function()
  open(1, "localhost:" .. port .. "/width")
  for name, width in pairs({ phone = 390, laptop = 1280 }) do test(1, "device " .. name); test(1, "picture " .. work .. "/w.png"); api.reload(windows[1]); title(1, tostring(width)) end
  test(1, "device fit")
end)

part("the keyboard", function()
  open(1, tostring(port)); equal(api.has_focus(windows[1]), false) -- a page that opens takes no keys
  browser:perform("focus-browser", 1); equal(api.has_focus(windows[1]), true)
  browser:perform("focus-browser", 1); equal(api.has_focus(windows[1]), false)
  browser:perform("show-browser", 1); equal(api.has_focus(windows[1]), true)
  browser:perform("show-browser", 1); equal(browser:facts(1).open, false); equal(api.has_focus(windows[1]), false)
  browser:perform("show-browser", 1); place(1); title(1, "Home"); equal(api.has_focus(windows[1]), true) -- the same page again
end)

part("the control API", function()
  local function call(action, fields)
    local request, client = { version = 1, action = action, window_id = 1 }, {}
    for name, value in pairs(fields or {}) do request[name] = value end
    local reply
    until_(action, function() reply = control:respond(Json.encode(request), client); return reply end)
    local answer = Json.decode(reply); return answer.result, answer.error
  end
  configure()
  local first = assert(call("browser-open", { url = tostring(port), wait = 10 })); equal(first.status, 200); equal(first.failed, false)
  equal(assert(call("browser-state")).title, "Home"); has(assert(call("browser-text")).text, "Hello"); equal(assert(call("browser-errors")).errors[1].kind, "error")
  has(select(2, call("browser-run", { script = "return 1" })), "is off"); configure("browser-scripts = true"); equal(assert(call("browser-run", { script = "return {a: [1, 2]}" })).value.a[2], 2)
  has(select(2, call("browser-screenshot", { path = "/tmp/x.txt" })), ".png"); equal(assert(call("browser-screenshot", { path = work .. "/c.png" })).path, work .. "/c.png")
  BrowserControl.answer_seconds = 0.5; has(select(2, call("browser-run", { script = "await new Promise(() => {})" })), "within the time"); BrowserControl.answer_seconds = 10
  equal(control.waiting, 0)
  control.access = Schema.access("state,control"); has(select(2, call("browser-text")), "content permission"); control.access = Schema.access("full")
  assert(call("browser-close")); has(select(2, call("browser-text")), "no preview")
  local seen = {}; for _, event in ipairs(control:events(0).events) do seen[event.kind] = true end
  assert(seen["browser-loaded"] and seen["browser-closed"])
end)

part("a loaded page has its title", function()
  for turn = 1, tonumber(os.getenv("KIWI_TITLE_TURNS") or 20) do
    browser:close(1); assert(browser:open_text(1, "localhost:" .. port .. "/?n=" .. turn, work)); place(1)
    until_("the page", function() return not browser:facts(1).loading end); equal(browser:facts(1).title, "Home")
  end
  write(work .. "/bare.html", "<p>no title</p>"); local began = now(); open(1, work .. "/bare.html"); equal(browser:facts(1).title, ""); assert(now() - began < 5) -- and one without does not wait for long
end)

part("kiwi browse from a shell", function()
  local Pty, Terminal = require("kiwi.process.pty"), require("kiwi.session.terminal")
  local function run(script, environment)
    local terminal = Terminal.new({ columns = 80, rows = 20 })
    local settings = { TERM = "xterm-kiwi", TERM_PROGRAM = "Kiwi", TMUX = "" }
    for name, value in pairs(environment or {}) do settings[name] = value end
    local pty = Pty.spawn({ "/bin/sh", "-c", 'browse() { "$LUA" src/kiwi/app/main.lua browse "$@"; }; ' .. script }, 80, 20, settings)
    local names, text, deadline, status = {}, "", now() + 15, nil
    repeat
      local bytes = pty:read_available(); terminal:write(bytes); text = text .. bytes
      for _, effect in ipairs(terminal:pop_effects()) do
        if effect.kind == "browse_requested" then names[#names + 1] = effect.value.name; browser:from_shell(1, effect.value.name); place(1) end
      end
      status = pty:poll_exit(); spin(0.01)
    until status and pty.eof or now() > deadline
    pty:shutdown()
    assert(status, "the command did not end: " .. text)
    return text, names
  end
  local text, names = run("cd '" .. work .. "/site/sub' && LUA_PATH=\"$KIWI_ROOT/src/?.lua;;\" \"$LUA\" \"$KIWI_ROOT/src/kiwi/app/main.lua\" browse two.html; echo code $?"); has(text, "code 0"); title(1, "Two")
  text, names = run("(printf '<title>Piped</title><p>a'; sleep 0.3; printf 'b</p>') | browse --title report; echo code $?"); has(text, "code 0"); title(1, "Piped"); loaded(1); has(ask(1, "text").text, "ab")
  equal(browser:from_shell(1, names[1]), false) -- the same text printed again does nothing
  equal(browser:from_shell(1, ("a"):rep(32)), false); equal(browser:from_shell(1, "../../etc/passwd"), false)
  text = run("browse nowhere.html; echo code $?"); has(text, "There is no file"); has(text, "code 2")
  configure("browser-from-shell = false"); has(run("browse " .. port .. "; echo code $?"), "is off"); configure()
  has(run("browse 3000; echo code $?", { TERM_PROGRAM = "other" }), "not a Kiwi window")
  equal(output("ls -A '" .. Native.requests() .. "'"), "")
end)

part("a closed preview frees its process", function()
  open(1, tostring(port))
  local process = tonumber(test(1, "process"))
  assert(process > 0 and output("ps -p " .. process .. " -o comm="):find("WebContent"), tostring(process))
  browser:close(1)
  equal(test(1, "live"), "0")
  until_("the end of the page's process", function() return output("ps -p " .. process .. " -o pid=") == "" end, 20)
end)

if pictures then
  part("pictures of the page's own window", function()
    for _, mode in ipairs({ "light", "dark" }) do
      local id = window(800, 600, mode == "dark")
      assert(browser:open_text(id, tostring(port), work, false, "window", true)); loaded(id); spin(0.3); equal(test(id, "picture " .. pictures .. "/window-" .. mode .. ".png"), "drawn"); browser:close(id)
    end
  end)
  part("pictures", function()
    shell("mkdir -p '" .. work .. "/shop'")
    write(work .. "/shop/index.html", [[<!doctype html><title>Kiwi Shop</title><meta name=viewport content="width=device-width"><style>:root { color-scheme: light dark } body { font: 16px -apple-system; margin: 0 } header { padding: 28px; background: #5b8c2a; color: white } main { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 16px; padding: 24px } section { border: 1px solid #8884; border-radius: 12px; padding: 16px } </style><header><h1>Fruit, by weight</h1></header><main><section><h3>Kiwi</h3>Green, 1 kg</section><section><h3>Gold kiwi</h3>Yellow, 1 kg</section><section><h3>Papaya</h3>Ripe, each</section><section><h3>Lime</h3>Net of six</section></main><script>if (location.hash) console.error('basket is not defined')</script>]])
    for _, mode in ipairs({ "light", "dark" }) do
      local id = window(560, 620, mode == "dark")
      windows[id].width = 860 -- the picture shows the sidebar alone
      local function shot(name) spin(0.3); equal(test(id, "picture " .. pictures .. "/" .. name .. "-" .. mode .. ".png"), "drawn") end
      browser.width = 560
      open(id, "shop"); shot("file")
      test(id, "device phone"); shot("phone"); test(id, "device desktop"); shot("desktop"); test(id, "device fit")
      test(id, "find kiwi"); spin(0.5); shot("find"); test(id, "find-key cancelOperation:"); browser.width = 320; place(id); shot("narrow"); browser.width = 560; place(id)
      open(id, tostring(base + 9)); shot("waiting")
      open(id, "https://localhost:" .. (servers.tls or base + 1)); shot("certificate")
      stream(id, "printf '<h1>Test report</h1><p>212 passed<p><img src=http://127.0.0.1:" .. port .. "/x>'", { title = "make report" }); loaded(id); strip(id, "network is off"); shot("stream")
      open(id, tostring(port)); browser:perform("focus-browser", id); spin(0.3); shot("errors-and-focus")
      browser:close(id); browser.pages[id] = nil; browser:perform("show-browser", id); place(id); shot("empty"); browser:close(id)
    end
  end)
end
if failures > 0 then io.stderr:write(failures, " parts of the browser preview failed\n"); os.exit(1) end
print("the browser preview passed")
