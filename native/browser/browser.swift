// The browser preview: a web view on the right of a window or in one of its own, for a page, a local file or HTML
// that a command prints.
// It is a library of its own, so Kiwi loads WebKit only when the first preview opens. What to open is decided in
// src/kiwi/app/browser.lua; this file shows it and holds the page to what it may do.
//
// Pages are not trusted. They get no camera, microphone or downloads, no other apps and no files but those beside the
// one opened. Web pages keep cookies and logins in a store of Kiwi's own, unless the settings or the page's menu say
// otherwise; files and streamed HTML never see it. Streamed HTML has no network until somebody allows it. Nothing here sends
// anything a page says to the terminal.
import AppKit
import Network
import WebKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

struct BrowserStyle: Decodable { var device = "fit", reload = true, keep = true, inspector = true, popups = true }
/// `kind`: web, file or stream. `root`: the folder a file may load from; nil means the file alone.
struct BrowserTarget: Decodable { var window: Int, kind: String, url: String?, path: String?, root: String?, pipe: String?, title: String?, network: Bool?, `private`: Bool?, ask: Bool?, device: String? }

private let streamScheme = "kiwi-stream"
private let devices: [(name: String, title: String, width: CGFloat)] = [("fit", "As Wide as the Preview", 0), ("phone", "Phone, 390", 390), ("tablet", "Tablet, 820", 820), ("laptop", "Laptop, 1280", 1280), ("desktop", "Desktop, 1920", 1920)]

@MainActor final class BrowserModel {
  var style = BrowserStyle(), choices: [String] = [], handed: UnsafeMutablePointer<CChar>?
  let panels = NSHashTable<BrowserPanel>.weakObjects()
  // The checks replace these, as they show no window.
  var pasteboard = NSPasteboard.general
  var opened: (URL) -> Void = { NSWorkspace.shared.open($0) }
  var isKey: (NSWindow) -> Bool = { $0.isKeyWindow }
  var present: (NSWindow, Bool) -> Void = { window, key in if key { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) } }
  var remembersFrames = true
  /// Cookies and logins, apart from those of any browser or other app. The checks name a store of their own.
  lazy var kept = WKWebsiteDataStore(forIdentifier: ProcessInfo.processInfo.environment["KIWI_BROWSER_STORE"].flatMap(UUID.init(uuidString:)) ?? UUID(uuidString: "6B697769-0000-4000-8000-70726576696E")!)
  /// Asks first, in a sheet on the window.
  func askToClear(on window: NSWindow) {
    let alert = NSAlert()
    alert.messageText = "Clear all website data?"
    alert.informativeText = "Removes the cookies, logins and files that pages left in Kiwi's preview. You will be signed out there. Your browser is not affected."
    alert.addButton(withTitle: "Clear Data").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { [weak window] answer in MainActor.assumeIsolated {
      if answer == .alertFirstButtonReturn { browser.clear() }
      browser.keepKey(window)
    } }
  }
  /// Once a sheet or a window has closed, AppKit can leave no window with the keyboard.
  func keepKey(_ window: NSWindow?) { DispatchQueue.main.async { [weak window] in MainActor.assumeIsolated { if NSApp.isActive, NSApp.keyWindow == nil { window?.makeKey() } } } }
  func clear() {
    kept.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { MainActor.assumeIsolated {
      for panel in browser.panels.allObjects where panel.signedIn && panel.web != nil { panel.load() }
      browser.cleared += 1
    } }
  }
  var cleared = 0
  func report(_ choice: String) { choices.append(choice); glfwPostEmptyEvent() }
  func forget(_ choice: String) { choices.removeAll { $0 == choice } }
  func hand(_ text: String) -> UnsafePointer<CChar>? { free(handed); handed = strdup(text); return UnsafePointer(handed) }
}
@MainActor let browser = BrowserModel()

func json(_ value: Any) -> String {
  (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
}

// MARK: - HTML from a command

/// What a command prints, read from a socket as it comes and kept, so a reload shows it again.
/// A named pipe would be simpler, but macOS does not tell its reader when the writer is gone.
@MainActor final class BrowserStream: NSObject, WKURLSchemeHandler {
  static let maximum = 64 * 1024 * 1024
  private(set) var bytes = Data(), finished = false, cut = false
  private var source: DispatchSourceRead?, tasks: [ObjectIdentifier: WKURLSchemeTask] = [:]
  var network: Bool, changed: () -> Void = {}

  init?(pipe: String, network: Bool) {
    self.network = network
    super.init()
    let file = socket(AF_UNIX, SOCK_STREAM, 0)
    guard file >= 0 else { return nil }
    var place = sockaddr_un(), user = uid_t(), group = gid_t()
    place.sun_family = sa_family_t(AF_UNIX)
    let room = MemoryLayout.size(ofValue: place.sun_path)
    guard pipe.utf8.count < room else { close(file); return nil }
    withUnsafeMutableBytes(of: &place.sun_path) { $0.copyBytes(from: pipe.utf8) }
    let connected = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(file, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    guard connected == 0, getpeereid(file, &user, &group) == 0, user == getuid() else { close(file); return nil }
    _ = fcntl(file, F_SETFL, O_NONBLOCK); _ = fcntl(file, F_SETFD, FD_CLOEXEC)
    let source = DispatchSource.makeReadSource(fileDescriptor: file, queue: .main)
    source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.read(file) } }
    source.setCancelHandler { close(file) }
    source.resume()
    self.source = source
  }
  private func read(_ file: Int32) {
    var block = [UInt8](repeating: 0, count: 65536)
    let count = Darwin.read(file, &block, block.count)
    if count > 0 {
      let data = Data(block[0..<count])
      bytes.append(data)
      for task in tasks.values { task.didReceive(data) }
      if bytes.count >= Self.maximum { cut = true; stop() }
    } else if count == 0 || errno != EAGAIN && errno != EINTR { stop() }
  }
  /// The command gets an error when it writes more.
  func stop() {
    guard !finished else { return }
    finished = true
    source?.cancel(); source = nil
    for task in tasks.values { task.didFinish() }
    tasks = [:]
    changed()
  }
  func webView(_ view: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url, url.path == "/" || url.path.isEmpty else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
    var headers = ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "X-DNS-Prefetch-Control": network ? "on" : "off"]
    if !network { headers["Content-Security-Policy"] = "default-src 'unsafe-inline' 'unsafe-eval' data: blob:; connect-src data: blob:; form-action 'none'; base-uri 'none'" }
    task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    if !bytes.isEmpty { task.didReceive(bytes) }
    if finished { task.didFinish() } else { tasks[ObjectIdentifier(task)] = task }
  }
  func webView(_ view: WKWebView, stop task: WKURLSchemeTask) { tasks[ObjectIdentifier(task)] = nil }
}

// MARK: - Watching a folder and a server

/// Says when a file a page could use changes below a folder.
final class BrowserFiles {
  private var stream: FSEventStreamRef?
  private let only: String?, root: String, changed: () -> Void
  private static let kinds: Set<String> = ["html", "htm", "xhtml", "css", "js", "mjs", "json", "svg", "xml", "png", "jpg", "jpeg", "gif", "webp", "avif", "ico", "woff", "woff2", "ttf", "otf", "wasm", "pdf", "txt", "md", "mp4", "webm", "mp3"]
  /// `only`: a single file, for a page that may use no other.
  init?(root: String, file: String, alone: Bool, changed: @escaping () -> Void) {
    self.root = root; only = alone ? file : nil; self.changed = changed
    var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
      let watcher = Unmanaged<BrowserFiles>.fromOpaque(info!).takeUnretainedValue()
      let names = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
      if names.contains(where: watcher.matters) { watcher.changed() }
    }
    guard let stream = FSEventStreamCreate(nil, callback, &context, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05,
      FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)) else { return nil }
    self.stream = stream
    FSEventStreamSetDispatchQueue(stream, .main)
    FSEventStreamStart(stream)
  }
  func matters(_ path: String) -> Bool {
    if let only { return path == only }
    let below = path.dropFirst(root.count)
    if below.contains("/node_modules/") || below.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { return false }
    return Self.kinds.contains((path as NSString).pathExtension.lowercased())
  }
  deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}

/// Notices that a server on this Mac ended and that it answers again. It asks the server nothing while it runs: it
/// waits for the processes that hold the port to exit or to take another socket for it, as one that restarts inside its
/// process does, and only then tries the port.
@MainActor final class BrowserServer {
  let host: String, port: UInt16
  private var exits: [DispatchSourceProcess] = [], sockets: [pid_t: UInt64] = [:], look: Timer?, timer: Timer?, attempt: NWConnection?, wait = 0.25
  private let ended: () -> Void, back: () -> Void
  init(host: String, port: UInt16, ended: @escaping () -> Void, back: @escaping () -> Void) { self.host = host; self.port = port; self.ended = ended; self.back = back }

  static func isLocal(_ host: String) -> Bool {
    let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
    return name == "localhost" || name.hasSuffix(".localhost") || name == "::1" || name == "0.0.0.0" || name.hasPrefix("127.")
  }
  func watch() {
    let port = self.port
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let holders = Self.holders(port)
      DispatchQueue.main.async { MainActor.assumeIsolated {
        guard let self, self.timer == nil, self.attempt == nil else { return }
        self.exits.forEach { $0.cancel() }
        self.wait = 0.25; self.sockets = holders
        self.exits = holders.keys.map { process in
          let source = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: .main)
          source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.ended(); self?.poll() } }
          source.resume()
          return source
        }
        self.look?.invalidate(); self.look = nil
        guard !holders.isEmpty else { return }
        let look = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
          guard let self, self.sockets.contains(where: { Self.socket(of: $0.key, self.port) != $0.value }) else { return }
          self.ended(); self.poll()
        } }
        look.tolerance = 0.5; RunLoop.main.add(look, forMode: .common); self.look = look
      } }
    }
  }
  func poll() {
    exits.forEach { $0.cancel() }; exits = []; look?.invalidate(); look = nil
    guard timer == nil, attempt == nil else { return }
    let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.timer = nil; self?.knock() } }
    timer.tolerance = wait / 5
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    wait = min(2, wait * 1.5)
  }
  private func knock() {
    let attempt = NWConnection(host: NWEndpoint.Host(host == "0.0.0.0" ? "127.0.0.1" : host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    self.attempt = attempt
    attempt.stateUpdateHandler = { [weak self, weak attempt] state in MainActor.assumeIsolated {
      guard let self, let attempt, self.attempt === attempt else { return }
      switch state {
      case .ready: attempt.cancel(); self.attempt = nil; self.back()
      case .waiting, .failed: attempt.cancel(); self.attempt = nil; self.poll()
      default: break
      }
    } }
    attempt.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak attempt] in MainActor.assumeIsolated { // one that hangs must not end the trying
      guard let self, let attempt, self.attempt === attempt else { return }
      attempt.cancel(); self.attempt = nil; self.poll()
    } }
  }
  func stop() { exits.forEach { $0.cancel() }; exits = []; look?.invalidate(); look = nil; timer?.invalidate(); timer = nil; attempt?.cancel(); attempt = nil }

  /// The processes of this user that listen on a port, each with a number for its socket.
  nonisolated static func holders(_ port: UInt16) -> [pid_t: UInt64] {
    var all = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
    let count = Int(proc_listallpids(&all, Int32(all.count * MemoryLayout<pid_t>.size)))
    var found: [pid_t: UInt64] = [:]
    for process in all.prefix(max(0, count)) where process > 0 && process != getpid() { found[process] = socket(of: process, port) }
    return found
  }
  nonisolated static func socket(of process: pid_t, _ port: UInt16) -> UInt64? {
    let size = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
    if size <= 0 { return nil }
    var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
    let used = Int(proc_pidinfo(process, PROC_PIDLISTFDS, 0, &files, size)) / MemoryLayout<proc_fdinfo>.stride
    for file in files.prefix(max(0, used)) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
      var facts = socket_fdinfo(), wanted = Int32(MemoryLayout<socket_fdinfo>.size)
      wanted = proc_pidfdinfo(process, file.proc_fd, PROC_PIDFDSOCKETINFO, &facts, wanted)
      guard wanted > 0, facts.psi.soi_kind == Int32(SOCKINFO_TCP), facts.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
      if UInt16(bigEndian: UInt16(truncatingIfNeeded: facts.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport)) == port { return facts.psi.soi_so }
    }
    return nil
  }
}

// MARK: - Parts of the sidebar

/// Covers the page when there is none to show.
final class BrowserNotice: NSView {
  let symbol = NSImageView(), title = NSTextField(labelWithString: ""), detail = NSTextField(wrappingLabelWithString: ""), button = NSButton(title: "", target: nil, action: nil), wheel = NSProgressIndicator()
  override var isFlipped: Bool { true }
  override init(frame: NSRect) {
    super.init(frame: frame)
    title.font = .systemFont(ofSize: 15, weight: .semibold); title.alignment = .center; title.lineBreakMode = .byTruncatingMiddle
    detail.font = .systemFont(ofSize: 12); detail.textColor = .secondaryLabelColor; detail.alignment = .center; detail.isSelectable = true
    symbol.contentTintColor = .tertiaryLabelColor; symbol.imageScaling = .scaleNone
    button.bezelStyle = .push; button.controlSize = .regular
    wheel.style = .spinning; wheel.controlSize = .small; wheel.isDisplayedWhenStopped = false
    for part in [symbol, title, detail, button, wheel] as [NSView] { addSubview(part) }
  }
  required init?(coder: NSCoder) { nil }
  func say(_ name: String, _ heading: String, _ words: String, button label: String?, waits: Bool) {
    symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 30, weight: .regular))
    title.stringValue = heading; detail.stringValue = words
    button.title = label ?? ""; button.isHidden = label == nil
    if waits { wheel.startAnimation(nil) } else { wheel.stopAnimation(nil) }
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(heading + ". " + words)
    needsLayout = true; needsDisplay = true
  }
  override func layout() {
    super.layout()
    let width = min(340, bounds.width - 32), left = (bounds.width - width) / 2
    detail.preferredMaxLayoutWidth = width
    let high = ceil(detail.sizeThatFits(NSSize(width: width, height: 400)).height)
    var y = max(16, (bounds.height - (44 + 24 + high + 52)) / 2 - 20)
    symbol.frame = NSRect(x: left, y: y, width: width, height: 38); y += 46
    title.frame = NSRect(x: left, y: y, width: width, height: 20); y += 26
    detail.frame = NSRect(x: left, y: y, width: width, height: high); y += high + 14
    button.sizeToFit()
    button.setFrameOrigin(NSPoint(x: (bounds.width - button.frame.width) / 2, y: y))
    wheel.frame = NSRect(x: (bounds.width - 16) / 2, y: button.isHidden ? y : y + button.frame.height + 12, width: 16, height: 16)
  }
  override func draw(_ dirty: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
}

/// The left edge, which changes the width.
private final class BrowserEdge: NSView {
  override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {
    guard let content = window?.contentView, let panel = superview as? BrowserPanel else { return }
    browser.report("width \(Int((panel.frame.maxX - content.convert(event.locationInWindow, from: nil).x).rounded()))")
  }
}

/// The address field: Escape gives the keyboard back to the page.
private final class BrowserAddress: NSTextField {
  override func becomeFirstResponder() -> Bool {
    let taken = super.becomeFirstResponder()
    if taken { currentEditor()?.selectAll(nil) }
    return taken
  }
}

/// The content controller keeps its handlers, so it gets one that does not keep the panel.
private final class BrowserListener: NSObject, WKScriptMessageHandler {
  weak var panel: BrowserPanel?
  init(_ panel: BrowserPanel) { self.panel = panel }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let parts = message.body as? [String], parts.count == 4, message.webView === panel?.web else { return }
    panel?.heard(parts[0], parts[1], parts[2], Int(parts[3]) ?? 0)
  }
}

// What a page writes to its console, for the list of errors. A page can write anything here, so it is only ever shown.
private let consoleScript = """
(()=>{const post=window.webkit&&webkit.messageHandlers&&webkit.messageHandlers.kiwiConsole;if(!post)return;
const send=(kind,text,file,line)=>{try{post.postMessage([kind,String(text).slice(0,2048),String(file||'').slice(0,1024),String(line||0)])}catch(e){}};
const show=v=>{if(v instanceof Error)return v.stack&&v.stack.includes(v.message)?v.stack:v.name+': '+v.message;if(typeof v==='object'&&v)try{return JSON.stringify(v)}catch(e){}return String(v)};
const from=stack=>{for(const row of String(stack||'').split('\\n')){const m=/((?:https?|file|kiwi-stream|blob):.*?):(\\d+)(?::\\d+)?$/.exec(row);if(m)return [m[1],m[2]]}return ['',0]};
const where=v=>v instanceof Error?(v.sourceURL?[v.sourceURL,v.line]:from(v.stack)):null;
for(const kind of ['error','warn']){const old=console[kind];console[kind]=function(...all){send(kind,all.map(show).join(' '),...(all.map(where).find(Boolean)||from(new Error().stack)));return old.apply(this,all)}}
addEventListener('error',e=>{const t=e.target;if(t&&t!==window&&(t.src||t.href))send('error','Could not load '+(t.src||t.href),document.URL,0);else if(e.message==='Script error.'&&!e.filename)send('error','Script error. WebKit hides the details: the script is from another address, or beside a page opened as a file.','',0);else send('error',e.message||'Error',e.filename,e.lineno)},true);
addEventListener('unhandledrejection',e=>send('error','Unhandled rejection: '+show(e.reason),...(where(e.reason)||['',0])));
addEventListener('securitypolicyviolation',e=>send('blocked',e.blockedURI||'','',0))})()
"""
// Content rules do not cover peer connections.
private let offlineScript = "for(const name of ['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel','WebTransport'])try{Object.defineProperty(window,name,{value:undefined,configurable:false,writable:false})}catch(e){}"

// MARK: - A window of its own

/// The same panel, moved out of the sidebar. It belongs to the terminal window it came from, and closes with it.
@MainActor final class BrowserWindow: NSWindow, NSWindowDelegate {
  static let saved = ProcessInfo.processInfo.environment["KIWI_BROWSER_STORE"] == nil ? "KiwiPreview" : "KiwiPreviewCheck" // the checks leave yours alone
  init(_ home: NSWindow) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 960, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    isReleasedWhenClosed = false; isRestorable = false; tabbingMode = .disallowed
    collectionBehavior = [.fullScreenPrimary, .managed]
    minSize = NSSize(width: 320, height: 240)
    appearance = home.appearance
    delegate = self
    center()
    guard browser.remembersFrames else { return }
    setFrameUsingName(Self.saved) // AppKit keeps it on a display that is there
    guard !setFrameAutosaveName(Self.saved) else { return } // another page has the name: a little beside it
    setFrameOrigin(NSPoint(x: frame.minX + 24, y: frame.minY - 24))
  }
  var panel: BrowserPanel? { contentView?.subviews.lazy.compactMap { $0 as? BrowserPanel }.first }
  func windowShouldClose(_ sender: NSWindow) -> Bool { panel?.shut(); return panel == nil }
}

// MARK: - The sidebar

@MainActor final class BrowserPanel: NSVisualEffectView, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate {
  private let back = NSButton(), forward = NSButton(), again = NSButton(), errorsButton = NSButton(), device = NSButton(), outside = NSButton(), close = NSButton(), mark = NSButton(), pop = NSButton(), more = NSButton()
  private let address = BrowserAddress(), stripText = NSTextField(wrappingLabelWithString: ""), stripButton = NSButton(title: "", target: nil, action: nil)
  private let line = NSBox(), edge = BrowserEdge(), bar = NSView(), ring = NSView(), progress = NSView()
  let notice = BrowserNotice(), page = NSView()
  var find: BrowserFind?, lastSearch = ""
  var popup: BrowserPopup?, clicking: Date? // since when the page is dealing with a click
  private(set) var web: WKWebView?, target: BrowserTarget?, problem: String?, status = 0
  private(set) var errors: [BrowserError] = [], errorCount = 0
  var drawer: BrowserErrors?
  var kept: BrowserShot?, measuring: BrowserShot?, comparison: BrowserCompare? // `measuring`: the page has its size for a moment
  private var stream: BrowserStream?, files: BrowserFiles?, server: BrowserServer?, watches: [NSKeyValueObservation] = [], responder: NSKeyValueObservation?
  private var pending: Timer?, wanted: URL?, stripAction: (() -> Void)?, committed = false, setup = 0, settling = false, down = false, untitled: Timer? // `down`: waits for its server; `untitled`: loaded, but its title may be on its way
  private(set) var deviceName = browser.style.device, showing = true // `showing`: the notice and not a page
  override var isFlipped: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .sidebar; blendingMode = .withinWindow; state = .followsWindowActiveState
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Browser preview")
    for (button, symbol, label, action) in [(back, "chevron.left", "Back (⌘[)", #selector(goBack)), (forward, "chevron.right", "Forward (⌘])", #selector(goForward)), (again, "arrow.clockwise", "Reload (⌘R)", #selector(reload)),
      (errorsButton, "exclamationmark.triangle.fill", "Errors", #selector(showErrors)), (device, "ipad.and.iphone", "Page Width", #selector(showDevices)),
      (outside, "safari", "Open in Default Browser", #selector(openOutside)), (mark, "eye.slash", "Private Page", #selector(explainPrivate)),
      (pop, "macwindow.on.rectangle", "Move to Its Own Window", #selector(switchPlace)), (more, "ellipsis", "More", #selector(showMore)), (close, "xmark", "Close Preview", #selector(shut))] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
      button.isBordered = false; button.contentTintColor = .secondaryLabelColor; button.toolTip = label; button.setAccessibilityLabel(label)
      button.target = self; button.action = action
      addSubview(button)
    }
    errorsButton.contentTintColor = .systemOrange; errorsButton.isHidden = true; mark.isHidden = true
    address.placeholderString = "Address, port or file"; address.font = .systemFont(ofSize: 12); address.controlSize = .regular; address.bezelStyle = .roundedBezel
    address.usesSingleLineMode = true; address.cell?.isScrollable = true; address.cell?.lineBreakMode = .byTruncatingMiddle; address.delegate = self; address.setAccessibilityLabel("Address")
    stripText.font = .systemFont(ofSize: 11); stripText.textColor = .secondaryLabelColor; stripText.isSelectable = true; stripText.maximumNumberOfLines = 3
    stripButton.controlSize = .small; stripButton.bezelStyle = .push; stripButton.font = .systemFont(ofSize: 11); stripButton.target = self; stripButton.action = #selector(stripPressed)
    notice.button.target = self; notice.button.action = #selector(reload)
    line.boxType = .separator
    for part in [ring, progress, page] { part.wantsLayer = true }
    page.layer?.masksToBounds = true
    for part in [address, page, notice, stripText, stripButton, ring, progress, line, edge] as [NSView] { addSubview(part) }
    hideStrip()
    empty()
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    let width = bounds.width, narrow = width < 440
    line.isHidden = apart; edge.isHidden = apart; close.isHidden = apart
    device.isHidden = narrow; outside.isHidden = narrow // both are in the menu too
    line.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
    edge.frame = NSRect(x: 0, y: 0, width: 5, height: bounds.height)
    for (index, button) in [back, forward, again].enumerated() { button.frame = NSRect(x: 8 + CGFloat(index) * 26, y: 8, width: 24, height: 22) }
    var right = width - 8
    for button in [close, more, pop, outside, device, mark, errorsButton] where !button.isHidden { right -= 24; button.frame = NSRect(x: right, y: 8, width: 24, height: 22); right -= 2 }
    address.frame = NSRect(x: 90, y: 8, width: max(40, right - 94), height: 22)
    var bottom = bounds.height
    if !stripText.isHidden {
      stripButton.sizeToFit()
      let room = width - 28 - (stripButton.isHidden ? 0 : stripButton.frame.width + 8)
      stripText.preferredMaxLayoutWidth = room
      let high = min(48, max(stripButton.isHidden ? 14 : 20, ceil(stripText.sizeThatFits(NSSize(width: room, height: 60)).height)))
      bottom = bounds.height - high - 14
      stripText.frame = NSRect(x: 14, y: bottom + 7, width: room, height: high)
      stripButton.setFrameOrigin(NSPoint(x: width - 12 - stripButton.frame.width, y: bottom + 6 + (high - stripButton.frame.height) / 2))
    }
    let left: CGFloat = apart ? 0 : 1 // beside the divider, which its own window has not
    if let drawer {
      let high = min(320, max(200, ((bottom - 38) * 0.5).rounded()))
      bottom = max(38, bottom - high); drawer.frame = NSRect(x: left, y: bottom, width: width - left, height: high)
    }
    page.frame = NSRect(x: left, y: 38, width: width - left, height: max(0, bottom - 38))
    notice.frame = page.frame; comparison?.frame = page.frame
    layoutFind()
    ring.frame = NSRect(x: 1, y: 36, width: width - 1, height: 2)
    fitPage()
    showProgress()
    window?.invalidateCursorRects(for: edge)
  }
  /// The width the page believes it has. A page wider than the sidebar is drawn smaller.
  func fitPage() {
    guard let web, measuring == nil else { return }
    let wide = devices.first { $0.name == deviceName }?.width ?? 0, room = page.bounds.width
    guard room > 0 else { return }
    let shown = wide > 0 ? min(wide, room) : room, zoom = wide > room ? room / wide : 1
    web.frame = NSRect(x: ((room - shown) / 2).rounded(), y: 0, width: shown, height: page.bounds.height)
    if abs(web.pageZoom - zoom) > 0.0001 { web.pageZoom = zoom }
    page.layer?.backgroundColor = shown < room ? NSColor.underPageBackgroundColor.cgColor : nil
  }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsLayout = true; refreshRing() }
  private func showProgress() {
    let part = web?.estimatedProgress ?? 1, loading = web?.isLoading == true && part < 1
    progress.isHidden = !loading
    let left: CGFloat = apart ? 0 : 1
    progress.frame = NSRect(x: left, y: 36, width: (bounds.width - left) * part, height: 2)
    progress.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
  }

  // MARK: Opening

  /// False when a stream's pipe cannot be read.
  func open(_ next: BrowserTarget) -> Bool {
    var source: BrowserStream?
    if next.kind == "stream" {
      guard let pipe = next.pipe, let made = BrowserStream(pipe: pipe, network: next.network == true) else { return false }
      source = made
    }
    drop()
    target = next; stream = source
    source?.changed = { [weak self, weak source] in if source?.cut == true { self?.say("Only the first 64 MB are shown.") } }
    start()
    return true
  }
  /// Ends the page and everything that watches for it.
  private func drop() {
    setup += 1
    pending?.invalidate(); pending = nil
    files = nil; server?.stop(); server = nil
    watches = []
    if let web {
      web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil
      web.configuration.userContentController.removeAllScriptMessageHandlers()
      web.removeFromSuperview()
    }
    web = nil; measuring = nil
    endComparison()
    stream?.changed = {}; stream?.stop(); stream = nil
    find?.removeFromSuperview(); find = nil
    popup?.finish(); clicking = nil
    untitled?.invalidate(); untitled = nil
    forgetErrors(); problem = nil; status = 0; wanted = nil; settling = false; committed = false; down = false
    hideStrip()
  }
  /// Whether the page that is open has the kept cookies and logins; the settings may have changed since it opened.
  private(set) var signedIn = false
  /// Whether the next one will have them. A file or a stream never does, wherever its links lead.
  var keeps: Bool { browser.style.keep && target?.kind == "web" && target?.private != true }
  var offline: Bool { stream.map { !$0.network } ?? false }

  /// A new web view for the target. What it may do is fixed before it loads anything.
  private func start() {
    guard let target else { return }
    let mine = setup
    browser.forget("loaded \(target.window)") // that was the page before
    settling = true
    if let name = target.device { setDevice(name) }
    if target.ask == true || target.kind == "missing" { // from a project; the address loads once the user says so
      settling = false; wanted = target.url.flatMap { URL(string: $0) }
      if target.ask == true { notice.say("globe", wanted?.host(percentEncoded: false) ?? "A page", "This page was open when the project was saved.", button: "Open", waits: false) }
      else { notice.say("doc", target.title ?? "The page", "This file was open when the project was saved. It is no longer there.", button: nil, waits: false) }
      notice.isHidden = false; showing = true
      refresh()
      return
    }
    notice.isHidden = true; showing = false
    refresh()
    guard let rules = Self.rules(target, offline: offline) else { load(target, rules: nil); return }
    // Without its rules the page is not loaded at all.
    let store = WKContentRuleListStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("io.github.gongahkia.kiwi.rules"))
    guard let store else { failed("exclamationmark.triangle", "This page cannot be shown", "Kiwi could not limit what it loads.", waits: false); return }
    store.compileContentRuleList(forIdentifier: "preview", encodedContentRuleList: rules) { [weak self] list, _ in MainActor.assumeIsolated {
      guard let self, self.setup == mine else { return }
      guard let list else { self.failed("exclamationmark.triangle", "This page cannot be shown", "Kiwi could not limit what it loads.", waits: false); return }
      self.load(target, rules: list)
    } }
  }
  /// What the page may load. WebKit's own limit on a file's folder (allowingReadAccessTo) does not hold for an app without a sandbox.
  private static func rules(_ target: BrowserTarget, offline: Bool) -> String? {
    func rule(_ filter: String, _ action: String) -> [String: Any] { ["trigger": ["url-filter": filter], "action": ["type": action]] }
    if offline { return json([rule(".*", "block")] + ["data", "blob", "about", streamScheme].map { rule("^\($0):", "ignore-previous-rules") }) }
    guard target.kind == "file", let path = target.path else { return nil }
    let place = URL(fileURLWithPath: target.root ?? path, isDirectory: target.root != nil).absoluteString
    let filter = "^" + place.map { "\\.+*?()[]{}|^$".contains($0) ? "\\\($0)" : String($0) }.joined()
    // Pages and frames are left to the policy below, which can say why one stays shut.
    var others = rule("^file:", "block")
    others["trigger"] = ["url-filter": "^file:", "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "ping", "fetch", "websocket", "other"]] as [String: Any]
    return json([others] + (target.root != nil ? [rule(filter, "ignore-previous-rules")] : [rule(filter + "$", "ignore-previous-rules"), rule(filter + "[?#].*", "ignore-previous-rules")]))
  }
  private func load(_ target: BrowserTarget, rules: WKContentRuleList?) {
    let setting = WKWebViewConfiguration(), controller = setting.userContentController
    signedIn = keeps
    setting.websiteDataStore = signedIn ? browser.kept : .nonPersistent()
    setting.preferences.javaScriptCanOpenWindowsAutomatically = false
    setting.preferences.isElementFullscreenEnabled = false
    setting.mediaTypesRequiringUserActionForPlayback = .all
    setting.allowsAirPlayForMediaPlayback = false
    setting.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
    if browser.style.inspector, setting.preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) { setting.preferences.setValue(true, forKey: "developerExtrasEnabled") }
    controller.addUserScript(WKUserScript(source: consoleScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    controller.add(BrowserListener(self), name: "kiwiConsole")
    controller.addUserScript(WKUserScript(source: browserClicks, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: browserWorld))
    controller.add(BrowserClicks(self), contentWorld: browserWorld, name: "kiwiClick")
    if let stream { setting.setURLSchemeHandler(stream, forURLScheme: streamScheme) }
    if let rules {
      controller.add(rules)
    }
    if offline {
      controller.addUserScript(WKUserScript(source: offlineScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
      // A third lock: whatever gets past the two above is sent to a proxy that is not there.
      var nowhere = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 1))
      nowhere.allowFailover = false
      setting.websiteDataStore.proxyConfigurations = [nowhere]
    }
    let web = WKWebView(frame: page.bounds, configuration: setting)
    web.navigationDelegate = self; web.uiDelegate = self
    web.allowsMagnification = true; web.allowsBackForwardNavigationGestures = true; web.allowsLinkPreview = false
    if browser.style.inspector { web.isInspectable = true }
    self.web = web
    page.addSubview(web)
    watches = [web.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.showProgress() } },
      web.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }, web.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.titled() } },
      web.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } },
      web.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }, web.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.refresh() } }]
    fitPage()
    switch target.kind {
    case "file":
      let file = URL(fileURLWithPath: target.path!)
      web.loadFileURL(file, allowingReadAccessTo: target.root.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? file)
      watchFiles()
    case "stream": web.load(URLRequest(url: URL(string: "\(streamScheme)://page/")!))
    default:
      guard let url = target.url.flatMap({ URL(string: $0) }) else { failed("exclamationmark.triangle", "This is not an address", target.url ?? "", waits: false); return }
      wanted = url
      web.load(URLRequest(url: url))
    }
    refresh()
  }
  private func watchFiles() {
    files = nil
    guard browser.style.reload, let target, target.kind == "file", let path = target.path else { return }
    files = BrowserFiles(root: target.root ?? (path as NSString).deletingLastPathComponent, file: path, alone: target.root == nil) { [weak self] in MainActor.assumeIsolated { self?.later() } }
  }
  /// Editors write a file in several steps.
  private func later() {
    pending?.invalidate()
    let timer = Timer(timeInterval: 0.08, repeats: false) { [weak self] _ in MainActor.assumeIsolated {
      guard let self, let path = self.target?.path, FileManager.default.fileExists(atPath: path) else { return }
      self.reload()
    } }
    RunLoop.main.add(timer, forMode: .common)
    pending = timer
  }
  func style() {
    if files == nil || !browser.style.reload { watchFiles() }
    if !browser.style.reload { server?.stop(); server = nil }
  }
  func setDevice(_ name: String) { guard devices.contains(where: { $0.name == name }) else { return }; deviceName = name; needsLayout = true }

  // MARK: What the page may do

  private func inside(_ url: URL) -> Bool {
    guard let target, target.kind == "file", let path = target.path else { return false }
    let real = url.resolvingSymlinksInPath().standardizedFileURL.path
    guard let root = target.root else { return real == URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
    return real.hasPrefix(base + "/") || real == base
  }
  // The same as .allow, but a link that an app has claimed stays here.
  static let here = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow

  func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
    let url = action.request.url, scheme = url?.scheme?.lowercased() ?? "", main = action.targetFrame?.isMainFrame ?? true
    if action.shouldPerformDownload { say("Kiwi's preview downloads nothing."); decisionHandler(.cancel); return }
    switch scheme {
    case "http", "https":
      if offline { blocked(); decisionHandler(.cancel); return }
      if main { wanted = url }
      decisionHandler(Self.here)
    case "about", "data", "blob": decisionHandler(.allow)
    case "file": let allowed = url.map(inside) ?? false; if !allowed { say("This file is outside the folder that was opened.") }; decisionHandler(allowed ? .allow : .cancel)
    case streamScheme: decisionHandler(target?.kind == "stream" ? .allow : .cancel)
    default:
      if main || action.navigationType == .linkActivated { say("Kiwi opens no other apps from a page (\(scheme.prefix(24)):).") }
      decisionHandler(.cancel)
    }
  }
  func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
    let http = response.response as? HTTPURLResponse
    if response.isForMainFrame { status = http?.statusCode ?? 0 }
    let attached = http?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
    guard !response.canShowMIMEType || attached else { decisionHandler(.allow); return }
    decisionHandler(.cancel)
    if response.isForMainFrame { say("This is a file to download, and Kiwi's preview downloads nothing.", button: "Open in Browser") { [weak self] in self?.openOutside() } }
  }
  /// A link that wants a new window opens here instead; a script gets a small one for a click of the user's.
  func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if action.navigationType == .linkActivated { view.load(action.request); return nil }
    return makePopup(configuration, windowFeatures)
  }
  func webView(_ view: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
    decisionHandler(.deny)
    say("This page asked for the camera or microphone. Kiwi never allows that.")
  }
  func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) { say("The page says: " + message.prefix(300)); completionHandler() }
  func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) { say("The page asked, and Kiwi answered no: " + message.prefix(300)); completionHandler(false) }
  func webView(_ view: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) { say("The page asked, and Kiwi gave no answer: " + prompt.prefix(300)); completionHandler(nil) }
  func webViewDidClose(_ view: WKWebView) {}

  private func blocked() {
    guard offline else { return }
    say("The network is off for HTML from a command.", button: "Allow") { [weak self] in self?.allowNetwork() }
  }
  /// The same HTML again, in a view that may use the network.
  @objc func allowNetwork() {
    guard let stream, let target else { return }
    let changed = stream.changed
    self.stream = nil
    drop()
    stream.network = true; stream.changed = changed
    self.stream = stream; self.target = target
    start()
  }

  // MARK: Loading and failing

  func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { untitled?.invalidate(); untitled = nil; settling = true; refresh() }
  func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
    forgetErrors(); problem = nil; committed = true
    popup?.finish() // it belonged to the page before
    notice.isHidden = true; showing = false
    page.isHidden = false
    if stripAction == nil { hideStrip() }
    refresh()
  }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
    down = false
    watchServer()
    if (view.title ?? "").isEmpty { // on a busy Mac the title comes a moment after the page
      untitled?.invalidate()
      untitled = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.settled() } }
    } else { settled() }
    find?.look(0)
  }
  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fell(error as NSError) }
  func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fell(error as NSError) }
  func webViewWebContentProcessDidTerminate(_ view: WKWebView) { failed("bolt.trianglebadge.exclamationmark", "This page stopped working", "Its process ended.", waits: false) }

  private func local(_ url: URL?) -> (host: String, port: UInt16)? {
    guard let url, let host = url.host(percentEncoded: false), BrowserServer.isLocal(host), url.scheme == "http" || url.scheme == "https" else { return nil }
    return (host, UInt16(exactly: url.port ?? (url.scheme == "https" ? 443 : 80)) ?? 80)
  }
  private func serverFor(_ place: (host: String, port: UInt16)) -> BrowserServer {
    if let server, server.host == place.host, server.port == place.port { return server }
    server?.stop()
    let made = BrowserServer(host: place.host, port: place.port, ended: { [weak self] in
      guard let self else { return }
      self.say("The server stopped. The page reloads when it is back.")
      self.waits(self.wanted ?? self.web?.url)
    }, back: { [weak self] in
      guard let self else { return }
      self.hideStrip()
      if let url = self.wanted ?? self.web?.url { self.web?.load(URLRequest(url: url)) }
    })
    server = made
    return made
  }
  private func watchServer() {
    guard browser.style.reload, let place = local(web?.url) else { server?.stop(); server = nil; return }
    wanted = web?.url
    serverFor(place).watch()
  }
  private func fell(_ error: NSError) {
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && error.code == 102 { settled(); return } // another load, or one Kiwi refused
    if error.domain == "WebKitErrorDomain" && error.code == 104 || target?.kind == "file" && committed && error.domain != NSURLErrorDomain { // the rules above, or WebKit's own
      if offline { blocked() } else { say("This file is outside the folder that was opened.") }
      settled(); return
    }
    let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? wanted, name = url?.host(percentEncoded: false) ?? "the page"
    if [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost].contains(error.code), let place = local(url) {
      let again = browser.style.reload
      failed("powerplug", "Nothing answers at \(place.host):\(place.port)", again ? "The page opens as soon as the server is up." : "Start the server, then try again.", waits: again)
      if again { serverFor(place).poll() }
      waits(url)
      return
    }
    server?.stop(); server = nil
    switch error.code {
    case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorSecureConnectionFailed, NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired:
      failed("lock.trianglebadge.exclamationmark", "\(name) cannot prove who it is", "Its certificate is not trusted, and Kiwi never skips that check." + (local(url) != nil ? " For a server of your own, make a certificate that this Mac trusts, for example with mkcert." : ""), waits: false)
    case NSURLErrorCannotFindHost: failed("questionmark.circle", "There is no server called \(name)", "Check the address.", waits: false)
    case NSURLErrorNotConnectedToInternet: failed("wifi.slash", "No internet connection", "\(name) cannot be reached.", waits: false)
    default: failed("exclamationmark.triangle", "This page cannot be opened", error.localizedDescription, waits: false)
    }
  }
  private func waits(_ url: URL?) { down = true; if let url { browser.report("waiting \(target?.window ?? 0) \(url.absoluteString)") } }
  /// An address on this Mac that a command printed while nothing answers here. Offered only if something answers there.
  func offer(_ text: String) {
    guard let url = URL(string: text), let place = local(url), let port = NWEndpoint.Port(rawValue: place.port), down else { return }
    let mine = setup, probe = NWConnection(host: NWEndpoint.Host(place.host == "0.0.0.0" ? "127.0.0.1" : place.host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))), port: port, using: .tcp)
    probe.stateUpdateHandler = { [weak self] state in MainActor.assumeIsolated {
      switch state {
      case .ready:
        probe.stateUpdateHandler = nil; probe.cancel()
        guard let self, self.setup == mine, self.down else { return }
        self.say("A server answers at \(place.host):\(place.port).", button: "Open") { [weak self] in if let self { browser.report("open \(self.target?.window ?? 0) \(text)") } }
      case .waiting, .failed: probe.stateUpdateHandler = nil; probe.cancel()
      default: break
      }
    } }
    probe.start(queue: .main)
  }
  private func failed(_ symbol: String, _ title: String, _ detail: String, waits: Bool) {
    problem = title + ". " + detail
    notice.say(symbol, title, detail, button: "Try Again", waits: waits)
    notice.isHidden = false; page.isHidden = true; showing = true
    settled()
  }
  private func empty() {
    notice.say("globe", "Preview", "Type an address, a port such as 3000, or a file.\nIn the shell: kiwi browse page.html", button: nil, waits: false)
    notice.isHidden = false; showing = true
  }
  private func titled() {
    if untitled != nil, web?.title?.isEmpty == false { settled() } else { refresh() }
  }
  private func settled() {
    untitled?.invalidate(); untitled = nil
    settling = false
    refresh()
    if comparison != nil { if showing { endComparison() } else { comparePage() } }
    if let window = target?.window { browser.report("loaded \(window)") }
  }

  // MARK: The bar

  var shownAddress: String {
    if target?.kind == "stream", web?.url?.scheme == streamScheme || web?.url == nil { return target?.title ?? "Output of a command" }
    let url = problem != nil ? wanted ?? web?.url : web?.url ?? wanted
    if let url, url.isFileURL { return (url.path as NSString).abbreviatingWithTildeInPath }
    return url?.absoluteString ?? target?.path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
  }
  private func refresh() {
    back.isEnabled = web?.canGoBack == true; forward.isEnabled = web?.canGoForward == true
    again.isEnabled = target != nil
    outside.isEnabled = outsideURL != nil
    device.contentTintColor = deviceName == "fit" ? .secondaryLabelColor : .controlAccentColor
    let busy = web?.isLoading == true && target?.kind != "stream"
    again.image = NSImage(systemSymbolName: busy ? "xmark.circle" : "arrow.clockwise", accessibilityDescription: busy ? "Stop" : "Reload")?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
    again.toolTip = busy ? "Stop (⌘.)" : "Reload (⌘R)"
    let hidden = !(browser.style.keep && target?.kind == "web" && target?.private == true)
    if mark.isHidden != hidden { mark.isHidden = hidden; needsLayout = true }
    if apart {
      let title = web?.title ?? ""
      window?.title = !title.isEmpty && problem == nil ? title : target == nil ? "Preview" : shownAddress
    }
    if address.currentEditor() == nil { address.stringValue = shownAddress; address.toolTip = web?.title.flatMap { $0.isEmpty ? nil : $0 } }
    showProgress()
  }
  func heard(_ kind: String, _ text: String, _ file: String, _ line: Int) {
    if kind == "blocked" { blocked(); return }
    guard kind == "error" || kind == "warn" else { return }
    errors.append(BrowserError(kind: kind, text: text, file: file, line: max(0, line)))
    if errors.count > 200 { errors.removeFirst() }
    if kind == "error" { errorCount += 1 }
    if kind == "error" && errorsButton.isHidden { errorsButton.isHidden = false; needsLayout = true }
    errorsButton.toolTip = errorCount == 1 ? "1 error" : "\(errorCount) errors"; errorsButton.setAccessibilityLabel(errorsButton.toolTip)
    drawer?.changed()
  }
  private func forgetErrors() { errors = []; errorCount = 0; drawer?.changed(); if !errorsButton.isHidden { errorsButton.isHidden = true; needsLayout = true } }
  func say(_ words: String, button: String? = nil, action: (() -> Void)? = nil) {
    stripText.stringValue = words; stripText.isHidden = false
    stripButton.title = button ?? "OK"; stripButton.isHidden = false
    stripAction = action
    needsLayout = true
  }
  private func hideStrip() { stripText.isHidden = true; stripButton.isHidden = true; stripAction = nil; needsLayout = true }
  @objc private func stripPressed() { let action = stripAction; hideStrip(); action?() }
  var stripWords: String { stripText.isHidden ? "" : stripText.stringValue }

  @objc private func goBack() { web?.goBack() }
  @objc private func goForward() { web?.goForward() }
  @objc func reload() {
    guard let target else { return }
    if web?.isLoading == true && target.kind != "stream" && !showing { web?.stopLoading(); return }
    load()
  }
  func load() {
    guard let target, target.kind != "missing" else { return }
    if target.ask == true { if let url = target.url { browser.report("open \(target.window) \(url)") }; return }
    settling = true
    if let web, problem == nil, web.url != nil { web.reload(); return }
    if let web, let wanted { web.load(URLRequest(url: wanted)); return }
    let stream = self.stream
    self.stream = nil
    drop()
    self.target = target; self.stream = stream
    start()
  }
  private var outsideURL: URL? {
    guard let url = problem != nil ? wanted ?? web?.url : web?.url ?? wanted else { return nil }
    return ["http", "https", "file"].contains(url.scheme) ? url : nil
  }
  @objc private func openOutside() { if let url = outsideURL { browser.opened(url) } }
  @objc private func switchPlace() { browser.report("move \(target?.window ?? place)") }
  @objc private func explainPrivate() { say("This page sees none of your logins, and forgets its own when it closes.") }
  @objc private func switchPrivate() {
    guard var next = target, next.kind == "web" else { return }
    next.private = next.private != true
    next.url = (problem != nil ? wanted ?? web?.url : web?.url ?? wanted)?.absoluteString ?? next.url
    browser.report("private \(next.window) \(next.private == true ? 1 : 0)")
    _ = open(next)
  }
  @objc private func clearData() { if let window { browser.askToClear(on: window) } }
  func moreMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    func add(_ title: String, _ action: Selector, enabled: Bool = true, on: Bool = false) {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; item.isEnabled = enabled; item.state = on ? .on : .off
      menu.addItem(item)
    }
    add(apart ? "Move to the Sidebar" : "Move to Its Own Window", #selector(switchPlace))
    add("Errors", #selector(showErrors), enabled: target != nil, on: drawer != nil)
    add("Keep a Picture to Compare", #selector(keepIt), enabled: web != nil && !showing)
    add("Compare with the Kept Picture", #selector(compareIt), enabled: kept != nil && !showing, on: comparison != nil)
    add("Open in Default Browser", #selector(openOutside), enabled: outsideURL != nil)
    let widths = NSMenuItem(title: "Page Width", action: nil, keyEquivalent: ""); widths.submenu = deviceMenu(); menu.addItem(widths)
    menu.addItem(.separator())
    add("Private Page", #selector(switchPrivate), enabled: target?.kind == "web" && browser.style.keep, on: target != nil && !keeps)
    add("Clear Website Data…", #selector(clearData))
    return menu
  }
  @objc private func showMore() { moreMenu().popUp(positioning: nil, at: NSPoint(x: more.frame.minX, y: more.frame.maxY + 4), in: self) }
  @objc func shut() { browser.report("close \(target?.window ?? place)") }
  var place = 0 // the window's number before anything is open

  @objc private func showDevices() { deviceMenu().popUp(positioning: nil, at: NSPoint(x: device.frame.minX, y: device.frame.maxY + 4), in: self) }
  private func deviceMenu() -> NSMenu {
    let menu = NSMenu()
    for entry in devices {
      let item = NSMenuItem(title: entry.title, action: #selector(pickDevice(_:)), keyEquivalent: ""); item.target = self; item.representedObject = entry.name
      item.state = entry.name == deviceName ? .on : .off
      menu.addItem(item)
      if entry.name == "fit" { menu.addItem(.separator()) }
    }
    return menu
  }
  @objc private func pickDevice(_ item: NSMenuItem) { setDevice(item.representedObject as? String ?? "fit"); refresh() }
  @objc private func keepIt() { perform("keep-page-picture") }
  @objc private func compareIt() { perform("compare-page") }
  @objc private func showErrors() { toggleErrors() }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) {
      let text = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { browser.report("open \(target?.window ?? place) \(text.replacingOccurrences(of: "\n", with: " "))") }
      return true
    }
    guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
    address.abortEditing()
    if web != nil && !showing { focusPage() } else { leave() }
    refresh()
    return true
  }

  // MARK: The keyboard

  /// Whether it is in a window of its own.
  var apart: Bool { window is BrowserWindow }
  private(set) weak var home: NSWindow?
  private var own: BrowserWindow?
  var holdsFocus: Bool { if let window, apart { return browser.isKey(window) }; guard let view = window?.firstResponder as? NSView else { return false }; return view.isDescendant(of: self) }
  /// To the page, or to the address when there is no page.
  func focus() { if apart, let window { browser.present(window, true) }; if web != nil && !showing { focusPage() } else { window?.makeFirstResponder(address) } }
  private func focusPage() { window?.makeFirstResponder(web) }
  func leave() {
    guard apart else { window?.makeFirstResponder(window?.contentView); return }
    guard let home else { return }
    browser.present(home, true); home.makeFirstResponder(home.contentView)
  }
  /// To a window of its own, or back into the sidebar. Only the view moves, so the page does not notice.
  func move(apart wanted: Bool, home window: NSWindow) {
    guard wanted != apart else { return }
    let old = own, key = holdsFocus
    home = window
    if wanted {
      if key { leave() }
      let own = BrowserWindow(window)
      self.own = own
      frame = own.contentView!.bounds; autoresizingMask = [.width, .height]
      own.contentView!.addSubview(self)
      NotificationCenter.default.addObserver(self, selector: #selector(windowCloses), name: NSWindow.willCloseNotification, object: window)
      refresh()
      browser.present(own, key)
      if key { focus() }
    } else if let content = window.contentView {
      let width = min(480, content.bounds.width)
      frame = NSRect(x: content.bounds.maxX - width, y: content.bounds.minY, width: width, height: content.bounds.height); autoresizingMask = [.height, .minXMargin]
      content.addSubview(self)
      own = nil
      if key { browser.present(window, true) } // before the other closes, or AppKit can leave no window with the keyboard
      old?.setFrameAutosaveName(""); old?.delegate = nil; old?.close() // a closed window can live on for a moment and keep the name
      if key {
        focus()
        DispatchQueue.main.async { [weak window] in if NSApp.isActive, NSApp.keyWindow == nil { window?.makeKey() } }
      }
    }
    pop.image = NSImage(systemSymbolName: apart ? "sidebar.right" : "macwindow.on.rectangle", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
    pop.toolTip = apart ? "Move to the Sidebar" : "Move to Its Own Window"; pop.setAccessibilityLabel(pop.toolTip)
    needsLayout = true
  }
  private func refreshRing() {
    ring.isHidden = apart || !holdsFocus
    ring.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if holdsFocus, flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "g" { findAgain(-1); return true }
    guard holdsFocus, flags == .command else { return super.performKeyEquivalent(with: event) }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "r": load()
    case "[": goBack()
    case "]": goForward()
    case "l": window?.makeFirstResponder(address)
    case "f": beginFind() // WebKit would keep these from Kiwi's menu
    case "g": findAgain(1)
    case "w" where apart: shut() // also when Close has another shortcut in Kiwi
    case ".": web?.stopLoading()
    case "x": NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
    default: return super.performKeyEquivalent(with: event)
    }
    return true
  }
  /// Kiwi's menu commands while the preview has the keyboard.
  func edit(_ name: String) -> Bool {
    guard holdsFocus else { return false }
    if name == "close" { shut(); return true } // not the terminal beside it
    if name.hasSuffix("-browser") || ["show-page-errors", "keep-page-picture", "compare-page"].contains(name) { if apart { browser.report("do \(target?.window ?? place) \(name)") }; return apart } // for its own terminal window
    if name.hasPrefix("search") { if name == "search" { beginFind() } else { findAgain(name == "search-next" ? 1 : -1) }; return true }
    return NSApp.sendAction(NSSelectorFromString(name + ":"), to: window?.firstResponder, from: self)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
    responder = window?.observe(\.firstResponder) { [weak self] _, _ in DispatchQueue.main.async { MainActor.assumeIsolated { self?.refreshRing(); self?.refresh() } } }
    refreshRing()
    if let window, !apart { NotificationCenter.default.addObserver(self, selector: #selector(windowCloses), name: NSWindow.willCloseNotification, object: window) }
  }
  @objc private func windowCloses() { home = nil; end() }
  /// Frees the page and its process, and closes its window.
  func end() {
    let old = own
    toggleErrors(false)
    if holdsFocus { leave() }
    drop(); target = nil; kept = nil
    responder = nil
    removeFromSuperview()
    NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
    own = nil; old?.setFrameAutosaveName(""); old?.delegate = nil; old?.close() // a closed window can live on for a moment and keep the name
  }
  // The terminal below must not get these.
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func rightMouseUp(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}

  // MARK: For scripts

  var facts: [String: Any] {
    var all: [String: Any] = ["kind": target?.kind ?? "empty", "url": target?.kind == "stream" && web?.url?.scheme == streamScheme ? "" : (problem != nil ? wanted ?? web?.url : web?.url ?? wanted)?.absoluteString ?? "", "title": web?.title ?? "",
      "loading": settling || web?.isLoading == true, "errors": errorCount, "page_width": deviceName, "network": !offline, "focused": holdsFocus, "place": apart ? "window" : "sidebar", "popup": popup != nil, "private": !signedIn]
    if let problem { all["problem"] = problem }
    if status > 0 { all["status"] = status }
    return all
  }
  func ask(_ id: Int, _ verb: String, _ argument: String) {
    func answer(_ value: [String: Any]) { browser.report("answer \(id)\n" + json(value)) }
    if verb == "errors" { answer(["errors": errors.map { ["kind": $0.kind, "text": $0.text, "file": $0.file, "line": $0.line] as [String: Any] }, "total": errorCount]); return }
    guard let web else { answer(["error": "no page is open"]); return }
    if showing, let problem { answer(["error": problem]); return }
    switch verb {
    case "text":
      web.callAsyncJavaScript("return document.body ? document.body.innerText : (document.documentElement ? document.documentElement.textContent : '')", arguments: [:], in: nil, in: .defaultClient) { result in
        switch result { case .success(let value): answer(["text": value as? String ?? ""]); case .failure(let error): answer(["error": error.localizedDescription]) }
      }
    case "run":
      web.callAsyncJavaScript(argument, arguments: [:], in: nil, in: .page) { result in
        switch result {
        case .success(let value): answer(JSONSerialization.isValidJSONObject([value]) ? ["value": value] : ["value": String(describing: value)])
        case .failure(let error): answer(["error": (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription])
        }
      }
    case "screenshot":
      web.takeSnapshot(with: nil) { image, error in MainActor.assumeIsolated {
        guard let image, let picture = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)), let data = picture.representation(using: .png, properties: [:]) else { answer(["error": error?.localizedDescription ?? "the page gave no picture"]); return }
        do { try data.write(to: URL(fileURLWithPath: argument), options: .atomic); answer(["path": argument, "width": picture.pixelsWide, "height": picture.pixelsHigh]) }
        catch { answer(["error": "the picture could not be written there"]) }
      } }
    case "keep":
      keepPage { result in
        switch result { case .success(let shot): answer(["width": shot.size.width, "height": shot.size.height]); case .failure(let trouble): answer(["error": trouble.words]) }
      }
    case "compare": // `argument`: where to write the two of them, or nothing
      difference { [weak self] result in
        switch result {
        case .failure(let trouble): answer(["error": trouble.words])
        case .success(let (before, now, change, note)):
          guard let change else { answer(["error": "the pictures cannot be compared"]); return }
          var facts: [String: Any] = ["changed": change.share, "total": change.areas.count, "areas": change.areas.prefix(100).map { ["x": $0.minX.rounded(), "y": $0.minY.rounded(), "width": $0.width.rounded(), "height": $0.height.rounded()] }, "width": before.size.width, "height": before.size.height, "same_address": before.url == now.url]
          facts["note"] = note
          if !argument.isEmpty {
            let canvas = BrowserCanvas(frame: .zero); canvas.appearance = self?.effectiveAppearance; canvas.before = before; canvas.now = now; canvas.change = change
            guard let data = canvas.png(), (try? data.write(to: URL(fileURLWithPath: argument), options: .atomic)) != nil else { answer(["error": "the picture could not be written there"]); return }
            facts["path"] = argument
          }
          answer(facts)
        }
      }
    default: answer(["error": "unknown request"])
    }
  }
}

// MARK: - For Lua

private var browserKey: UInt8 = 0
@MainActor private func owner(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? { pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow } }
/// The panel of a terminal window, wherever it is, or of a page's own window.
@MainActor func panel(_ window: NSWindow?) -> BrowserPanel? { window.flatMap { ($0 as? BrowserWindow)?.panel ?? objc_getAssociatedObject($0, &browserKey) as? BrowserPanel } }

/// Puts the preview `inset` points from the right, `width` points wide; 0 ends it and frees its page.
@MainActor @_cdecl("kiwi_browser_place")
public func kiwi_browser_place(_ pointer: UnsafeMutableRawPointer?, _ number: Int32, _ inset: Double, _ width: Double) { autoreleasepool {
  guard let window = owner(pointer), let content = window.contentView else { return }
  let existing = panel(window)
  if width <= 0 {
    existing?.end()
    objc_setAssociatedObject(window, &browserKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    return
  }
  let view = existing ?? make(window)
  view.place = Int(number)
  guard !view.apart else { return }
  view.frame = NSRect(x: content.bounds.maxX - inset - width, y: content.bounds.minY, width: width, height: content.bounds.height)
  view.autoresizingMask = [.height, .minXMargin]
  if view.superview == nil { content.addSubview(view) }
} }
@MainActor private func make(_ window: NSWindow) -> BrowserPanel {
  let view = BrowserPanel(frame: NSRect(x: 0, y: 0, width: 480, height: 600))
  objc_setAssociatedObject(window, &browserKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC); browser.panels.add(view)
  return view
}
/// 1 moves the preview to a window of its own, 0 back into the sidebar.
@MainActor @_cdecl("kiwi_browser_move")
public func kiwi_browser_move(_ pointer: UnsafeMutableRawPointer?, _ number: Int32, _ apart: Int32) { autoreleasepool {
  guard let window = owner(pointer) else { return }
  let view = panel(window) ?? make(window)
  view.place = Int(number)
  view.move(apart: apart != 0, home: window)
} }
/// For a terminal window that is gone already: ends its preview.
@MainActor @_cdecl("kiwi_browser_end")
public func kiwi_browser_end(_ number: Int32) { autoreleasepool { for view in browser.panels.allObjects where view.place == Int(number) { view.end() } } }
/// Asks in the window in front, which is Settings, then clears what pages kept.
@MainActor @_cdecl("kiwi_browser_clear")
public func kiwi_browser_clear() -> Int32 { autoreleasepool { () -> Int32 in
  guard let window = NSApp.keyWindow else { return 0 }
  browser.askToClear(on: window)
  return 1
} }
/// Opens what the JSON says in this window; 0 when it cannot.
@MainActor @_cdecl("kiwi_browser_open")
public func kiwi_browser_open(_ pointer: UnsafeMutableRawPointer?, _ text: UnsafePointer<CChar>) -> Int32 { autoreleasepool { () -> Int32 in
  guard let window = owner(pointer), let target = try? JSONDecoder().decode(BrowserTarget.self, from: Data(String(cString: text).utf8)) else { return 0 }
  return (panel(window) ?? make(window)).open(target) ? 1 : 0
} }
@MainActor @_cdecl("kiwi_browser_style")
public func kiwi_browser_style(_ text: UnsafePointer<CChar>) -> Int32 { autoreleasepool { () -> Int32 in
  guard let style = try? JSONDecoder().decode(BrowserStyle.self, from: Data(String(cString: text).utf8)) else { return 0 }
  let moved = style.device != browser.style.device
  browser.style = style
  for panel in browser.panels.allObjects { if moved { panel.setDevice(style.device) }; panel.style() }
  return 1
} }
/// 1 gives the keyboard to the page, 0 back to the terminal.
@MainActor @_cdecl("kiwi_browser_focus")
public func kiwi_browser_focus(_ pointer: UnsafeMutableRawPointer?, _ wanted: Int32) { autoreleasepool {
  guard let view = panel(owner(pointer)), view.superview != nil else { return }
  if wanted != 0 { view.focus() } else if view.holdsFocus { view.leave() }
} }
@MainActor @_cdecl("kiwi_browser_has_focus")
public func kiwi_browser_has_focus(_ pointer: UnsafeMutableRawPointer?) -> Int32 { autoreleasepool { () -> Int32 in panel(owner(pointer))?.holdsFocus == true ? 1 : 0 } }
@MainActor @_cdecl("kiwi_browser_reload")
public func kiwi_browser_reload(_ pointer: UnsafeMutableRawPointer?) { autoreleasepool { panel(owner(pointer))?.load() } }
@MainActor @_cdecl("kiwi_browser_say")
public func kiwi_browser_say(_ pointer: UnsafeMutableRawPointer?, _ words: UnsafePointer<CChar>) { autoreleasepool { panel(owner(pointer))?.say(String(cString: words)) } }
/// An address on this Mac that a command printed while the page waits for its server.
@MainActor @_cdecl("kiwi_browser_offer")
public func kiwi_browser_offer(_ pointer: UnsafeMutableRawPointer?, _ url: UnsafePointer<CChar>) { autoreleasepool { panel(owner(pointer))?.offer(String(cString: url)) } }
/// What the window shows, as JSON, or NULL.
@MainActor @_cdecl("kiwi_browser_facts")
public func kiwi_browser_facts(_ pointer: UnsafeMutableRawPointer?) -> UnsafePointer<CChar>? { autoreleasepool { () -> UnsafePointer<CChar>? in panel(owner(pointer)).flatMap { browser.hand(json($0.facts)) } } }
/// Starts "text", "errors", "screenshot" or "run". The answer comes through `kiwi_browser_take`.
@MainActor @_cdecl("kiwi_browser_ask")
public func kiwi_browser_ask(_ pointer: UnsafeMutableRawPointer?, _ id: Int32, _ verb: UnsafePointer<CChar>, _ argument: UnsafePointer<CChar>) -> Int32 { autoreleasepool { () -> Int32 in
  guard let view = panel(owner(pointer)) else { return 0 }
  view.ask(Int(id), String(cString: verb), String(cString: argument))
  return 1
} }
/// "open WINDOW TEXT", "close WINDOW", "width POINTS", "loaded WINDOW", "move WINDOW", "private WINDOW 1", "do WINDOW ACTION", "waiting WINDOW ADDRESS", "errors WINDOW\nJSON", "give WINDOW PLACE" or "answer ID\nJSON", or NULL.
@MainActor @_cdecl("kiwi_browser_take")
public func kiwi_browser_take() -> UnsafePointer<CChar>? { autoreleasepool { () -> UnsafePointer<CChar>? in browser.choices.isEmpty ? nil : browser.hand(browser.choices.removeFirst()) } }
/// Menu commands such as "copy"; 0 when the preview does not have the keyboard.
@MainActor @_cdecl("kiwi_browser_edit_action")
public func kiwi_browser_edit_action(_ pointer: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>) -> Int32 { autoreleasepool { () -> Int32 in
  if let popup = owner(pointer) as? BrowserPopup { return popup.edit(String(cString: name)) ? 1 : 0 }
  return panel(owner(pointer))?.edit(String(cString: name)) == true ? 1 : 0
} }
