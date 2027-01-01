// Rewind's timeline along the bottom of a pane. Lua decides what it says and where the
// knob is (src/kiwi/app/rewind.lua); this file draws it and reports what the person does.
import AppKit

public typealias KiwiRewindAction = @convention(c) (Int32, Double) -> Void

private enum Action: Int32 {
  case scrub = 1, release, play, speed, now, step, command, scroll
}

private struct Mark { var position: Double; var kind: Int32; var label: String }
private struct Tick { var position: Double; var label: String }

@_silgen_name("kiwi_cocoa_accessibility_set_overlay")
private func setAccessibilityOverlay(_ view: UnsafeMutableRawPointer?, _ overlay: UnsafeMutableRawPointer?)
@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

/// The scrubber: a mark per command, the knob, and times below.
final class KiwiRewindTrack: NSView {
  static let height: CGFloat = 36
  private static let rail: CGFloat = 13 // the rail's middle, from the top
  private static let inset: CGFloat = 8 // so the knob never leaves the view
  fileprivate var marks: [Mark] = [] { didSet { needsDisplay = true } }
  fileprivate var ticks: [Tick] = [] { didSet { needsDisplay = true } }
  var position = 1.0 { didSet { if position != oldValue { needsDisplay = true } } }
  var summary = ""
  fileprivate var report: (Action, Double) -> Void = { _, _ in }
  private var dragging = false, hovered: Int?
  private var reportedPosition = -1.0

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  private var span: CGFloat { max(1, bounds.width - 2 * Self.inset) }
  private func x(_ position: Double) -> CGFloat { Self.inset + span * CGFloat(min(1, max(0, position))) }

  static func color(_ kind: Int32) -> NSColor { // the command map's colours
    kind == 1 ? .systemRed : kind == 2 ? .systemBlue : NSColor(white: 0.55, alpha: 0.9)
  }

  override func draw(_ dirtyRect: NSRect) {
    let rail = NSRect(x: Self.inset - 2, y: Self.rail - 2, width: span + 4, height: 4)
    NSColor.labelColor.wash(0.16).setFill()
    NSBezierPath(roundedRect: rail, xRadius: 2, yRadius: 2).fill()
    let knob = x(position)
    NSColor.labelColor.withAlphaComponent(0.45).setFill() // not the accent colour: a running command's mark is blue
    NSBezierPath(roundedRect: NSRect(x: rail.minX, y: rail.minY, width: max(4, knob - rail.minX), height: 4), xRadius: 2, yRadius: 2).fill()
    for pass in 0...1 { // failures are never hidden under other marks
      for (index, mark) in marks.enumerated() where (mark.kind == 1) == (pass == 1) {
        let grown: CGFloat = index == hovered ? 2 : 0
        let rect = NSRect(x: (x(mark.position) - 1.5).rounded(), y: Self.rail - 6 - grown, width: 3, height: 12 + 2 * grown)
        Self.color(mark.kind).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
        if KiwiDisplay.shapes && mark.kind == 1 { // a flag on top: this one failed
          NSBezierPath(ovalIn: NSRect(x: rect.midX - 3.5, y: 0, width: 7, height: 7)).fill()
        }
      }
    }
    drawTicks()
    let circle = NSRect(x: knob - 7, y: Self.rail - 7, width: 14, height: 14)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.shadowBlurRadius = 2.5; shadow.shadowOffset = NSSize(width: 0, height: -1)
    shadow.set()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: circle).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor.black.withAlphaComponent(KiwiDisplay.contrast ? 0.8 : 0.12).setStroke()
    let edge = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25)); edge.lineWidth = 0.5; edge.stroke()
  }

  /// From the right, because recent times matter more when they do not all fit.
  private func drawTicks() {
    let style: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
                                                .foregroundColor: NSColor.secondaryLabelColor]
    var limit = bounds.width
    for tick in ticks.sorted(by: { $0.position > $1.position }) {
      let text = tick.label as NSString, size = text.size(withAttributes: style)
      let left = min(max(0, x(tick.position) - size.width / 2), bounds.width - size.width)
      if left < 0 || left + size.width > limit { continue }
      text.draw(at: NSPoint(x: left, y: 23), withAttributes: style)
      limit = left - 10
    }
  }

  private func nearestMark(_ location: NSPoint, within distance: CGFloat) -> Int? {
    guard location.y >= 0, location.y < 23 else { return nil }
    let near = marks.indices.min { abs(x(marks[$0].position) - location.x) < abs(x(marks[$1].position) - location.x) }
    return near.flatMap { abs(x(marks[$0].position) - location.x) <= distance ? $0 : nil }
  }

  private func scrub(_ event: NSEvent, snap: Bool) {
    let location = convert(event.locationInWindow, from: nil)
    var target = Double((location.x - Self.inset) / span)
    if snap, let mark = nearestMark(location, within: 4) { target = marks[mark].position }
    target = min(1, max(0, target))
    if target == reportedPosition { return }
    reportedPosition = target
    position = target // the knob stays under the pointer while the pane catches up
    report(.scrub, target)
  }
  override func mouseDown(with event: NSEvent) { dragging = true; reportedPosition = -1; scrub(event, snap: true) }
  override func mouseDragged(with event: NSEvent) { if dragging { scrub(event, snap: false) } }
  override func mouseUp(with event: NSEvent) { if dragging { dragging = false; report(.release, position) } }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    super.updateTrackingAreas()
  }
  private func hover(_ index: Int?) {
    if index == hovered { return }
    hovered = index
    toolTip = index.map { marks[$0].label }
    needsDisplay = true
  }
  override func mouseMoved(with event: NSEvent) { hover(nearestMark(convert(event.locationInWindow, from: nil), within: 5)) }
  override func mouseExited(with event: NSEvent) { hover(nil) }

  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .slider }
  override func accessibilityLabel() -> String? { "Rewind timeline" }
  override func accessibilityValue() -> Any? { summary }
  override func accessibilityHelp() -> String? { "Press Left or Right Arrow to step" }
  override func accessibilityPerformIncrement() -> Bool { report(.step, 1); return true }
  override func accessibilityPerformDecrement() -> Bool { report(.step, -1); return true }

  func forgetHover() { hovered = nil; toolTip = nil }
}

final class KiwiRewindBar: NSVisualEffectView {
  static let minimumWidth: CGFloat = 230
  static func height(_ width: CGFloat) -> CGFloat { width >= 560 ? 50 : 80 }
  let track = KiwiRewindTrack()
  private let headline = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
  private var play = NSButton(), speed = NSButton(), now = NSButton()
  private let hairline = NSBox()
  private var playing: Bool?
  var action: KiwiRewindAction?
  var generation = 0

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .headerView
    blendingMode = .withinWindow
    state = .active
    wantsLayer = true
    play = button("play.fill", "Play", #selector(pressedPlay))
    speed = button(nil, "Playback speed", #selector(pressedSpeed))
    speed.title = "1×"
    speed.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    now = button(nil, "Return to now (Esc)", #selector(pressedNow))
    now.title = "Now"
    headline.font = .systemFont(ofSize: 12, weight: .semibold)
    detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    detail.textColor = .secondaryLabelColor
    for label in [headline, detail] { label.lineBreakMode = .byTruncatingTail; addSubview(label) }
    hairline.boxType = .separator
    addSubview(hairline)
    addSubview(track)
    track.report = { [weak self] action, value in self?.report(action, value) }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Rewind")
    setAccessibilityChildren(NSAccessibility.unignoredChildren(from: [play, speed, headline, detail, track, now]))
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  private func button(_ symbol: String?, _ label: String, _ selector: Selector) -> NSButton {
    let button = NSButton(title: "", target: self, action: selector)
    button.bezelStyle = .texturedRounded
    button.refusesFirstResponder = true // typing and arrows stay with the pane
    kiwiName(button, label, selector == #selector(pressedPlay) ? "Press Space" : selector == #selector(pressedSpeed) ? "Press S" : "Press Escape")
    if let symbol { button.image = Self.symbol(symbol, label); button.imagePosition = .imageOnly }
    button.toolTip = label
    button.contentTintColor = .labelColor
    addSubview(button)
    return button
  }
  private static func symbol(_ name: String, _ label: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
  }

  fileprivate func report(_ action: Action, _ value: Double) { self.action?(action.rawValue, value); glfwPostEmptyEvent() }
  @objc private func pressedPlay() { report(.play, 0) }
  @objc private func pressedSpeed() { report(.speed, 0) }
  @objc private func pressedNow() { report(.now, 0) }

  // Clicks between the controls must not reach the terminal below.
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {
    let vertical = event.scrollingDeltaY, horizontal = event.scrollingDeltaX
    let delta = abs(horizontal) > abs(vertical) ? horizontal : vertical
    if delta != 0 { report(.scroll, Double(delta) * (event.hasPreciseScrollingDeltas ? 1 : 20)) }
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

  override func layout() {
    super.layout()
    let width = bounds.width
    hairline.frame = NSRect(x: 0, y: 0, width: width, height: 1)
    let nowWidth: CGFloat = 50, edge: CGFloat = 12
    play.frame = NSRect(x: edge, y: 13, width: 32, height: 24)
    speed.frame = NSRect(x: play.frame.maxX + 6, y: 13, width: 40, height: 24)
    now.frame = NSRect(x: width - edge - nowWidth, y: 13, width: nowWidth, height: 24)
    let left = speed.frame.maxX + 12
    if width >= 560 {
      let labels = min(230, (width * 0.27).rounded())
      headline.frame = NSRect(x: left, y: 9, width: labels, height: 16)
      detail.frame = NSRect(x: left, y: 25, width: labels, height: 15)
      let trackLeft = left + labels + 10
      track.frame = NSRect(x: trackLeft, y: 10, width: now.frame.minX - 12 - trackLeft, height: KiwiRewindTrack.height)
    } else {
      let labels = max(0, now.frame.minX - 8 - left)
      headline.frame = NSRect(x: left, y: 9, width: labels, height: 16)
      detail.frame = NSRect(x: left, y: 25, width: labels, height: 15)
      track.frame = NSRect(x: edge - 4, y: 41, width: width - 2 * edge + 8, height: KiwiRewindTrack.height)
    }
  }

  func update(position: Double, playing: Bool, speed rate: Int32, headline title: String, detail subtitle: String) {
    track.position = position
    if self.playing != playing {
      self.playing = playing
      let label = playing ? "Pause" : "Play"
      play.image = Self.symbol(playing ? "pause.fill" : "play.fill", label)
      play.toolTip = label + " (Space)"
      kiwiName(play, label)
    }
    if speed.title != "\(rate)×" { speed.title = "\(rate)×"; kiwiName(speed, "Playback speed, \(rate) times") }
    if headline.stringValue != title { headline.stringValue = title }
    if detail.stringValue != subtitle { detail.stringValue = subtitle; detail.toolTip = subtitle }
    track.summary = subtitle.isEmpty ? title : title + ", " + subtitle
  }
}

private var barKey: UInt8 = 0

@MainActor private func owner(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? {
  pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }
}
@MainActor private func bar(_ pointer: UnsafeMutableRawPointer?) -> KiwiRewindBar? {
  owner(pointer).flatMap { objc_getAssociatedObject($0, &barKey) as? KiwiRewindBar }
}
private func opaque(_ view: NSView?) -> UnsafeMutableRawPointer? { view.map { Unmanaged.passUnretained($0).toOpaque() } }

@MainActor private func slide(_ bar: KiwiRewindBar, to frame: NSRect, done: (@MainActor () -> Void)? = nil) {
  if KiwiDisplay.still { bar.frame = frame; done?(); return }
  NSAnimationContext.runAnimationGroup({ context in
    context.duration = 0.2
    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
    bar.animator().frame = frame
  }, completionHandler: { MainActor.assumeIsolated { done?() } })
}

/// How tall the timeline is over a pane this wide, or 0 when there is no room for one.
@_cdecl("kiwi_rewind_height")
public func kiwi_rewind_height(_ width: Double) -> Double {
  width >= KiwiRewindBar.minimumWidth ? Double(KiwiRewindBar.height(width)) : 0
}

/// Put the timeline at the bottom of a rectangle in the window, in points from its top left.
@MainActor @_cdecl("kiwi_rewind_place")
public func kiwi_rewind_place(_ window: UnsafeMutableRawPointer?, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
                              _ action: KiwiRewindAction?) {
  guard let window = owner(window), let content = window.contentView else { return }
  let tall = KiwiRewindBar.height(width)
  let top = content.isFlipped ? content.bounds.minY + y + height - tall : content.bounds.maxY - y - height
  let frame = NSRect(x: content.bounds.minX + x, y: top, width: width, height: tall)
  let existing = objc_getAssociatedObject(window, &barKey) as? KiwiRewindBar
  let view = existing ?? KiwiRewindBar(frame: frame)
  if existing == nil { objc_setAssociatedObject(window, &barKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
  view.generation += 1
  view.action = action
  if view.superview != nil { view.layer?.removeAllAnimations(); view.frame = frame; return }
  view.frame = frame.offsetBy(dx: 0, dy: content.isFlipped ? tall : -tall)
  content.addSubview(view)
  setAccessibilityOverlay(opaque(content), opaque(view))
  slide(view, to: frame)
}

@MainActor @_cdecl("kiwi_rewind_update")
public func kiwi_rewind_update(_ window: UnsafeMutableRawPointer?, _ position: Double, _ playing: Int32, _ speed: Int32,
                               _ headline: UnsafePointer<CChar>, _ detail: UnsafePointer<CChar>) {
  bar(window)?.update(position: position, playing: playing != 0, speed: speed, headline: String(cString: headline), detail: String(cString: detail))
}

/// Kinds: 0 finished, 1 failed, 2 running. Positions run from 0, the oldest, to 1, now.
@MainActor @_cdecl("kiwi_rewind_marks")
public func kiwi_rewind_marks(_ window: UnsafeMutableRawPointer?, _ count: Int32, _ positions: UnsafePointer<Double>?,
                              _ kinds: UnsafePointer<Int32>?, _ labels: UnsafePointer<UnsafePointer<CChar>?>?) {
  guard let track = bar(window)?.track else { return }
  if track.marks.count != Int(count) { track.forgetHover() }
  guard let positions, let kinds, let labels else { track.marks = []; return }
  track.marks = (0..<Int(count)).map { Mark(position: positions[$0], kind: kinds[$0], label: labels[$0].map { String(cString: $0) } ?? "") }
}

@MainActor @_cdecl("kiwi_rewind_ticks")
public func kiwi_rewind_ticks(_ window: UnsafeMutableRawPointer?, _ count: Int32, _ positions: UnsafePointer<Double>?,
                              _ labels: UnsafePointer<UnsafePointer<CChar>?>?) {
  guard let track = bar(window)?.track else { return }
  guard let positions, let labels else { track.ticks = []; return }
  track.ticks = (0..<Int(count)).map { Tick(position: positions[$0], label: labels[$0].map { String(cString: $0) } ?? "") }
}

/// Slide it away. At once when the window is closing or another panel takes its place.
@MainActor @_cdecl("kiwi_rewind_hide")
public func kiwi_rewind_hide(_ window: UnsafeMutableRawPointer?, _ animated: Int32) {
  guard let view = bar(window), let content = view.superview else { return }
  view.action = nil
  view.generation += 1
  let generation = view.generation
  setAccessibilityOverlay(opaque(content), nil)
  if animated == 0 { view.removeFromSuperview(); return }
  slide(view, to: view.frame.offsetBy(dx: 0, dy: content.isFlipped ? view.frame.height : -view.frame.height)) { [weak view] in
    if let view, view.generation == generation { view.removeFromSuperview() }
  }
}

/// Draws the timeline for the checks, without a window.
@MainActor @_cdecl("kiwi_rewind_picture")
public func kiwi_rewind_picture(_ width: Double, _ look: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32 {
  let view = KiwiRewindBar(frame: NSRect(x: 0, y: 0, width: width, height: KiwiRewindBar.height(width)))
  view.track.marks = [(0.1, 0, "ls"), (0.3, 1, "make test, failed"), (0.34, 0, "git status"), (0.6, 0, "make"), (0.9, 2, "npm run dev, running")].map { Mark(position: $0.0, kind: $0.1, label: $0.2) }
  view.track.ticks = [(0, "14:02"), (0.5, "14:20"), (1, "now")].map { Tick(position: $0.0, label: $0.1) }
  view.update(position: 0.42, playing: false, speed: 2, headline: "18 minutes ago", detail: "make test --verbose --all, failed")
  return drawOffscreen(view, look: String(cString: look), to: String(cString: path)) ? 1 : 0
}
