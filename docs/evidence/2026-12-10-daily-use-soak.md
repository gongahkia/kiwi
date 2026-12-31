# Daily-use soak and opt-in diagnostics report, 2026-12-10

## Soak

`make daily-use-soak` repeats ordinary use in one Kiwi window, and
`.github/workflows/soak.yml` runs it on an Apple Silicon runner. See
`docs/TESTING.md` for what each cycle does.

### First CI trial (4 minutes, `55eae3a9`): failed

- **Memory rose about 75 MiB every cycle** and never fell, even though each
  cycle closed its tab. It reached 2,012 MiB after 26 cycles.
- **In cycle 27, the 20,000-line output burst never finished.**
- **The cause was the test, not Kiwi.** The Cocoa desktop test fixture
  (`src/tests/fixtures/desktop_workflow.lua`) kept each window's last rendered
  frame in tables it never cleared. That frame references the terminal model
  and its scrollback, so every closed tab stayed alive. The fixture now drops
  closed windows. Each cycle also records the Lua heap after a full garbage
  collection, so Lua retention can be told apart from native and GPU memory.
- **The stall in cycle 27 has no separate explanation.** It happened at about
  2 GiB, and it did not recur once the retention was fixed.

### Second CI trial (4 minutes, `f42b0f65`): passed

- 56 cycles completed.
- **Memory:**
  - Resident memory stayed between 276 and 329 MiB, ending 31 MiB below its
    warm level.
  - The Lua heap stayed between 12 and 15 MiB.
- **Speed:** the median cycle time went from 4.1 s early in the run to 4.4 s
  late, a ratio of 1.05.

Within each plateau, resident memory crept up by about 1 MiB per cycle, then
dropped back, once by 53 MiB. The Lua heap stayed flat throughout. This looks
like the native allocator holding and releasing pages, not retention.

### Full 30-minute run (`f42b0f65`): failed on memory growth

- 348 cycles completed, with no hang or exit.
- **Resident memory grew steadily**, from 299 MiB at warm-up to 489 MiB by the
  end: about 0.55 MiB for each tab opened and closed. That is past the
  64 MiB limit.
- **The Lua heap stayed flat** at 12 to 15 MiB the whole time.
- **Speed:** the median cycle time rose from 4.65 s to 5.43 s, a ratio of 1.17.
- **Conclusion so far:** a closed tab leaves about half a mebibyte of memory
  outside Lua. That points to native or GPU resources (renderer buffers,
  textures, the window and its layer) or to leaked file descriptors. It has
  not been found yet. The 4-minute trial was too short to separate this from
  allocator noise.

### 30-minute run with a memory breakdown: the growth is closed tabs' drawing surfaces

This run (`48482512612`) failed the same way: 353 cycles, resident memory from
308 to 496 MiB. Between cycle 5 and the end, 348 tabs were opened and closed.
`vmmap --summary` at each point showed what grew:

| Region | Change | Regions added | Per closed tab |
| --- | --- | --- | --- |
| IOSurface (GPU frame buffers) | +945 MiB | +736 | about 2 surfaces, 2.7 MiB |
| CoreAnimation | +23.6 MiB | +1,391 | about 4 |
| CG image | +3.3 MiB | +714 | about 2 |
| shared memory | +5.3 MiB | +348 | exactly 1 |
| malloc (nano, tiny, small, medium) | about +210 MiB | | about 0.6 MiB |

- **Open files stayed at 15 to 16**, so PTYs and pipes are closed correctly.
- **The Lua heap stayed flat.**
- **Each closed tab leaves its native drawing objects behind:** frame-buffer
  surfaces, Core Animation layers and one shared-memory region. These belong
  to the tab's window and its Metal layer.
- **Kiwi's teardown code does call the releases.** `Context:destroy`
  unconfigures and releases the WGPU surface, device, adapter and instance, and
  `Window:destroy` destroys the GLFW window. Something at the native level still
  holds them.
- **`ps` undercounts the cost.** Resident memory as `ps` reports it grew 189
  MiB, but IOSurface memory is shared with the GPU and the window server, so it
  is only partly counted there.
- **Not yet found:** which native layer holds the objects. Candidates:
  - an Objective-C autorelease pool that is not drained on the close path;
  - WGPU's Metal backend keeping the layer;
  - AppKit or the native tab group keeping the `NSWindow`.

### Window lifetime probe: plain windows, WGPU and native tabs release cleanly

`make window-lifetime-probe` (`src/kiwi/window_lifetime_probe.lua`) ran in
`.github/workflows/window-lifetime.yml` (run `48492188053`). Each mode opened
and closed 40 windows while a long-lived anchor window stayed open. These are
the regions added after a 5-window warm-up:

| Mode | IOSurface | CoreAnimation | CG image | shared memory |
| --- | --- | --- | --- | --- |
| GLFW window only | 0 | -2 | 0 | -1 |
| + WGPU context presenting frames | 0 | +2 | 0 | +1 |
| + drained autorelease pool | 0 | 0 | 0 | 0 |
| as a native tab | +1 | -4 | 0 | -1 |
| as a native tab, pool drained | 0 | +4 | 1 | +1 |

All five modes stayed within noise. Over 40 windows the soak's rate would have
added about 80 IOSurfaces, 160 Core Animation regions and 40 shared-memory
regions. So the leak is none of the following:

- the GLFW window;
- WGPU's Metal surface, device or instance teardown;
- native tab grouping;
- an undrained autorelease pool around these.

It must be in something else a full Kiwi tab adds. Candidates include:

- the Cocoa text-input view;
- the accessibility element;
- native pane, find-bar and output-bar controls;
- the toolbar and title items;
- the renderer's glyph and image resources;
- the desktop test fixture's own native helpers.

### Extended probe: the Cocoa text-input view keeps closed windows alive

Run `48492681107` added each piece a Kiwi tab owns to the native tab mode. Over
40 windows, after warm-up, these were the regions added:

| Mode | IOSurface | CoreAnimation | CG image | shared memory |
| --- | --- | --- | --- | --- |
| tab | +1 | +4 | 0 | +1 |
| tab + text input | **+53** | **+118** | 0 | **+40** |
| tab + accessibility | +1 | +5 | 0 | +1 |
| tab + menu bridge | +1 | 0 | 0 | 0 |
| tab + display timing | +1 | -4 | 0 | -1 |
| tab + font, renderer, compositor | 0 | 0 | 0 | 0 |
| tab + all of these | +67 | +120 | +65 | +40 |

- **The text-input view is enough to reproduce the soak's per-tab pattern:**
  exactly one shared-memory region, about three Core Animation regions and
  about 1.3 IOSurfaces for each closed window. Each of the other pieces stays
  within noise.
- **What is left behind is the closed window's own drawing objects,** so the
  `NSWindow` itself appears to stay alive once a text-input view has been
  attached.
- **The suspected cause:**
  - `kiwi_cocoa_text_input_destroy` in `native/ime_macos.m` calls
    `makeFirstResponder:`, `removeFromSuperview` and the `window` getter.
  - It does so outside any `@autoreleasepool`, and this native code uses manual
    reference counting.
  - Kiwi's Lua main thread has no autorelease pool of its own, so objects
    AppKit autoreleases there, possibly including the window, are never
    released.
  - The input view's `NSTextInputContext`, which is never deactivated, is a
    second candidate.

  Neither is confirmed.
- **The `CG image` growth in the combined mode** appears only with all pieces
  together. It has not been explained.

### Fix: drain an autorelease pool around text-input teardown (`75c3af5a`)

`kiwi_cocoa_text_input_destroy` now runs inside an `@autoreleasepool`, and it
discards marked text and deactivates the view's input context before removing
the view.

- **Probe, run `48583109585`:** the text-input mode went from +53 IOSurface,
  +118 CoreAnimation and +40 shared-memory regions to +3, +5 and +1. With all
  pieces together it was +2, 0 and 0. Every mode is now within noise.
- **Linux CI and macOS CI passed.**
- **30-minute soak, run `48583669870`, passed:**
  - 345 cycles completed.
  - Resident memory went from 268 to 294 MiB, growth of 26 MiB against the
    64 MiB limit. Before the fix it grew 189 MiB.
  - The median cycle time went from 4.5 s to 5.6 s, a ratio of 1.24.
  - Open files stayed at 16.
  - IOSurface, CoreAnimation and shared-memory regions no longer appear among
    the regions that grew.
- **Still open:**
  - In the same run, vmmap's "owned unmapped memory" grew 448 MiB dirty, about
    1.3 MiB for each closed tab. That is memory charged to Kiwi but not mapped
    into its address space, typically GPU and IOSurface backing. It counts
    toward the footprint Activity Monitor shows, but not toward the resident
    size the soak limits.
  - The obvious candidate is the same closed-window surfaces: now unmapped,
    but still owned. That is not confirmed.
  - Before the fix, this region grew only 1.8 MiB.
  - The soak should also track physical footprint, not only resident size.

### Physical footprint confirms a second leak (run `48747283735`)

The soak now samples `footprint` after each cycle, and this run failed on it.
It completed 326 cycles.

- **Physical footprint grew steadily,** from 303 MiB at warm-up to 672 MiB at
  the end, a growth of 368.5 MiB against the 96 MiB limit.
- **The rate is about 1.4 MiB per tab opened and closed.** Sampled every 30
  cycles, the footprint read 223, 268, 309, 353, 395, 432, 473, 514, 558, 597
  and 638 MiB.
- **Resident size grew only 19.8 MiB, and cycles did not slow down,** a ratio
  of 0.99.
- **The vmmap breakdown points to GPU backing.** "Owned unmapped memory" grew
  423 MiB dirty, while IOSurface, CoreAnimation and shared-memory regions stayed
  flat (+5 IOSurface regions). That is memory charged to Kiwi but not mapped
  into its address space, the usual place for Metal and GPU driver
  allocations.
- **The text-input fix stopped the windows themselves from leaking, but each
  closed tab still leaves about 1.4 MiB of GPU-side memory.** It has not been
  located yet. The window lifetime probe counted regions, not footprint, so it
  could not see this.

### Probe with physical footprint: the rendering path keeps GPU memory (run `48913176742`)

The window probe now reports the physical footprint added per window. Each
mode opened and closed 40 windows after warm-up:

| Mode | Footprint added | Per window |
| --- | --- | --- |
| GLFW window only | 0 MiB | 0.00 MiB |
| + WGPU context presenting frames | 1 MiB | 0.03 MiB |
| as a native tab | 10 MiB | 0.25 MiB |
| tab + text input | 7 MiB | 0.17 MiB |
| tab + accessibility | 3 MiB | 0.07 MiB |
| tab + menu bridge | 22 MiB | 0.55 MiB |
| tab + display timing | 3 MiB | 0.07 MiB |
| **tab + font, renderer and compositor drawing text** | **52 MiB** | **1.30 MiB** |
| tab + resize | 10 MiB | 0.25 MiB |
| **tab + split (two renderers drawing text)** | **51 MiB** | **1.27 MiB** |
| tab + all of these | 32 MiB | 0.80 MiB |

- **Drawing text leaks.** Both modes that draw text with Kiwi's font, renderer
  and compositor leave about 1.3 MiB per window, which matches the soak's
  1.4 MiB per tab.
- **A bare WGPU context does not leak.** Presenting empty frames left
  0.03 MiB.
- **The leak is not per renderer.** Two renderers leaked no more than one, so
  it is per window or per font, not per pane.
- **Noise:** modes without text drawing varied between 0.07 and 0.55 MiB per
  window. The combined mode's lower 0.80 MiB suggests this measure is noisy at
  40 windows.
- **A count of create and release calls in the renderer files balanced.**
  The leak is therefore a call path that skips a release, not a missing
  release call. Shader modules, owned through the resource registry, and the
  per-window font are the next things to check.

### Narrowed probe: too noisy at 40 windows (run `48913778417`)

| Mode | Footprint added | Per window |
| --- | --- | --- |
| WGPU context presenting frames | 1 MiB | 0.03 MiB |
| native tab | 8 MiB | 0.20 MiB |
| tab + font created and destroyed | 3 MiB | 0.07 MiB |
| tab + font and renderer, never drawing | 23 MiB | 0.57 MiB |
| tab + compositor, never drawing | 7 MiB | 0.17 MiB |
| tab + drawing text | 43 MiB | 1.07 MiB |
| tab + menu bridge | 34 MiB | 0.85 MiB |

These numbers do not single out one object, because the noise is too large:

- The menu-bridge mode, which draws no text, measured 0.55 MiB per window in
  the previous run and 0.85 MiB in this one.
- Text drawing measured 1.30 MiB per window and then 1.07 MiB.

A single before-and-after footprint over 40 windows also captures allocator
high-water marks and one-off growth, not only a steady leak. The soak's
signal, by contrast, is a straight line of about 1.4 MiB per tab over 326 tabs.

The probe needs to measure a slope instead: more windows, footprint sampled
repeatedly, and the growth rate fitted after warm-up.

### Growth-rate probe: three separate per-window leaks (run `48915456028`)

The probe now opens 200 windows per mode, samples the physical footprint every
20 windows, and fits a straight line. The lines are straight (R² 0.96 to 1.00),
so these are steady leaks, not one-off jumps:

| Mode | MiB per window | R² | Added over the tab mode |
| --- | --- | --- | --- |
| WGPU window (not a tab) | 0.015 | 0.88 | |
| native tab | 0.196 | 0.98 | baseline |
| tab + font only | 0.145 | 0.97 | none |
| tab + compositor, no drawing | 0.177 | 0.96 | none |
| tab + renderer, no drawing | 0.441 | 0.98 | about 0.25 |
| tab + drawing text | 0.777 | 1.00 | about 0.58 |
| tab + menu bridge | 0.766 | 0.99 | about 0.57 |

These add up to the soak's rate. A native tab (0.2), plus the menu bridge
(0.57), plus text drawing (0.58) comes to about 1.35 MiB per tab, against the
soak's 1.4 MiB.

There are three independent leaks:

1. **Native tab grouping, about 0.2 MiB per window.** A WGPU window that is not
   presented as a tab leaks nothing measurable.
2. **The menu and toolbar bridge, about 0.57 MiB per window.**
   `Window:enable_cocoa_menu` installs it, and `kiwi_cocoa_menu_remove` removes
   it on destroy.
3. **Text drawing, about 0.58 MiB per window.** About 0.25 of that comes from
   creating and destroying a renderer without drawing. The rest appears only
   once frames are drawn, which points at resources created while drawing,
   such as glyph uploads.

The font alone and the compositor alone add nothing.

### Menu-bridge fix: toolbar detached, callback freed (`aadd0287`, run `48916242170`)

`kiwi_cocoa_menu_remove` now clears the toolbar's delegate and detaches Kiwi's
toolbar from the closing window, and `Window:destroy` frees the LuaJIT menu
callback.

| Mode | Before (MiB per window) | After (MiB per window) | R² after |
| --- | --- | --- | --- |
| native tab | 0.196 | 0.123 | 0.95 |
| tab + menu bridge | 0.766 | 0.355 | 1.00 |

- **Most of the menu bridge's leak is gone.** Its share over the tab baseline
  dropped from about 0.57 to about 0.23 MiB per window.
- **The rest is still a steady line.** A likely candidate is the unified
  compact toolbar style applied to each window; this is not checked.
- **The freed callback fixes a separate bug.** A long session would otherwise
  run out of LuaJIT callback slots.

### Text drawing: no WGPU objects outlive the renderer, and polling does not help (run `48921414407`)

Each mode reports the WGPU objects still allocated in the closing window's
instance just before its context is destroyed:

| Mode | MiB per window | R² | Live WGPU objects |
| --- | --- | --- | --- |
| WGPU window (not a tab) | 0.007 | 0.64 | adapter, device, queue, surface, 4 textures |
| tab + renderer, no drawing | 0.290 | 0.99 | adapter, device, queue, surface, 4 textures |
| tab + drawing text | 0.818 | 1.00 | adapter, device, queue, surface, 2 textures |
| tab + drawing text + `wgpuDevicePoll(wait)` | 0.823 | 0.99 | same |

- **Kiwi's renderer releases every WGPU object it creates.** Only the
  context's own objects remain: adapter, device, queue, surface and its
  swap-chain textures. `Context:destroy` releases those.
- **Waiting for the device before destroying it changes nothing.** Deferred
  WGPU releases are not the cause.
- **The leak is therefore below Kiwi's WGPU calls,** in WGPU's Metal backend or
  the Metal driver. It grows each time a device compiles Kiwi's shaders and
  draws, and is then destroyed. Kiwi creates a separate WGPU instance, adapter
  and device for every window and tab.
- **The likely remedy is to share one device across windows,** so shaders and
  driver state are created once rather than per tab. That is a design change
  and has not been tested.

### Shared-device experiment (run `48922377880`)

`Context.new(host, window, { share = other })` borrows another context's
instance, adapter, device and queue, so only the surface is per window. Kiwi
itself does not use this yet. The probe results:

| Mode | MiB per window | R² |
| --- | --- | --- |
| tab + drawing text, own device (today) | 0.810 | 1.00 |
| tab + drawing text, shared device | 0.575 | 0.99 |
| tab + renderer, no drawing, shared device | 0.321 | 0.46 (one jump; noisy) |
| native tab, shared device | 0.018 | 0.84 |

- **Sharing removes the per-device cost.** A native tab on a shared device
  leaks nothing measurable, against 0.12 to 0.20 MiB per window with its own
  device. The leak previously attributed to native tab grouping is really the
  per-window device.
- **Sharing does not remove the text-drawing leak.** It drops from 0.81 to
  0.58 MiB per window and still follows a straight line.
- **What remains comes from each renderer,** even on one device. Every
  `Renderer.new` compiles its shader modules and creates its render pipelines
  afresh. The next candidate is creating those once per device and reusing
  them across renderers. That is not tested.

### A local trial

On a developer Mac with other apps in front, the Kiwi window was not key. Its
resize was applied by AppKit, but no frame was drawn at the new size. Run the
soak locally only when Kiwi can stay in front.

## Where the leak work stopped

The fixed leaks:

| Fix | Effect |
| --- | --- |
| Desktop test fixture no longer keeps closed windows | The soak no longer measures its own retention |
| Autorelease pool around Cocoa text-input teardown (`75c3af5a`) | Each closed tab no longer keeps its whole window, layers and IOSurfaces, about 3 MiB |
| Toolbar detached on close; LuaJIT menu callback freed (`aadd0287`) | Menu bridge leak cut from about 0.57 to 0.23 MiB per window; a long session no longer runs out of callback slots |

**Known limitation:** each closed tab still leaves about 0.9 MiB of physical
footprint, mostly GPU-side memory, which Kiwi frees when it quits:

| Source | MiB per closed tab | Notes |
| --- | --- | --- |
| Text renderer | about 0.6 | Kiwi releases every WGPU object it creates. The growth is in WGPU's Metal backend or the driver, and it remains with a shared device. |
| Menu bridge | about 0.23 | |
| Per-window WGPU device | about 0.12 | Removed by a shared device |

The work stopped here because:

- the remaining cost is under 1 MiB per closed tab and is freed on quit;
- the next fixes are a redesign:
  - share one WGPU device per process (`Context.new` already accepts
    `share = context`, but Kiwi does not use it);
  - create shader modules and pipelines once per device, rather than once per
    renderer.

Those changes are also likely to make new tabs open faster, so they are worth
doing as a separate project.

The soak now fails if the footprint grows faster than 1.2 MiB per cycle. That
catches this limitation getting worse without failing on it every night.

## Shared device and pipeline cache in Kiwi (`e2a7cde1`, run `48924461140`)

Kiwi now draws every window and tab with one reference-counted WGPU device
(`ff490bc6`). Renderers on that device reuse shader modules, layouts, pipelines
and the glyph sampler from a per-device cache (`e2a7cde1`).
`KIWI_GPU_SHARED_DEVICE=0` restores a device per window. In the probe, the
`shared` piece uses Kiwi's default; the other modes keep a device per window.

| Mode | MiB per window | R² |
| --- | --- | --- |
| everything a tab owns, own device | 1.073 | 0.98 |
| everything a tab owns, shared device and cache | 0.970 | 0.99 |
| tab + drawing text, shared device and cache | 0.471 | 0.97 |

- **The shared device and cache together cut about 10%.** Drawing text on a
  shared device fell from 0.575 to 0.471 MiB per window with the cache.
- **Most of the growth is elsewhere.** The next candidates are the per-renderer
  textures and buffers, the 4 MiB glyph atlas among them, and how Metal
  recycles their memory. This is not tested.
- **New tabs no longer recompile Kiwi's shaders,** which also makes them faster
  to open. That speed-up is not measured.

## 30-minute soak at `b9b72d1b` (run `48923396014`, 2026-12-12)

This run predates the shared device and pipeline cache. It failed the
footprint growth-rate limit:

- 333 cycles; footprint grew 1.39 MiB per cycle against a 1.2 MiB limit,
  from 303 MiB to 683 MiB;
- RSS grew 25 MiB (limit 64), and cycles did not slow down (0.94).

A rerun on `5f99e4ad`, which shares one device and caches pipelines (run
`48928304323`), also failed: 347 cycles, 1.35 MiB per cycle, footprint from
300 MiB to 688 MiB, RSS +19 MiB, slowdown 0.98. The soak uses one window, so
a shared device changes little there. The growth is outside Lua and RSS,
matching the text-drawing growth below Kiwi's WGPU calls recorded above. It
remains a known limitation, and the 1.2 MiB limit stays as it is, so the
soak keeps reporting it.

## Where the soak's growth is (2026-12-12)

The rerun's `vmmap` snapshots put almost all of it in one region:
"owned unmapped memory" grew from 6.5 MiB to 458 MiB of dirty memory, while
the malloc zones grew by about 13 MiB. On Apple Silicon this region holds
GPU-private Metal memory charged to the process, such as textures and
drawables, so the growth is GPU memory.

### Window probe with autorelease pools, frame counts and a settle wait (runs `48933929649`, `48934654499`)

| Mode (shared device) | MiB per window | GPU-private growth |
| --- | --- | --- |
| native tab | 0.04 | 6.7 MiB |
| tab + renderer, never drawing | 0.02 | 1.2 MiB |
| tab + drawing text, 4 frames | 0.43, then 0.20 | 84, then 23 MiB |
| + autorelease pool per frame | 0.27, then 0.22 | 52, then 34 MiB |
| tab + drawing text, 40 frames | 0.63 | 114 MiB |
| + autorelease pool and device wait | 0.56 to 0.59 | 101 to 103 MiB |

- Nearly all of the growth is GPU-private memory, as in the soak.
- It grows with the frames each window drew before closing. It stays after
  the window closes, and it is not returned after 15 idle seconds with the
  device waited on.
- An autorelease pool per frame gave mixed results between runs, so Kiwi
  does not add one.
- The device's texture registry ends with 900 to 1,600 live textures: about
  4 to 8 for every closed window, more when it drew more frames.

### Frame probe: one window, 3,000 frames (run `48935306786`)

`src/kiwi/frame_probe.lua` draws in one long-lived window and adds one kind
of GPU work at a time (`make frame-probe`):

| Mode | KiB per frame | GPU-private growth | Live textures at the end |
| --- | --- | --- | --- |
| present only | 0.14 (noise) | 0 | 0 |
| + clear pass | 0.14 | 0 | 1 |
| + 64 KiB buffer upload | 0.14 | 0 | 2 |
| + 64 KiB texture upload | 0.25 | 0 | 2 |
| Kiwi's pane rectangles | 0.14 | 0 | 1 |
| Kiwi's text drawing | 17.6 | 0 | 2 |

- **A long-lived window does not leak GPU memory.** Uploads, passes and
  drawing add no GPU-private memory over 3,000 frames, and surface textures
  are freed every frame.
- The text mode's 17.6 KiB per frame is not GPU memory. That mode adds a line
  of scrollback every frame, so it measures terminal history filling up, not
  a leak.
- An autorelease pool or a device wait per frame changed nothing.

### What this narrows it to

The GPU memory is lost when a window that drew frames is closed. Kiwi
releases each surface texture after presenting it (`Context:present_presentation_frame`)
and unconfigures and releases the surface on close (`Context:destroy`). In
wgpu-native 29.0.1.1 a texture's registry entry is freed only when its last
reference is released (`WGPUTextureImpl::drop`).

### Narrowing it further (runs `48936435379`, `48936836995`, `48937461779`, `48938057891`)

- **The leftover texture handles hold no memory.** Present-only windows leave
  as many (about one per presented frame, the anchor's included) yet add
  0.1 MiB of GPU memory over 200 windows. Counting them before and after each
  teardown step shows no step frees them. This is a small bookkeeping leak in
  wgpu, separate from the memory growth.
- **Freeing written resources returns their memory.** One long-lived window
  that creates, fills and frees a 1 MiB texture or buffer every frame for
  3,000 frames stays flat.
- **Closing a window whose drawables were drawn into does not lose memory.**
  Windows that only clear their surface each frame add 0.02 MiB per window at
  4 or 40 frames.
- **The loss needs a text renderer that has drawn and is then freed.** A
  renderer freed without drawing loses nothing.

### Reusing renderer resources (`742dab27`, run `48938057891`)

The shared device now keeps up to four spare buffers and glyph atlases of
each size, and a new renderer takes them instead of allocating
(`KIWI_GPU_RESOURCE_POOL`):

| Mode | MiB per window | GPU-private growth |
| --- | --- | --- |
| drawing text, 4 frames, no pool | 0.225 | 40 MiB |
| drawing text, 4 frames, pool | 0.133 | 15 MiB |
| buffers pooled only | 0.149 | 16 MiB |
| atlas pooled only | 0.127 | 16 MiB |
| drawing text, 40 frames, no pool | 0.615 | 95 MiB |
| drawing text, 40 frames, pool | 0.477 | 90 MiB |

The pool removes about 40% of the loss for a briefly used tab and about 20%
for one that drew 40 frames. Most of the remaining loss still grows with the
frames a closed tab drew. It is not the resources Kiwi creates, its
drawables, or uploads, each tested on its own above. What is left is
something wgpu or the Metal driver keeps per renderer that has drawn. The
next tools for it are a Metal capture or Instruments on a Mac, or a debug
build of wgpu-native with resource logging. A minimal reproduction is
`src/kiwi/window_lifetime_probe.lua tab+render+shared+frames`.

### wgpu's own counters (`d27cbcea`, run `48939998620`)

`script/build-wgpu-counters` builds the pinned wgpu-native from source with
wgpu-core's internal counters, and the probe reads wgpu-hal's live Metal
objects and Metal's `currentAllocatedSize` around 200 closed windows (pool
off):

| Mode | MiB per window | GPU-private growth | wgpu-hal objects left per window | Metal allocated growth |
| --- | --- | --- | --- | --- |
| drawing text, 4 frames | 0.493 | 88 MiB | 0.06 buffers, 0.01 textures, views, encoders | 17 MiB |
| drawing text, 40 frames | 0.665 | 115 MiB | 0.02 encoders | 1.7 MiB |
| clearing only, 40 frames | 0.160 | 28 MiB | 0.01 encoders | 0 MiB |

wgpu frees every Metal buffer, texture, pipeline and bind group a closed
window used, and Metal's count of the device's allocations stays flat, yet
the process's GPU-private memory grows by over 100 MiB. The lost memory is
not in any Metal resource wgpu created. It is held below wgpu, by the Metal
driver or by Core Animation for each closed window's layer, such as its
drawables' IOSurfaces. This build loses more per window than the release
binary in every mode, the clearing-only control included, so absolute
numbers differ between the two builds; the per-layer conclusion holds in
both. Kiwi cannot free this memory through wgpu. The remaining options are
fewer window and layer teardowns (reusing a closed tab's layer) or a report
to Apple with the probe as reproduction.

### Reusing a closed tab's layer (`fcd23829`, run `48941454007`)

A closing window now hands its CAMetalLayer and surface to a pool of up to
four on the shared device, and the next window adopts one
(`KIWI_GPU_LAYER_POOL=0` turns this off). In the window probe this cut the
loss per window from 0.198 to 0.062 MiB at 4 frames, and from 0.640 to
0.018 MiB at 40 frames, with GPU-private growth falling from 112 MiB to 0.

The real-app soak did not follow: runs `48942877877`, `49009150341` and the
scheduled run still grew 1.33 to 1.35 MiB per cycle.

## Which soak step grows (2026-12-13)

`script/daily-use-soak --steps` runs any subset of the cycle: `tab`, `vim`,
`burst`, `split`, `top` and `resize`. Without `tab`, every step runs in the
first window.

Run `49116690428`, 15 minutes per variant:

| Steps | MiB per cycle | Result |
|---|---|---|
| full cycle | 1.352 | failed |
| tab, resize | 1.334 | failed |
| everything except tab | 0.022 | passed |
| split | 0.002 | passed |
| resize | 0.001 | passed |
| tab | n/a | crashed at cycle 15 to 16 |

The growth comes from opening and closing tabs. Further runs, each 10 to
15 minutes:

- **Pool on and off** (runs `49120306542`, `49120315949`): tab-only crashed
  either way, so the crash predates the pool. With tab and resize, 372 of 373
  tabs reused a pooled layer, and growth was 1.343 MiB per cycle with the pool
  against 1.358 without it.
- **wgpu counters in the real app** (run `49122614068`, counters build): live
  wgpu-hal object counts are exactly flat from tab to tab.
- **AppKit windows** (run `49125243540`): AppKit holds 2 windows after every
  cycle, one of them hidden. No NSWindow leaks.

### The shrinking window and the crash (run `49129104452`, fixed in `f96f89ba` and `2321bee1`)

Run `49125243540` also showed the first window losing 38 points of height
every tab-only cycle, from 564 to 32 points. Its footprint looked flat only
because the window kept getting smaller.

The frame sizes in run `49129104452`:

| Point | Frame height | Content height |
|---|---|---|
| Before the tab | 640 | 602 |
| Tab open (tab bar shown) | 640 | 574 |
| Tab closed | 602 | 564 |

The cause is the toolbar detach added in `aadd0287`. Removing a closing tab's
toolbar shrinks that window by the toolbar's height. The tab is still in the
group at that point, so the group, and with it the first window, shrinks too.
A user would see the window get 38 points shorter with every closed tab.
`kiwi_cocoa_menu_remove` now saves the frame before the detach and restores
it afterwards.

Once the window was shorter than one cell, the compositor failed with
"compositor viewport must fit inside the surface (viewport 896x18 at 0,0;
surface 900x4)". It now skips frames until a viewport fits again. A unit test
covers this.

### Soak after the fixes (run `49130227639`, 10 minutes per variant)

| Steps | Cycles | MiB per cycle | Footprint (MiB) | First window height | Result |
|---|---|---|---|---|---|
| tab | 305 | 1.991 | 92 to 698 | 602 throughout | failed |
| tab, resize | 261 | 1.348 | 90 to 433 | 429 to 509 | failed |
| full cycle | 92 | 1.245 | 268 to 368 | 429 to 509 | failed |

The window height now holds, and tab-only runs without crashing. Each tab
open and close still leaks memory, and the loss seems to grow with the
window. At a 640 by 602 point window it is 1.99 MiB per tab. Resizing makes
the window smaller (429 to 509 points high), and the loss drops to 1.35 MiB.
One window-sized buffer of 32-bit pixels at 1x is 1.47 MiB at 602 points and
1.24 MiB at 509. Together with flat wgpu counts, a reused layer that does not
help, and no leaked NSWindow, this points to an AppKit or Core Animation
buffer the size of the window, kept for each closed tab. Possible holders are
the window's backing store and a snapshot the tab group keeps. This is not
yet confirmed.

macOS CI on `2321bee1` (run `49130218578`): the Apple Silicon jobs passed:
check, README install and popular applications, and release artifact. The
Intel job waited six hours for a `macos-15-intel` runner and was cancelled
without running.

### Window size and undrawn tabs (`a959280e`, run `49200265438`, 10 minutes per variant)

The soak can now start at another window size (`size=WxH`) and can leave every
tab after the first undrawn (`undrawn`).

| Variant | Cycles | MiB per tab | Result |
|---|---|---|---|
| tab, 900×560 window (602 pt content) | 296 | 2.053 | failed |
| tab, 900×280 window (322 pt content) | 299 | 1.022 | passed |
| tab, new tabs never draw | 308 | 0.020 | passed |

The loss scales with window area, and it needs the tab to have drawn. A 900 by
602 buffer of 32-bit pixels is 2.07 MiB, and a 900 by 322 one is 1.11 MiB.
This assumes the runner's display is at 1x scale, which the run did not
record. Each closed tab kept roughly the last image its window showed.
Neither wgpu's counts nor Metal's `currentAllocatedSize` include drawables,
so both stayed flat.

### Fix: drop the closing layer's last image (`88bfc165`, run `49213202344`)

Just before a window's surface is torn down, Kiwi can now set the Metal
layer's `contents` to nil and commit the Core Animation transaction
(`kiwi_surface_flush_layer`). The alternative, `tiny`, presents one 1 by 1
frame first. Both were tested behind `KIWI_GPU_CLOSE_FLUSH`.

| Variant (10 minutes) | Cycles | MiB per tab | Footprint (MiB) | Result |
|---|---|---|---|---|
| tab, no flush | 311 | 2.054 | 197 to 724 | failed |
| tab, `flush=contents` | 306 | 0.005 | 93 to 93 | passed |
| tab, `flush=tiny` | 302 | 0.031 | 84 to 93 | passed |

Clearing the contents is now the default (`KIWI_GPU_CLOSE_FLUSH=0` turns it
off for comparison). The layer pool stays on: almost every tab reused a
pooled layer in all three variants (310 of 311, 305 of 306, 301 of 302).

Not checked: whether clearing the contents shows a blank frame in a closing
tab on a real screen. CI has no one watching, and no GUI run was done on a
local Mac.

### Confirming soak with the fix on by default (`4a25d681`, run `49216724114`, 10 minutes per variant)

| Variant | Cycles | MiB per cycle | Footprint (MiB) | Slowdown | Result |
|---|---|---|---|---|---|
| tab | 304 | 0.016 | 89 to 92 | 1.25 | passed |
| full cycle | 95 | -0.062 | 226 to 227 | 1.23 | passed |

The full cycle grew 1.25 MiB per cycle before the fix. The soak's footprint
limit is now 0.3 MiB per cycle, down from 1.2, so the leak coming back would
fail the soak. A 30-minute run at the new limit has not happened yet.

### Closing with a 1x1 frame by default (`ec29e131`, run `52701426047`, 10 minutes per variant)

Clearing the contents left pooled layers unable to draw, so the next tab was
blank ([notes](2026-12-30-macos-status-marks.md)). The runs above with
clearing on probably measured tabs that showed nothing. `tiny` is now the
default.

| Variant | Cycles | MiB per cycle | Footprint (MiB) | Slowdown | Result |
|---|---|---|---|---|---|
| tab | 302 | 0.042 | 93 to 103 | 1.26 | passed |
| full cycle | 93 | 0.085 | 231 to 237 | 1.19 | passed |

Both still rose slightly, more slowly in the second half: 0.044 then 0.022 MiB
per cycle for tabs, 0.220 then 0.062 for the full cycle. Ten minutes cannot
tell a plateau from a small leak; the daily 30-minute run covers the full
cycle.

## Opt-in diagnostics report

- **Turning it on:** `diagnostics-report = true`, or `KIWI_DIAGNOSTICS=1`.
- **What it records:** the names of escape sequences Kiwi ignored, and the
  first line of any crash. Both go into one local file; see
  `docs/USER_GUIDE.md`.
- **Reading it:** `kiwi --report` prints the totals.
- **Tests:** unit tests cover:
  - that names never carry text;
  - that crash lines hide the home folder;
  - that nothing is recorded or written while the report is off;
  - that totals add up across sessions.

  `script/test-cli` checks the output of `--report` when no report exists yet.
- **Not yet tested:** a real friend's use. No reports from other machines have
  been collected.

### Closed tabs kept by the outer autorelease pool (2026-12-31)

Soaks on `253c858e` that ran only some steps showed the growth was in opening
and closing tabs: 0.237 MiB per cycle in CI, against 0.014 for everything else.
On this Mac a tab-only run grew 142 MiB in 213 cycles after warm-up.

`heap` counted 55 closed windows still alive after about 60 cycles, and
`leaks --trace` on one found a single strong reference: the main thread's
outermost autorelease pool. Kiwi never drained that pool while running, so
anything AppKit autoreleased outside one of Kiwi's own pools stayed until quit.

The main loop now drains a pool every turn. The same tab-only run then grew
3.5 MiB in 163 cycles (physical footprint 267.5 to 271.0 MiB) and passed. The
full mix of steps has not been run with the fix yet.
