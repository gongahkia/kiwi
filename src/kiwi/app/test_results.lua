local TestResults = {}

local passed = { ok = true, PASS = true, PASSED = true, passed = true }
local failed = { FAIL = true, FAILED = true, ERROR = true, failed = true, ["not ok"] = true }

-- Only formats that print a full test name with an explicit result. Each returns name, result.
local formats = {
  function(line) local result, name = line:match("^%s*%-%-%- (%u+): (%S+) %("); return name, result end, -- go test -v
  function(line) return line:match("^test (.+) %.%.%. (%a+)$") end, -- cargo test
  function(line) return line:match("^(%S+::.+) (%u+)%s+%[%s*%d+%%%]$") end, -- pytest -v
  function(line) local result, name = line:match("^%[gw%d+%] %[%s*%d+%%%] (%u+) (%S+::.+)$"); return name, result end, -- pytest -n -v
  function(line) return line:match("^([%w_]+ %([%w_.]+%)) %.%.%. (%a+)$") end, -- unittest -v
  function(line) return line:match("^Test Case '(.+)' (%l+) %(") end, -- XCTest
  function(line) -- TAP
    local result, name = line:match("^(ok) %d+ %- (.+)$")
    if not result then result, name = line:match("^(not ok) %d+ %- (.+)$") end
    if not name or name:lower():find("# *skip") or name:lower():find("# *todo") then return end
    return name:match("^(.-)%s+#") or name, result
  end,
  function(line) local result, name = line:match("^(%u+) (%S+)$"); return name, result end, -- Jest files, and Kiwi's own suites
}

-- Returns name -> "passed", "failed", or "mixed" when one name got both, and the names in order.
function TestResults.read(lines)
  local results, names = {}, {}
  for _, line in ipairs(lines) do
    for _, format in ipairs(formats) do
      local name, word = format(line)
      local result = name and (passed[word] and "passed" or failed[word] and "failed")
      if result then
        if not results[name] then results[name], names[#names + 1] = result, name
        elseif results[name] ~= result then results[name] = "mixed" end
        break
      end
    end
  end
  return results, names
end

-- Tests with a clear result in both runs that changed. Anything seen in only one run is left out.
function TestResults.changes(old, new)
  local before, failing, passing = TestResults.read(old), {}, {}
  local after, names = TestResults.read(new)
  for _, name in ipairs(names) do
    if before[name] == "passed" and after[name] == "failed" then failing[#failing + 1] = name
    elseif before[name] == "failed" and after[name] == "passed" then passing[#passing + 1] = name end
  end
  return failing, passing
end

return TestResults
