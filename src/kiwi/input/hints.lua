-- Bounded visible-link discovery. Jobs retain positions/strings, never rows or
-- providers, so configuration transactions cannot mutate another State's job.
local Folds = require("kiwi.terminal.folds") -- labels sit on shown rows, so matches count those
local Hyperlink = require("kiwi.terminal.hyperlink")
local Search = require("kiwi.input.search")
local Hints = {}
Hints.__index = Hints
Hints.alphabet = "asdfghjklqwertyuiopzxcvbnm"
Hints.maximum_matches = 256
Hints.maximum_work = 262144
Hints.step_budget = 4096
local prefixes = { ["https://"] = true, ["http://"] = true, ["mailto:"] = true }
local punctuation = { ["."] = true, [","] = true, [";"] = true, [":"] = true, ["!"] = true, ["?"] = true }
local function allowed(text)
  return #text == 1 and text:byte() > 32 and text:byte() < 127 and not text:find('[<>"\'`\\{}]')
end
local function word(text) return text and text:match("^[%w_+.-]$") ~= nil end

function Hints.new() return setmetatable({ active = false, revision = 0, matches = {}, status = "inactive" }, Hints) end
function Hints:changed() self.revision = self.revision + 1 end
function Hints:clear(status)
  self.active, self.job, self.selected = false, nil, nil
  self.rules, self.directory = nil, nil
  self.matches, self.prefix, self.page, self.status = {}, "", 1, status or "inactive"
  self.truncated, self.paged, self.fingerprints, self.restarts, self.snapshot_pending = false, false, nil, 0, false
  self:changed()
end
-- Output elsewhere on screen (a prompt redraw, a status line) must not
-- discard labels whose cells are unchanged. A label is kept only when every
-- matched cell still shows the same glyph and link, so it cannot retarget.
Hints.maximum_revalidated_cells = 16384
Hints.maximum_scan_restarts = 3
-- Fingerprint every logical line a match touches: a neighbouring cell can
-- extend a URL or regex match even when the matched cells are unchanged.
local function line_rows(document, columns, first, finish)
  local count = document:count()
  local top, bottom = math.floor(first / columns) + 1, math.floor((finish - 1) / columns) + 1
  while top > 1 and bottom - top < 64 do
    local above = document:row(top - 1)
    if not (above and above.row.wrapped) then break end
    top = top - 1
  end
  while bottom < count and bottom - top < 64 do
    local entry = document:row(bottom)
    if not (entry and entry.row.wrapped) then break end
    bottom = bottom + 1
  end
  return top, bottom
end
local function fingerprint(document, columns, top, bottom)
  local parts = {}
  for index = top, bottom do
    local entry = document:row(index)
    if not entry then return nil end
    for column = 0, columns - 1 do
      local cell = entry.row.cells[column]
      if not cell then return nil end
      parts[#parts + 1] = (cell.glyph or "") .. "\0" .. tostring(cell.hyperlink_id or "")
    end
    parts[#parts + 1] = entry.row.wrapped and "\2" or "\3"
  end
  return table.concat(parts, "\1")
end
function Hints:snapshot(state)
  local document = Folds.document(state, self.scope)
  local spans, cells = {}, 0
  for index, match in ipairs(self.matches) do
    local top, bottom = line_rows(document, self.columns, self.first + match.first, self.first + match.finish)
    spans[index] = { top, bottom }
    cells = cells + (bottom - top + 1) * self.columns
    if cells > Hints.maximum_revalidated_cells then self.fingerprints = nil; return end
  end
  self.fingerprints = {}
  for index, span in ipairs(spans) do
    local entry = document:row(span[1])
    self.fingerprints[index] = { top = span[1], bottom = span[2], line_id = entry and entry.line_id,
      text = fingerprint(document, self.columns, span[1], span[2]) }
  end
end
-- Follow unchanged lines when output scrolls them. Every match must move by
-- the same number of rows and keep identical line content; labels keep their
-- codes, and matches that leave the viewport are hidden rather than renumbered.
function Hints:relocate(state)
  if not self.fingerprints then return false end
  local document = Folds.document(state, self.scope)
  local delta
  for _, saved in ipairs(self.fingerprints) do
    if not saved.line_id then return false end
    local index = document:position(saved.line_id, saved.top + (delta or 0))
    if not index then return false end
    local moved = index - saved.top
    if delta == nil then delta = moved elseif delta ~= moved then return false end
    if fingerprint(document, self.columns, index, index + saved.bottom - saved.top) ~= saved.text then return false end
  end
  delta = delta or 0
  for _, saved in ipairs(self.fingerprints) do saved.top, saved.bottom = saved.top + delta, saved.bottom + delta end
  local previous = self.first
  self.top = document:top()
  self.first, self.finish = (self.top - 1) * self.columns, (self.top - 1 + self.rows) * self.columns
  local limit = self.rows * self.columns
  for _, match in ipairs(self.matches) do
    local shift = previous + delta * self.columns - self.first
    match.first, match.finish = match.first + shift, match.finish + shift
    match.hidden = match.first < 0 or match.finish > limit or nil
  end
  if self.selected and self.matches[self.selected].hidden then self.selected = nil end
  self.generation = state.search_generation
  self:changed()
  return true
end
function Hints:reconcile(state)
  if not self.active then return false end
  local document = Folds.document(state)
  local directory = state.shell.current_directory
  local reason
  if self.scope ~= state:selection_scope() then reason = "screen-changed"
  elseif self.columns ~= state.columns or self.rows ~= state.rows then reason = "resized"
  elseif self.top ~= document:top() or self.generation ~= state.search_generation then
    if self.job and self.prefix == "" and (self.restarts or 0) < Hints.maximum_scan_restarts then
      -- No label has been shown yet, so scanning the new output is safe.
      local restarts = (self.restarts or 0) + 1
      self:prepare(state, self.action, self.rules)
      self.restarts = restarts
      return self.active
    elseif self.job or not self:relocate(state) then
      reason = self.top ~= document:top() and "viewport-changed" or "output-changed"
    end
  elseif self.rules and self.directory ~= (directory and directory.uri) then reason = "directory-changed" end
  if reason and self.status ~= reason then
    self.matches, self.job, self.selected, self.prefix, self.status = {}, nil, nil, "", reason
    self.fingerprints, self.snapshot_pending = nil, false
    self.page, self.paged = 1, false
    self:changed()
  end
  return reason == nil
end
function Hints:begin(state, action, rules)
  if self:prepare(state, action, rules) then self:step(state) end
end
function Hints:prepare(state, action, rules)
  assert(action == "open" or action == "copy" or action == "regex", "invalid hint action")
  self:clear()
  local document = Folds.document(state)
  self.active, self.action, self.scope = true, action, state:selection_scope()
  self.columns, self.rows, self.top, self.generation = state.columns, state.rows, document:top(), state.search_generation
  self.first, self.finish = (self.top - 1) * state.columns, (self.top - 1 + state.rows) * state.columns
  self.last_step_work = 0
  if action == "regex" then
    self.rules = rules or {}
    local directory = state.shell.current_directory
    self.directory = directory and directory.uri
    if #self.rules == 0 then self:finish_scan("no-patterns"); self.snapshot_pending = false; self:snapshot(state); return false end
    self.job = { start = self.top, last = self.top + self.rows - 1, work = 0, rule = 1, occupied = {} }
  else
    -- A little context finds complete URLs crossing either viewport boundary.
    local context = Hyperlink.maximum_uri_bytes + 8
    self.job = { at = math.max(0, self.first - context), finish = math.min(document:count() * state.columns, self.finish + context),
      probe = "", validated = {}, work = 0, phase = "scan" }
  end
  self.status = "scanning"
  self:changed()
  return true
end
function Hints:record(uri, first, finish, kind, action)
  local start, stop = math.max(first, self.first), math.min(finish, self.finish)
  if stop <= start then return end
  self.matches[#self.matches + 1] = { uri = uri, first = start - self.first, finish = stop - self.first,
    kind = kind, action = action }
end
function Hints:finish_scan(status)
  self.job = nil
  table.sort(self.matches, function(a, b) return a.first < b.first end)
  self.status = status or (#self.matches > 0 and "ready" or self.rules and "no-matches" or "no-links")
  self.truncated = status == "match-limit" or status == "scan-limit"
  self.paged = false
  if #self.matches > #Hints.alphabet then
    -- Dense one-cell OSC 8 links cannot fit two-cell badges. Page single-letter
    -- labels in that case; every retained match remains keyboard reachable.
    for _, match in ipairs(self.matches) do
      if match.finish - match.first < 2 then self.paged = true; break end
    end
  end
  self.fingerprints, self.snapshot_pending = nil, true
  self:changed()
end

local function regex_target(self, state, document, job, rule, match, first, finish)
  local start, stop = math.max(first, self.first), math.min(finish, self.finish)
  if start >= stop or finish - first > Hyperlink.maximum_uri_bytes then return end
  for cell = start, stop - 1 do if job.occupied[cell] then return end end
  local text = state:range_text({ scope = self.scope,
    start = { row_index = document.source and document:source(match.row_index) or match.row_index, column = match.start_column },
    finish = { row_index = document.source and document:source(match.finish_row_index) or match.finish_row_index, column = match.finish_column } }, Hyperlink.maximum_uri_bytes)
  if not text or text == "" or text:find("%c") then return end
  if rule.action == "open" and not Hyperlink.validate_uri(text) then return end
  for cell = start, stop - 1 do job.occupied[cell] = true end
  self:record(text, first, finish, "regex", rule.action)
end

function Hints:step_regex(state, document, budget)
  local job = self.job
  while self.last_step_work < budget and job.work < Hints.maximum_work do
    local rule = self.rules[job.rule]
    if #self.matches >= Hints.maximum_matches then self:finish_scan("match-limit"); return true end
    if not rule then self:finish_scan(); return true end
    local available = math.min(budget - self.last_step_work, Hints.maximum_work - job.work)
    local charged = 1
    if not job.search then
      if job.start > 1 and document:row(job.start - 1).row.wrapped then
        job.start = job.start - 1
      elseif job.last < document:count() and document:row(job.last).row.wrapped then
        job.last = job.last + 1
      else
        job.search = Search.new({ maximum_work = Hints.maximum_work, maximum_line_points = 8192 })
        job.search:start(state.columns, self.generation, self.scope, "forward",
          { start = job.start, first = self.top, last = self.top + self.rows - 1, program = rule.program })
      end
    elseif job.search.job then
      local _, status = job.search:step(function(index) if index <= job.last then return document:row(index) end end,
        self.generation, self.scope, available)
      charged = job.search.last_step_work
      if status == "line-limit" or status == "work-limit" then job.partial = true end
    else
      local match = job.search.matches[job.index or 1]
      if match then
        local first = (match.row_index - 1) * self.columns + match.start_column
        local finish = (match.finish_row_index - 1) * self.columns + match.finish_column
        local cost = math.min(Hyperlink.maximum_uri_bytes, math.max(1, finish - first)) * 3
        charged = math.min(available, cost - (job.credit or 0))
        job.credit = (job.credit or 0) + charged
        if job.credit == cost then
          regex_target(self, state, document, job, rule, match, first, finish)
          job.index, job.credit = (job.index or 1) + 1, nil
        end
      elseif job.search.truncated then
        self:finish_scan(job.partial and "scan-limit" or "match-limit"); return true
      else
        job.rule, job.index, job.search = job.rule + 1, nil, nil
      end
    end
    job.work, self.last_step_work = job.work + charged, self.last_step_work + charged
  end
  if job.work >= Hints.maximum_work then self:finish_scan("scan-limit") end
  return self.job == nil
end
local function plain_valid(text)
  local lower = text:lower()
  if lower:sub(1, 7) == "mailto:" then return #text > 7 end
  local body = lower:sub(lower:sub(1, 8) == "https://" and 9 or 8)
  return body:match("^[^/?#]+") ~= nil
end
function Hints:step(state, budget)
  local finished = self:scan(state, budget)
  if self.snapshot_pending and not self.job and self.generation == state.search_generation then
    self.snapshot_pending = false
    self:snapshot(state)
  end
  return finished
end
function Hints:scan(state, budget)
  budget = budget or Hints.step_budget
  assert(type(budget) == "number" and budget >= 1 and budget <= Hints.step_budget and budget % 1 == 0)
  self.last_step_work = 0
  if not self:reconcile(state) or not self.job then return false end
  local job, document = self.job, Folds.document(state, self.scope)
  if self.rules then return self:step_regex(state, document, budget) end
  local cached_index, cached_row
  local function row(index)
    if index ~= cached_index then
      local entry = document:row(index)
      cached_index, cached_row = index, entry and entry.row
    end
    return cached_row
  end
  local function explicit_finish()
    if job.explicit then
      self:record(job.explicit.uri, job.explicit.first, job.at, "osc8")
      job.explicit = nil
    end
  end
  while self.job and self.last_step_work < budget do
    if #self.matches >= Hints.maximum_matches then self:finish_scan("match-limit"); break end
    if job.work >= Hints.maximum_work then self:finish_scan("scan-limit"); break end
    job.work, self.last_step_work = job.work + 1, self.last_step_work + 1
    if job.validation then
      local check = job.validation
      if check.byte > #check.uri then
        job.validated[check.id], job.validation = check.uri, nil
      else
        local byte = check.uri:byte(check.byte)
        if byte <= 32 or byte >= 127 then job.validated[check.id], job.validation = false, nil
        else check.byte = check.byte + 1 end
      end
    elseif job.phase == "trim" then
      local token, last = job.token, job.token.chars[#job.token.chars]
      if punctuation[last] or (last == ")" and token.round < 0) or (last == "]" and token.square < 0) then
        if last == ")" then token.round = token.round + 1 elseif last == "]" then token.square = token.square + 1 end
        token.chars[#token.chars] = nil
      else
        local uri = table.concat(token.chars)
        if plain_valid(uri) then self:record(uri, token.first, token.first + #uri, "text") end
        job.token, job.phase = nil, "scan"
      end
    elseif job.at >= job.finish then
      explicit_finish()
      -- At an artificial scan boundary a plain token may be incomplete.
      if job.token and not job.token.overlong and job.finish == document:count() * state.columns then job.phase = "trim"
      else self:finish_scan() end
    else
      local index, column = math.floor(job.at / state.columns) + 1, job.at % state.columns
      local current = row(index)
      if column == 0 and job.at ~= 0 and job.boundary ~= job.at and not row(index - 1).wrapped then
        job.boundary = job.at
        explicit_finish(); job.probe = ""
        if job.token and not job.token.overlong then job.phase = "trim" else job.token = nil end
      else
        local cell = current.cells[column]
        local id, text = cell.hyperlink_id, cell.glyph
        if job.explicit and job.explicit.id ~= id then explicit_finish() end
        if id then
          job.token, job.probe = nil, ""
          if not job.explicit then
            if job.validated[id] == nil then
              local link = state.hyperlinks[id]
              local uri = link and link.uri
              local prefix = type(uri) == "string" and uri:sub(1, 7):lower() or ""
              if type(uri) == "string" and #uri <= Hyperlink.maximum_uri_bytes
                  and (prefix:sub(1, 5) == "http:" or prefix:sub(1, 6) == "https:" or prefix == "mailto:") then
                job.validation = { id = id, uri = uri, byte = 1 }
              else job.validated[id] = false end
            elseif job.validated[id] then job.explicit = { id = id, uri = job.validated[id], first = job.at } end
          end
        elseif not cell.continuation then
          if job.token then
            if allowed(text) then
              if #job.token.chars < Hyperlink.maximum_uri_bytes then
                job.token.chars[#job.token.chars + 1] = text
                if text == "(" then job.token.round = job.token.round + 1 elseif text == ")" then job.token.round = job.token.round - 1 end
                if text == "[" then job.token.square = job.token.square + 1 elseif text == "]" then job.token.square = job.token.square - 1 end
              else job.token.overlong = true end
            elseif not job.token.overlong then job.phase = "trim"
            else job.token = nil end
          else
            local probe = job.probe .. (allowed(text) and text:lower() or " ")
            if #probe > 9 then probe = probe:sub(-9) end
            job.probe = probe
            for prefix in pairs(prefixes) do
              if probe:sub(-#prefix) == prefix and not word(probe:sub(-#prefix - 1, -#prefix - 1)) then
                job.token = { first = job.at - #prefix + 1, chars = {}, round = 0, square = 0 }
                -- Preserve source spelling, including an uppercase scheme.
                local original = job.original or ""
                original = (original .. text):sub(-#prefix)
                for offset = 1, #original do job.token.chars[offset] = original:sub(offset, offset) end
                job.probe = ""
                break
              end
            end
          end
          job.original = ((job.original or "") .. text):sub(-8)
        else job.token, job.probe = nil, "" end
        if not job.validation then job.at = job.at + 1 end
      end
    end
  end
  return self.job == nil
end
function Hints:labels(state)
  if not self:reconcile(state) or self.job then return {} end
  local labels, base = {}, #Hints.alphabet
  local first, last = 1, #self.matches
  if self.paged then first, last = (self.page - 1) * base + 1, math.min(self.page * base, last) end
  for index = first, last do
    local code
    if self.paged or #self.matches <= base then code = Hints.alphabet:sub((index - 1) % base + 1, (index - 1) % base + 1)
    else
      local high, low = math.floor((index - 1) / base) + 1, (index - 1) % base + 1
      code = Hints.alphabet:sub(high, high) .. Hints.alphabet:sub(low, low)
    end
    local match = self.matches[index]
    if not match.hidden and code:sub(1, #self.prefix) == self.prefix then
      labels[#labels + 1] = { code = code, first = match.first, finish = match.finish, index = index, selected = self.selected == index }
    end
  end
  return labels
end
function Hints:append(state, text)
  if not self:reconcile(state) or self.job then return false end
  text = text:lower()
  if not text:match("^[a-z]+$") or #self.prefix + #text > 2 then return false end
  local before = self.prefix
  self.prefix = before .. text
  local labels = self:labels(state)
  if #labels == 0 then self.prefix = before; return false end
  self.selected = nil
  if #labels == 1 and labels[1].code == self.prefix then self.selected = labels[1].index end
  self:changed(); return true
end
function Hints:backspace()
  self.prefix, self.selected = self.prefix:sub(1, -2), nil
  self:changed()
end
function Hints:next_page(direction)
  if not self.paged then return false end
  local pages = math.ceil(#self.matches / #Hints.alphabet)
  self.page, self.prefix, self.selected = (self.page - 1 + direction) % pages + 1, "", nil
  self:changed(); return true
end
function Hints:target(state)
  if not self:reconcile(state) or self.job then return nil, self.status end
  local index = self.selected or (#self.matches == 1 and not self.matches[1].hidden and 1)
  if not index then return nil, "choose-label" end
  local match = self.matches[index]
  return { uri = match.uri }, match.action or self.action
end
function Hints.title(view)
  local action = view.selected_action or view.action
  local verb = action == "copy" and "copies" or action == "regex" and "activates" or "opens"
  local title = view.action == "regex" and "Kiwi Regex Hints " or ("Kiwi URLs [" .. (view.action or "open") .. "] ")
  if view.selected_uri then
    local status = view.status ~= "ready" and ("; " .. (view.truncated and "Partial: " or "") .. view.status:gsub("[-_]", " ")) or ""
    return title .. view.selected_uri .. status .. " — Enter " .. verb .. "; Esc cancels"
  end
  if view.pending then return title .. "scanning; Esc cancels" end
  local noun = view.action == "regex" and (view.count == 1 and " match" or " matches") or " links"
  title = title .. view.count .. noun
  if view.pages > 1 then title = title .. "; page " .. view.page .. "/" .. view.pages .. " (PgUp/PgDn)" end
  if view.status ~= "ready" then title = title .. " — " .. (view.truncated and "Partial: " or "") .. view.status:gsub("-", " ") end
  return title .. " — type label; Enter " .. verb .. "; Esc cancels"
end
function Hints:view(state)
  self:reconcile(state)
  local selected = self.selected and self.matches[self.selected]
  return { active = self.active, status = self.status, pending = self.job ~= nil, action = self.action,
    count = #self.matches, prefix = self.prefix, revision = self.revision, truncated = self.truncated,
    page = self.page, pages = self.paged and math.ceil(#self.matches / #Hints.alphabet) or 1,
    selected_uri = selected and selected.uri, selected_action = selected and selected.action }
end
return Hints
