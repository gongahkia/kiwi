-- Runs Shadertoy and Ghostty style GLSL: wraps a mainImage() shader for wgpu's own GLSL reader,
-- rewrites the few forms it rejects, and turns its errors into the author's own line numbers.
-- Rewrites never add or remove a newline, so lines always match the file.
local Glsl = {}

-- Same order and std140 offsets as KiwiShaderGlobals in postprocess.lua.
Glsl.prefix = [[
#version 450
layout(set = 0, binding = 0) uniform texture2D kiwi_channel0;
layout(set = 0, binding = 1) uniform sampler kiwi_sampler;
layout(set = 0, binding = 2, std140) uniform KiwiShaderGlobals {
  vec3 iResolution; float iTime;
  float iTimeDelta; float iFrameRate; int iFrame; float iSampleRate;
  vec4 iMouse;
  vec4 iDate;
  vec4 iCurrentCursor;
  vec4 iPreviousCursor;
  vec4 iCurrentCursorColor;
  vec4 iPreviousCursorColor;
  int iCurrentCursorStyle; int iPreviousCursorStyle; int iCursorVisible; float iTimeCursorChange;
  float iTimeFocus; int iFocus; int kiwi_output; int kiwi_padding;
  vec3 iChannelResolution[4];
  vec3 iBackgroundColor;
  vec3 iForegroundColor;
  vec3 iCursorColor;
  vec3 iCursorText;
  vec3 iSelectionForegroundColor;
  vec3 iSelectionBackgroundColor;
  vec3 iPalette[256];
};
const float iChannelTime[4] = float[4](0.0, 0.0, 0.0, 0.0);
#define CURSORSTYLE_BLOCK 0
#define CURSORSTYLE_BLOCK_HOLLOW 1
#define CURSORSTYLE_BAR 2
#define CURSORSTYLE_UNDERLINE 3
#define CURSORSTYLE_LOCK 4
#define iChannel0 sampler2D(kiwi_channel0, kiwi_sampler)
layout(location = 0) out vec4 kiwi_result;
float kiwi_linear_channel(float value) { return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4); }
vec4 kiwi_present(vec4 color) {
  int alpha = kiwi_output & 3; // 0 opaque, 1 premultiplied, 2 straight
  color = clamp(color, vec4(0.0), vec4(1.0));
  if (alpha == 0) { color.a = 1.0; }
  float divisor = color.a > 0.0 ? color.a : 1.0;
  vec3 straight = min(color.rgb / divisor, vec3(1.0));
  if ((kiwi_output & 4) == 0) { straight = vec3(kiwi_linear_channel(straight.r), kiwi_linear_channel(straight.g), kiwi_linear_channel(straight.b)); }
  return vec4(alpha == 2 ? straight : straight * divisor, color.a);
}
]]
local feedback_prefix = [[
layout(set = 0, binding = 3) uniform texture2D kiwi_history;
#define kiwiPreviousFrame sampler2D(kiwi_history, kiwi_sampler)
]]
-- Built-in functions wgpu's reader or Metal lacks, added when a shader calls one it doesn't define itself.
local additions = {
  modf = "TYPE modf(TYPE value, out TYPE whole) { whole = trunc(value); return value - whole; }\n",
  inverse = [[
mat2 kiwi_inverse(mat2 m) { return mat2(m[1][1], -m[0][1], -m[1][0], m[0][0]) / determinant(m); }
mat3 kiwi_inverse(mat3 m) {
  vec3 a = cross(m[1], m[2]), b = cross(m[2], m[0]), c = cross(m[0], m[1]);
  return transpose(mat3(a, b, c)) / dot(m[0], a);
}
mat4 kiwi_inverse(mat4 m) {
  mat4 result = mat4(0.0);
  for (int column = 0; column < 4; column++) {
    for (int row = 0; row < 4; row++) {
      mat3 minor = mat3(0.0);
      for (int i = 0; i < 9; i++) {
        int from_column = i / 3, from_row = i % 3;
        minor[from_column][from_row] = m[from_column + (from_column >= row ? 1 : 0)][from_row + (from_row >= column ? 1 : 0)];
      }
      result[column][row] = determinant(minor) * ((row + column) % 2 == 0 ? 1.0 : -1.0);
    }
  }
  return result / determinant(m);
}
#define inverse kiwi_inverse
]] }
additions.modf = additions.modf:gsub("TYPE", "float") .. additions.modf:gsub("TYPE", "vec2") .. additions.modf:gsub("TYPE", "vec3") .. additions.modf:gsub("TYPE", "vec4")
local suffix = "\n  vec4 kiwi_color = vec4(0.0); mainImage(kiwi_color, gl_FragCoord.xy); kiwi_result = kiwi_present(kiwi_color); }\n"

local sampling = { texture = true, textureLod = true, textureGrad = true, textureOffset = true, textureLodOffset = true,
  textureGradOffset = true, textureProj = true, textureProjLod = true, texelFetch = true, texelFetchOffset = true, textureSize = true, textureQueryLevels = true }

-- The .wgsl and .glsl names decide; other files are GLSL when they define mainImage.
function Glsl.is_glsl(source, path)
  local extension = path and path:lower():match("%.([^./]+)$")
  if extension == "glsl" then return true elseif extension == "wgsl" then return false end
  return source:find("%f[%w_]void%s+mainImage%s*%(") ~= nil
end

local function blank(text) return (text:gsub("[^\n]", " ")) end

-- Comments become spaces, so later steps and error offsets never meet one.
function Glsl.strip_comments(source)
  local output, position = {}, 1
  while true do
    local start = source:find("/[/*]", position)
    if not start then output[#output + 1] = source:sub(position); break end
    output[#output + 1] = source:sub(position, start - 1)
    local finish
    if source:byte(start + 1) == 47 then finish = (source:find("\n", start, true) or #source + 1) - 1
    else finish = select(2, source:find("*/", start + 2, true)) or #source end
    output[#output + 1] = blank(source:sub(start, finish))
    position = finish + 1
  end
  return table.concat(output)
end

-- const vec3 a[] = vec3[](x, y) and vec3[] a = ...: wgpu's reader wants the count written out.
local function size_arrays(source)
  local function count(text, open)
    local depth, commas, blank_body = 0, 0, true
    for index = open, #text do
      local byte = text:byte(index)
      if byte == 40 or byte == 91 or byte == 123 then depth = depth + 1
      elseif byte == 41 or byte == 93 or byte == 125 then
        depth = depth - 1
        if depth == 0 then return not blank_body and commas + 1 or nil end
      elseif byte == 44 and depth == 1 then commas = commas + 1
      elseif byte > 32 then blank_body = false end
    end
  end
  local output, position = {}, 1
  while true do
    local first, last, head, name, middle = source:find("([%a_][%w_]*%s+)([%a_][%w_]*%s*)%[%s*%](%s*=%s*[%a_][%w_]*%s*%[%s*%w*%s*%]%s*)%(", position)
    local typed, typed_last, type_name, variable, typed_middle = source:find("([%a_][%w_]*%s*)%[%s*%](%s*[%a_][%w_]*%s*)(=%s*[%a_][%w_]*%s*%[%s*%w*%s*%]%s*)%(", position)
    if typed and (not first or typed < first) then first, last, head, name, middle = typed, typed_last, type_name, variable, typed_middle end
    if not first then output[#output + 1] = source:sub(position); return table.concat(output) end
    local size = count(source, last)
    output[#output + 1] = source:sub(position, first - 1)
    output[#output + 1] = size and head .. name .. "[" .. size .. "]" .. middle .. "(" or source:sub(first, last)
    position = last + 1
  end
end

-- Code after a plain return, as left behind while trying things out, is an error to wgpu unless the return looks conditional.
local function soften_returns(source)
  return (source:gsub("%f[%w_](return%s*;)(%s*)()", function(statement, space, after)
    if source:sub(after, after) ~= "}" then return "{ if (true) " .. statement .. " }" .. space end
  end))
end

-- m[1].x = 2.0: only m[1][0] can be written to.
local function index_matrices(source)
  local matrices = {}
  for name in source:gmatch("%f[%w_]mat[234][%dx]*%s+([%a_][%w_]*)") do matrices[name] = true end
  if not next(matrices) then return source end
  return (source:gsub("%f[%w_]([%a_][%w_]*)(%b[])%.([xyzwrgba])%f[^%w_]", function(name, index, part)
    if matrices[name] then return name .. index .. "[" .. ((("xyzw"):find(part, 1, true) or ("rgba"):find(part, 1, true)) - 1) .. "]" end
  end))
end

-- void blur(sampler2D image, ...): a sampler can't be passed on, so pass the picture and add the sampler where it is read.
local function pass_textures(source)
  local parameters = {}
  source = source:gsub("%f[%w_]sampler2D(%s+)([%a_][%w_]*)(%s*)%f[,)]", function(space, name, tail)
    parameters[name] = true
    return "texture2D" .. space .. name .. tail
  end)
  if not next(parameters) then return source end
  source = source:gsub("%f[%w_]([%a_][%w_]*)(%s*%(%s*)([%a_][%w_]*)%f[^%w_]", function(call, open, name)
    if sampling[call] and parameters[name] then return call .. open .. "sampler2D(" .. name .. ", kiwi_sampler)" end
  end)
  for name, picture in pairs({ iChannel0 = "kiwi_channel0", kiwiPreviousFrame = "kiwi_history" }) do
    source = source:gsub("()%f[%w_]" .. name .. "%f[^%w_]", function(at)
      local before, after = source:sub(1, at - 1), source:match("^%s*(.)", at + #name)
      local call = before:match("([%a_][%w_]*)%s*%(%s*$")
      if (after == "," or after == ")") and (call and not sampling[call] or before:find(",%s*$")) then return picture end
    end)
  end
  return source
end

local precisions = { highp = true, mediump = true, lowp = true, precise = true }
-- Only numbers and type names, which wgpu's reader does keep.
local function constant(text)
  for word in text:gsub("%f[%w_.]%.?%d[%w_.]*", " "):gmatch("[%a_][%w_]*") do
    if not word:find("^[iub]?vec[234]$") and not word:find("^mat[234]x?[234]?$") and not word:find("^u?int$") and word ~= "float" and word ~= "bool"
      and word ~= "true" and word ~= "false" then return false end
  end
  return true
end

-- vec4 trail = iCurrentCursorColor; outside a function: wgpu's reader silently leaves such a variable zero, so set it at the
-- start of each pixel. Returns the source and the calls that do so, inside copies of the #if lines each one sat in.
local function start_globals(source)
  local output, calls, conditions = {}, {}, {}
  local position, depth, start, count = 1, 0, 1, 0
  local function finish(last) -- one statement, from start through last
    local text = source:sub(start, last)
    start = last + 1
    local head, body = text:match("^([^=(){}]-[%w_%]]%s*)(=.*);$")
    local words = head and head:match("^%s*(.-)%s*$")
    if not head or body:sub(2, 2) == "=" or words:find("%f[%w_]const%f[^%w_]") or words:find("%f[%w_]uniform%f[^%w_]")
      or not words:find("^[%a_][%w_]*[%s%]]") then output[#output + 1] = text; return end
    local kind, names = head:match("^%s*"), nil
    while true do
      local word = head:sub(#kind + 1):match("^[%a_][%w_]*%s+")
      if not precisions[word and word:match("%S+")] then break end
      kind = kind .. word
    end
    local rest_of_head = head:sub(#kind + 1)
    local type_name = rest_of_head:match("^[%a_][%w_]*%s*%[[^%]]*%]%s*%f[%a_]") or rest_of_head:match("^[%a_][%w_]*%s+%f[%a_]")
    if not type_name or constant(body) then output[#output + 1] = text; return end
    kind, names = kind .. type_name, rest_of_head:sub(#type_name + 1)
    -- split "a = 1.0, b, c = f(x, y)" at its own commas
    local parts, nested, from, rest = {}, 0, 1, names .. body
    for index = 1, #rest do
      local byte = rest:byte(index)
      if byte == 40 or byte == 91 or byte == 123 then nested = nested + 1 elseif byte == 41 or byte == 93 or byte == 125 then nested = nested - 1
      elseif byte == 44 and nested == 0 then parts[#parts + 1] = rest:sub(from, index - 1); from = index + 1 end
    end
    parts[#parts + 1] = rest:sub(from)
    local declared, set = {}, {}
    for index, part in ipairs(parts) do
      local name, value = part:match("^([^=]-)%s*(=.*)$")
      declared[index] = (name or part):gsub("%s+$", "")
      if value then set[#set + 1] = declared[index]:match("[%a_][%w_]*") .. " " .. value .. ";" end
    end
    count = count + 1
    output[#output + 1] = kind .. table.concat(declared, ",") .. "; void kiwi_start_" .. count .. "() { " .. table.concat(set, " ") .. " }"
    local lines, ends = {}, {}
    for _, chain in ipairs(conditions) do lines[#lines + 1] = table.concat(chain, "\n"); ends[#ends + 1] = "#endif" end
    lines[#lines + 1] = "kiwi_start_" .. count .. "();"
    calls[#calls + 1] = table.concat(lines, "\n") .. (#ends > 0 and "\n" .. table.concat(ends, "\n") or "")
  end
  while position <= #source do
    local at = source:find("[#{}();]", position)
    if not at then break end
    local byte = source:byte(at)
    if byte == 35 then -- a directive, with any continued lines
      local last = at
      repeat last = source:find("\n", last + 1, true) or #source + 1 until last > #source or not source:sub(1, last - 1):find("\\\r?$")
      local line = source:sub(at, last - 1)
      local word = line:match("^#%s*(%a+)")
      if word == "if" or word == "ifdef" or word == "ifndef" then conditions[#conditions + 1] = { line }
      elseif (word == "elif" or word == "else") and #conditions > 0 then table.insert(conditions[#conditions], line)
      elseif word == "endif" then conditions[#conditions] = nil end
      if depth == 0 and not source:sub(start, at - 1):find("%S") then output[#output + 1] = source:sub(start, last - 1); start = last end
      position = last
    else
      if byte == 123 or byte == 40 then depth = depth + 1
      elseif byte == 125 or byte == 41 then depth = math.max(0, depth - 1)
      elseif depth == 0 then finish(at) end
      if byte == 125 and depth == 0 and source:match("^%s*([^%s;])", at + 1) then
        local following = source:match("^%s*([^%s])", at + 1)
        if following ~= "," and following ~= ")" and not source:sub(start, at):find("^%s*[%w_%s]*struct") then output[#output + 1] = source:sub(start, at); start = at + 1 end
      end
      position = at + 1
    end
  end
  output[#output + 1] = source:sub(start)
  return table.concat(output), table.concat(calls, "\n")
end

-- Returns { code, prefix (bytes before the file), uses }; raises a message for a file that can't be a mainImage shader.
function Glsl.translate(source)
  local clean = Glsl.strip_comments(source)
  local body = clean:gsub("%f[%w_]mainImage%f[^%w_]", "", 1)
  if body == clean then error("needs void mainImage(out vec4 fragColor, in vec2 fragCoord)", 0) end
  for number in clean:gmatch("%f[%w_]iChannel([1-3])%f[^%w_]") do
    error("line " .. Glsl.line(clean, clean:find("iChannel" .. number, 1, true)) .. ": iChannel" .. number
      .. " is not available; only iChannel0, the terminal, is", 0)
  end
  clean = clean:gsub("^(%s*)(#[ \t]*version[^\n]*)", function(space, line) return space .. blank(line) end)
  clean = clean:gsub("%f[%w_]texture2D%f[^%w_]", "texture"):gsub("%f[%w_]texture2DLod%f[^%w_]", "textureLod")
  clean = soften_returns(index_matrices((clean:gsub("%f[%w_]const(%s+)in(%s)", "%1in%2"))))
  local starts
  clean, starts = start_globals(pass_textures(size_arrays(clean)))
  local function uses(name) return clean:find("%f[%w_]" .. name .. "%f[^%w_]") ~= nil end
  local feedback = uses("kiwiPreviousFrame")
  local prefix = Glsl.prefix .. (feedback and feedback_prefix or "")
  for _, name in ipairs({ "inverse", "modf" }) do
    local defined = false
    for before in clean:gmatch("([%w_]+)%s+" .. name .. "%s*%(") do defined = defined or before ~= "return" end
    if uses(name) and not defined then prefix = prefix .. additions[name] end
  end
  return { code = prefix .. clean .. "\nvoid main() {\n" .. starts .. suffix, prefix = #prefix, body = clean,
    uses = { feedback = feedback, palette = uses("iPalette"), date = uses("iDate"), focus = uses("iFocus") or uses("iTimeFocus") } }
end

function Glsl.line(source, offset)
  return select(2, source:sub(1, math.max(0, offset - 1)):gsub("\n", "")) + 1
end

local function describe(kind)
  local name, detail = kind:match("^(%a+)%((.*)%)$")
  local quoted = detail and detail:match('^"(.*)"$')
  if name == "SemanticError" and quoted then return (quoted:gsub("^%u%l", string.lower)) end
  if name == "UnknownVariable" and quoted then return "unknown name " .. quoted end
  if name == "UnknownType" and quoted then return "unknown type " .. quoted end
  if name == "NotImplemented" and quoted then return "not supported: " .. quoted end
  if name == "InvalidToken" and detail then
    local found, expected = detail:match("^(.-), %[(.*)%]$")
    local function word(token) return (token:gsub("Token%((.-)%)", "%1"):gsub('Identifier%("(.-)"%)', "%1"):gsub("(%l)(%u)", "%1 %2"):lower()) end
    if found then
      local original = found:match('Identifier%("(.-)"%)')
      return "unexpected " .. (original or word(found)) .. ", expected " .. word(expected)
    end
  end
  if name == "PreprocessorError" and detail then return "preprocessor: " .. detail:gsub("(%l)(%u)", "%1 %2"):lower() end
  return (kind:gsub("(%l)(%u)", "%1 %2"):lower())
end

-- The reader's first error in the file's own lines, such as "line 12: unknown name nope".
function Glsl.explain(message, unit)
  local lines = select(2, unit.body:gsub("\n", "")) + 1
  for kind, start in message:gmatch("Error { kind: (.-), meta: Span { start: (%d+), end: %d+ } }") do
    start = tonumber(start)
    if start > 0 then
      return ("line %d: %s"):format(math.min(lines, Glsl.line(unit.body, start - unit.prefix + 1)), describe(kind))
    end
  end
  if message:find("non-const reference cannot bind to vector element", 1, true) then
    return "passes one part of a vector, such as p.x, to an inout or out parameter; copy it to a variable first"
  end
  local text = message:gsub("^.-Shader validation error: ", ""):gsub("^wgpu error %d+: ", ""):match("^%s*([^\n]+)") or "could not be compiled"
  local reason = message:match("\n%s*= ([^\n]+)")
  local inside = text:match("^Function %[%d+%] '([%w_]+)' is invalid") -- these errors come without a place in the file
  local at = inside and unit.body:find("%f[%w_]" .. inside .. "%s*%b()%s*{")
  if at then text = ("line %d: something in %s() is invalid"):format(Glsl.line(unit.body, at), inside) end
  return reason and text .. ": " .. reason or text
end

-- The same for a WGSL message that shift_wgsl_lines has been through.
function Glsl.explain_wgsl(message)
  local problem, line = message:match("error: ([^\n]+)\n%s*┌─ [^\n:]*:(%d+):")
  if problem then return (line ~= "0" and "line " .. line .. ": " or "") .. problem end -- 0: where Kiwi calls kiwi_effect
  return Glsl.explain(message, { body = "", prefix = 0 })
end

-- WGSL errors already carry lines, counted from the start of Kiwi's own text.
function Glsl.shift_wgsl_lines(message, added)
  local function shift(number) return tostring(math.max(0, tonumber(number) - added)) end
  return (message:gsub("(┌─ [^\n:]*:)(%d+)(:)", function(a, n, b) return a .. shift(n) .. b end)
    :gsub("(\n%s*)(%d+)( │)", function(a, n, b) return a .. shift(n) .. b end))
end

return Glsl
