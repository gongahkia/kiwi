-- Opt-in, local-only record of what Kiwi could not handle during daily use.
--
-- When enabled (KIWI_DIAGNOSTICS=1 or `diagnostics-report = true`), Kiwi counts
-- the names of escape sequences it ignored and records the first line of a
-- crash, then merges them into one JSON file when it exits. Nothing is sent
-- anywhere. `kiwi --report` prints the file as text a person can choose to
-- share. Terminal contents, commands, titles and clipboard data are never
-- recorded: a sequence name keeps only its family, private marker, numeric
-- parameters and final byte, and OSC/DCS keep only their command number.
local ffi = require("ffi")
local Json = require("kiwi.json")

-- Other modules declare these too; LuaJIT rejects a second declaration.
pcall(ffi.cdef, "int mkdir(const char* path, unsigned int mode);")
pcall(ffi.cdef, "int getpid(void);")

local Report = {
  schema_version = 1,
  maximum_sequences = 128,
  maximum_crashes = 20,
}

local session = { enabled = false, unknown = {}, distinct = 0, crash = nil }

local function numeric(value)
  return type(value) == "number" and value % 1 == 0 and value >= 0 and value < 100000
end

-- A stable, readable name for an escape sequence Kiwi did not understand.
function Report.sequence_name(family, detail)
  family = tostring(family):upper():sub(1, 8)
  if type(detail) == "table" and family == "CSI" then
    local parameters = {}
    for index, value in ipairs(detail.parameters or {}) do
      if index > 4 then parameters[#parameters + 1] = "…"; break end
      parameters[index] = numeric(value) and tostring(value) or "?"
    end
    local function marker(value) return type(value) == "string" and value:gsub("[^%-%%%$!\"#&'()*+,./:;<=>?]", ""):sub(1, 4) or "" end
    local final = type(detail.final) == "string" and detail.final:match("^[@-~]$") or "?"
    return "CSI " .. marker(detail.private) .. table.concat(parameters, detail.colon and ":" or ";")
      .. marker(detail.intermediates) .. final
  elseif type(detail) == "table" and detail.command ~= nil then
    local command = tostring(detail.command)
    return family .. " " .. (command:match("^%d+$") and command:sub(1, 6) or "?")
  elseif type(detail) == "string" and detail:match("^[%w_-]+$") then
    return family .. " " .. detail:sub(1, 24)
  end
  return family
end

function Report.enable() session.enabled = true end
function Report.enabled() return session.enabled end

function Report.from_environment(getenv)
  if (getenv or os.getenv)("KIWI_DIAGNOSTICS") == "1" then Report.enable() end
end

function Report.record_unknown(family, detail)
  if not session.enabled then return end
  local name = Report.sequence_name(family, detail)
  if session.unknown[name] then
    session.unknown[name] = session.unknown[name] + 1
  elseif session.distinct < Report.maximum_sequences then
    session.unknown[name], session.distinct = 1, session.distinct + 1
  end
end

-- Keep the error line only: no traceback locals, and the home folder hidden.
function Report.crash_summary(message, home)
  local line = tostring(message):match("^[^\n]*") or ""
  if home and #home > 1 then line = line:gsub(home:gsub("%p", "%%%0"), "~") end
  return line:sub(1, 300)
end

function Report.record_crash(message, home)
  if not session.enabled then return end
  session.crash = Report.crash_summary(message, home or os.getenv("HOME"))
end

function Report.path(environment, platform)
  environment = environment or os.getenv
  platform = platform or ffi.os
  local home = environment("HOME") or "."
  if platform == "OSX" then return home .. "/Library/Application Support/io.github.gongahkia.kiwi/diagnostics.json" end
  return (environment("XDG_STATE_HOME") or home .. "/.local/state") .. "/kiwi/diagnostics.json"
end

local function empty()
  return { schema_version = Report.schema_version, sessions = 0, crashes = {}, unknown_sequences = {}, versions = {} }
end

function Report.load(path)
  local file = io.open(path, "rb")
  if not file then return empty() end
  local text = file:read(1024 * 1024 + 1)
  file:close()
  local ok, decoded = pcall(Json.decode, text or "")
  if not ok or type(decoded) ~= "table" or decoded.schema_version ~= Report.schema_version then return empty() end
  decoded.crashes = type(decoded.crashes) == "table" and decoded.crashes or {}
  decoded.unknown_sequences = type(decoded.unknown_sequences) == "table" and decoded.unknown_sequences or {}
  decoded.versions = type(decoded.versions) == "table" and decoded.versions or {}
  decoded.sessions = tonumber(decoded.sessions) or 0
  return decoded
end

-- Merge one finished session into the stored totals.
function Report.merge(stored, current)
  stored.sessions = stored.sessions + 1
  stored.platform = current.platform
  stored.versions[current.version] = (tonumber(stored.versions[current.version]) or 0) + 1
  local distinct = 0
  for _ in pairs(stored.unknown_sequences) do distinct = distinct + 1 end
  for name, count in pairs(current.unknown) do
    if stored.unknown_sequences[name] then
      stored.unknown_sequences[name] = stored.unknown_sequences[name] + count
    elseif distinct < Report.maximum_sequences then
      stored.unknown_sequences[name], distinct = count, distinct + 1
    end
  end
  if current.crash then
    if #stored.crashes == Report.maximum_crashes then table.remove(stored.crashes, 1) end
    stored.crashes[#stored.crashes + 1] = { date = current.date, version = current.version, error = current.crash }
  end
  return stored
end

local function make_directories(path)
  local directory = path:match("^(.+)/[^/]+$")
  local current = directory:sub(1, 1) == "/" and "/" or ""
  for component in directory:gmatch("[^/]+") do
    current = (current == "/" or current == "") and current .. component or current .. "/" .. component
    if ffi.C.mkdir(current, 448) ~= 0 and ffi.errno() ~= 17 then return nil end
  end
  return true
end

-- Write the session into the report file. Returns true, or nil and a reason.
function Report.finish(options)
  if not session.enabled then return false end
  options = options or {}
  local path = options.path or Report.path()
  if not make_directories(path) then return nil, "could not create the diagnostics folder" end
  local stored = Report.merge(Report.load(path), {
    platform = options.platform or (ffi.os .. " " .. ffi.arch),
    version = options.version or "unknown",
    date = os.date("!%Y-%m-%d"),
    unknown = session.unknown,
    crash = session.crash,
  })
  local temporary = path .. ".tmp-" .. tostring(ffi.C.getpid())
  local file = io.open(temporary, "wb")
  if not file then return nil, "could not write the diagnostics report" end
  local written = file:write(Json.encode(stored))
  if not file:close() or not written or not os.rename(temporary, path) then
    os.remove(temporary)
    return nil, "could not write the diagnostics report"
  end
  return true
end

-- The text `kiwi --report` prints.
function Report.format(stored, path)
  local lines = { "Kiwi diagnostics report", "" }
  if stored.sessions == 0 then
    lines[#lines + 1] = "No sessions recorded yet. Turn the report on with `diagnostics-report = true`"
    lines[#lines + 1] = "in your Kiwi configuration, or launch Kiwi with KIWI_DIAGNOSTICS=1."
    lines[#lines + 1] = "Nothing is sent anywhere; this report only exists on your computer."
    return table.concat(lines, "\n") .. "\n"
  end
  local versions = {}
  for version, count in pairs(stored.versions) do versions[#versions + 1] = string.format("%s (%d)", version, count) end
  table.sort(versions)
  lines[#lines + 1] = "Platform: " .. tostring(stored.platform)
  lines[#lines + 1] = "Sessions: " .. stored.sessions
  lines[#lines + 1] = "Versions: " .. table.concat(versions, ", ")
  lines[#lines + 1] = ""
  local sequences = {}
  for name, count in pairs(stored.unknown_sequences) do sequences[#sequences + 1] = { name = name, count = count } end
  table.sort(sequences, function(a, b) return a.count > b.count or (a.count == b.count and a.name < b.name) end)
  lines[#lines + 1] = #sequences == 0 and "Unknown escape sequences: none" or "Unknown escape sequences (count):"
  for _, entry in ipairs(sequences) do lines[#lines + 1] = string.format("  %-24s %d", entry.name, entry.count) end
  lines[#lines + 1] = ""
  lines[#lines + 1] = #stored.crashes == 0 and "Crashes: none" or "Crashes:"
  for _, crash in ipairs(stored.crashes) do
    lines[#lines + 1] = string.format("  %s %s: %s", tostring(crash.date), tostring(crash.version), tostring(crash.error))
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "This report holds no terminal contents, commands or window titles."
  lines[#lines + 1] = "It is stored at " .. path .. "; delete that file to start over."
  return table.concat(lines, "\n") .. "\n"
end

-- Tests only: forget the current session.
function Report.reset()
  session = { enabled = false, unknown = {}, distinct = 0, crash = nil }
end

return Report
