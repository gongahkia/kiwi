// A picture of the page as it was, compared with the page as it is now.
//
// For a fair comparison the page takes the width, the height and the scroll position of the kept picture for a moment.
// Pictures stay in memory until the preview closes; only Save writes one.
import AppKit
import UniformTypeIdentifiers
import WebKit

struct BrowserShot {
  var image: CGImage, size: NSSize, zoom: CGFloat, device: String, scroll: NSPoint, url: URL?, time = Date()
}
struct BrowserChange { var share: Double, areas: [NSRect] } // in points from the picture's top left

/// Which parts differ. Small differences in colour do not count: text is never smoothed quite the same twice.
private func changes(_ before: CGImage, _ now: CGImage, points: NSSize) -> BrowserChange? {
  let width = before.width, height = before.height, cell = 16
  guard width > 0, height > 0, width * height <= 1 << 27 else { return nil }
  func pixels(_ image: CGImage) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
      guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
      context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)); return true
    }
    return drawn ? bytes : nil
  }
  guard let old = pixels(before), let new = pixels(now) else { return nil }
  let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell
  var touched = [Bool](repeating: false, count: columns * rows), count = 0
  old.withUnsafeBufferPointer { old in new.withUnsafeBufferPointer { new in
    for y in 0..<height { for x in 0..<width {
      let at = (y * width + x) * 4
      if abs(Int(old[at]) - Int(new[at])) > 24 || abs(Int(old[at + 1]) - Int(new[at + 1])) > 24 || abs(Int(old[at + 2]) - Int(new[at + 2])) > 24 { count += 1; touched[y / cell * columns + x / cell] = true }
    } }
  } }
  // Cells that touch, or nearly do, are one area.
  var areas: [NSRect] = []
  let scale = points.width / CGFloat(width)
  for start in touched.indices where touched[start] {
    var open = [start], left = columns, right = 0, top = rows, bottom = 0
    touched[start] = false
    while let next = open.popLast() {
      let x = next % columns, y = next / columns
      left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
      for v in max(0, y - 2)...min(rows - 1, y + 2) { for u in max(0, x - 2)...min(columns - 1, x + 2) where touched[v * columns + u] { touched[v * columns + u] = false; open.append(v * columns + u) } }
    }
    let wide = min(width, (right + 1) * cell) - left * cell, high = min(height, (bottom + 1) * cell) - top * cell
    areas.append(NSRect(x: CGFloat(left * cell) * scale, y: CGFloat(top * cell) * scale, width: CGFloat(wide) * scale, height: CGFloat(high) * scale))
  }
  return BrowserChange(share: Double(count) / Double(width * height), areas: areas)
}

@MainActor final class BrowserCanvas: NSView {
  enum Mode: Int { case beside, slider, marks }
  var before: BrowserShot?, now: BrowserShot?, change: BrowserChange?
  var mode = Mode.beside { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }
  var split: CGFloat = 0.5 { didSet { needsDisplay = true; setAccessibilityValue("\(Int(split * 100))%") } }
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { mode == .slider }

  /// One over the other when that shows them larger.
  private func places(_ size: NSSize, in area: NSRect) -> [NSRect] {
    let gap: CGFloat = 10, cap: CGFloat = 18
    func fit(_ room: NSRect) -> NSRect {
      let scale = min(1, room.width / size.width, max(1, room.height - cap) / size.height), wide = size.width * scale
      return NSRect(x: room.minX + (room.width - wide) / 2, y: room.minY + cap, width: wide, height: size.height * scale)
    }
    guard mode == .beside else { return [fit(area)] }
    let half = (area.width - gap) / 2, tall = (area.height - gap) / 2
    let across = [NSRect(x: area.minX, y: area.minY, width: half, height: area.height), NSRect(x: area.minX + half + gap, y: area.minY, width: half, height: area.height)].map(fit)
    let down = [NSRect(x: area.minX, y: area.minY, width: area.width, height: tall), NSRect(x: area.minX, y: area.minY + tall + gap, width: area.width, height: tall)].map(fit)
    return across[0].width >= down[0].width ? across : down
  }
  private func caption(_ text: String, _ place: NSRect, right: Bool = false) {
    let words = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor])
    words.draw(at: NSPoint(x: right ? place.maxX - words.size().width : place.minX, y: place.minY - 16))
  }
  private func picture(_ shot: BrowserShot, _ place: NSRect, alpha: CGFloat = 1) {
    NSImage(cgImage: shot.image, size: shot.size).draw(in: place, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    NSColor.separatorColor.setStroke(); NSBezierPath(rect: place.insetBy(dx: 0.5, dy: 0.5)).stroke()
  }
  private func outline(_ place: NSRect, _ size: NSSize) {
    let scale = place.width / size.width
    NSColor.systemPink.setStroke(); NSColor.systemPink.withAlphaComponent(0.12).setFill()
    for area in change?.areas ?? [] {
      let path = NSBezierPath(roundedRect: NSRect(x: place.minX + area.minX * scale, y: place.minY + area.minY * scale, width: area.width * scale, height: area.height * scale).insetBy(dx: -2, dy: -2), xRadius: 3, yRadius: 3)
      path.lineWidth = 2; path.fill(); path.stroke()
    }
  }
  override func draw(_ dirty: NSRect) {
    NSColor.windowBackgroundColor.setFill(); bounds.fill()
    paint(bounds.insetBy(dx: 10, dy: 6))
  }
  private func paint(_ area: NSRect) {
    guard let before, let now else { return }
    let places = places(before.size, in: area)
    switch mode {
    case .beside:
      caption("Before", places[0]); picture(before, places[0])
      caption("Now", places[1]); picture(now, places[1]); outline(places[1], before.size)
    case .slider:
      let place = places[0], x = place.minX + place.width * split
      caption("Before", place); caption("Now", place, right: true)
      picture(now, place)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: NSRect(x: place.minX, y: place.minY, width: x - place.minX, height: place.height)).addClip(); picture(before, place)
      NSGraphicsContext.restoreGraphicsState()
      NSColor.controlAccentColor.setFill(); NSRect(x: x - 1, y: place.minY, width: 2, height: place.height).fill()
      let knob = NSBezierPath(ovalIn: NSRect(x: x - 11, y: place.midY - 11, width: 22, height: 22)); knob.fill()
      NSImage(systemSymbolName: "arrow.left.and.right", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.white])))?.draw(in: NSRect(x: x - 7, y: place.midY - 4.5, width: 14, height: 9))
    case .marks:
      NSColor.textBackgroundColor.setFill(); places[0].fill()
      caption(change?.areas.isEmpty == true ? "Nothing changed" : "Now, with what changed", places[0]); picture(now, places[0], alpha: 0.45)
      if let areas = change?.areas, !areas.isEmpty { // what changed keeps its full strength
        let scale = places[0].width / before.size.width, path = NSBezierPath()
        for area in areas { path.appendRect(NSRect(x: places[0].minX + area.minX * scale, y: places[0].minY + area.minY * scale, width: area.width * scale, height: area.height * scale)) }
        NSGraphicsContext.saveGraphicsState(); path.addClip(); picture(now, places[0]); NSGraphicsContext.restoreGraphicsState()
      }
      outline(places[0], before.size)
    }
  }
  /// What it shows, at the size of the page.
  func png() -> Data? {
    guard let before, let now else { return nil }
    let wide = mode == .beside ? before.size.width * 2 + 30 : before.size.width + 20, high = before.size.height + 30
    let scale = CGFloat(now.image.width) / now.size.width
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(wide * scale), pixelsHigh: Int(high * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    let flip = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    context.cgContext.translateBy(x: 0, y: high * scale); context.cgContext.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = flip
    effectiveAppearance.performAsCurrentDrawingAppearance {
      NSColor.windowBackgroundColor.setFill(); NSRect(x: 0, y: 0, width: wide, height: high).fill()
      paint(NSRect(x: 10, y: 6, width: wide - 20, height: high - 12))
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
  }
  private func drag(_ event: NSEvent) {
    guard mode == .slider, let before else { return }
    let place = places(before.size, in: bounds.insetBy(dx: 10, dy: 6))[0]
    split = min(1, max(0, (convert(event.locationInWindow, from: nil).x - place.minX) / max(1, place.width)))
  }
  override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); drag(event) }
  override func mouseDragged(with event: NSEvent) { drag(event) }
  override func mouseUp(with event: NSEvent) {}
  override func keyDown(with event: NSEvent) {
    guard mode == .slider, [123, 124].contains(event.keyCode) else { super.keyDown(with: event); return }
    split = min(1, max(0, split + (event.keyCode == 123 ? -0.05 : 0.05)))
  }
  override func resetCursorRects() { if mode == .slider { addCursorRect(bounds, cursor: .resizeLeftRight) } }
}

@MainActor final class BrowserCompare: NSView {
  let canvas = BrowserCanvas(), modes = NSSegmentedControl(labels: ["Side by Side", "Slider", "Changes"], trackingMode: .selectOne, target: nil, action: nil), words = NSTextField(labelWithString: "Comparing…")
  private weak var panel: BrowserPanel?
  private let head = NSVisualEffectView(), again = NSButton(), keep = NSButton(), save = NSButton(), done = NSButton()
  override var isFlipped: Bool { true }

  init(_ panel: BrowserPanel) {
    self.panel = panel
    super.init(frame: .zero)
    head.material = .headerView; head.blendingMode = .withinWindow
    words.font = .systemFont(ofSize: 11); words.textColor = .secondaryLabelColor; words.lineBreakMode = .byTruncatingTail
    modes.selectedSegment = 0; modes.controlSize = .small; modes.font = .systemFont(ofSize: 11); modes.target = self; modes.action = #selector(pick); modes.setAccessibilityLabel("How to compare")
    for (button, symbol, tip, action) in [(again, "arrow.clockwise", "Compare Again", #selector(compare)), (keep, "pin", "Keep This as the Picture Before", #selector(keepNow)), (save, "square.and.arrow.down", "Save This Picture…", #selector(saveIt))] as [(NSButton, String, String, Selector)] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)); button.isBordered = false; button.contentTintColor = .secondaryLabelColor
      button.toolTip = tip; button.setAccessibilityLabel(tip); button.target = self; button.action = action
    }
    done.title = "Done"; done.bezelStyle = .push; done.controlSize = .small; done.font = .systemFont(ofSize: 11); done.target = self; done.action = #selector(finish); done.setAccessibilityLabel("Close Comparison")
    canvas.setAccessibilityElement(true); canvas.setAccessibilityRole(.image); canvas.setAccessibilityLabel("The page before and now")
    for part in [canvas, head, modes, words, again, keep, save, done] as [NSView] { addSubview(part) }
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Before and After")
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    let width = bounds.width
    head.frame = NSRect(x: 0, y: 0, width: width, height: 54); canvas.frame = NSRect(x: 0, y: 54, width: width, height: max(0, bounds.height - 54))
    modes.sizeToFit(); modes.setFrameOrigin(NSPoint(x: 10, y: 6))
    done.sizeToFit(); done.setFrameOrigin(NSPoint(x: width - 8 - done.frame.width, y: 5))
    var right = width - 8
    for button in [save, keep, again] { right -= 24; button.frame = NSRect(x: right, y: 29, width: 22, height: 20) }
    words.frame = NSRect(x: 12, y: 32, width: max(0, right - 18), height: 15)
  }
  func show(_ before: BrowserShot, _ now: BrowserShot, _ change: BrowserChange?, _ note: String?) {
    canvas.before = before; canvas.now = now; canvas.change = change; canvas.needsDisplay = true
    let count = change?.areas.count ?? 0
    let what = change.map { count == 0 ? "No visible change" : "\(BrowserCompare.percent($0.share)) changed, in \(count) place\(count == 1 ? "" : "s")" } ?? "These cannot be compared"
    words.stringValue = [what, "before: " + before.time.formatted(date: .omitted, time: .shortened), note].compactMap { $0 }.joined(separator: " · "); words.toolTip = words.stringValue
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: what])
  }
  static func percent(_ share: Double) -> String { share < 0.001 ? "Under 0.1%" : share < 0.1 ? String(format: "%.1f%%", share * 100) : "\(Int((share * 100).rounded()))%" }
  @objc private func pick() { canvas.mode = BrowserCanvas.Mode(rawValue: modes.selectedSegment) ?? .beside; if canvas.mode == .slider { window?.makeFirstResponder(canvas) } }
  @objc func compare() { panel?.comparePage() }
  @objc private func keepNow() { if let now = canvas.now { panel?.kept = now; panel?.comparePage() } }
  @objc private func saveIt() {
    guard let window, let data = canvas.png() else { return }
    let sheet = NSSavePanel(); sheet.allowedContentTypes = [.png]; sheet.nameFieldStringValue = "before-and-after.png"
    sheet.beginSheetModal(for: window) { [weak panel, weak window] answer in MainActor.assumeIsolated {
      browser.keepKey(window)
      guard answer == .OK, let url = sheet.url else { return }
      do { try data.write(to: url, options: .atomic) } catch { panel?.say("The picture could not be written there.") }
    } }
  }
  @objc func finish() { panel?.endComparison() }
  override func cancelOperation(_ sender: Any?) { finish() }
  override func scrollWheel(with event: NSEvent) {}
}

extension BrowserPanel {
  /// A picture of the page; with `model`, at its size and place.
  private func shoot(as model: BrowserShot?, _ finish: @escaping (Result<BrowserShot, BrowserTrouble>) -> Void) {
    guard let web, !showing else { finish(.failure(.init(words: problem ?? "There is no page to take a picture of."))); return }
    guard measuring == nil else { finish(.failure(.init(words: "A picture is being taken already."))); return }
    let resized = model.map { $0.size != web.frame.size || abs($0.zoom - web.pageZoom) > 0.0001 } ?? false
    if let model { measuring = model; web.setFrameSize(model.size); web.pageZoom = model.zoom }
    func end(_ result: Result<BrowserShot, BrowserTrouble>, _ old: [Double]?) {
      if model != nil {
        measuring = nil; fitPage()
        if let old { web.callAsyncJavaScript("scrollTo({left:x,top:y,behavior:'instant'})", arguments: ["x": old[0], "y": old[1]], in: nil, in: browserWorld) { _ in } }
      }
      finish(self.web === web ? result : .failure(.init(words: "The page went away.")))
    }
    func picture(_ old: [Double], _ scroll: [Double]) {
      web.takeSnapshot(with: nil) { [weak self] image, error in MainActor.assumeIsolated {
        guard let self, let image, let bits = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { end(.failure(.init(words: error?.localizedDescription ?? "The page gave no picture.")), old); return }
        end(.success(BrowserShot(image: bits, size: model?.size ?? web.frame.size, zoom: web.pageZoom, device: self.deviceName, scroll: NSPoint(x: scroll[0], y: scroll[1]), url: web.url)), old)
      } }
    }
    web.callAsyncJavaScript("const old=[scrollX,scrollY];if(to)scrollTo({left:to[0],top:to[1],behavior:'instant'});return [...old,scrollX,scrollY]", arguments: ["to": model.map { [$0.scroll.x, $0.scroll.y] as Any } ?? NSNull()], in: nil, in: browserWorld) { result in MainActor.assumeIsolated {
      guard let all = (try? result.get()) as? [Double], all.count == 4 else { picture([0, 0], [0, 0]); return } // a PDF has no scripts
      guard resized, let model else { picture([all[0], all[1]], [all[2], all[3]]); return }
      // A page can lay itself out again after its size changed, and then the place is another one.
      let timer = Timer(timeInterval: 0.2, repeats: false) { _ in MainActor.assumeIsolated {
        web.callAsyncJavaScript("scrollTo({left:x,top:y,behavior:'instant'});return [scrollX,scrollY]", arguments: ["x": model.scroll.x, "y": model.scroll.y], in: nil, in: browserWorld) { again in MainActor.assumeIsolated { picture([all[0], all[1]], ((try? again.get()) as? [Double]) ?? [all[2], all[3]]) } }
      } }
      RunLoop.main.add(timer, forMode: .common)
    } }
  }
  func keepPage(_ finish: ((Result<BrowserShot, BrowserTrouble>) -> Void)? = nil) {
    shoot(as: nil) { [weak self] result in
      if case .success(let shot) = result { self?.kept = shot }
      if let finish { finish(result); return }
      switch result {
      case .success: self?.say("Kept this page as the picture before.", button: "Compare") { [weak self] in self?.comparePage() }
      case .failure(let trouble): self?.say(trouble.words)
      }
    }
  }
  /// Measures without showing anything.
  func difference(_ finish: @escaping (Result<(BrowserShot, BrowserShot, BrowserChange?, String?), BrowserTrouble>) -> Void) {
    guard let kept else { finish(.failure(.init(words: "No picture of the page is kept yet."))); return }
    shoot(as: kept) { result in
      switch result {
      case .failure(let trouble): finish(.failure(trouble))
      case .success(let now):
        let note = now.url != kept.url ? "another address" : abs(now.scroll.y - kept.scroll.y) > 1 || abs(now.scroll.x - kept.scroll.x) > 1 ? "the page is shorter now" : nil
        DispatchQueue.global(qos: .userInitiated).async {
          let change = changes(kept.image, now.image, points: kept.size)
          DispatchQueue.main.async { finish(.success((kept, now, change, note))) }
        }
      }
    }
  }
  func comparePage() {
    guard kept != nil else { say("No picture of the page is kept yet.", button: "Keep One Now") { [weak self] in self?.keepPage() }; return }
    if comparison == nil { let made = BrowserCompare(self); comparison = made; addSubview(made, positioned: .above, relativeTo: notice); needsLayout = true; layoutSubtreeIfNeeded() }
    difference { [weak self] result in
      guard let self, let view = self.comparison else { return }
      switch result {
      case .success(let (before, now, change, note)): view.show(before, now, change, note)
      case .failure(let trouble): self.endComparison(); self.say(trouble.words)
      }
    }
  }
  func endComparison() {
    guard let old = comparison else { return }
    let key = (window?.firstResponder as? NSView)?.isDescendant(of: old) == true
    comparison = nil; old.removeFromSuperview()
    if key { focus() }
  }
  /// Kiwi's own commands for the page.
  func perform(_ name: String) {
    switch name {
    case "show-page-errors": toggleErrors()
    case "keep-page-picture": keepPage()
    case "compare-page": if comparison == nil { comparePage() } else { endComparison() }
    default: break
    }
  }
}
struct BrowserTrouble: Error { var words: String }
@MainActor @_cdecl("kiwi_browser_perform")
public func kiwi_browser_perform(_ pointer: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>) { autoreleasepool {
  panel(pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow })?.perform(String(cString: name))
} }
