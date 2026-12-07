require("kiwi.runtime")
local Parser = require("kiwi.terminal.parser")
local State = require("kiwi.terminal.state")
local Stats = require("kiwi.bench.stats")
local Json = require("kiwi.json")

local line = "\27[36mCJK: 漢字\27[0m  combining: é  emoji: 🙂  terminal history resize probe\r\n"

local function measure(count, prepare, operation)
  local samples = {}
  for index = 1, count + 6 do
    local state, parser = prepare()
    collectgarbage("collect")
    local started = os.clock()
    operation(state, parser)
    if index > 6 then samples[#samples + 1] = (os.clock() - started) * 1000 end
  end
  return Stats.summary(samples)
end

local function parser_case(text)
  local payload = text:rep(400)
  return measure(40, function()
    local state = State.new(71, 17, { scrollback_limit = 400 })
    return state, Parser.new(state)
  end, function(_, parser) parser:feed(payload) end)
end

local function prepare_resize()
  local state = State.new(144, 39, { scrollback_limit = 2000 })
  Parser.new(state):feed(line:rep(2100))
  assert(state.scrollback:size() == 2000)
  return state
end

local function resize_case(width)
  return measure(32, prepare_resize, function(state) state:resize(width, 38) end)
end

local function paired_reflow(width, control)
  local samples = { control = {}, candidate = {} }
  for index = 1, 34 do
    local order = index % 2 == 1 and { "control", "candidate" } or { "candidate", "control" }
    for _, label in ipairs(order) do
      local state = prepare_resize()
      if label == "control" then state.reflow_primary = control end
      collectgarbage("collect")
      local started = os.clock()
      state:resize(width, 38)
      local elapsed = (os.clock() - started) * 1000
      assert(state.scrollback:size() == 2000)
      if index > 6 then samples[label][#samples[label] + 1] = elapsed end
    end
  end
  return { control = Stats.summary(samples.control), candidate = Stats.summary(samples.candidate) }
end

if arg[1] then
  local control = assert(loadfile(arg[1]))().reflow_primary
  print(Json.encode({ reflow_fits = paired_reflow(80, control), reflow_wraps = paired_reflow(40, control) }))
  return
end

print(Json.encode({
  parser_styled_unicode = parser_case(line),
  parser_plain_ascii = parser_case("plain ASCII output through the same scrolling terminal grid\r\n"),
  reflow_fits = resize_case(80),
  reflow_wraps = resize_case(40),
}))
