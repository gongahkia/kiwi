-- kiwi shader-check: says whether shaders run, where they fail, what they cost and, if asked, draws them over a sample terminal.
local Cli = {}
Cli.help = [[
usage: kiwi shader-check [OPTIONS] FILE...

Checks .glsl (Shadertoy and Ghostty style) and .wgsl files without opening a
window, one after another. Exits with 1 if any of them fails.

  --chain            run all the files in a row as one effect
  --picture FILE     write a PNG of a sample terminal drawn through the effect
                     (needs one file, or --chain)
  --size WIDTHxHEIGHT  picture size in pixels (default 1280x800)
  --time SECONDS     how long the effect has run in the picture (default 1)
  --opacity NUMBER   background opacity of the sample, 0 to 1 (default 1)
]]

local sample = table.concat({
  "\27[38;5;39m~/projects/kiwi\27[0m \27[38;5;141mmain\27[0m", "\27[32m❯\27[0m ls -la",
  "drwxr-xr-x  12 kiwi  staff    384 Jan  1 09:41 \27[1;34msrc\27[0m", "drwxr-xr-x   8 kiwi  staff    256 Jan  1 09:41 \27[1;34mexamples\27[0m",
  "-rwxr-xr-x   1 kiwi  staff   4096 Jan  1 09:38 \27[1;32mbuild\27[0m", "-rw-r--r--   1 kiwi  staff   1834 Dec 31 23:59 Makefile", "",
  "\27[32m❯\27[0m make test", "\27[32mPASS\27[0m  renderer draws every pane", "\27[32mPASS\27[0m  漢字 and ✓ keep their width",
  "\27[31mFAIL\27[0m  \27[4mthe moon is made of cheese\27[0m", "\27[33mwarning:\27[0m 1 test was too optimistic", "",
  "\27[41m  \27[42m  \27[43m  \27[44m  \27[45m  \27[46m  \27[47m  \27[0m \27[7m inverse \27[0m \27[1mbold\27[0m \27[2mdim\27[0m", "", "\27[32m❯\27[0m " }, "\r\n")

local function parse(arguments)
  local options = { files = {}, width = 1280, height = 800, time = 1, opacity = 1 }
  local index = 2
  local function value() index = index + 1; return (assert(arguments[index], arguments[index - 1] .. " needs a value")) end
  while arguments[index] do
    local word = arguments[index]
    if word == "--chain" then options.chain = true
    elseif word == "--picture" then options.picture = value()
    elseif word == "--size" then
      local width, height = value():match("^(%d+)x(%d+)$")
      options.width, options.height = tonumber(width), tonumber(height)
      assert(width and options.width >= 64 and options.height >= 64 and options.width <= 8192 and options.height <= 8192, "--size needs WIDTHxHEIGHT from 64x64 to 8192x8192")
    elseif word == "--time" then options.time = tonumber(value()); assert(options.time and options.time >= 0 and options.time <= 1e5, "--time needs seconds")
    elseif word == "--opacity" then options.opacity = tonumber(value()); assert(options.opacity and options.opacity >= 0 and options.opacity <= 1, "--opacity needs a number from 0 to 1")
    elseif word:sub(1, 2) == "--" then error("unknown option " .. word, 0)
    else options.files[#options.files + 1] = word end
    index = index + 1
  end
  assert(#options.files > 0, "needs a shader file")
  assert(not options.picture or #options.files == 1 or options.chain, "--picture needs one file, or --chain")
  return options
end

local function read(path)
  local limit = require("kiwi.config").maximum_shader_bytes
  local file = assert(io.open(path, "rb"))
  local source = file:read(limit + 1) or ""
  file:close()
  if #source == 0 or #source > limit or source:find("%z") then error(path .. " must contain 1 through " .. limit .. " bytes of text", 0) end
  return { path = path, source = source }
end

-- A terminal with text, drawn by Kiwi's own renderer. Returns draw(shaders, time) -> pixels, milliseconds.
function Cli.scene(options)
  local Runner, Terminal = require("kiwi.renderer.shader_runner"), require("kiwi.session.terminal")
  local clock = require("kiwi.bench.process_metrics").monotonic_seconds
  local context = Runner.Headless.new(options.width, options.height)
  local font = require("kiwi.font.system").new({ pixel_height = options.pixel_height or 28 })
  local columns, rows = math.floor(options.width / font.cell_width), math.floor(options.height / font.cell_height)
  local terminal = Terminal.new({ columns = columns, rows = rows })
  terminal:write("\27[2 q" .. sample)
  local state = Terminal.state(terminal)
  local renderer = require("kiwi.renderer.renderer").new(context, font, state, { background_opacity = options.opacity or 1, scrollbar_policy = "never" })
  local compositor = require("kiwi.renderer.compositor").new(context)
  local scene = { context = context, terminal = terminal }
  -- The cursor comes from here, and the line goes away, just before the picture: some effects are about change.
  function scene.before() terminal:write("\27[19;1Hthis line has just been cleared\27[9;46H") end
  function scene.after() terminal:write("\27[19;1H\27[2K\27[16;3H") end
  local entries = { { renderer = renderer, model = state, viewport = { x = 0, y = 0, width = columns * font.cell_width, height = rows * font.cell_height } } }
  function scene.draw(time)
    context.clock = time
    compositor:update_models(entries)
    local ok, reason = compositor:render(entries, time)
    assert(ok, reason)
    return context:read(Runner.timeout)
  end
  function scene.use(shaders)
    if context.effect then context.effect:destroy(); context.effect = nil end
    if shaders then context.effect = require("kiwi.renderer.postprocess").new(context, shaders, { translucent = (options.opacity or 1) < 1 }) end
  end
  -- The effect's own time on the GPU, from many passes at once so that waiting and copying hardly count.
  function scene.cost(time)
    local api, effect, passes = context.native.lib, context.effect, 40
    local function run(count)
      local encoder = api.wgpuDeviceCreateCommandEncoder(context.device, nil)
      for _ = 1, count do effect:encode(encoder, context.surface_view, time) end
      local started = clock()
      context:present_presentation_frame({ encoder = encoder })
      assert(context:read(30))
      return clock() - started
    end
    run(2)
    local few, many = math.huge, math.huge
    for _ = 1, 3 do few = math.min(few, run(2)); many = math.min(many, run(2 + passes)) end
    return (many - few) / passes * 1000
  end
  return scene
end

local function main(arguments)
  if #arguments < 2 or arguments[2] == "--help" then io.write(Cli.help); return #arguments < 2 and 2 or 0 end
  local options = parse(arguments)
  local Runner = require("kiwi.renderer.shader_runner")
  local sets, failed, scene = {}, false, nil
  for _, path in ipairs(options.files) do
    local ok, shader = pcall(read, path)
    if not ok then io.write("FAIL  ", tostring(shader), "\n"); failed = true
    elseif options.chain then sets[1] = sets[1] or {}; sets[1][#sets[1] + 1] = shader
    else sets[#sets + 1] = { shader } end
  end
  for _, shaders in ipairs(sets) do
    local names = {}
    for index, shader in ipairs(shaders) do names[index] = shader.path end
    local label = table.concat(names, " + ")
    local ok, reason = pcall(function()
      Runner.verify(shaders, options.opacity < 1)
      scene = scene or Cli.scene(options)
      scene.use(shaders)
      scene.before()
      for frame = math.min(30, math.floor(options.time * 30)), 1, -1 do
        if frame == 2 then scene.after() end
        assert(scene.draw(options.time - frame / 30))
      end
      scene.after()
      local pixels = assert(scene.draw(options.time))
      if options.picture then assert(require("kiwi.ffi.png").write_bgra(options.picture, pixels, options.width, options.height)) end
      return scene.cost(options.time)
    end)
    if ok then io.write(("OK    %s  %.2f ms per frame at %dx%d\n"):format(label, reason, options.width, options.height))
    else io.write("FAIL  ", label, ": ", tostring(reason), "\n"); failed = true end
  end
  return failed and 1 or 0
end

function Cli.main(arguments)
  local ok, result = pcall(main, arguments)
  if ok then return result end
  io.stderr:write("Kiwi shader-check: ", (tostring(result):gsub("^[^\n]-%.lua:%d+: ", "")), "\n")
  return 2
end

return Cli
