// For script/test-browser: a window that is never shown, and questions about the preview in it.
import AppKit
import WebKit

@MainActor private var testWindows: [NSWindow] = []
@MainActor private var outside: [String] = []

@MainActor @_cdecl("kiwi_browser_test_window")
public func kiwi_browser_test_window(_ width: Double, _ height: Double, _ dark: Int32) -> UnsafeMutableRawPointer? { autoreleasepool { () -> UnsafeMutableRawPointer? in
  NSApplication.shared.setActivationPolicy(.prohibited)
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: true)
  window.isReleasedWhenClosed = false
  window.appearance = NSAppearance(named: dark != 0 ? .darkAqua : .aqua)
  testWindows.append(window)
  browser.opened = { outside.append($0.absoluteString) }
  return Unmanaged.passUnretained(window).toOpaque()
} }

/// "spin SECONDS", "strip", "press" the strip's button, "notice", "outside", "web" the page's process, "device NAME", "holders PORT", "pictures PATH".
@MainActor @_cdecl("kiwi_browser_test")
public func kiwi_browser_test(_ pointer: UnsafeMutableRawPointer?, _ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? { autoreleasepool { () -> UnsafePointer<CChar>? in
  let whole = String(cString: request), verb = whole.prefix { $0 != " " }, rest = String(whole.dropFirst(verb.count + 1))
  let window = pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }
  let view = window?.contentView?.subviews.compactMap { $0 as? BrowserPanel }.first
  func button(_ label: String) -> NSButton? { view?.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel()?.hasPrefix(label) == true || $0.title == label } }
  switch verb {
  case "spin": RunLoop.main.run(until: Date(timeIntervalSinceNow: Double(rest) ?? 0))
  case "strip": return browser.hand(view?.stripWords ?? "")
  case "press": guard let found = button(rest), !found.isHidden else { return browser.hand("no button") }; found.performClick(nil); return browser.hand("pressed")
  case "notice": return browser.hand(view.map { $0.notice.isHidden ? "" : $0.notice.title.stringValue } ?? "")
  case "outside": return browser.hand(outside.joined(separator: " "))
  case "address": return browser.hand(view?.shownAddress ?? "")
  case "process": return browser.hand("\((view?.web?.value(forKey: "_webProcessIdentifier") as? Int) ?? 0)")
  case "device": view?.setDevice(rest)
  case "end": window?.close()
  case "live": return browser.hand("\(browser.panels.allObjects.filter { $0.web != nil }.count)")
  case "holders": return browser.hand(BrowserServer.holders(UInt16(rest) ?? 0).map(String.init).joined(separator: " "))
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
    return browser.hand((try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: rest))) != nil ? "drawn" : "failed")
  default: return browser.hand("unknown")
  }
  return browser.hand("")
} }
