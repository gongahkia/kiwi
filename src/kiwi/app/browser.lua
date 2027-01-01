-- The browser preview: which page each window shows, and who may open one. The page itself is native/browser.
--
-- It starts as a sidebar like the notes and not a split: a split is a cell grid with a program behind it, all through the
-- workspace, its saved layouts, the overview and the control API. A page has neither. Each window has its own, and as
-- every tab is a window to AppKit, so has each tab. It can move to a window of its own and back; it stays the page of
-- the terminal window it came from, under that window's number, and closes with it.
--
-- What a program prints never opens a page. `kiwi browse` leaves a request in a private folder and prints only its
-- name; text without such a file does nothing, and each file works once.
local Filesystem = require("kiwi.platform.filesystem")
local Json = require("kiwi.json")

local Browser = { minimum_terminal = 280, minimum_width = 300, maximum_width = 3000, maximum_address = 4096, searched_lines = 500, waiting_lines = 60 }
Browser.__index = Browser
Browser.actions = { ["show-browser"] = true, ["focus-browser"] = true, ["move-browser"] = true, ["preview-link"] = true,
  ["show-page-errors"] = true, ["keep-page-picture"] = true, ["compare-page"] = true }
local page_kinds = { html = true, htm = true, xhtml = true, svg = true, pdf = true }

-- `load` gives the native half, kiwi.platform.browser; it runs when the first page opens.
function Browser.new(manager, options)
  return setmetatable({ manager = manager, load = options.load, clock = options.clock or require("kiwi.bench.process_metrics").monotonic_seconds, home = options.home or os.getenv("HOME"), requests = options.requests,
    pages = {}, jobs = setmetatable({}, { __mode = "v" }), next_job = 0 }, Browser)
end

function Browser:configure(configuration)
  self.configuration = configuration
  if configuration.browser_width ~= self.configured_width then self.configured_width = configuration.browser_width; self:set_width(configuration.browser_width) end
  if not self.api then return end
  local style = Json.encode({ device = configuration.browser_page_width, reload = configuration.browser_live_reload, keep = configuration.browser_keep_data, popups = configuration.browser_popups, inspector = configuration.browser_inspector })
  if style ~= self.style then self.style = style; self.api.style(style) end
end

-- For every window; one that a project brought back keeps its own until then.
function Browser:set_width(width)
  self.width = math.max(Browser.minimum_width, math.min(Browser.maximum_width, width))
  for _, page in pairs(self.pages) do page.width = nil end
end

function Browser:native()
  if not self.api then
    self.api = self.load()
    self:configure(self.configuration)
  end
  return self.api
end

local function is_local(host)
  host = host:lower()
  return host == "localhost" or host:find("%.localhost$") ~= nil or host:find("^127%.") ~= nil or host == "0.0.0.0" or host == "[::1]"
end

local function file_target(path, directory, home)
  if path:find("%c") then return nil, "This is not a file name" end
  if path == "~" or path:sub(1, 2) == "~/" then path = (home or "~") .. path:sub(2)
  elseif path:sub(1, 1) ~= "/" then
    if not directory then return nil, "Kiwi does not know which folder this is in" end
    path = directory .. "/" .. path
  end
  local real = Filesystem.realpath(path)
  if not real then return nil, "There is no file " .. path end
  if Filesystem.kind(real) == "dir" then
    local folder = real
    real = Filesystem.realpath(folder .. "/index.html") or Filesystem.realpath(folder .. "/index.htm")
    if not real then return nil, "There is no index.html in " .. folder end
  end
  if Filesystem.kind(real) ~= "file" or real:find("^/dev/") then return nil, "This is not a file: " .. real end
  -- The page may load what lies beside it, but not a whole home folder.
  local root = real:match("^(.*)/[^/]+$")
  local own = home and Filesystem.realpath(home)
  if root == "" or root == "/tmp" or root == "/private/tmp" or root == "/Users" or own and (root == own or own:sub(1, #root + 1) == root .. "/") then root = nil end
  return { kind = "file", path = real, root = root }
end

local function file_url(text)
  local host, path = text:match("^[Ff][Ii][Ll][Ee]://([^/]*)(/[^?#]*)")
  if not path or host ~= "" and host:lower() ~= "localhost" then return nil end
  return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

-- What somebody typed or a link says: a web address, a port, or a file. Nil and why not.
function Browser.resolve(text, directory, home)
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then return nil, "Type an address" end
  if #text > Browser.maximum_address or text:find("%c") then return nil, "This is not an address" end
  if text:find("^%d+$") then
    local port = tonumber(text)
    if port < 1 or port > 65535 then return nil, "There is no port " .. text end
    return { kind = "web", url = "http://localhost:" .. port .. "/" }
  end
  if text:find("^[Hh][Tt][Tt][Pp][Ss]?://") then
    if not text:find("^%a+://[^/%s?#]") then return nil, "This is not an address" end
    return { kind = "web", url = (text:gsub(" ", "%%20")) }
  end
  if text:find("^[Ff][Ii][Ll][Ee]:") then
    local path = file_url(text)
    if not path then return nil, "This is not a file on this Mac" end
    return file_target(path, nil, home)
  end
  local host, port, rest = text:match("^([%w%-%.]+)(:?%d*)([/?#]?.*)$")
  if text:find("^%[::1%]") then host, port, rest = text:match("^(%[::1%])(:?%d*)(.*)$") end
  local looks = host and (port == "" or port:find("^:%d+$")) and (rest == "" or rest:find("^[/?#]")) and not rest:find("%s")
  if looks and (is_local(host) or port ~= "") then
    return { kind = "web", url = (is_local(host) and "http://" or port == ":443" and "https://" or "http://") .. host .. port .. (rest == "" and "/" or rest) }
  end
  if text:find("^[%a][%w+.-]*:") then return nil, "The preview opens web pages and files only" end
  local target, reason = file_target(text, directory, home)
  if target then return target end
  local named = text:find("^[~/.]") or page_kinds[(text:match("%.(%w+)$") or ""):lower()]
  if looks and not named and host:find("^[%w-]+%.[%w.-]*%a%a$") then return { kind = "web", url = "https://" .. host .. (rest == "" and "/" or rest) } end
  return nil, (named or looks and text:find("/", 1, true)) and reason or "This is not an address or a file"
end

local opening = { ["("] = ")", ["["] = "]", ["<"] = ">", ["{"] = "}" }

-- The address or page in a word of output, or nil. `exists` says which words name a file.
local function in_word(word, exists)
  local url = word:match("(https?://[^%s\"'`<>]+)")
  if not url then
    local before, rest = word:match("^(.-)(localhost:%d+.*)$")
    if not rest then before, rest = word:match("^(.-)(127%.0%.0%.1:%d+.*)$") end
    if not rest then before, rest = word:match("^(.-)(0%.0%.0%.0:%d+.*)$") end
    if rest and not before:find("[%w.-]$") then url = rest:match("^([^%s\"'`<>]+)") end
  end
  local found = url or word:gsub("^[\"'`%(%[<]+", "")
  repeat -- what ends a sentence, and a bracket that was opened before the address
    local last, before = found:sub(-1), found
    if last:find("[.,;:!?\"'`]") then found = found:sub(1, -2)
    else
      for open, close in pairs(opening) do if last == close and not found:find(open, 1, true) then found = found:sub(1, -2) end end
    end
  until found == before
  if url then return found end
  if page_kinds[(found:match("%.(%w+)$") or ""):lower()] and exists and exists(found) then return found end
end

-- The link, address or page under a cell of the output.
function Browser.at(state, row, column, exists)
  local link = state:hyperlink_at(row, column)
  if link then return link.uri:find("^https?://") and link.uri or nil end
  local first, last = row, row
  while first > 0 and row - first < 8 do local above = state:visible_row(first - 1); if not (above and above.wrapped) then break end; first = first - 1 end
  while last - row < 8 do local here = state:visible_row(last); if not (here and here.wrapped and state:visible_row(last + 1)) then break end; last = last + 1 end
  local parts, at, size = {}, nil, 0
  for index = first, last do
    local cells = (state:visible_row(index) or {}).cells
    if not cells then return nil end
    for cell_column = 0, state.columns - 1 do
      local cell = cells[cell_column]
      if index == row and cell_column == column then at = size + 1 end
      local glyph = cell and not cell.continuation and (cell.glyph or " ") or cell and "" or " "
      if glyph == "" and not (cell and cell.continuation) then glyph = " " end
      parts[#parts + 1], size = glyph, size + #glyph
    end
  end
  local text, from = table.concat(parts), 1
  while at do
    local start, stop = text:find("%S+", from)
    if not start or start > at then return nil end
    if stop >= at then return in_word(text:sub(start, stop), exists) end
    from = stop + 1
  end
end

-- The newest address in the output, from the bottom up.
function Browser.newest(text)
  local found
  for word in text:gmatch("%S+") do found = in_word(word) or found end
  return found
end

-- The end of what the panes of a window show.
function Browser.printed(controller)
  local workspace, parts = controller.adapter and controller.adapter.workspace and controller.adapter.workspace(), {}
  for _, pane in pairs(workspace and workspace.panes or {}) do
    local state = pane.session and pane.session.terminal and require("kiwi.session.terminal").state(pane.session.terminal)
    local read = state and require("kiwi.app.pane_text").read(state, -Browser.waiting_lines, nil, 256 * 1024)
    parts[#parts + 1] = read and read.text
  end
  return table.concat(parts, "\n")
end

local function local_place(url)
  local scheme, host, port = url:match("^(https?)://(%[[^%]]*%]):?(%d*)")
  if not scheme then scheme, host, port = url:match("^(https?)://([^/:?#]+):?(%d*)") end
  return scheme and is_local(host) and (port ~= "" and port or scheme == "https" and "443" or "80") or nil
end

-- While a page waits for its server: has a command printed another address on this Mac? A server whose port was taken
-- picks the next one. It is only offered; the user opens it.
function Browser:look_elsewhere(id, page)
  local window, controller = self:window(id)
  if not window or self.clock() < (page.look_at or 0) then return end
  page.look_at = self.clock() + 1
  local found = Browser.newest(self.printed(controller))
  if found and not found:find("^%a+://") then found = "http://" .. found end
  local port = found and local_place(found)
  if port and port ~= local_place(page.waiting) then self.api.offer(window, found) end
end
function Browser:timeout(timeout)
  for _, page in pairs(self.pages) do if page.open and page.waiting then timeout = math.min(timeout, math.max(0, (page.look_at or 0) - self.clock())) end end
  return timeout
end

local function tell(window, words) if window and window.notice then window:notice(words) end end

-- What the drawer with the page's errors offers to hand over: the text, and the agents that could take it.
function Browser:prepare(id, page, text)
  local PageErrors, window = require("kiwi.app.page_errors"), self:window(id)
  local asked = Json.decode(text)
  page.handover = PageErrors.text(self:facts(id).url, asked.errors, asked.total)
  local agents = {}
  for _, track in ipairs(self.manager.agents and self.manager.agents.tracks or {}) do
    if track.app and not track.closed then
      local place = track.directory and track.directory.path
      agents[#agents + 1] = { id = track.id, title = PageErrors.clean(require("kiwi.app.activity").app_name(track.app), 40) .. (place and ", " .. PageErrors.clean(place:match("([^/]+)/*$") or place, 40) or "") }
    end
  end
  self.api.handover(window, Json.encode({ text = page.handover, agents = Json.array(agents) }))
end

-- The user pressed one of its buttons. Returns what went wrong.
function Browser:give(id, place)
  local page, window, controller = self.pages[id], self:window(id)
  local text, manager = page and page.handover, self.manager
  if not text or text == "" then return "There is nothing to hand over" end
  local quoted = require("kiwi.app.page_errors").quoted(text)
  if place == "notes" then
    if not manager.notes then return "The notes are unavailable" end
    local added, reason = manager.notes:add(id, text)
    if added then tell(window, "Added to notes") end
    return not added and reason or nil
  end
  local adapter, number = controller.adapter, tonumber(place:match("^agent (%d+)$"))
  if number then
    local found = manager.agents and manager.agents:find(function(track) return track.id == number end)
    if not found then return "That pane has closed" end
    if found.track.phase == "blocked" then return "It is waiting for an answer. Answer it first." end
    if not manager.agents:show_track(number) then return "That pane cannot be shown" end
    adapter = found.adapter
  elseif place ~= "prompt" then return "Unknown place" end
  local sent, reason = adapter.insert_page_words(number and text or nil, quoted)
  if sent and adapter == controller.adapter then self.api.focus(window, false) end
  return not sent and reason or nil
end

function Browser:window(id) local controller = self.manager:controller(id); return controller and controller.window, controller end

-- Shows a target in a window. `focus` gives it the keyboard. `place`: "sidebar" or "window"; otherwise where the open
-- page is, or where the settings say.
function Browser:open(id, target, focus, place)
  local window, controller = self:window(id)
  if not window then return nil, "unknown window" end
  if not self.configuration.browser then return nil, "The preview is off: see browser in the settings" end
  if controller.adapter and controller.adapter.quick then return nil, "The preview opens in a normal window" end
  target.window = id
  local ok, api = pcall(self.native, self)
  if not ok then io.stderr:write("Kiwi preview: ", tostring(api), "\n"); return nil, "The preview could not start" end
  if not api.open(window, Json.encode(target)) then return nil, "The output could not be read" end
  local page = self.pages[id] or {}
  local apart = page.apart
  if place then apart = place == "window" elseif not page.open then apart = self.configuration.browser_place == "window" end
  page.waiting = nil
  page.open, page.loading, page.focus = true, true, focus or page.focus
  if target.kind ~= "stream" then page.last = target end
  self.pages[id] = page
  self:settle(id, apart or false)
  return true
end

-- To a window of its own or back. Its page does not load again.
function Browser:settle(id, apart)
  local page, window = self.pages[id], self:window(id)
  if (page.apart or false) ~= apart then
    page.apart, page.inset = apart, nil
    self.api.move(window, id, apart)
    window.browser_width = 0
  end
  if apart and page.focus then self.api.focus(window, true); page.focus = nil end
end
function Browser:move(id, place)
  local page = self.pages[id]
  if not page or not page.open then return nil, "There is no preview to move" end
  local apart = not page.apart
  if place then apart = place == "window" end
  self:settle(id, apart)
  return true
end

function Browser:open_text(id, text, directory, focus, place, private)
  local target, reason = Browser.resolve(text, directory, self.home)
  if not target then return nil, reason end
  if private and target.kind == "web" then target.private = true end
  return self:open(id, target, focus, place)
end

function Browser:close(id)
  local page, window = self.pages[id], self:window(id)
  if not page or not page.open then return end
  page.open, page.focus, page.apart = false, nil, nil
  if window then self.api.place(window, id, 0, 0); window.browser_width = 0 end
  self:publish("browser-closed", id)
end

function Browser:publish(kind, id, more)
  local control = self.manager.control
  if not control then return end
  local event = { kind = kind, window_id = id }
  for name, value in pairs(more or {}) do event[name] = value end
  control:record_event(event)
end

-- Each window asks before it lays out its panes, after the notes have their place. Returns the pixels to keep clear.
function Browser:place(id, window, scale)
  local page = self.pages[id]
  if not page or not page.open or page.apart then return 0 end
  local pixels = window:drawable_size()
  if pixels <= 0 then return 0 end
  local points, inset = pixels / scale, window.notes_width or 0
  local free = points - inset - (self.manager.inbox and self.manager.inbox:room(points) or 0)
  local width = math.floor(math.max(Browser.minimum_width, math.min(page.width or self.width, Browser.maximum_width, free - Browser.minimum_terminal)))
  local fits = free - width >= Browser.minimum_terminal
  if not fits then width = math.max(1, math.min(width, math.floor(points - inset))) end -- over the terminal when there is no room beside it
  if width ~= window.browser_width or inset ~= page.inset then
    self.api.place(window, id, inset, width)
    window.browser_width, page.inset = width, inset
  end
  if page.focus then self.api.focus(window, true); page.focus = nil end
  return fits and math.floor(width * scale + 0.5) or 0
end

-- The page of a window as a project keeps it, or nil. What was opened as private is not kept, nor what a command wrote.
function Browser:remembered(id)
  local page = self.pages[id]
  if not self.configuration.browser_in_projects or not page or not page.open then return nil end
  local facts = self:facts(id)
  if facts.kind == "missing" and page.missing then return { path = page.missing, place = page.apart and "window" or "sidebar", device = facts.page_width or "fit", width = page.width or self.width } end
  if not page.last or page.last.private then return nil end
  if facts.kind ~= "web" and facts.kind ~= "file" then return nil end
  local url = page.last.ask and page.last.url or facts.url ~= "" and facts.url or page.last.url
  local found = { place = page.apart and "window" or "sidebar", device = facts.page_width or "fit", width = page.width or self.width }
  if url and url:find("^[Hh][Tt][Tt][Pp][Ss]?://") then
    url = url:gsub("^(%a+)://", function(scheme) return scheme:lower() .. "://" end):gsub("^(https?://)[^/?#]*@", "%1")
    if not local_place(url) then url = url:gsub("[?#].*$", "") end -- a query can hold what signs somebody in
    if #url > Browser.maximum_address then return nil end
    found.url = url
  else
    found.path = url and file_url(url) or page.last.path
    if not found.path or found.path:find("%c") or #found.path > 2048 then return nil end
  end
  return found
end

-- Brings such a page back. Only an address on this Mac or a file opens by itself; for another the preview has a button.
function Browser:restore(id, saved)
  if not self.configuration.browser or not self.configuration.browser_in_projects then return end
  local target, reason
  if saved.url then target = { kind = "web", url = saved.url, ask = not local_place(saved.url) or nil }
  else target, reason = file_target(saved.path, nil, self.home) end
  if not target then
    target = { kind = "missing", title = saved.path:match("([^/]+)$"), path = nil }
  end
  target.device = saved.device
  local done; done, reason = self:open(id, target, false, saved.place)
  if done and target.kind == "missing" then self.pages[id].last, self.pages[id].missing = nil, saved.path end -- it stays in the project
  if done then self.pages[id].width = saved.width else io.stderr:write("Kiwi preview: ", tostring(reason), "\n") end
end

-- An empty preview with the address field ready, or the last page again.
function Browser:show(id)
  local page = self.pages[id]
  if page and page.last then return self:open(id, page.last, true) end
  local window, controller = self:window(id)
  if not self.configuration.browser then return nil, "The preview is off: see browser in the settings" end
  if controller.adapter and controller.adapter.quick then return nil, "The preview opens in a normal window" end
  self:native()
  if not window then return nil, "unknown window" end
  self.pages[id] = { open = true, focus = true }
  self:settle(id, self.configuration.browser_place == "window")
  return true
end

-- `context`: state, directory, and the address a menu was opened over.
function Browser:perform(action, id, context)
  local window, page = self:window(id), self.pages[id]
  local open = page and page.open
  local done, reason
  if action == "focus-browser" and open then
    self.api.focus(window, not self.api.has_focus(window)); return true
  elseif action == "move-browser" and open then return self:move(id)
  elseif action == "show-page-errors" or action == "keep-page-picture" or action == "compare-page" then
    if open then self.api.perform(window, action); return true end
    reason = "There is no preview in this window"
  elseif action == "preview-link" then
    local read = not context.target and require("kiwi.app.pane_text").read(context.state, -Browser.searched_lines, nil, 4 * 1024 * 1024)
    local found = context.target or read and Browser.newest(read.text or "")
    if found then done, reason = self:open_text(id, found, context.directory) else reason = "There is no web address in the output" end
  elseif open then
    if self.api.has_focus(window) then self:close(id) else self.api.focus(window, true) end
    return true
  else done, reason = self:show(id) end
  if not done then tell(window, reason) end
  return done, reason
end

-- Whether a link that was clicked opens here, by `browser-links`.
function Browser:takes(url)
  local wanted = self.configuration.browser and self.configuration.browser_links
  if wanted == "all" then return url:find("^https?://") ~= nil end
  return wanted == "local" and is_local(url:match("^https?://(%[[^%]]*%])") or url:match("^https?://([^/:?#]+)") or "-")
end

-- A request that `kiwi browse` left. Its name came through the terminal, where anything can print one.
function Browser:from_shell(id, name)
  if type(name) ~= "string" or not name:find("^" .. ("%x"):rep(32) .. "$") then return false end
  local folder = self.requests()
  local file = folder and io.open(folder .. "/" .. name .. ".json", "rb")
  if not file then return false end
  local text = file:read(16384); file:close()
  os.remove(folder .. "/" .. name .. ".json") -- it works once
  local ok, request = pcall(Json.decode, text or "", true)
  local done, reason
  if not ok or type(request) ~= "table" then reason = "the request cannot be read"
  elseif not self.configuration.browser_from_shell then reason = "kiwi browse is off: see browser-from-shell in the settings"
  elseif request.pipe then
    done, reason = self:open(id, { kind = "stream", pipe = folder .. "/" .. name .. ".pipe", title = type(request.title) == "string" and request.title:sub(1, 200) or nil,
      network = request.network == true or self.configuration.browser_stream_network }, false, request.window == true and "window" or nil)
  elseif type(request.address) == "string" then done, reason = self:open_text(id, request.address, type(request.directory) == "string" and request.directory or nil, false, request.window == true and "window" or nil, request.private == true)
  else reason = "the request names no page" end
  local path = folder .. "/" .. name .. ".reply"
  local reply = io.open(path .. ".new", "wb")
  if reply then reply:write(done and "ok" or reason); reply:close(); os.rename(path .. ".new", path) end
  return true
end

function Browser:facts(id)
  local page, window = self.pages[id], self:window(id)
  if not page or not page.open then return { open = false } end
  local facts = self.api.facts(window)
  facts = facts and Json.decode(facts) or { kind = "empty" }
  facts.open = true
  return facts
end

-- The caller keeps the job; one that nobody waits for any more goes by itself.
-- Starts "text", "errors", "screenshot", "run", or "load", which ends when the page has loaded or failed.
function Browser:ask(id, verb, argument)
  local page, window = self.pages[id], self:window(id)
  if not page or not page.open then return nil, "no preview is open in this window" end
  self.next_job = self.next_job % 2 ^ 30 + 1
  local job = { id = self.next_job, window = id, load = verb == "load" }
  self.jobs[job.id] = job
  if not job.load and not self.api.ask(window, job.id, verb, argument) then self.jobs[job.id] = nil; return nil, "no page is open" end
  return job
end

function Browser:finish(job, answer)
  self.jobs[job.id], job.answer = nil, answer
end

function Browser:pump()
  if not self.api then return end
  while true do
    local choice = self.api.take()
    if not choice then break end
    local verb, rest = choice:match("^(%S+) (.*)$")
    if verb == "open" then
      local id, text = rest:match("^(%d+) (.*)$"); id = tonumber(id)
      local window, controller = self:window(id)
      if window then
        local directory = controller.adapter and controller.adapter.directory and controller.adapter.directory()
        local last = self.pages[id] and self.pages[id].last
        local done, reason = self:open_text(id, text, directory, true, nil, last ~= nil and last.private == true) -- a private page stays so
        if not done then self.api.say(window, reason) end
      end
    elseif verb == "close" then self:close(tonumber(rest))
    elseif verb == "move" then self:move(tonumber(rest))
    elseif verb == "do" then local id, action = rest:match("^(%d+) (.*)$"); self:perform(action, tonumber(id), {})
    elseif verb == "private" then -- so that the page comes back as it was
      local id, on = rest:match("^(%d+) (%d)$")
      local page = self.pages[tonumber(id)]
      if page and page.last then page.last.private = on == "1" or nil end
    elseif verb == "width" then self:set_width(tonumber(rest))
    elseif verb == "waiting" then
      local id, url = rest:match("^(%d+) (.*)$")
      local page = self.pages[tonumber(id)]
      if page then page.waiting, page.look_at = url, nil end
    elseif verb:sub(1, 6) == "errors" then
      local id, text = choice:match("^errors (%d+)\n(.*)$")
      local page = self.pages[tonumber(id)]
      if page and page.open then self:prepare(tonumber(id), page, text) end
    elseif verb == "give" then
      local id, place = rest:match("^(%d+) (.*)$"); id = tonumber(id)
      local problem = self:give(id, place)
      if problem and self:window(id) then self.api.say((self:window(id)), problem) end
    elseif verb == "answer" then
      local id, text = rest:match("^(%d+)\n(.*)$")
      local job = self.jobs[tonumber(id)]
      if job then self:finish(job, Json.decode(text)) end
    elseif verb == "loaded" then
      local id = tonumber(rest)
      local page = self.pages[id]
      if page and page.open then
        page.loading = false
        if page.waiting and not self:facts(id).problem then page.waiting = nil end
        local facts = self:facts(id)
        self:publish("browser-loaded", id, { status = facts.status, failed = facts.problem ~= nil })
        for _, job in pairs(self.jobs) do if job.load and job.window == id then self:finish(job, facts) end end
      end
    end
  end
  for id, page in pairs(self.pages) do
    if not self.manager:controller(id) then self.api.end_window(id); self.pages[id] = nil
    elseif page.open and page.waiting then self:look_elsewhere(id, page) end
  end
end

-- Kiwi quits: the pages end before it does.
function Browser:quit()
  if not self.api then return end
  for id, page in pairs(self.pages) do if page.open then self.api.end_window(id); page.open = false end end
end

return Browser
