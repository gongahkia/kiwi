# ADR 0053: Ghostty and Shadertoy shaders through wgpu's own GLSL reader

Status: accepted, 2027-01-01.

## Decision

GLSL files go through the GLSL reader already inside wgpu-native (naga). Kiwi puts
Ghostty's declarations in front of the file and rewrites the few things naga rejects
or gets wrong, without moving any line. Each file is first tried in a separate process.

## Why

- Ghostty uses glslang and SPIRV-Cross. Those are two large C++ libraries to build,
  sign and ship, for an optional effect. naga costs nothing extra.
- With the rewrites naga runs 158 of 171 public shaders. Ghostty's own compiler
  rejects 11 of the other 13, and two are over Kiwi's 64 KiB limit.
- The alternative of translating GLSL to WGSL ourselves would be a compiler.

## What had to be handled

- naga sets variables outside functions to zero when their value isn't constant.
  They are now set at the start of `main`.
- Unsized arrays, sampler parameters, code after `return`, `m[1].x`, `inverse` and
  `modf` are rewritten or added.
- wgpu's loop limiter made Metal compile some nested loops wrongly. GLSL modules are
  created without it, but with index checks. An endless loop is then the GPU
  watchdog's job, as in Ghostty.
- Deep nesting overflows naga's stack and nested macros can take forever. Neither can
  be caught inside the process, hence the separate one, with a ten second limit. It gets half the
  usual stack, so what passes there has room to spare in Kiwi.
- Ghostty's shaders expect sRGB numbers with premultiplied alpha. Kiwi reads its sRGB
  texture through a plain view and converts the result back.

## Consequences

- An update of wgpu-native can change what runs: `make test-shaders` covers each
  rewrite.
- The rewrites work on text, not on a syntax tree. What they don't cover is listed in
  the [user guide](../USER_GUIDE.md#glsl).
- `iMouse` stays 0 and `iChannel1` to `iChannel3` are refused.
