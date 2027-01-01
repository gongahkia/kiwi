import AppKit

// Dragging one Kiwi window over another joins them: as a tab, or as a split on the side it is
// dropped at. macOS moves the window itself, so this only watches where it goes, and draws where
// it would land. src/kiwi/app/window_merge.lua decides what fits and moves the program.

/// Phase, source window, target window, pointer in the target's content from its top left, 1 if the source is a window of
/// its own and 2 if both may have tabs, and a rectangle to fill in. Returns a Landing, or for DROP whether it worked.
typealias MergeAsk = @convention(c) (Int32, UInt32, UInt32, Double, Double, Int32, UnsafeMutablePointer<Double>) -> Int32
private enum Phase { static let offer: Int32 = 0, drop: Int32 = 1, joined: Int32 = 2 }

enum Landing: Int32 {
  case tab = 1, left, right, up, down
  var title: String { ["Add as Tab", "Split Left", "Split Right", "Split Up", "Split Down"][Int(rawValue) - 1] }
  var symbol: String {
    ["macwindow.badge.plus", "rectangle.lefthalf.inset.filled", "rectangle.righthalf.inset.filled", "rectangle.tophalf.inset.filled",
      "rectangle.bottomhalf.inset.filled"][Int(rawValue) - 1]
  }
}

/// A damped spring, stepped by time, so a target can move while it runs.
struct Spring {
  var value: CGFloat, speed: CGFloat = 0
  init(_ value: CGFloat) { self.value = value }
  mutating func step(to target: CGFloat, _ seconds: CGFloat, response: CGFloat, damping: CGFloat) {
    let pull = pow(2 * .pi / response, 2), drag = 4 * .pi * damping / response
    var left = min(seconds, 0.1) // a stall must not throw it off
    while left > 0 {
      let part = min(left, 1 / 240)
      speed += (pull * (target - value) - drag * speed) * part
      value += speed * part
      left -= part
    }
  }
  func rests(at target: CGFloat) -> Bool { abs(target - value) < 0.3 && abs(speed) < 4 }
}

struct SpringRect {
  var x: Spring, y: Spring, width: Spring, height: Spring
  init(_ rect: CGRect) { x = Spring(rect.minX); y = Spring(rect.minY); width = Spring(rect.width); height = Spring(rect.height) }
  var rect: CGRect { CGRect(x: x.value, y: y.value, width: max(1, width.value), height: max(1, height.value)) }
  mutating func step(to rect: CGRect, _ seconds: CGFloat, response: CGFloat = 0.34, damping: CGFloat = 0.78) {
    x.step(to: rect.minX, seconds, response: response, damping: damping); y.step(to: rect.minY, seconds, response: response, damping: damping)
    width.step(to: rect.width, seconds, response: response, damping: damping); height.step(to: rect.height, seconds, response: response, damping: damping)
  }
  func rests(at rect: CGRect) -> Bool { x.rests(at: rect.minX) && y.rests(at: rect.minY) && width.rests(at: rect.width) && height.rests(at: rect.height) }
}

/// One piece of glass. Before macOS 26 it is an ordinary blur, and a plain color when the user reduces transparency.
@MainActor private final class Pane {
  let view: NSView
  private let tint = CALayer()
  static var plain: Bool? // for the pictures: false draws the look before macOS 26, true the one without transparency

  init(radius: CGFloat, strong: Bool, content: NSView?) {
    let solid = Self.plain ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    #if compiler(>=6.2)
    if #available(macOS 26.0, *), !solid, Self.plain == nil {
      let glass = NSGlassEffectView()
      glass.cornerRadius = radius
      glass.tintColor = strong ? NSColor.controlAccentColor.withAlphaComponent(0.28) : nil
      glass.contentView = content
      view = glass
      return
    }
    #endif
    let back: NSView
    if solid { back = NSView() } else {
      let blur = NSVisualEffectView()
      blur.material = .hudWindow; blur.blendingMode = .behindWindow; blur.state = .active
      back = blur
    }
    back.wantsLayer = true
    back.layer?.cornerRadius = radius; back.layer?.cornerCurve = .continuous; back.layer?.masksToBounds = true
    let accent = NSColor.controlAccentColor
    if solid { back.layer?.backgroundColor = (strong ? accent.withAlphaComponent(0.3) : .windowBackgroundColor).cgColor } // the terminal stays readable
    tint.backgroundColor = accent.withAlphaComponent(strong && !solid ? 0.24 : 0).cgColor
    back.layer?.addSublayer(tint)
    back.layer?.borderWidth = strong ? 2 : 1
    back.layer?.borderColor = (strong ? accent.withAlphaComponent(0.9) : NSColor.separatorColor).cgColor
    if let content { content.frame = back.bounds; content.autoresizingMask = [.width, .height]; back.addSubview(content) }
    view = back
  }

  func place(_ rect: CGRect) {
    view.frame = rect
    CATransaction.begin(); CATransaction.setDisableActions(true)
    tint.frame = view.bounds
    CATransaction.commit()
  }
}

/// The glass over the window that would be joined: the place it lands, and a drop of it under the pointer that says what
/// will happen. System glass melts the two together when they are close.
@MainActor final class MergeView: NSView {
  static let pill = CGSize(width: 138, height: 34)
  override var isFlipped: Bool { true }
  private let symbol = NSImageView(), label = NSTextField(labelWithString: "")
  private var zone: Pane!, drop: Pane!
  private(set) var place = SpringRect(.zero), held = SpringRect(.zero)
  private(set) var landing: Landing?

  init(frame: CGRect, appearance: NSAppearance?) {
    super.init(frame: frame)
    self.appearance = appearance
    let row = NSView(frame: CGRect(origin: .zero, size: Self.pill))
    label.font = .systemFont(ofSize: 13, weight: .semibold); label.textColor = .labelColor
    symbol.contentTintColor = .controlAccentColor; symbol.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
    symbol.frame = CGRect(x: 12, y: 7, width: 20, height: 20); label.frame = CGRect(x: 38, y: 8, width: 92, height: 17)
    row.addSubview(symbol); row.addSubview(label)
    (appearance ?? NSApplication.shared.effectiveAppearance).performAsCurrentDrawingAppearance { // layer colors are fixed when set
      zone = Pane(radius: 14, strong: true, content: nil)
      drop = Pane(radius: Self.pill.height / 2, strong: false, content: row)
    }
    let pieces = Pieces(frame: bounds)
    pieces.addSubview(zone.view); pieces.addSubview(drop.view)
    var outer: NSView = pieces
    #if compiler(>=6.2)
    if #available(macOS 26.0, *), zone.view is NSGlassEffectView {
      let container = NSGlassEffectContainerView(frame: bounds)
      container.spacing = 44
      container.contentView = pieces
      outer = container
    }
    #endif
    outer.frame = bounds; outer.autoresizingMask = [.width, .height]; pieces.autoresizingMask = [.width, .height]
    addSubview(outer)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  private final class Pieces: NSView { override var isFlipped: Bool { true } }

  private func around(_ point: CGPoint) -> CGRect { // above the pointer, which holds a title bar
    CGRect(x: point.x - Self.pill.width / 2, y: point.y - Self.pill.height - 18, width: Self.pill.width, height: Self.pill.height)
  }

  /// The glass starts as the drop under the pointer and is pulled out of it.
  func begin(at point: CGPoint) { place = SpringRect(around(point)); held = place }

  func say(_ landing: Landing) {
    guard landing != self.landing else { return }
    self.landing = landing
    label.stringValue = landing.title
    symbol.image = NSImage(systemSymbolName: landing.symbol, accessibilityDescription: nil)
  }

  /// Returns whether everything is where it should be. Without a zone the glass goes back into the drop.
  @discardableResult func step(_ zone: CGRect?, _ point: CGPoint, _ seconds: CGFloat, settling: Bool = false) -> Bool {
    let near = around(point), goal = zone.map { settling ? $0 : $0.insetBy(dx: 8, dy: 8) } ?? near
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { place = SpringRect(goal); held = SpringRect(near) } else {
      place.step(to: goal, seconds, response: settling ? 0.3 : 0.34, damping: settling ? 0.58 : 0.78)
      held.step(to: near, seconds, response: 0.18, damping: 0.86)
    }
    self.zone.place(place.rect); drop.place(held.rect)
    drop.view.isHidden = settling
    return place.rests(at: goal)
  }
}

@MainActor final class WindowMerge {
  enum Mode: String { case shift, pause, never }
  struct Hand { var point: CGPoint, pressed: Bool, shift: Bool, escape: Bool }
  static let pause = 0.5

  var mode = Mode.never, ask: MergeAsk?
  private var ids: [ObjectIdentifier: (window: Weak, id: UInt32)] = [:]
  private final class Weak { weak var window: NSWindow?; init(_ window: NSWindow) { self.window = window } }
  private var watching: NSObjectProtocol?, leaving: NSObjectProtocol?, keys: Any?, timer: Timer?
  private var suspect: (window: ObjectIdentifier, grip: CGPoint)?
  private weak var source: NSWindow?
  private weak var target: NSWindow?
  private var offer: (landing: Landing, zone: CGRect)?
  private var cancelled = false, still = (point: CGPoint.zero, since: 0.0), before = 0.0
  private var panel: NSPanel?, view: MergeView?
  private var ending: (() -> Void)?, ended = 0.0 // after the button is up, while the glass settles or goes away
  /// For the tests: stands in for the mouse and keyboard.
  var hand: Hand?

  private var now: Double { ProcessInfo.processInfo.systemUptime }
  private func read() -> Hand {
    hand ?? Hand(point: NSEvent.mouseLocation, pressed: NSEvent.pressedMouseButtons & 1 != 0, shift: NSEvent.modifierFlags.contains(.shift),
      escape: CGEventSource.keyState(.combinedSessionState, key: 53))
  }

  func register(_ window: NSWindow, _ id: UInt32) {
    if id == 0 {
      if source === window || target === window { stop() }
      ids[ObjectIdentifier(window)] = nil
    } else { ids[ObjectIdentifier(window)] = (Weak(window), id) }
    watch()
  }
  private func id(_ window: NSWindow?) -> UInt32? {
    guard let window, let found = ids[ObjectIdentifier(window)], found.window.window === window else { return nil }
    return found.id
  }

  func watch() {
    let wanted = mode != .never && ids.count > 1
    if wanted, watching == nil {
      watching = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: nil, queue: nil) { [unowned self] note in
        MainActor.assumeIsolated { if let window = note.object as? NSWindow { self.moved(window) } }
      }
      leaving = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { [unowned self] _ in
        MainActor.assumeIsolated { self.cancelled = true }
      }
    } else if !wanted {
      [watching, leaving].compactMap { $0 }.forEach(NotificationCenter.default.removeObserver)
      (watching, leaving) = (nil, nil)
      stop()
    }
  }

  /// A drag keeps the pointer at one place on the window; Kiwi or macOS moving a window does not.
  func moved(_ window: NSWindow) {
    guard source == nil, ending == nil, id(window) != nil, !window.inLiveResize, !window.styleMask.contains(.fullScreen) else { return }
    let hand = read()
    guard hand.pressed else { suspect = nil; return }
    let grip = CGPoint(x: hand.point.x - window.frame.minX, y: hand.point.y - window.frame.minY)
    defer { suspect = (ObjectIdentifier(window), grip) }
    guard let suspect, suspect.window == ObjectIdentifier(window), abs(suspect.grip.x - grip.x) < 4, abs(suspect.grip.y - grip.y) < 4 else { return }
    source = window; cancelled = false; still = (hand.point, now); before = now
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in // not for the terminal while glass is up
      guard event.keyCode == 53 else { return event }
      return MainActor.assumeIsolated { if self.offer == nil { return false }; self.cancelled = true; return true } ? nil : event
    }
    guard self.hand == nil else { return }
    let timer = Timer(timeInterval: 1 / 120, repeats: true) { [unowned self] _ in MainActor.assumeIsolated { self.tick() } }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// The Kiwi window right behind the dragged one at the pointer, unless another app's is in between.
  private func behind(_ source: NSWindow, _ point: CGPoint) -> NSWindow? {
    let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: source.windowNumber)
    guard number > 0, let found = NSApp.window(withWindowNumber: number), found !== source, id(found) != nil, found.attachedSheet == nil,
      !found.styleMask.contains(.fullScreen), source.attachedSheet == nil, source.tabGroup == nil || found.tabGroup !== source.tabGroup else { return nil }
    return found
  }

  static func inContent(_ point: CGPoint, of window: NSWindow) -> CGPoint {
    let content = window.contentView.map { window.convertToScreen($0.convert($0.bounds, to: nil)) } ?? window.frame
    return CGPoint(x: point.x - content.minX, y: content.maxY - point.y)
  }

  func tick() {
    let time = now, seconds = CGFloat(time - before), hand = read()
    before = time
    if let ending {
      if let view, view.step(offer?.zone, lastPoint, seconds, settling: offer != nil) || time - ended > 0.45 { fade(ending) }
      else if view == nil { self.ending = nil; ending(); stop() }
      return
    }
    guard let source, source.isVisible else { stop(); return }
    if hand.escape { cancelled = true }
    if hypot(hand.point.x - still.point.x, hand.point.y - still.point.y) > 3 { still = (hand.point, time) }
    if !hand.pressed { release(source, hand.point); return }
    let wanted = !cancelled && (mode == .shift ? hand.shift : offer != nil || time - still.since >= Self.pause)
    let found = wanted ? behind(source, hand.point) : nil
    let next = found.flatMap { ask(Phase.offer, source, $0, hand.point) }
    if let found, let next {
      if target !== found { show(on: found, under: hand.point, source) }
      if offer?.landing != next.landing { announce(next.landing.title, found) }
      offer = next; view?.say(next.landing)
      lastPoint = overlay(hand.point)
      view?.step(next.zone, lastPoint, seconds)
    } else if target != nil {
      offer = nil
      lastPoint = overlay(hand.point)
      if view?.step(nil, lastPoint, seconds) == true || !wanted { hide(source) }
    }
  }
  private var lastPoint = CGPoint.zero
  private func overlay(_ point: CGPoint) -> CGPoint {
    guard let frame = panel?.frame else { return .zero }
    return CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y)
  }

  private func flags(_ source: NSWindow, _ target: NSWindow) -> Int32 {
    let members = (source.tabGroup?.windows.count ?? 1) + (target.tabGroup?.windows.count ?? 1)
    let tabs = source.tabbingMode != .disallowed && target.tabbingMode != .disallowed && members <= 16
    return ((source.tabGroup?.windows.count ?? 1) < 2 ? 1 : 0) | (tabs ? 2 : 0)
  }

  private func ask(_ phase: Int32, _ source: NSWindow, _ target: NSWindow, _ point: CGPoint) -> (landing: Landing, zone: CGRect)? {
    guard let ask, let from = id(source), let to = id(target) else { return nil }
    let inside = Self.inContent(point, of: target)
    var found = [Double](repeating: 0, count: 4)
    guard let landing = Landing(rawValue: ask(phase, from, to, inside.x, inside.y, flags(source, target), &found)) else { return nil }
    // From the content's top left to the window's, which the glass covers whole for a tab.
    if landing == .tab { return (landing, CGRect(origin: .zero, size: target.frame.size)) }
    let shift = Self.inContent(CGPoint(x: target.frame.minX, y: target.frame.maxY), of: target)
    return (landing, CGRect(x: found[0] - shift.x, y: found[1] - shift.y, width: found[2], height: found[3]))
  }

  private func show(on window: NSWindow, under point: CGPoint, _ source: NSWindow) {
    drop()
    target = window
    let panel = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
    panel.ignoresMouseEvents = true; panel.animationBehavior = .none; panel.hidesOnDeactivate = false; panel.tabbingMode = .disallowed
    panel.collectionBehavior = [.transient, .ignoresCycle]; panel.appearance = window.effectiveAppearance; panel.level = source.level
    let view = MergeView(frame: CGRect(origin: .zero, size: window.frame.size), appearance: window.effectiveAppearance)
    panel.contentView = view
    self.panel = panel; self.view = view
    view.begin(at: overlay(point))
    panel.order(.above, relativeTo: source.windowNumber)
    source.animator().alphaValue = 0.72 // what it covers shows through
  }

  private func announce(_ text: String, _ window: NSWindow) {
    NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
  }

  private func drop() { panel?.orderOut(nil); panel = nil; view = nil; target = nil }
  private func hide(_ source: NSWindow) { source.animator().alphaValue = 1; offer = nil; drop() }

  /// The button is up. The glass fills the place first, and the window joins under it.
  private func release(_ source: NSWindow, _ point: CGPoint) {
    guard let target, offer != nil, !cancelled, let found = ask(Phase.offer, source, target, point) else { hide(source); stop(); return }
    offer = found
    ended = now
    ending = { [unowned self, weak source, weak target] in
      guard let source, let target else { return }
      if !self.join(source, target, found.landing, point) { NSSound.beep(); source.alphaValue = 1 }
    }
  }

  private func join(_ source: NSWindow, _ target: NSWindow, _ landing: Landing, _ point: CGPoint) -> Bool {
    guard landing == .tab else {
      guard let ask, let from = id(source), let to = id(target) else { return false }
      let inside = Self.inContent(point, of: target)
      var unused = [Double](repeating: Double(landing.rawValue), count: 4)
      source.animationBehavior = .none // it goes into the glass, so it must not shrink away by itself
      guard ask(Phase.drop, from, to, inside.x, inside.y, flags(source, target), &unused) != 0 else { return false }
      source.alphaValue = 0
      target.makeKeyAndOrderFront(nil)
      return true
    }
    let moving = source.tabGroup?.windows ?? [source]
    guard flags(source, target) & 2 != 0 else { return false }
    source.alphaValue = 1
    for window in moving {
      if let group = window.tabGroup, group.windows.count > 1 { group.removeWindow(window) }
      (target.tabGroup?.windows.last ?? target).addTabbedWindow(window, ordered: .above)
    }
    source.tabGroup?.selectedWindow = source
    source.makeKeyAndOrderFront(nil)
    var unused = [Double](repeating: 0, count: 4)
    if let ask, let from = id(source), let to = id(target) { _ = ask(Phase.joined, from, to, 0, 0, 0, &unused) }
    return source.tabGroup != nil && source.tabGroup === target.tabGroup
  }

  private func fade(_ ending: () -> Void) {
    self.ending = nil
    let panel = self.panel
    (self.panel, view, target) = (nil, nil, nil) // closing the source calls stop
    ending()
    stop()
    guard let panel else { return }
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, hand == nil {
      panel.orderFront(nil)
      NSAnimationContext.runAnimationGroup({ $0.duration = 0.22; panel.animator().alphaValue = 0 }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    } else { panel.orderOut(nil) }
  }

  func stop() {
    timer?.invalidate(); timer = nil
    if let keys { NSEvent.removeMonitor(keys) }
    if panel != nil { source?.alphaValue = 1; drop() }
    (keys, source, suspect, offer, ending) = (nil, nil, nil, nil, nil)
  }

  var said: String { "\(source == nil ? "idle" : ending == nil ? "dragging" : "ending") \(offer.map { "\($0.landing)" } ?? "none")" }
}

@MainActor private let merging = WindowMerge()

/// "shift" joins while that key is held, "pause" after a moment over another window.
@MainActor @_cdecl("kiwi_merge_configure")
public func kiwi_merge_configure(_ mode: UnsafePointer<CChar>, _ ask: UnsafeRawPointer?) {
  merging.mode = ask == nil ? .never : WindowMerge.Mode(rawValue: String(cString: mode)) ?? .never
  merging.ask = ask.map { unsafeBitCast($0, to: MergeAsk.self) }
  merging.watch()
}

@MainActor @_cdecl("kiwi_merge_register")
public func kiwi_merge_register(_ pointer: UnsafeMutableRawPointer?, _ id: UInt32) {
  if let pointer { merging.register(Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue(), id) }
}

/// For the checks. "drag X Y" moves this window as a held mouse would to a place in the other's content, "release" and
/// "escape" end it, "state" tells. `window` is the dragged one. "picture LANDING light|dark PATH" draws the
/// look without transparency, since system glass only shows on screen.
@MainActor private var mergeSaid: UnsafeMutablePointer<CChar>?
@MainActor @_cdecl("kiwi_merge_test")
public func kiwi_merge_test(_ request: UnsafePointer<CChar>, _ window: UnsafeMutableRawPointer?, _ other: UnsafeMutableRawPointer?) -> UnsafePointer<CChar>? {
  func native(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? { pointer.map { Unmanaged<NSWindow>.fromOpaque($0).takeUnretainedValue() } }
  let parts = String(cString: request).split(separator: " ").map(String.init)
  switch parts.first {
  case "drag":
    guard let window = native(window), let other = native(other), let content = other.contentView, parts.count == 3, let x = Double(parts[1]), let y = Double(parts[2]) else { break }
    let screen = other.convertToScreen(content.convert(content.bounds, to: nil)), point = CGPoint(x: screen.minX + x, y: screen.maxY - y)
    other.orderFront(nil); window.orderFront(nil)
    for step in 0...1 {
      merging.hand = .init(point: CGPoint(x: point.x - Double(1 - step), y: point.y), pressed: true, shift: true, escape: false)
      window.setFrameTopLeftPoint(CGPoint(x: point.x - 120 - Double(1 - step), y: point.y + 12))
      merging.moved(window)
    }
    for _ in 0..<40 { merging.tick(); usleep(8000) }
  case "release": merging.hand?.pressed = false; for _ in 0..<80 { merging.tick(); usleep(8000) }; merging.hand = nil
  case "escape": merging.hand?.escape = true; merging.tick(); merging.tick(); merging.hand?.pressed = false; merging.tick(); merging.hand = nil
  case "picture":
    guard parts.count == 4, let landing = Landing(rawValue: Int32(parts[1]) ?? 0) else { break }
    Pane.plain = true; defer { Pane.plain = nil }
    let size = CGSize(width: 720, height: 460), view = MergeView(frame: CGRect(origin: .zero, size: size), appearance: NSAppearance(named: parts[2] == "dark" ? .darkAqua : .aqua))
    let zones: [CGRect] = [CGRect(origin: .zero, size: size), CGRect(x: 0, y: 52, width: 360, height: 408), CGRect(x: 360, y: 52, width: 360, height: 408),
      CGRect(x: 0, y: 52, width: 720, height: 204), CGRect(x: 0, y: 256, width: 720, height: 204)]
    let points = [CGPoint(x: 360, y: 250), CGPoint(x: 110, y: 250), CGPoint(x: 610, y: 250), CGPoint(x: 360, y: 130), CGPoint(x: 360, y: 400)]
    view.begin(at: points[Int(landing.rawValue) - 1]); view.say(landing)
    for _ in 0..<120 { view.step(zones[Int(landing.rawValue) - 1], points[Int(landing.rawValue) - 1], 1 / 60) }
    view.layoutSubtreeIfNeeded()
    guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
    view.cacheDisplay(in: view.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[3]))
  default: break
  }
  free(mergeSaid)
  mergeSaid = strdup(merging.said)
  return UnsafePointer(mergeSaid)
}
