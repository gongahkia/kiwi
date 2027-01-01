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

## Logins, links and its own window

Chosen by the user on 1 January 2027: keep cookies and logins, open links to servers on this Mac here, and let the
page move to a window of its own.

- Web pages share one WebKit store with a fixed identifier of Kiwi's. Checked: a cookie is there again in a second
  process; private pages, files, piped HTML and the pages those lead to do not see it; clearing removes it.
- Only the view moves between the windows. Checked without showing them: a variable in the page, its history and
  scroll position stay, and the server sees no new request.
- A page's window closes with its terminal window, and its process ends. A page on its own would have no window
  number for scripts, and no shell to go back to.
- Scripts can now meet signed-in pages. Reading needs `content`, pictures `content` and `control`, and running code
  stays off. Clearing the data is not offered to scripts.

## Follow-ups, 2 January 2027

- **From the first live run.** Command+click did nothing on an address that is only text; the page's window opened beside
  its old place; no window had the keyboard after the question about website data, or after moving back; and the
  check used an action that does not exist. The page's window also showed a dark line at its left. All fixed.
- **Development servers.** Checked with Vite 8.4.5, webpack-dev-server 5 and PHP's own server
  (`script/browser-dev-servers`): hot reload keeps the page, and restarts, another port and a slow start are followed.
  Once a second Kiwi compares the listening socket of the server's process, which shows a restart inside it.
- **Pop-ups.** WebKit counts a script run by Kiwi, and a timer shortly after a click, as the user's doing. Kiwi decides
  by a listener that the page cannot reach. Checked with mouse events: `window.opener`, `postMessage`, the shared
  store, and refusals for a timer, a load, the control API, a second window and piped HTML.
- **Errors.** Checked that `sh`, `bash` and `zsh` take the quoted text as one word. At a prompt and in an agent's pane it
  needs bracketed paste, or its lines would be sent one by one; without it, Kiwi refuses.
- **Before and after.** Differences of up to 24 of 255 in a colour do not count, as text is not smoothed the same twice.
- **Projects.** A file with pages is version 2, so an older Kiwi leaves it alone. All others stay version 1.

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

- The first version took its settings from a call that nothing made, so the first page in a real Kiwi window would
  have failed. Its tests passed the settings in themselves.
- WebKit removes a store only in a process that never opened it, so the checks clean up in one of their own. That
  call crashed there 40 times out of 40 until a web view had been made. Kiwi does not use it; its own Clear Website
  Data is checked in a fresh process too, 12 times without a failure.
- WebKit slows the timers of a page that nobody can see, up to half a minute for three in a row. The page that asks
  for camera, microphone and place now keeps no time itself; the test failed once in four runs before.

## Not verified

- **The newest steps of `make browser-check`.** It ran in real windows on 2 January 2027 and led to four fixes, listed
  below. The steps for find, errors, before and after, signing in through a window, and a project's page came after
  that and have not been run. Dragging the edge, VoiceOver and the web inspector are not part of it.
- **By hand:** a second display, the question before clearing, dragging the slider, saving a comparison, and logins on
  real sites, including those that sign in through another window.
- **A certificate that this Mac trusts.** That needs a change to the keychain, so only the refusal was checked.
- **A real coding agent** taking a page's errors; the tests stand in for its pane.
- **The packaged app.** `Info.plist` now allows plain `http` in web content; no bundle was built or opened.
- **The network lock against names.** The test counts requests to this Mac, and looked at no DNS traffic.
- tmux passthrough.
- Intel Macs, and macOS other than 26.5.2.

## Known limits

- A restart is not noticed when another process keeps the socket, as with some Python reloaders, nor when another
  user runs the server.
- Sites that open their sign-in window only after waiting for a server are refused.
- WebKit gives no file or line for uncaught errors on pages opened as files.
- Find does not look into frames or shadow trees. Comparing does not restore parts that scroll by themselves.
- No downloads or uploads. `confirm` and `prompt` in a page are answered with no.

## In real windows, 2 January 2027

`make browser-check` ran in real windows on Apple Silicon for the first time, and found what the windowless tests
could not. Fixed: Command-click ignored an address that was only text; a page's window came back beside its saved
place; no window had the keyboard after the clear-data question, and sometimes after a page went back to the sidebar;
Command-F never reached the find bar, as WebKit took it; a project's page was not restored at all, as its window did
not exist yet. Failures with "front gave other" came from test programs of other worktrees that took the keyboard.

Open: three times in about 90 runs Kiwi did not answer for 20 seconds after Command-Option-O in the page's own
window, each time while such programs were running. It did not happen in 42 later runs, 12 of them with a program that
tried to take the keyboard. The cause is not known. The check now leaves `*.no-answer.txt`, with every thread's stack.

On GitHub's macOS 15, WebKit refuses a link to a file outside the opened folder without telling Kiwi, so the page stays
and no words appear. The file is not opened on either version.
