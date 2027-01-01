// A small window that a page asks for, as many do for signing in. Only a click of the user's opens one.
//
// WebKit's own test for a click is not enough: it also passes a script that Kiwi runs, and a timer shortly after a click.
// So a listener in a script world that the page cannot reach says when a real click begins and when the page has dealt
// with it, and a window asked for at any other moment is refused. That leaves out pages that first wait for a server.
import AppKit
import WebKit

let browserClicks = """
(()=>{const post=window.webkit&&webkit.messageHandlers&&webkit.messageHandlers.kiwiClick;if(!post)return;
const over=new MessageChannel();over.port1.onmessage=()=>post.postMessage(false);
addEventListener('click',e=>{if(e.isTrusted){post.postMessage(true);over.port2.postMessage(0)}},true)})()
"""

final class BrowserClicks: NSObject, WKScriptMessageHandler {
  weak var panel: BrowserPanel?
  init(_ panel: BrowserPanel) { self.panel = panel }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    guard let panel, message.webView === panel.web else { return } // a pop-up shares the controller, and opens none
    panel.clicking = message.body as? Bool == true ? Date() : nil
  }
}

@MainActor final class BrowserPopup: NSWindow, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
  let web: WKWebView
  let place = NSTextField(labelWithString: "")
  private let lock = NSImageView(), note = NSTextField(wrappingLabelWithString: ""), head = NSVisualEffectView()
  private weak var panel: BrowserPanel?
  private var watches: [NSKeyValueObservation] = []
  /// What the window says it shows. Never an address that is only on its way, or a page could stay put under another's name.
  private(set) var shown = "", problem: String?

  init(_ panel: BrowserPanel, _ configuration: WKWebViewConfiguration, _ features: WKWindowFeatures) {
    self.panel = panel
    let width = min(900, max(360, CGFloat(features.width?.doubleValue ?? 500))), height = min(900, max(320, CGFloat(features.height?.doubleValue ?? 640)))
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
    super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height + 34), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
    isReleasedWhenClosed = false; isRestorable = false; tabbingMode = .disallowed; collectionBehavior = [.fullScreenAuxiliary]
    minSize = NSSize(width: 320, height: 240)
    appearance = panel.window?.appearance; delegate = self
    web.navigationDelegate = self; web.uiDelegate = self; web.allowsMagnification = true; web.allowsLinkPreview = false
    if browser.style.inspector { web.isInspectable = true }
    let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height + 34))
    head.frame = NSRect(x: 0, y: height, width: width, height: 34); head.autoresizingMask = [.width, .minYMargin]; head.material = .headerView; head.blendingMode = .withinWindow
    lock.frame = NSRect(x: 10, y: 9, width: 16, height: 16); lock.contentTintColor = .secondaryLabelColor
    place.frame = NSRect(x: 32, y: 9, width: width - 42, height: 16); place.autoresizingMask = [.width]
    place.font = .systemFont(ofSize: 12); place.lineBreakMode = .byTruncatingTail; place.isSelectable = true; place.setAccessibilityLabel("Address")
    head.addSubview(lock); head.addSubview(place)
    web.frame = NSRect(x: 0, y: 0, width: width, height: height); web.autoresizingMask = [.width, .height]
    note.frame = NSRect(x: 24, y: height / 2 - 40, width: width - 48, height: 80); note.autoresizingMask = [.width, .minYMargin, .maxYMargin]; note.alignment = .center; note.textColor = .secondaryLabelColor; note.isHidden = true
    for part in [web, head, note] as [NSView] { content.addSubview(part) }
    contentView = content
    watches = [web.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { if self?.web.isLoading == false { self?.show() } } }]
    show()
    // Over the page that asked; where the page wants it does not matter.
    if let owner = panel.window { setFrameOrigin(NSPoint(x: owner.frame.midX - frame.width / 2, y: owner.frame.midY - frame.height / 2)) }
    if let screen = panel.window?.screen { setFrame(constrainFrameRect(frame, to: screen), display: false) }
  }
  private func show() {
    let url = web.url, secure = url?.scheme == "https" && problem == nil
    shown = url?.absoluteString ?? ""
    title = url?.host(percentEncoded: false).map { "Pop-up from " + $0 } ?? "Pop-up" // the page's own title could claim to be another's
    lock.image = NSImage(systemSymbolName: secure ? "lock.fill" : "globe", accessibilityDescription: secure ? "Secure" : "Not secure")?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
    let text = NSMutableAttributedString(string: shown.isEmpty ? "Opening…" : shown, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)])
    let line = NSMutableParagraphStyle(); line.lineBreakMode = .byTruncatingTail
    if let host = url?.host(), let at = shown.range(of: host) {
      let range = NSRange(at, in: shown)
      text.addAttributes([.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)], range: range)
      if text.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(range))).size().width > place.bounds.width - 20 { // whose page it is stands at the end of a host's name
        text.deleteCharacters(in: NSRange(location: NSMaxRange(range), length: text.length - NSMaxRange(range))); line.lineBreakMode = .byTruncatingHead
      }
    }
    text.addAttribute(.paragraphStyle, value: line, range: NSRange(location: 0, length: text.length))
    place.attributedStringValue = text; place.toolTip = shown
  }
  private func say(_ words: String) { note.stringValue = words; note.isHidden = false; web.isHidden = true; problem = words; show() }

  func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) { problem = nil; note.isHidden = true; web.isHidden = false; show() }
  func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { show() }
  func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fell(error as NSError) }
  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fell(error as NSError) }
  private func fell(_ error: NSError) {
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" { return }
    let host = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host(percentEncoded: false) ?? "The page"
    say((NSURLErrorClientCertificateRequired...NSURLErrorSecureConnectionFailed).contains(error.code) ? "\(host) cannot prove who it is. Its certificate is not trusted, and Kiwi never skips that check." : "\(host) cannot be opened. \(error.localizedDescription)")
  }
  func webViewWebContentProcessDidTerminate(_ view: WKWebView) { say("This page stopped working.") }
  func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
    let scheme = action.request.url?.scheme?.lowercased() ?? ""
    guard !action.shouldPerformDownload else { decisionHandler(.cancel); return }
    decisionHandler(["http", "https"].contains(scheme) ? BrowserPanel.here : ["about", "data", "blob"].contains(scheme) ? .allow : .cancel) // no files, and no other apps
  }
  func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
    let attached = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
    decisionHandler(response.canShowMIMEType && !attached ? .allow : .cancel)
  }
  func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    if action.navigationType == .linkActivated { view.load(action.request) }
    return nil
  }
  func webView(_ view: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
  func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) { completionHandler(false) }
  func webViewDidClose(_ view: WKWebView) { finish() }
  func windowDidResize(_ note: Notification) { show() }
  func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }

  func finish() {
    guard delegate != nil else { return }
    delegate = nil; watches = []
    web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil; web.removeFromSuperview()
    let key = browser.isKey(self)
    if panel?.popup === self { panel?.popup = nil }
    let owner = panel?.window
    close()
    guard key, let panel, let owner else { return }
    browser.present(owner, true) // also when its page goes too: the keyboard stays in Kiwi
    if panel.web != nil { panel.focus() }
    browser.keepKey(owner)
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers?.lowercased() == "w" { finish(); return true }
    return super.performKeyEquivalent(with: event)
  }
  /// Kiwi's menu commands while it is in front.
  func edit(_ name: String) -> Bool {
    if name == "close" { finish(); return true }
    guard ["copy", "paste", "selectAll"].contains(name) else { return true }
    return NSApp.sendAction(NSSelectorFromString(name + ":"), to: firstResponder, from: self)
  }
}

extension BrowserPanel {
  /// Nil refuses it, and the page is told that no window opened.
  func makePopup(_ configuration: WKWebViewConfiguration, _ features: WKWindowFeatures) -> WKWebView? {
    let click = clicking.map { Date().timeIntervalSince($0) < 2 } == true
    clicking = nil // one window for one click
    if target?.kind == "stream" { say("HTML from a command opens no windows."); return nil }
    if !browser.style.popups { say("The page wanted to open a window. Kiwi blocks those: see Preview in Settings."); return nil }
    guard click else { say("Kiwi blocked a window that no click of yours asked for."); return nil }
    if let popup { browser.present(popup, true); say("This page has a window open already."); return nil }
    let made = BrowserPopup(self, configuration, features)
    popup = made
    browser.present(made, true)
    return made.web
  }
}
