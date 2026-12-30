# Native host architecture

Kiwi's direction is native application chrome on macOS, not a larger custom
GLFW workspace. macOS is the only host for now
([ADR 0052](adr/0052-macos-only.md)). The current product route is a
GLFW-owned window, event loop, workspace and renderer with targeted Cocoa
bridges, not a full AppKit host.

## Boundary

The internal terminal engine remains renderer-neutral. A native host owns
only platform policy: window/tab/split chrome, menus, shortcuts, clipboard,
IME, accessibility, launch/recovery, and the platform drawing surface. It must
not add platform handles, process state, or UI objects to terminal state.

Native hosts use the internal application/session and renderer seams. Kiwi
ships a terminal application; these interfaces are coordinated source-level
implementation details, with no separately supported SDK or public C ABI.

### Host-tab contract

The application manager owns controller and session lifetime. Its private
`request_window(..., { kind = "host-tab", source_controller_id = ... })`
intent asks for a *new controller* to join the requesting controller's
host-native tab container; it does not move or clone the source terminal,
workspace, PTY, or renderer. `source_controller_id` is a manager-validated
identity, not a platform handle. A `{ kind = "standalone" }` request explicitly
opts out of host grouping. A host advertises `native_tabs` only when it both
creates that container and implements host-level tab selection. Hosts without
that capability continue to create tabs inside the renderer-owned `Workspace`.
The terminal kernel therefore never observes a native tab handle.

The GLFW/Cocoa host is the first consumer: it interprets `host-tab` as an
AppKit tab-group request. A normal `New Window`, restored window, and
move-to-new-window request are explicitly standalone. Cocoa's present group
implementation has one application group leader, but retaining the source
identity now avoids baking that shortcut into the application contract.

The first renderer-side prerequisite is implemented: the compositor uses an
opaque acquire/encode/present-or-abort presentation-frame lifecycle rather than
acquiring and presenting a WGPU surface itself. Today that lifecycle is still
implemented solely by the WGPU context and the renderer accepts only WGPU
frames. It establishes explicit frame ownership and failure cleanup, but it
does not make the WGPU pass/resource pipeline backend-neutral. Its next core
layer, `prepared_frame`, produces bounded WGPU-free cells, shaped glyphs,
atlas updates, overlays, and uniform data, and clears terminal damage only
after a backend acknowledges the uploads. `prepared_images` also produces
renderer-neutral decoded Kitty image data and visible placements, but GPU
residency and all pass encoding remain WGPU-specific.

## Target hosts

| Platform | Host | Native responsibilities | Initial acceptance gate |
| --- | --- | --- | --- |
| macOS | GLFW Cocoa with targeted AppKit bridges | GLFW owns the event loop, per-tab split workspace, and Metal surface. `Kiwi.app` runs that LuaJIT application in its own LaunchServices process. AppKit owns the visible tab containers: `New Tab` creates another GLFW/Cocoa controller in the originating window's `NSWindow` group and `Next Tab` invokes AppKit selection. New and restored top-level windows start independent. AppKit can detach and regroup a live native tab with its existing controller and pane PTYs. AppKit also supplies a unified titlebar toolbar, local-shell `representedURL` proxy icon, global main menu, searchable command-palette panel, text-configuration opener, `NSTextInputClient`, pasteboard, `NSAccessibility`, current-layout key-variant bridges for Kitty flag 4, and a bounded Apple-event action bridge. | **Partial:** `make cocoa-smoke` covers bridge callbacks, direct AppKit grouping/next-tab selection and standalone-window configuration, Settings routing, unified toolbar dispatch, local/remote OSC 7 proxy-URL handling, Cocoa/Metal surfaces, and bundle launch. The menu, toolbar, palette, and Apple-event smokes each dispatch `New Tab` into the live host tab controller. Interactive filtering/navigation, Finder disclosure, external automation permission, text-editor selection, tab switching/tearing-off, VoiceOver, IME, non-US physical-key behavior, and product chrome remain manual or unimplemented. |

A primary-screen wheel scrolls local history when application mouse tracking
is inactive. The renderer publishes a bounded, renderer-neutral primary-history
descriptor. An AppKit scroller presents it for each pane, follows the system
"Show scroll bars" setting, and routes track clicks and thumb drags. It is
absent for the alternate screen and `scrollbar = never`, and it never changes
terminal protocol state. See
[scroll bar notes](evidence/2026-12-30-macos-scroll-bar.md).

The terminal content may remain GPU-rendered. Native UI does not require a
native text widget or a replacement renderer.

## Migration sequence

1. The internal facade and host-owned WGPU-surface contract are implemented.
   GLFW remains the reference consumer.
2. The GLFW Cocoa route adds bounded AppKit bridges without becoming an AppKit
   host: `New Tab` starts a top-level GLFW/Cocoa controller in one explicit
   `NSWindow` group while each tab retains its own WGPU surface, split
   workspace, and PTYs. `New Window`, restored windows, and move-to-new-window
   controllers explicitly opt out of that group; `NSMenu` items dispatch the same logical actions as the configured
   local action map; a searchable `NSPanel` command palette dispatches the
   default and configuration-augmented bounded action catalogue;
   `NSTextInputClient`, private pasteboard, and
   `NSAccessibility` remain attached to the GLFW Cocoa view. `Kiwi.app` uses
   `native/macos_app_host.c` to load that same LuaJIT application in the bundle
   process; it no longer forks a separate terminal child. Its `Kiwi.sdef` and
   `NSAppleEventManager` bridge accept only eight bounded product actions:
   new window/tab, next tab, close pane, split right/down, reload configuration,
   and open configuration. They route through the same product-action dispatcher
   as menus, palette, and local keys. The bridge does **not** expose terminal
   text input, arbitrary action names, a Ghostty-style window/tab/terminal object
   model, or menu keyboard equivalents. A unified `NSToolbar` exposes fixed
   New Tab, Split Right, Split Down, Commands, and Settings controls through
   the same dispatcher. AppKit owns the tab containers, but not the split
   content inside one tab. The active session's accepted OSC 7 URI sets
   `NSWindow.representedURL` only for an empty, `localhost`, or current-host
   authority; remote or absent metadata clears it. Kiwi neither stats nor opens
   that URI. `make cocoa-smoke` verifies the bridge structure
   and `make cocoa-menu-smoke` verifies a New Tab callback through the live
   host tab controller. `make cocoa-palette-smoke` opens the palette and selects New
   Tab through the same controller. `make cocoa-automation-smoke` stages the
   bundle, validates the scripting definition, and dispatches `New Tab` through
   the live bundle process. `make cocoa-toolbar-smoke` dispatches the default
   toolbar New Tab item through the live controller. `make cocoa-cwd-smoke`
   feeds local then remote OSC 7 metadata through the live controller and
   verifies the native property assignment then clearing. Those checks do not prove interactive filtering,
   every menu item, or an external automation client that has received macOS
   Automation permission.
3. The compositor has a tested opaque presentation-frame lifecycle. Its current
   WGPU implementation owns acquire/abort/submit/present/release and has been
   live-smoked through Cocoa/Metal. `prepared_frame` separately emits core
   terminal/text/overlay buffers and retains damage until WGPU confirms their
   upload; Kitty image residency and all encoder calls remain WGPU-only.
4. Promote a host only after it passes the daily-driver corpus on its native
   platform. GLFW is then retained as a test/demo harness, not the product UI.

Windows remains out of scope until its existing ConPTY/DX12 feasibility matrix
has a real Windows host and a separate product decision.
