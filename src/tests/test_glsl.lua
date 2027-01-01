local Assert = require("tests.assert")
local Glsl = require("kiwi.renderer.glsl")
local main = "void mainImage(out vec4 c, in vec2 p) { c = vec4(0.0); }"
local function body(source) return Glsl.translate(source).body end
local function lines(text) return select(2, text:gsub("\n", "")) end

return {
  the_file_name_or_mainimage_decides_the_language = function()
    Assert.equal(Glsl.is_glsl("fn kiwi_effect() {}", "a.glsl"), true)
    Assert.equal(Glsl.is_glsl(main, "a.wgsl"), false)
    Assert.equal(Glsl.is_glsl(main, "a.txt"), true)
    Assert.equal(Glsl.is_glsl("fn kiwi_effect() {}", nil), false)
  end,
  comments_become_spaces_and_lines_stay = function()
    local text = "a // x\n/* b\nc */ d /* open\n"
    local clean = Glsl.strip_comments(text)
    Assert.equal(#clean, #text); Assert.equal(lines(clean), lines(text))
    Assert.truthy(clean:find("^a     \n    \n     d"))
  end,
  rewrites_keep_every_line_where_it_was = function()
    local source = "#version 300 es\nconst vec3 P[] = vec3[](vec3(1), // one\n vec3(2));\nvec4 T = vec4(iTime,\n 1, 1, 1), U;\nvec4 f(sampler2D t) {\n return texture2D(t, vec2(0)); }\n"
      .. "void mainImage(out vec4 c, in vec2 p) {\n c = f(iChannel0);\n return;\n c = P[0].xyzz; }\n"
    local clean = body(source)
    Assert.equal(lines(clean), lines(source))
    Assert.truthy(not clean:find("version", 1, true))
    Assert.truthy(clean:find("P[2]", 1, true))
    Assert.truthy(clean:find("vec4 T, U; void kiwi_start_1() { T = vec4(iTime,", 1, true))
    Assert.truthy(clean:find("texture2D t)", 1, true))
    Assert.truthy(clean:find("texture(sampler2D(t, kiwi_sampler)", 1, true))
    Assert.truthy(clean:find("f(kiwi_channel0)", 1, true))
    Assert.truthy(clean:find("{ if (true) return; }", 1, true))
  end,
  variables_outside_functions_are_set_under_their_own_conditions = function()
    local code = Glsl.translate("#ifdef A\nfloat x = iTime;\n#else\nhighp float x = 2.0 * iTime;\n#endif\nfloat plain = 3.0;\nconst float k = 1.0;\n" .. main).code
    Assert.truthy(code:find("#ifdef A\n#else\nkiwi_start_2();\n#endif", 1, true))
    Assert.truthy(code:find("float plain = 3.0;", 1, true))
    Assert.truthy(code:find("const float k = 1.0;", 1, true))
  end,
  unusable_files_say_why = function()
    local function problem(source) local ok, message = pcall(Glsl.translate, source); Assert.equal(ok, false); return message end
    Assert.truthy(problem("void main() {}"):find("needs void mainImage", 1, true))
    Assert.truthy(problem("// mainImage\n"):find("needs void mainImage", 1, true))
    Assert.truthy(problem("\n\nvoid mainImage(out vec4 c, in vec2 p) { c = texture(iChannel2, p); }"):find("line 3: iChannel2", 1, true))
  end,
  compiler_errors_use_the_files_own_lines = function()
    local unit = Glsl.translate("\n\nvoid mainImage(out vec4 c, in vec2 p) { c = nope; }")
    local at = unit.code:find("nope", 1, true) - 1
    local message = 'wgpu error 2: Validation Error\n  In x\n    Error { kind: UnknownVariable("nope"), meta: Span { start: ' .. at .. ", end: " .. at + 4 .. " } }"
    Assert.equal(Glsl.explain(message, unit), "line 3: unknown name nope")
    local past = ('Error { kind: InvalidToken(RightBrace, [Token(Semicolon)]), meta: Span { start: %d, end: 9 } }'):format(#unit.code)
    Assert.equal(Glsl.explain(past, unit), "line 3: unexpected right brace, expected semicolon")
    local wgsl = Glsl.shift_wgsl_lines("error: expected x\n   ┌─ wgsl:40:3\n   │\n40 │ let\n", 30)
    Assert.equal(Glsl.explain_wgsl(wgsl), "line 10: expected x")
  end,
  missing_functions_are_added_only_when_needed = function()
    Assert.truthy(Glsl.translate("mat2 f(mat2 m) { return inverse(m); }" .. main).code:find("kiwi_inverse", 1, true))
    Assert.truthy(not Glsl.translate("float inverse(float x) { return -x; } float g() { return inverse(1.0); }" .. main).code:find("kiwi_inverse", 1, true))
  end,
}
