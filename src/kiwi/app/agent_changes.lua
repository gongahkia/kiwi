-- The files that changed in a pane's Git repository since its agent was last given a prompt.
-- native/agent_changes.swift takes a snapshot at the prompt and compares with it on request.
-- It cannot know who changed a file, so a list says when another agent worked in the same place.
local CommandView = require("kiwi.app.command_view")
local Git = require("kiwi.app.git_views")
local Json = require("kiwi.json")
local Activity = require("kiwi.app.activity")

local Changes = {}
Changes.__index = Changes

-- `api`: changes_start(id, directory, base), changes_take()
function Changes.new(api) return setmetatable({ api = api, next_id = 1, requests = {} }, Changes) end

function Changes:start(directory, base, done)
  local id = self.next_id
  self.next_id, self.requests[id] = id + 1, done
  self.api.changes_start(id, directory, base)
end

-- At each new prompt. `directory` is a local path, or nil for a pane somewhere else.
function Changes:prompted(track, directory)
  track.baseline = { pending = true, time = os.date("%H:%M") }
  local baseline = track.baseline
  if not directory then baseline.pending, baseline.error = nil, "The pane's folder is not known, or not on this Mac"; return end
  self:start(directory, nil, function(result)
    baseline.pending, baseline.root, baseline.tree, baseline.error = nil, result.root, result.tree, result.error
    if baseline.waiting then baseline.waiting() end
  end)
end

-- Calls `done(model)` or `done(nil, reason)`, soon.
function Changes:list(track, tracks, done)
  local baseline = track and track.baseline
  if not baseline then return done(nil, "No agent here has been given a prompt since Kiwi opened") end
  if baseline.pending then baseline.waiting = function() baseline.waiting = nil; self:list(track, tracks, done) end; return end
  if baseline.error then return done(nil, baseline.error) end
  self:start(baseline.root, baseline.tree, function(result)
    if result.error then return done(nil, result.error) end
    local others = false
    for _, other in ipairs(tracks) do
      if other ~= track and other.baseline and other.baseline.root == baseline.root then others = true end
    end
    done(Changes.model(result, { app = track.app and Activity.app_name(track.app), time = baseline.time, others = others }))
  end)
end

function Changes:pump()
  while true do
    local text = self.api.changes_take()
    if not text then return end
    local result = Json.decode(text)
    local done = self.requests[result.id]
    self.requests[result.id] = nil
    if done then done(result) end
  end
end

local names = { A = "new", D = "deleted", M = "changed", R = "renamed", C = "copied", T = "changed" }

-- Reads `git diff-tree --raw --numstat -p`: the three parts list the files in one order.
function Changes.parse(text)
  local files, counted, sections, position = {}, 0, {}, 1
  while position <= #text do
    local stop = text:find("\n", position, true) or #text + 1
    local line = text:sub(position, stop - 1)
    local status, path, renamed = line:match("^:%d+ %d+ %x+ %x+ (%a)%d*\t([^\t]+)\t?([^\t]*)$")
    if status then
      files[#files + 1] = { status = status, path = Git.unquote(renamed ~= "" and renamed or path), old = renamed ~= "" and Git.unquote(path) or nil }
    else
      local added, removed = line:match("^([%d%-]+)\t([%d%-]+)\t")
      if not added then break end
      counted = counted + 1
      if files[counted] then files[counted].added, files[counted].removed, files[counted].binary = tonumber(added), tonumber(removed), added == "-" end
    end
    position = stop + 1
  end
  for start in text:sub(position):gmatch("()diff %-%-git ") do
    start = position + start - 1
    if start == 1 or text:sub(start - 1, start - 1) == "\n" then sections[#sections + 1] = start end
  end
  local section = 1
  for _, file in ipairs(files) do
    local from = sections[section]
    section = section + (file.status == "T" and 2 or 1) -- a file that became a link is removed, then added
    if from then file.patch = text:sub(from, (sections[section] or #text + 1) - 1):gsub("\n$", "") end
  end
  return files
end

local function counts(file)
  if file.binary then return "binary" end
  return "+" .. (file.added or 0) .. " -" .. (file.removed or 0)
end

function Changes.model(result, context)
  local files = Changes.parse(result.diff or "")
  local rows, added, removed = {}, 0, 0
  for _, file in ipairs(files) do
    if file.path and #rows < CommandView.maximum_rows then
      added, removed = added + (file.added or 0), removed + (file.removed or 0)
      rows[#rows + 1] = { text = CommandView.display(("%-8s  %-12s %s"):format(names[file.status] or "changed", counts(file),
        file.old and file.old .. " → " .. file.path or file.path)), part = 1,
        parts = { { item = file.path, file = file.status ~= "D" and result.root .. "/" .. file.path or nil, patch = file.patch, title = file.path } } }
    end
  end
  local who = (context.app or "the agent") .. " was given its last prompt at " .. context.time
  local status = #rows == 0 and "Nothing has changed here since " .. who .. "."
    or result.truncated and "There is too much to show it all."
    or context.others and "Another agent works in this repository too, so some of these may be its changes." or nil
  local label = #rows > 0 and ("+%d -%d since %s"):format(added, removed, who) or nil
  return CommandView.list({ name = "agent-changes", title = "Changed Files", keys = {
    { key = "enter", title = "Show changes", action = "patch", when = "patch" },
    { key = "o", title = "Open in app", action = "open-file", when = "file" },
    { key = "y", title = "Copy path", action = "copy", when = "item" },
  } }, rows, status, label)
end

-- A file's patch for the output pager: text and details.
function Changes.patch(part)
  local lines, tones = {}, {}
  local body = false
  for line in (part.patch .. "\n"):gmatch("([^\n]*)\n") do
    if line:sub(1, 3) == "@@ " then body = true end
    if body or line:match("^Binary ") or line:match("^rename ") or line:match("^old mode ") or line:match("^new mode ") then
      lines[#lines + 1] = line:gsub("\r$", "")
      if body then tones[#lines] = line:sub(1, 1) == "+" and "added" or line:sub(1, 1) == "-" and "removed" or nil end
    end
  end
  if #lines == 0 then lines[1] = "This file is empty." end
  return table.concat(lines, "\n"), { title = "Changes", label = part.title, tones = tones }
end

return Changes
