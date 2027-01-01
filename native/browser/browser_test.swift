// For script/test-browser: a window that is never shown, and questions about the preview in it.
import AppKit
import WebKit

@MainActor private var testWindows: [NSWindow] = []
@MainActor private var outside: [String] = []
@MainActor private weak var keyed: NSWindow?

/// Before anything else in a check: this process never becomes the active app, so it takes nobody's keyboard.
@MainActor @_cdecl("kiwi_browser_test_stay_behind")
public func kiwi_browser_test_stay_behind() -> Int32 { autoreleasepool { NSApplication.shared.setActivationPolicy(.prohibited); return NSApplication.shared.activationPolicy() == .prohibited ? 1 : 0 } }
@MainActor @_cdecl("kiwi_browser_test_window")
public func kiwi_browser_test_window(_ width: Double, _ height: Double, _ dark: Int32) -> UnsafeMutableRawPointer? { autoreleasepool { () -> UnsafeMutableRawPointer? in
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
  window.isReleasedWhenClosed = false
  window.appearance = NSAppearance(named: dark != 0 ? .darkAqua : .aqua)
  testWindows.append(window)
  browser.remembersFrames = false
  browser.isKey = { $0 === keyed }
  browser.present = { window, key in if key { keyed = window } }
  browser.pasteboard = NSPasteboard(name: .init("kiwi-browser-check"))
  browser.opened = { outside.append($0.absoluteString) }
  return Unmanaged.passUnretained(window).toOpaque()
} }

/// "spin SECONDS", "strip", "press" the strip's button, "notice", "outside", "web" the page's process, "device NAME", "holders PORT", "pictures PATH".
@MainActor @_cdecl("kiwi_browser_test")
public func kiwi_browser_test(_ pointer: UnsafeMutableRawPointer?, _ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? { autoreleasepool { () -> UnsafePointer<CChar>? in
  let whole = String(cString: request), verb = whole.prefix { $0 != " " }, rest = String(whole.dropFirst(verb.count + 1))
  let terminal = pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }
  let view = panel(terminal), window = view?.window ?? terminal
  @MainActor func button(_ label: String) -> NSButton? { view?.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel()?.hasPrefix(label) == true || $0.title == label } }
  switch verb {
  case "spin": RunLoop.main.run(until: Date(timeIntervalSinceNow: Double(rest) ?? 0))
  case "strip": return browser.hand(view?.stripWords ?? "")
  case "press": guard let found = button(rest), !found.isHidden else { return browser.hand("no button") }; found.performClick(nil); return browser.hand("pressed")
  case "notice": return browser.hand(view.map { $0.notice.isHidden ? "" : $0.notice.title.stringValue } ?? "")
  case "outside": return browser.hand(outside.joined(separator: " "))
  case "address": return browser.hand(view?.shownAddress ?? "")
  case "process": return browser.hand("\((view?.web?.value(forKey: "_webProcessIdentifier") as? Int) ?? 0)")
  case "device": view?.setDevice(rest)
  case "end": terminal?.close()
  case "title": return browser.hand(view?.apart == true ? window?.title ?? "" : "")
  case "menu": return browser.hand(view?.moreMenu().items.map { ($0.state == .on ? "*" : "") + $0.title }.joined(separator: "|") ?? "")
  case "choose": // from the page's menu
    guard let menu = view?.moreMenu(), let index = menu.items.firstIndex(where: { $0.title == rest }), menu.items[index].isEnabled else { return browser.hand("no item") }
    menu.performActionForItem(at: index); return browser.hand("chosen")
  case "clear": let before = browser.cleared; browser.clear(); while browser.cleared == before { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
  case "forget-store": // the checks' own, never Kiwi's
    guard let id = UUID(uuidString: rest), ProcessInfo.processInfo.environment["KIWI_BROWSER_STORE"] == rest else { return browser.hand("no") }
    // WebKit's remove crashes now and then in a process that has not made a web view yet.
    let setting = WKWebViewConfiguration(); setting.websiteDataStore = .nonPersistent()
    let first = WKWebView(frame: .zero, configuration: setting)
    defer { withExtendedLifetime(first) {} }
    var problem: String? = "not tried"
    for _ in 0..<40 where problem != nil { // WebKit lets go of it a moment after the last page
      var done = false
      WKWebsiteDataStore.remove(forIdentifier: id) { error in problem = error?.localizedDescription; done = true }
      while !done { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
      if problem != nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25)) }
    }
    NSWindow.removeFrame(usingName: BrowserWindow.saved); UserDefaults.standard.synchronize() // this process ends at once
    return browser.hand(problem ?? "")
  case "sheet": // presses a button of the question
    @MainActor func find(_ view: NSView?) -> NSButton? { (view as? NSButton)?.title == rest ? view as? NSButton : view?.subviews.lazy.compactMap(find).first }
    guard let found = find((window?.attachedSheet ?? NSApp.keyWindow?.attachedSheet)?.contentView) else { return browser.hand("no button") }
    found.performClick(nil); return browser.hand("pressed")
  case "keys": // "MODIFIERS KEYCODE CHARACTER" to the window in front, as the keyboard would
    let parts = rest.split(separator: " ").map(String.init)
    guard parts.count == 3, let front = NSApp.keyWindow else { return browser.hand("no window") }
    for kind in [NSEvent.EventType.keyDown, .keyUp] {
      if let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: .init(rawValue: UInt(parts[0]) ?? 0), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: front.windowNumber, context: nil,
        characters: parts[2], charactersIgnoringModifiers: parts[2], isARepeat: false, keyCode: UInt16(parts[1]) ?? 0) { NSApp.sendEvent(event) }
    }
  case "open": browser.report("open \(view?.target?.window ?? 0) \(rest)") // as from the address field
  case "find": // "find WORDS" types them, "find" alone opens the bar
    if view?.find == nil { view?.beginFind() }
    if !rest.isEmpty { view?.find?.entry.stringValue = rest; view?.find?.look(0) }
  case "found": return browser.hand(view?.find == nil ? "closed" : view!.find!.status.stringValue)
  case "find-key": if let bar = view?.find { _ = bar.control(bar.entry, textView: NSTextView(), doCommandBy: NSSelectorFromString(rest)) }
  case "edit": return browser.hand(view?.edit(rest) == true ? "taken" : "no")
  case "click", "popup-click": // "click SELECTOR": a real mouse click on it
    guard let web = verb == "click" ? view?.web : view?.popup?.web, let window = web.window else { return browser.hand("no page") }
    var place: [Double]?, asked = false
    web.evaluateJavaScript("(()=>{const r=document.querySelector(\(json(rest))).getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()") { value, _ in place = value as? [Double]; asked = true }
    while !asked { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02)) }
    guard let place else { return browser.hand("nothing there") }
    let point = web.convert(NSPoint(x: place[0], y: web.isFlipped ? place[1] : web.bounds.height - place[1]), to: nil)
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
      if kind == .leftMouseDown { web.mouseDown(with: event) } else { web.mouseUp(with: event) }
    }
    return browser.hand("clicked")
  case "popup": return browser.hand(view?.popup.map { [$0.title, $0.shown, $0.problem ?? ""].joined(separator: "|") } ?? "none")
  case "popup-picture":
    guard let popup = view?.popup, let content = popup.contentView, let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return browser.hand("none") }
    var page: NSImage?, done = false
    popup.web.takeSnapshot(with: nil) { shot, _ in page = shot; done = true }
    while !done { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
    content.cacheDisplay(in: content.bounds, to: image)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image); page?.draw(in: popup.web.frame); NSGraphicsContext.restoreGraphicsState()
    return browser.hand((try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: rest))) != nil ? "drawn" : "failed")
  case "active": return browser.hand(NSApp.isActive || NSApp.activationPolicy() != .prohibited ? "yes" : "no")
  case "keyed": return browser.hand(keyed == nil ? "none" : keyed === terminal ? "terminal" : keyed === view?.window ? "page" : keyed === view?.popup ? "popup" : "another")
  case "popup-go": if let url = URL(string: rest) { view?.popup?.web.load(URLRequest(url: url)) }
  case "popup-address": return browser.hand(view?.popup?.place.stringValue ?? "none")
  case "popup-close": return browser.hand(view?.popup?.edit("close") == true ? "closed" : "none")
  case "errors": view?.toggleErrors(rest.isEmpty ? nil : rest == "1")
  case "error-rows": view?.drawer?.table.selectRowIndexes(IndexSet(rest.split(separator: " ").compactMap { Int($0) }), byExtendingSelection: false)
  case "handover": return browser.hand(view?.drawer == nil ? "closed" : view!.drawer!.words.string)
  case "give": // the button or the agent of that name
    guard let drawer = view?.drawer else { return browser.hand("closed") }
    for case let button as NSButton in drawer.subviews where !button.isHidden && button.isEnabled {
      if let menu = button as? NSPopUpButton { if menu.itemTitles.dropFirst().contains(rest) { menu.selectItem(withTitle: rest); _ = menu.sendAction(menu.action, to: menu.target); return browser.hand("given") } }
      else if button.title == rest { button.performClick(nil); return browser.hand("given") }
    }
    return browser.hand("no button")
  case "pasteboard": return browser.hand(browser.pasteboard.string(forType: .string) ?? "")
  case "perform": view?.perform(rest)
  case "compare": // "compare" tells what it says, "compare 1" picks that way
    guard let shown = view?.comparison else { return browser.hand("closed") }
    if let mode = Int(rest) { shown.modes.selectedSegment = mode; _ = shown.modes.sendAction(shown.modes.action, to: shown.modes.target) }
    return browser.hand(shown.words.stringValue)
  case "remember": browser.remembersFrames = rest == "1"
  case "full": window?.toggleFullScreen(nil)
  case "is-full": return browser.hand(window?.styleMask.contains(.fullScreen) == true ? "yes" : "no")
  case "front": return browser.hand(NSApp.keyWindow is BrowserWindow ? "page" : NSApp.keyWindow === terminal ? "terminal" : "other")
  case "number": return browser.hand("\(window?.windowNumber ?? 0)")
  case "frame": window?.setFrame(NSRect(x: 80, y: 120, width: 700, height: 500), display: true); return browser.hand("\(window?.frame ?? .zero)")
  case "where": return browser.hand("\(window?.frame ?? .zero)")
  case "live": return browser.hand("\(browser.panels.allObjects.filter { $0.web != nil }.count)")
  case "holders": return browser.hand(BrowserServer.holders(UInt16(rest) ?? 0).keys.map(String.init).joined(separator: " "))
  case "picture":
    guard let window, let content = window.contentView, let view else { return browser.hand("closed") }
    content.layoutSubtreeIfNeeded()
    var page: NSImage?, done = view.web == nil || !view.notice.isHidden
    if !done { view.web!.takeSnapshot(with: nil) { image, _ in page = image; done = true } }
    while !done { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(content.bounds.width * 2), pixelsHigh: Int(content.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return browser.hand("failed") }
    image.size = content.bounds.size
    window.appearance?.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      NSColor.windowBackgroundColor.setFill(); content.bounds.fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    content.cacheDisplay(in: content.bounds, to: image)
    if let page, let web = view.web {
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      page.draw(in: web.convert(web.bounds, to: content))
      NSGraphicsContext.restoreGraphicsState()
    }
    for over in [view.find, view.comparison] as [NSView?] { // above the page
      guard let over, let part = over.bitmapImageRepForCachingDisplay(in: over.bounds) else { continue }
      over.cacheDisplay(in: over.bounds, to: part)
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      if over !== view.find { window.appearance?.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); over.convert(over.bounds, to: content).fill() } }
      part.draw(in: over.convert(over.bounds, to: content))
      NSGraphicsContext.restoreGraphicsState()
    }
    return browser.hand((try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: rest))) != nil ? "drawn" : "failed")
  default: return browser.hand("unknown")
  }
  return browser.hand("")
} }
