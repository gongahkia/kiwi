# Browser preview, 1 January 2027

A web page, a local file or HTML from a command, beside the terminal. macOS 26.5.2, Apple Silicon, WebKit's
WKWebView. Checked by `make test-browser` (no window, a server on this Mac only) and `tests.test_browser`.

## Why a sidebar

A split is a cell grid with a program behind it, all through the workspace, saved layouts, the overview and the
control API; a page has neither. A sidebar makes room the way the notes do. There is one in each window, and as
each tab is a window to AppKit, one in each tab. In a narrow window it lies over the terminal.

WebKit is in a library of its own, `libkiwi_browser.dylib`, loaded when the first page opens.

## Cost

| | Kiwi's side | WebKit's processes |
| --- | --- | --- |
| Before the first page | nothing: the library is not loaded | none |
| Library loaded | +6 MB | none |
| A tiny page open | +22 MB | page 15 MB, network 5 MB, graphics 10 MB |
| 20 s at rest | no measurable CPU | at most 0.01 s each |
| Closed | the 22 MB stays | page and network end; WebKit keeps its graphics process |

Measured in a bare test process, not in Kiwi. The first page took 0.4 s after 0.5 s to load the library.

## Found on the way

- WebKit's own limit for files (`allowingReadAccessTo`) did not hold here: a page loaded a script from outside
  its folder. Kiwi now adds content rules for it. The test caught this.
- macOS does not tell the reader of a named pipe that the writer has gone, so piped HTML goes through a socket.
- Calls from Lua have no autorelease pool, and a web view left in one kept its process after closing. Each call
  now has its own pool.
- A "loaded" report of the page before could answer for the new one.

## How piped HTML stays off the network

Content rules that allow nothing but the page itself, a content security policy, and a proxy that does not
exist; WebRTC is taken away, and links and forms are refused. If the rules cannot be made, the page is not shown.
The test page tries fetch, beacons, sockets, WebRTC, workers, frames, forms, fonts, prefetch and a refresh: the
server saw nothing.

## Not verified

- **A Kiwi window.** No window was opened: not the shortcuts, menus, clicks on links, dragging the edge,
  drawing of the terminal beside it, full screen, VoiceOver, or the web inspector.
- **The packaged app.** `Info.plist` now allows plain `http` in web content; no bundle was built or opened.
- **The network lock against names.** The test counts requests to this Mac, and looked at no DNS traffic.
- tmux passthrough, and real development servers such as Vite.
- Intel Macs, and macOS other than 26.5.2.

## Known limits

- A server that restarts inside one process is not noticed, nor one that another user runs.
- No search in the page, downloads or uploads. `confirm` and `prompt` in a page are answered with no.
