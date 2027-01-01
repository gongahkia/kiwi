-- The control API's `browser-*` actions. Some answers come later: then the client waits as it does for events.
local Schema = require("kiwi.app.control_schema")
local Json = require("kiwi.json")

local Control = { wait_seconds = 10, maximum_text = 96 * 1024 }
local asks = { ["browser-text"] = "text", ["browser-errors"] = "errors", ["browser-screenshot"] = "screenshot", ["browser-run"] = "run" }

local function later(request) return asks[request.action] ~= nil or request.action == "browser-open" and (request.wait or 0) > 0 end

local function browser_for(control, request)
  local manager = control.manager
  local controller = manager:controller(request.window_id)
  if not controller or not controller.adapter then return nil, "unknown window" end
  if not manager.preview then return nil, "this Kiwi has no preview" end
  return manager:preview()
end

-- A page's words without control bytes, so that a script which prints them cannot be made to steer a terminal.
local function plain(text) return type(text) == "string" and text:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", "") or nil end

-- Those that answer at once.
function Control.handle(control, request)
  local browser, reason = browser_for(control, request)
  if not browser then return nil, reason end
  local id, action = request.window_id, request.action
  if later(request) then return nil, action .. " answers later: use the control socket or the browser-loaded event" end
  if action == "browser-open" then
    local done
    done, reason = browser:open_text(id, request.url)
    if not done then return nil, reason end
    return { window_id = id }
  end
  local facts = browser:facts(id)
  if action == "browser-state" then facts.window_id, facts.title = id, plain(facts.title); return facts end
  if not facts.open then return nil, "no preview is open in this window" end
  if action == "browser-reload" then browser.api.reload((browser:window(id))) else browser:close(id) end
  return { window_id = id }
end

local function start(control, request)
  local browser, reason = browser_for(control, request)
  if not browser then return nil, reason end
  local verb, argument = asks[request.action], request.path or request.script
  if verb == "run" and not browser.configuration.browser_scripts then return nil, "running scripts is off: set browser-scripts = true" end
  if verb == "screenshot" and not argument:lower():find("%.png$") then return nil, "path must end in .png" end
  if not verb then
    local done
    done, reason = browser:open_text(request.window_id, request.url)
    if not done then return nil, reason end
  end
  return browser:ask(request.window_id, verb or "load", argument)
end

local function result_of(request, answer)
  answer.text, answer.title, answer.error = plain(answer.text), plain(answer.title), plain(answer.error)
  for _, entry in ipairs(type(answer.errors) == "table" and answer.errors or {}) do entry.text = plain(entry.text) end
  if asks[request.action] and answer.error then return nil, Schema.clean_text(answer.error, 2048) end
  answer.window_id = request.window_id
  if answer.text then
    answer.truncated = #answer.text > Control.maximum_text
    answer.text = Schema.clean_text(answer.text, Control.maximum_text)
  end
  if answer.errors and type(answer.errors) == "table" then
    while #answer.errors > 0 and #Json.encode(answer.errors) > Control.maximum_text do table.remove(answer.errors, 1) end
    answer.errors = Json.array(answer.errors)
  end
  if request.action == "browser-run" and #Json.encode(answer) > 2 * Control.maximum_text then return nil, "the result is too long" end
  return answer
end

-- For Control:respond. True first when this request is one of ours: then the result and a reason, or nothing and when to give up.
function Control.respond(control, request, client)
  if type(request) ~= "table" or not (client.browser_job or later(request) and Schema.validate(request)) then return false end
  local job = client.browser_job
  if not job then
    local reason
    if control.waiting >= control.maximum_waiting then return true, nil, "too many clients are waiting" end
    job, reason = start(control, request)
    if not job then return true, nil, reason end
    client.browser_job, client.request = job, request
    client.wait_until = control.clock() + (request.wait and request.wait > 0 and request.wait or Control.wait_seconds)
    control.waiting = control.waiting + 1
  end
  if not job.answer and control.clock() < client.wait_until then return true, nil, nil, client.wait_until end
  control.waiting = control.waiting - 1
  client.request, client.browser_job = nil, nil
  if job.answer then return true, result_of(request, job.answer) end
  local browser = control.manager:preview()
  browser:forget(job)
  if job.load then local facts = browser:facts(request.window_id); facts.window_id = request.window_id; return true, facts end
  return true, nil, "the page did not answer in time"
end

return Control
