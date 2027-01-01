# GLSL shaders, 2027-01-01

On an M3 MacBook Air, everything drawn without a window. The design is in
[ADR 0053](../adr/0053-glsl-shaders.md).

## Compatibility

171 different public Ghostty shaders, fetched for the test only and not in this repository:

- 158 compile and draw.
- 11 fail in glslang, Ghostty's compiler, too: VS Code's `#iChannel0` lines, undefined
  functions, `iChannel1`, or stray text.
- 2 are larger than 64 KiB.

The 158 were also drawn through glslang and SPIRV-Cross, Ghostty's route, with the same
input. In 152 every channel is within 1 of 255, in one within 6. Two snow effects differ
in up to 0.2% of pixels (a noise function sensitive to rounding). Three copies of one file
differ because it reads `fragColor` before setting it, which GLSL leaves undefined.
Ghostty itself was not run.

## Cost

GPU time per frame of the 158 at 640x400: median 0.2 ms, 90% under 1.0 ms, the slowest
20 ms. Costs of the examples are in the [user guide](../USER_GUIDE.md#examples). Aurora,
bloom and CRT in a row take 21 ms at 3456x2160, which is too slow for 60 Hz.

## Checked

- `make test-shaders`: 50 checks.
- Files that crash or stall the compiler only give an error, also in the packaged app.
- All examples were drawn and looked at, `paper.wgsl` on a light theme.

## Not checked

- Anything on the screen: animation and focus changes. `make shaders-check` passed without
  showing windows, live reload of a list included ([reliability note](2027-01-02-reliability.md)).
- An endless loop on the GPU. It was not tried, since it could freeze the display.
- Intel Macs.
- In transparent windows, GLSL reading the previous frame is slightly off where pixels are
  half transparent. Very slow fades can stop early, since frames are stored with 8 bits.
- The Settings window changes only the last of several `custom-shader` lines.
