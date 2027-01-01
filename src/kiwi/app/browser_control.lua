-- The control API's `browser-*` actions. kiwi.app.control_features adds them to the schema.
-- What a page says can be private once somebody has signed in to it, so its address, words and picture need `content`.
local BrowserControl = { answer_seconds = 10, maximum_text = 96 * 1024 }

-- A page's words without control bytes, so that a script which prints them cannot be made to steer a terminal.
local function plain(text) return type(text) == "string" and text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", "") or nil end

function BrowserControl.add(Schema, kit)
  local field, window_id = kit.field, kit.window_id
  local function clean(text, maximum) text = plain(text); return text and Schema.clean_text(text, maximum) end
  local function browser_for(control, request)
    local controller = control.manager:controller(request.window_id)
    if not controller or not controller.adapter then return nil, "unknown window", "not-found" end
    if not control.manager.preview then return nil, "the preview is unavailable", "unavailable" end
    return control.manager:preview()
  end
  local function opened(control, request)
    local browser, reason, code = browser_for(control, request)
    if not browser then return nil, reason, code end
    local facts = browser:facts(request.window_id)
    if not facts.open then return nil, "no preview is open in this window", "not-found" end
    return browser, facts
  end
  local function action(name, permission, summary, params, result, more)
    more.name, more.permission, more.summary, more.params, more.result = name, permission, summary, params, result
    table.insert(more.params, 1, window_id(true))
    Schema.actions[#Schema.actions + 1] = more
  end
  -- What the page answers comes later. `start` may refuse; `finish` makes the result.
  local function asks(verb, argument, start, finish)
    return { seconds = function() return BrowserControl.answer_seconds end, poll = function(control, request, memory)
      if not memory.job then
        local browser, reason, code = opened(control, request)
        if not browser then return nil, reason, code end
        if start then
          local fine; fine, reason, code = start(browser, request)
          if not fine then return nil, reason, code end
        end
        memory.job, reason = browser:ask(request.window_id, verb, argument and request[argument])
        if not memory.job then return nil, reason, "refused" end
      end
      local answer = memory.job.answer
      if not answer then return "wait" end
      if answer.error then return nil, clean(answer.error, 2048), "refused" end
      answer.window_id = request.window_id
      return finish(answer)
    end }
  end

  action("browser-open", "control", "Open a page or a file in a window's preview.",
    { field("url", { type = "string", min_length = 1, max_length = 2048, no_control = true, required = true, description = "A web address, a port on this Mac such as 3000, or an absolute path." }),
      field("place", { type = "string", enum = { "sidebar", "window" }, description = "Where to show it. Omit to leave an open preview where it is and to follow `browser-place` for a new one." }),
      field("private", { type = "boolean", description = "True to open a web page without the kept cookies and logins, and to forget its own." }),
      field("wait", { type = "number", minimum = 0, maximum = Schema.maximum_wait_seconds, description = "Seconds to wait until the page has loaded or failed. Error code `timeout` when it has not; the page stays open." }) },
    "`window_id`, and with `wait`: `status` (HTTP) and `failed`, whether the page could not be shown.", {
    seconds = function(request) return request.wait or 0 end,
    poll = function(control, request, memory)
      if not memory.job then
        local browser, reason, code = browser_for(control, request)
        if not browser then return nil, reason, code end
        local done; done, reason = browser:open_text(request.window_id, request.url, nil, false, request.place, request.private)
        if not done then return nil, reason, "refused" end
        if (request.wait or 0) == 0 then return { window_id = request.window_id } end
        memory.job = browser:ask(request.window_id, "load")
      end
      local answer = memory.job.answer
      return answer and { window_id = request.window_id, status = answer.status, failed = answer.problem ~= nil } or "wait"
    end })
  action("browser-state", "content", "Tell what a window's preview shows.", {},
    "`open`, and when it is: `kind` (web, file, stream or empty), `url`, `title`, `loading`, `status` (HTTP), `problem` (why the page cannot be shown), `errors` (how many), `page_width`, `place` (sidebar or window), `private` (without the kept logins), `network`, `popup` (whether a window it asked for is open) and `focused`. Untrusted text from the page.", { run = function(control, request)
      local browser, reason, code = browser_for(control, request)
      if not browser then return nil, reason, code end
      local facts = browser:facts(request.window_id)
      facts.window_id, facts.title, facts.url, facts.problem = request.window_id, clean(facts.title, 1024), clean(facts.url, 4096), clean(facts.problem, 2048)
      return facts
    end })
  action("browser-text", "content", "Read the text of the page in a window's preview.", {},
    "`window_id`, `text` and `truncated`. At most 96 KiB. Untrusted text from the page.", asks("text", nil, nil, function(answer)
      answer.text = plain(answer.text) or ""
      answer.truncated = #answer.text > BrowserControl.maximum_text
      answer.text = clean(answer.text, BrowserControl.maximum_text)
      return answer
    end))
  action("browser-errors", "content", "Read the errors and warnings the page wrote to its console.", {},
    "`window_id`, `errors` (the last 200: `kind`, error or warn, `text`, and `file` and `line` when the page tells) and `total`. Untrusted text from the page.", asks("errors", nil, nil, function(answer)
      local Json = require("kiwi.json")
      for _, entry in ipairs(answer.errors) do entry.text, entry.file, entry.line = clean(entry.text, 2048), entry.file ~= "" and clean(entry.file, 1024) or nil, entry.line > 0 and entry.line or nil end
      while #answer.errors > 0 and #Json.encode(answer.errors) > BrowserControl.maximum_text do table.remove(answer.errors, 1) end
      answer.errors = Json.array(answer.errors)
      return answer
    end))
  action("browser-screenshot", "content", "Save a picture of the visible part of the page. Also needs `control`, as it writes a file.",
    { field("path", { type = "string", max_length = 2048, absolute_path = true, required = true, description = "A file ending in .png. An existing one is replaced." }) },
    "`window_id`, `path`, `width` and `height` in pixels.", asks("screenshot", "path", function(_, request)
      if not request.path:lower():find("%.png$") then return nil, "path must end in .png", "invalid-request" end
      return true
    end, function(answer) return answer end))
  Schema.actions[#Schema.actions].also = function() return "control" end
  action("browser-keep", "control", "Keep a picture of the page in memory, to compare it with later. It replaces the one before.", {}, "`window_id`, `width` and `height` in points.", asks("keep", nil, nil, function(answer) return answer end))
  action("browser-compare", "content", "Compare the page now with the kept picture, at the same width and scroll position. Also needs `control` with `path`, as it writes a file.",
    { field("path", { type = "string", max_length = 2048, absolute_path = true, description = "A file ending in .png for both pictures side by side, with the changes marked. An existing one is replaced." }) },
    "`window_id`, `changed` (the share of the picture, 0 to 1), `areas` (at most 100: `x`, `y`, `width` and `height` in points from the top left of the picture), `total`, `width`, `height`, `same_address`, `note` when the comparison is not quite fair, and `path`.",
    asks("compare", "path", function(_, request)
      if request.path and not request.path:lower():find("%.png$") then return nil, "path must end in .png", "invalid-request" end
      return true
    end, function(answer) answer.areas = require("kiwi.json").array(answer.areas); return answer end))
  Schema.actions[#Schema.actions].also = function(request) return request.path and "control" or nil end
  action("browser-run", "input", "Run JavaScript in the page, as the person signed in to it. Needs `browser-scripts = true`, and `content` as well.",
    { field("script", { type = "string", min_length = 1, max_length = 3072, required = true, description = "The body of an async function; `return` gives the result." }) },
    "`window_id` and `value`. Untrusted data from the page.", asks("run", "script", function(browser)
      if not browser.configuration.browser_scripts then return nil, "running scripts is off: set browser-scripts = true", "unavailable" end
      return true
    end, function(answer)
      if #require("kiwi.json").encode(answer) > BrowserControl.maximum_text then return nil, "the result is too long", "too-large" end
      return answer
    end))
  Schema.actions[#Schema.actions].also = function() return "content" end
  action("browser-move", "control", "Move a window's preview to a window of its own, or back into the sidebar. The page does not load again.",
    { field("place", { type = "string", enum = { "sidebar", "window" }, required = true, description = "Where it goes." }) }, "`window_id` and `place`.", { run = function(control, request)
    local browser, reason, code = opened(control, request)
    if not browser then return nil, reason, code end
    browser:move(request.window_id, request.place)
    return { window_id = request.window_id, place = request.place }
  end })
  action("browser-reload", "control", "Load the page in a window's preview again.", {}, "`window_id`.", { run = function(control, request)
    local browser, reason, code = opened(control, request)
    if not browser then return nil, reason, code end
    browser.api.reload((browser:window(request.window_id)))
    return { window_id = request.window_id }
  end })
  action("browser-close", "control", "Close a window's preview and end its page.", {}, "`window_id`.", { run = function(control, request)
    local browser, reason, code = opened(control, request)
    if not browser then return nil, reason, code end
    browser:close(request.window_id)
    return { window_id = request.window_id }
  end })

  local function event(name, summary, fields) Schema.events[#Schema.events + 1] = { name = name, summary = summary, fields = fields } end
  event("browser-loaded", "A page in the preview loaded or failed. `browser-state` tells which.", { kit.window_field,
    { name = "status", type = "integer", optional = true, description = "The HTTP status." },
    { name = "failed", type = "boolean", description = "Whether it could not be shown." } })
  event("browser-closed", "A preview closed.", { kit.window_field })
end

return BrowserControl
