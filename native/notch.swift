// The notch panel: a black shape that grows out of the MacBook's notch, or hangs from the top of a screen
// without one. Lua decides what it says (src/kiwi/app/notch.lua); this file draws, animates and counts seconds.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()
private func monotonic() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

private struct Entry: Decodable {
  var id: Int, kind: String, title: String
  var note: String?, place: String?, elapsed: Double?, estimate: Double?, ago: Double?, progress: Double?, trouble: String?
  var working: Bool?, token: Int?, options: [String]?
}
private struct Listing: Decodable { var lead: Int?, flash: Int?, serial: Int, look: NotchLook?, items: [Entry] }
/// The `notch-*` settings.
struct NotchLook: Decodable {
  var beside = ["mark", "time"], buttons = ["new-window", "quick-terminal", "overview"], progress = "percent", open = "hover", delay = 0.15, stay = 4.0
  var haptics = true, moves = true, width = 420.0, display = "notch", fullScreen = true
}

private func clockText(_ seconds: Double) -> String { // as in command_status.lua
  let whole = Int(max(0, seconds))
  return whole >= 3600 ? String(format: "%dh %02dm", whole / 3600, whole / 60 % 60) : String(format: "%d:%02d", whole / 60, whole % 60)
}
private func agoText(_ seconds: Double) -> String { seconds < 60 ? "now" : seconds < 3600 ? "\(Int(seconds / 60))m ago" : "\(Int(seconds / 3600))h ago" }

// The panel is black in light mode too, like the notch it continues, so its colors are fixed.
private let bright = NSColor.white
@MainActor private var soft: NSColor { NSColor(white: 1, alpha: KiwiDisplay.contrast ? 0.9 : 0.62) }
private func state(_ entry: Entry) -> String { // what the symbol and its color say
  switch entry.kind {
  case "password", "bell": ""
  case "waiting": "needs you"
  case "failed", "pin_failed": "failed"
  case "done", "pin_passed": "finished"
  case "pin_waiting": "pinned"
  default: entry.trouble == "error" ? "reports an error" : entry.trouble == "paused" ? "paused" : "running"
  }
}
@MainActor private func symbolAndColor(_ entry: Entry) -> (symbol: String, color: NSColor) {
  switch entry.kind {
  case "password": return ("key.fill", .systemYellow)
  case "waiting": return ("hand.raised.fill", .systemOrange)
  case "failed", "pin_failed": return ("xmark.circle.fill", .systemRed)
  case "done", "pin_passed": return ("checkmark.circle.fill", .systemGreen)
  case "pin_waiting": return ("pin.fill", soft)
  case "bell": return ("bell.fill", .systemYellow)
  default: return entry.trouble == "error" ? ("exclamationmark.triangle.fill", .systemRed) : entry.trouble == "paused" ? ("pause.circle.fill", .systemYellow) : ("terminal.fill", .systemTeal)
  }
}
@MainActor private func label(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
  let field = NSTextField(labelWithString: string)
  field.font = .monospacedDigitSystemFont(ofSize: size, weight: weight); field.textColor = color
  field.lineBreakMode = .byTruncatingTail; field.maximumNumberOfLines = 1
  return field
}
@MainActor private func picture(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImageView {
  let view = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: name.hasSuffix("circle.fill") ? [.black, color] : [color]))) ?? NSImage())
  view.imageScaling = .scaleNone
  return view
}

/// How far a command is: what it reports, or the time it usually takes. A guess stops short of full.
@MainActor private final class Ring: NSView {
  var fraction: Double? { didSet { needsDisplay = true } }
  var color = NSColor.systemTeal
  override func draw(_ dirty: NSRect) {
    let box = bounds.insetBy(dx: 1.75, dy: 1.75), center = NSPoint(x: box.midX, y: box.midY)
    let track = NSBezierPath(ovalIn: box); track.lineWidth = 2.5; color.withAlphaComponent(0.28).setStroke(); track.stroke()
    guard let fraction, fraction > 0 else { return }
    let arc = NSBezierPath(); arc.lineWidth = 2.5; arc.lineCapStyle = .round
    arc.appendArc(withCenter: center, radius: box.width / 2, startAngle: 90, endAngle: 90 - 360 * min(1, fraction), clockwise: true)
    color.setStroke(); arc.stroke()
  }
}

private extension Entry {
  func fraction(_ waited: Double) -> Double? {
    if let progress { return progress / 100 }
    guard kind == "running", let estimate, estimate > 0, let elapsed else { return nil }
    return min(0.95, (elapsed + waited) / estimate)
  }
  /// At the right edge of a row and beside the notch.
  func time(_ waited: Double, percent: Bool = true) -> String {
    if let progress, percent || elapsed == nil { return "\(Int(progress))%" }
    if let elapsed { return clockText(elapsed + waited) }
    return ago.map { agoText($0 + waited) } ?? ""
  }
  func detail(_ waited: Double) -> String {
    var parts = [note].compactMap { $0 }
    if progress != nil, let elapsed { parts.append(clockText(elapsed + waited)) }
    if progress == nil, let estimate, estimate >= 1 { parts.append("usually " + clockText(estimate)) }
    if working == true { parts.append("running again") }
    if let place, token == nil { parts.append(place) }
    return parts.joined(separator: " · ")
  }
}

@MainActor private class Hover: NSView {
  var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
  var focused = false { didSet { if focused != oldValue { needsDisplay = true } } } // where the keyboard is, while the panel has it
  func ring() { if focused { kiwiRing(bounds, radius - 1) } }
  var radius: CGFloat { 10 }
  var action: (() -> Void)?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { action?() } }
  override func draw(_ dirty: NSRect) {
    if hovered { NSColor.white.wash(0.11).setFill(); NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill() }
    ring()
  }
  override func isAccessibilityFocused() -> Bool { focused }
  override func accessibilityRole() -> NSAccessibility.Role? { .button }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityPerformPress() -> Bool { action?(); return true }
}

@MainActor private final class Row: Hover {
  let entry: Entry, title: NSTextField, detail: NSTextField, time: NSTextField, icon: NSImageView, ring = Ring()
  var buttons: [NSButton] = []
  init(_ entry: Entry) {
    self.entry = entry
    let (symbol, color) = symbolAndColor(entry)
    title = label(entry.title, 13, .medium, bright); detail = label("", 11, .regular, soft); time = label("", 12, .medium, soft)
    icon = picture(symbol, 14, color); ring.color = color
    super.init(frame: .zero)
    time.alignment = .right
    title.toolTip = entry.title
    [title, detail, time, icon, ring].forEach(addSubview)
    if let token = entry.token {
      detail.maximumNumberOfLines = 0; detail.lineBreakMode = .byWordWrapping; detail.cell?.wraps = true // the choices as the program words them
      for (index, option) in (entry.options ?? []).enumerated() {
        let button = NSButton(title: option, target: self, action: #selector(answer(_:)))
        button.bezelStyle = .rounded; button.controlSize = .small; button.tag = index + 1; button.toolTip = option
        button.refusesFirstResponder = true; button.setAccessibilityHelp("After Focus Notch, press \(index + 1)")
        button.appearance = NSAppearance(named: .darkAqua); button.identifier = .init("answer \(token) \(index + 1)")
        buttons.append(button); addSubview(button)
      }
    }
    setAccessibilityLabel([entry.title, state(entry)].filter { !$0.isEmpty }.joined(separator: ", "))
    setAccessibilityHelp("Shows its pane. After Focus Notch, arrow keys choose and you press Return")
    tick(0)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func accessibilityRole() -> NSAccessibility.Role? { buttons.isEmpty ? .button : .group }
  override func accessibilityChildren() -> [Any]? { NSAccessibility.unignoredChildren(from: buttons) }
  /// Numbers on the answers, while they are keys.
  func number(_ on: Bool) { for button in buttons { button.title = (on ? "\(button.tag)  " : "") + (button.toolTip ?? "") }; needsLayout = true }
  /// A question that can be answered here is shown whole, and so are its choices: nobody should approve half a command.
  private func words(_ width: CGFloat) -> CGFloat { entry.token == nil ? 15 : max(15, ceil(detail.sizeThatFits(NSSize(width: width - 54, height: 400)).height)) }
  private func stacked(_ width: CGFloat) -> Bool { buttons.reduce(CGFloat(buttons.count - 1) * 6) { $0 + ceil($1.intrinsicContentSize.width) } > width - 54 }
  func height(_ width: CGFloat) -> CGFloat {
    29 + words(width) + (buttons.isEmpty ? 0 : stacked(width) ? CGFloat(buttons.count) * 26 + 2 : 28)
  }
  func tick(_ waited: Double) {
    detail.stringValue = entry.detail(waited); time.stringValue = entry.time(waited)
    ring.fraction = entry.fraction(waited)
    ring.isHidden = ring.fraction == nil; icon.isHidden = !ring.isHidden
    setAccessibilityValue([detail.stringValue, time.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
  }
  override func layout() {
    super.layout()
    let top = bounds.height - 44, lines = words(bounds.width), wide = min(90, ceil(time.intrinsicContentSize.width) + 4)
    icon.frame = NSRect(x: 10, y: top + 11, width: 22, height: 22); ring.frame = NSRect(x: 12, y: top + 13, width: 18, height: 18)
    time.frame = NSRect(x: bounds.width - wide - 12, y: top + 14, width: wide, height: 16)
    title.frame = NSRect(x: 42, y: top + 22, width: bounds.width - 42 - wide - 20, height: 17)
    detail.frame = NSRect(x: 42, y: top + 21 - lines, width: bounds.width - (entry.token == nil ? 62 + wide : 54), height: lines)
    let pile = stacked(bounds.width)
    var x: CGFloat = 42, y = pile ? 5 + CGFloat(buttons.count - 1) * 26 : 5
    for button in buttons {
      let width = pile ? bounds.width - 54 : ceil(button.intrinsicContentSize.width)
      button.frame = NSRect(x: x, y: y, width: width, height: 22)
      if pile { y -= 26 } else { x += width + 6 }
    }
  }
  @objc func answer(_ sender: NSButton) { kiwiNotch.choose(sender.identifier!.rawValue) }
}

@MainActor private final class Shortcut: Hover {
  let icon: NSImageView, name: NSTextField, choice: String
  init(_ title: String, _ symbol: String, _ choice: String) {
    icon = picture(symbol, 12, bright); name = label(title, 12, .medium, bright); self.choice = choice
    super.init(frame: .zero)
    addSubview(icon); addSubview(name)
    action = { kiwiNotch.choose(choice) }
    setAccessibilityLabel(title); setAccessibilityHelp("After Focus Notch, arrow keys choose and you press Return")
  }
  required init?(coder: NSCoder) { fatalError() }
  override var radius: CGFloat { 9 }
  override func accessibilityChildren() -> [Any]? { [] }
  override func draw(_ dirty: NSRect) {
    NSColor.white.wash(hovered ? 0.2 : 0.1).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
    ring()
  }
  override func layout() {
    super.layout()
    let width = ceil(name.intrinsicContentSize.width)
    name.isHidden = width + 34 > bounds.width; toolTip = name.isHidden ? name.stringValue : nil // four in a narrow panel
    let x = name.isHidden ? (bounds.width - 18) / 2 : (bounds.width - width - 22) / 2
    icon.frame = NSRect(x: x, y: (bounds.height - 18) / 2, width: 18, height: 18)
    name.frame = NSRect(x: x + 22, y: (bounds.height - 15) / 2, width: width + 8, height: 15)
  }
}

private enum Stage: String { case idle, compact, peek, open }

/// Fills a fixed, clear window. Only the shape in it changes size, so no window is resized while it moves.
@MainActor private final class NotchView: NSView {
  let shape = CAShapeLayer(), content = NSView(), mask = CAShapeLayer()
  var stage = Stage.idle, notch = NSSize.zero, real = true
  var listing = Listing(lead: nil, flash: nil, serial: 0, look: nil, items: []), receivedAt = 0.0
  var rows: [Row] = [], wing: (NSView, NSTextField, Entry)?
  var box = NSRect.zero, tracking: NSTrackingArea?, sample = false // a sample in the Settings window reacts to nothing
  var waited: Double { monotonic() - receivedAt }
  var look = NotchLook()

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    shape.fillColor = NSColor.black.cgColor
    layer?.addSublayer(shape)
    content.wantsLayer = true; content.frame = bounds; content.autoresizingMask = [.width, .height]
    content.layer?.mask = mask
    addSubview(content)
  }
  required init?(coder: NSCoder) { fatalError() }

  /// Hangs from the top edge: the upper corners curve outwards, as the notch's own do.
  static func outline(_ box: NSRect, ear: CGFloat, radius: CGFloat) -> CGPath {
    let path = CGMutablePath(), top = box.maxY, low = box.minY
    let r = min(radius, box.height / 2, box.width / 2), e = min(ear, box.height / 2)
    path.move(to: CGPoint(x: box.minX - e, y: top))
    path.addQuadCurve(to: CGPoint(x: box.minX, y: top - e), control: CGPoint(x: box.minX, y: top))
    path.addLine(to: CGPoint(x: box.minX, y: low + r))
    path.addQuadCurve(to: CGPoint(x: box.minX + r, y: low), control: CGPoint(x: box.minX, y: low))
    path.addLine(to: CGPoint(x: box.maxX - r, y: low))
    path.addQuadCurve(to: CGPoint(x: box.maxX, y: low + r), control: CGPoint(x: box.maxX, y: low))
    path.addLine(to: CGPoint(x: box.maxX, y: top - e))
    path.addQuadCurve(to: CGPoint(x: box.maxX + e, y: top), control: CGPoint(x: box.maxX, y: top))
    path.closeSubpath()
    return path
  }

  func entry(_ id: Int?) -> Entry? { listing.items.first { $0.id == id } }

  /// Build what this stage shows and move the shape there.
  func show(_ next: Stage, animated wanted: Bool) {
    let animated = wanted && look.moves
    let before = stage, old = content.subviews
    stage = next; rows = []; wing = nil
    var parts: [NSView] = []
    let top = bounds.maxY, middle = bounds.midX
    switch next {
    case .idle: box = NSRect(x: middle - notch.width / 2, y: top - (real ? notch.height : 0), width: notch.width, height: real ? notch.height : 0)
    case .compact:
      guard let lead = entry(listing.lead), !look.beside.isEmpty else { return show(.idle, animated: animated) }
      let (symbol, color) = symbolAndColor(lead)
      let timed = look.beside.contains("time"), marked = look.beside.contains("mark")
      let words = label(timed ? lead.time(waited, percent: look.progress == "percent") : "", 12, .semibold, color)
      let name = look.beside.contains("name") ? label(lead.title, 12, .medium, bright) : nil
      let named = name.map { min(120, ceil($0.intrinsicContentSize.width) + 4) } ?? 0
      // Both wings are as wide as the wider one, or the shape would look pushed to one side of the notch.
      // Without a notch there is no middle to keep.
      let other = max(34, ceil(words.intrinsicContentSize.width) + 20), side = max(other, name == nil ? 0 : named + (marked ? 42 : 20))
      let right = real ? side : timed ? other : 0
      box = NSRect(x: middle - (notch.width + side + right) / 2, y: top - notch.height, width: notch.width + side + right, height: notch.height)
      let mark: NSView, bird = marked ? kiwiNotchMascot(lead.kind, side: min(28, box.height - 2)) : nil
      if !marked { mark = NSView() } else if let bird { mark = bird } else if let fraction = lead.fraction(waited) { let ring = Ring(); ring.color = color; ring.fraction = fraction; mark = ring } else { mark = picture(symbol, 13, color) }
      mark.frame = NSRect(x: box.minX + (real && name == nil ? (side - 16) / 2 : 12), y: box.midY - 8, width: 16, height: 16)
      if let bird { mark.frame = NSRect(x: mark.frame.midX - bird.frame.width / 2, y: box.midY - bird.frame.height / 2, width: bird.frame.width, height: bird.frame.height) }
      words.alignment = name == nil ? .center : .right
      words.frame = NSRect(x: box.maxX - right, y: box.midY - 8, width: max(0, right - (name == nil ? 0 : 12)), height: 16)
      name?.frame = NSRect(x: box.minX + (marked ? 34 : 12), y: box.midY - 8, width: named, height: 16)
      for part in [mark, name] as [NSView?] { part?.setAccessibilityElement(false); if let image = part as? NSImageView { image.cell?.setAccessibilityElement(false) } }
      kiwiName(words, [lead.title, state(lead), words.stringValue].filter { !$0.isEmpty }.joined(separator: ", "))
      wing = (mark, words, lead)
      parts = [mark] + (timed ? [words] : []) + [name].compactMap { $0 }
      let others = listing.items.filter { $0.id != lead.id && !$0.kind.hasPrefix("pin_passed") }.count
      if timed && words.stringValue.isEmpty && others > 0 { words.stringValue = "+\(others)" }
    case .peek, .open:
      let shown = next == .peek ? [entry(listing.flash) ?? entry(listing.lead)].compactMap { $0 } : listing.items
      let width: CGFloat = min(max(look.width - (next == .peek ? 60 : 0), notch.width + 80), bounds.width - 24), head = real ? notch.height : 10
      var room = bounds.height - head - (next == .open ? 90 : 10)
      for entry in shown {
        let row = Row(entry), high = row.height(width - 16)
        if high > room && !row.buttons.isEmpty { continue } // too long to show whole: the pane itself has it
        if high > room || rows.count == 6 { break }
        room -= high + 2
        row.action = { kiwiNotch.choose(String(entry.id)) }
        row.tick(waited)
        rows.append(row)
      }
      let hidden = next == .open ? listing.items.count - rows.count : 0
      var height = head + 8 + rows.reduce(0) { $0 + $1.height(width - 16) + 2 }
      if next == .open { height += (rows.isEmpty ? 34 : 0) + (hidden > 0 && !rows.isEmpty ? 20 : 0) + (look.buttons.isEmpty ? 4 : 44) }
      box = NSRect(x: middle - width / 2, y: top - height, width: width, height: height)
      var y = top - head
      for row in rows { let high = row.height(width - 16); y -= high + 2; row.frame = NSRect(x: box.minX + 8, y: y, width: width - 16, height: high) }
      parts = rows
      if next == .open {
        if rows.isEmpty {
          let none = label(hidden > 0 ? "\(hidden) in Kiwi" : "Nothing is running", 12, .regular, soft); none.alignment = .center
          none.frame = NSRect(x: box.minX, y: y - 27, width: width, height: 16); parts.append(none)
        } else if hidden > 0 {
          let more = label("\(hidden) more", 11, .regular, soft); more.alignment = .center
          more.frame = NSRect(x: box.minX, y: y - 18, width: width, height: 14); parts.append(more)
        }
        let buttons = [Shortcut("New Window", "macwindow", "new-window"), Shortcut("Quick Terminal", "rectangle.topthird.inset.filled", "quick-terminal"), Shortcut("Overview", "square.grid.2x2", "overview"), Shortcut("Settings", "gearshape.fill", "settings")].filter { look.buttons.contains($0.choice) }
        let each = (width - 24 - CGFloat(buttons.count - 1) * 6) / CGFloat(max(1, buttons.count))
        for (index, button) in buttons.enumerated() { button.frame = NSRect(x: box.minX + 12 + CGFloat(index) * (each + 6), y: box.minY + 12, width: each, height: 28); parts.append(button) }
      }
    }
    for part in parts { content.addSubview(part) }
    targets = parts.compactMap { $0 as? Hover }
    if keyed { rows.forEach { $0.number(true) }; focus(min(max(0, at), targets.count - 1)) }
    let large = next == .peek || next == .open
    move(Self.outline(box, ear: large ? 10 : real ? 6 : 8, radius: large ? 24 : 11), larger: next == .open || before == .idle || next == .peek, animated: animated && before != next)
    // The old content fades where it stands and the new comes in just behind the edge that uncovers it.
    if animated && before != next {
      NSAnimationContext.runAnimationGroup({ context in context.duration = 0.1; old.forEach { $0.animator().alphaValue = 0 } },
        completionHandler: { MainActor.assumeIsolated { old.forEach { $0.removeFromSuperview() } } })
      for (index, part) in parts.enumerated() {
        part.alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(min(index, 6)) * 0.02) {
          NSAnimationContext.runAnimationGroup { $0.duration = 0.18; part.animator().alphaValue = 1 }
        }
      }
    } else { old.forEach { $0.removeFromSuperview() } }
    updateTrackingAreas()
  }

  func move(_ path: CGPath, larger: Bool, animated: Bool) {
    for layer in [shape, mask] {
      let from = layer.presentation()?.path ?? layer.path
      layer.removeAnimation(forKey: "kiwi-notch")
      CATransaction.begin(); CATransaction.setDisableActions(true); layer.path = path; CATransaction.commit()
      guard animated, let from, !KiwiDisplay.still else { continue }
      let spring = CASpringAnimation(keyPath: "path") // a little bounce on the way out, none on the way back
      spring.fromValue = from; spring.toValue = path
      spring.mass = 1; spring.stiffness = larger ? 320 : 420; spring.damping = larger ? 26 : 42
      spring.duration = spring.settlingDuration
      layer.add(spring, forKey: "kiwi-notch")
    }
  }

  func tick() {
    if let (mark, words, lead) = wing {
      let text = look.beside.contains("time") ? lead.time(waited, percent: look.progress == "percent") : ""
      if !text.isEmpty && text.count != words.stringValue.count { return show(.compact, animated: false) } // 9:59 to 10:00 needs more room
      if !text.isEmpty { words.stringValue = text; kiwiName(words, [lead.title, state(lead), text].filter { !$0.isEmpty }.joined(separator: ", ")) }
      (mark as? Ring)?.fraction = lead.fraction(waited)
    }
    rows.forEach { $0.tick(waited) }
  }

  // MARK: keyboard, only after Focus Notch

  var keyed: Bool { (window as? NotchPanel)?.keyed == true }
  private var at = 0, targets: [Hover] = []
  override var acceptsFirstResponder: Bool { keyed }
  override var accessibilityFocusedUIElement: Any? { keyed && targets.indices.contains(at) ? targets[at] : self }
  func focus(_ next: Int) {
    for target in targets { target.focused = false }
    guard keyed, targets.indices.contains(next) else { return }
    at = next; targets[at].focused = true
    kiwiMoved(to: targets[at])
  }
  override func keyDown(with event: NSEvent) {
    let count = targets.count, row = targets.indices.contains(at) ? targets[at] as? Row : nil
    switch event.keyCode {
    case 53: kiwiNotch.leave(restoring: true)
    case 125, 124: focus(min(count - 1, at + 1)) // down and right
    case 126, 123: focus(max(0, at - 1))
    case 48: if count > 0 { focus((at + (event.modifierFlags.contains(.shift) ? count - 1 : 1)) % count) }
    case 36, 76, 49: if !event.isARepeat, targets.indices.contains(at) { let action = targets[at].action; kiwiNotch.leave(restoring: false); action?() }
    default:
      if !event.isARepeat, let row, let number = Int(event.charactersIgnoringModifiers ?? ""), let button = row.buttons.first(where: { $0.tag == number }) { row.answer(button); kiwiNotch.leave(restoring: true) }
      else if !event.isARepeat { NSSound.beep() }
    }
  }

  // The area that counts as the panel: the notch itself when idle, where nothing is drawn.
  var active: NSRect { NSRect(x: box.minX, y: box.minY, width: box.width, height: max(box.height, 4) + 2) }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    if sample { return }
    let area = NSTrackingArea(rect: active, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
    addTrackingArea(area); tracking = area
  }
  override func mouseEntered(with event: NSEvent) { if event.trackingArea === tracking { kiwiNotch.pointer(inside: true) } }
  override func mouseExited(with event: NSEvent) { if event.trackingArea === tracking { kiwiNotch.pointer(inside: false) } }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { !sample && active.contains(convert(point, from: superview)) ? super.hitTest(point) : nil }
  override func mouseUp(with event: NSEvent) { kiwiNotch.clicked() }
}

/// The panel over a piece of desktop, going through what it does, for the Settings window.
@MainActor private final class NotchSample: NSView {
  let panel: NotchView, listings: [Listing], order: [Stage] = [.compact, .peek, .compact, .open, .idle]
  var look = NotchLook() { didSet { panel.look = look; if step > 0 { step -= 1; advance(animated: false) } } }
  var step = 0, timer: Timer?
  init(_ size: NSSize) {
    let build = Entry(id: 1, kind: "running", title: "make release", place: "~/code/kiwi", elapsed: 83, progress: 64)
    let done = Entry(id: 1, kind: "done", title: "make release", note: "Took 2:08", place: "~/code/kiwi", ago: 1)
    listings = [Listing(lead: 1, flash: nil, serial: 0, look: nil, items: [build]), Listing(lead: 1, flash: 1, serial: 1, look: nil, items: [done]), Listing(lead: 1, flash: nil, serial: 1, look: nil, items: [done]),
                Listing(lead: nil, flash: nil, serial: 1, look: nil, items: []), Listing(lead: nil, flash: nil, serial: 1, look: nil, items: [])]
    panel = NotchView(frame: NSRect(origin: .zero, size: size))
    super.init(frame: NSRect(origin: .zero, size: size))
    wantsLayer = true; layer?.cornerRadius = 10; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
    panel.sample = true; panel.notch = NSSize(width: 150, height: 26); panel.autoresizingMask = [.width, .height]
    addSubview(panel)
    advance(animated: false)
    setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("The notch panel showing a build")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirty: NSRect) {
    NSGradient(colors: [.systemTeal, .systemBlue, .systemIndigo])?.draw(in: bounds, angle: -35)
    NSColor(white: 1, alpha: 0.28).setFill(); NSRect(x: 0, y: bounds.maxY - 26, width: bounds.width, height: 26).fill(using: .sourceOver)
  }
  func advance(animated: Bool) {
    panel.listing = listings[step % order.count]; panel.receivedAt = monotonic()
    let stage = order[step % order.count]
    panel.show(stage == .peek && look.stay == 0 ? .compact : stage, animated: animated)
    step += 1
  }
  override func viewDidMoveToWindow() { // it moves only while the page is open
    super.viewDidMoveToWindow()
    timer?.invalidate(); timer = nil
    guard window != nil else { return }
    timer = Timer(timeInterval: 2.4, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if let self, self.window?.occlusionState.contains(.visible) == true { self.advance(animated: true) } }
    }
    RunLoop.main.add(timer!, forMode: .common)
  }
}
@MainActor func kiwiNotchPreview(_ size: NSSize) -> NSView { NotchSample(size) }
@MainActor func kiwiNotchPreview(_ view: NSView?, _ look: NotchLook) { (view as? NotchSample)?.look = look }

private final class NotchPanel: NSPanel {
  var keyed = false // after Focus Notch; otherwise it never takes the keyboard from the app in front
  override var canBecomeKey: Bool { keyed }
  override func resignKey() { super.resignKey(); if keyed { kiwiNotch.leave(restoring: false) } }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame } // AppKit would push it below the menu bar
}

@MainActor private final class Notch: NSObject {
  var panel: NotchPanel?, view: NotchView?
  var chosen: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  var timer: Timer?, opening: Timer?, closing: Timer?
  var inside = false, serial = 0, observer: NSObjectProtocol?, switched: NSObjectProtocol?

  /// The display with a notch, or else the one with the menu bar; or as `notch-display` says.
  static func place(_ display: String) -> (NSScreen, NSSize, Bool)? {
    let wanted = display == "active" ? NSScreen.main : display == "menu-bar" ? NSScreen.screens.first : nil
    for screen in wanted.map({ [$0] }) ?? NSScreen.screens where screen.safeAreaInsets.top > 0 {
      if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
        return (screen, NSSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top), true)
      }
    }
    guard let screen = wanted ?? NSScreen.screens.first else { return nil }
    return (screen, NSSize(width: 12, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY)), false)
  }

  static func frame(_ screen: NSScreen) -> NSRect { NSRect(x: screen.frame.midX - 320, y: screen.frame.maxY - 600, width: 640, height: 600) }
  func settle() {
    guard let panel, let view, let (screen, notch, real) = Self.place(view.look.display) else { return }
    panel.setFrame(Self.frame(screen), display: false)
    view.notch = notch; view.real = real
    view.show(rest, animated: false)
  }

  /// To the display that `notch-display` means now, unless the panel is in use.
  func follow() {
    guard let panel, let view, view.stage == .idle || view.stage == .compact, let (screen, _, _) = Self.place(view.look.display), panel.frame != Self.frame(screen) else { return }
    settle()
  }

  var rest: Stage { view?.entry(view?.listing.lead) != nil && view?.look.beside.isEmpty == false ? .compact : .idle }

  func set(_ listing: Listing) {
    if panel == nil {
      let made = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      made.isOpaque = false; made.backgroundColor = .clear; made.hasShadow = false; made.isReleasedWhenClosed = false; made.hidesOnDeactivate = false
      made.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
      made.title = "Kiwi Activity"
      made.setAccessibilityLabel("Kiwi Activity")
      let drawn = NotchView(frame: NSRect(x: 0, y: 0, width: 640, height: 600))
      made.contentView = drawn
      panel = made; view = drawn
      observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { kiwiNotch.settle() }
      }
      switched = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { kiwiNotch.follow() }
      }
      view?.listing = listing; view?.receivedAt = monotonic(); view?.look = listing.look ?? NotchLook()
      made.collectionBehavior = behavior
      settle()
      made.orderFrontRegardless()
    }
    guard let view else { return }
    view.listing = listing; view.receivedAt = monotonic(); view.look = listing.look ?? NotchLook()
    if panel?.collectionBehavior != behavior { panel?.collectionBehavior = behavior }
    follow()
    if view.stage == .open { view.show(.open, animated: false) }
    else if listing.flash != nil && listing.serial != serial && view.look.stay > 0 {
      serial = listing.serial
      view.show(.peek, animated: true)
      if NSApp.isActive, let row = view.rows.first { kiwiSay([row.accessibilityLabel(), row.accessibilityValue() as? String].compactMap { $0 }.joined(separator: ", ")) } // from elsewhere there is a notification
      close(after: view.rows.first?.buttons.isEmpty == false ? max(12, view.look.stay) : view.look.stay)
    } else if view.stage != .peek { view.show(rest, animated: true) }
    else if view.entry(listing.flash) == nil && closing == nil { view.show(rest, animated: true) }
    schedule()
  }

  var behavior: NSWindow.CollectionBehavior { [.canJoinAllSpaces, .stationary, .ignoresCycle, view?.look.fullScreen == false ? .fullScreenNone : .fullScreenAuxiliary] }

  /// Once a second and only while a time is on screen; nothing of this wakes Lua.
  func schedule() {
    let counts = view.map { view in view.stage != .idle && ((view.wing?.2.elapsed ?? view.wing?.2.ago) != nil || view.rows.contains { $0.entry.elapsed != nil || $0.entry.ago != nil }) } ?? false
    if counts && timer == nil {
      let made = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { kiwiNotch.view?.tick() } }
      made.tolerance = 0.1
      RunLoop.main.add(made, forMode: .common); timer = made
    } else if !counts { timer?.invalidate(); timer = nil }
  }

  func later(_ seconds: Double, _ work: @escaping @MainActor () -> Void) -> Timer {
    let made = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { work() } }
    RunLoop.main.add(made, forMode: .common)
    return made
  }
  func close(after seconds: Double) {
    closing?.invalidate()
    closing = later(seconds) { [self] in closing = nil; if !inside && view?.keyed != true { view?.show(rest, animated: true); schedule() } }
  }
  func pointer(inside now: Bool) {
    inside = now
    opening?.invalidate(); opening = nil
    if now {
      closing?.invalidate(); closing = nil
      // A pointer on its way to the menu bar should not open it.
      guard let view, view.look.open == "hover" else { return }
      if view.stage != .open { opening = later(view.look.delay + (view.stage == .peek ? 0.2 : 0)) { [self] in opening = nil; open() } }
    } else { close(after: 0.25) }
  }
  func open() {
    guard let view, view.stage != .open else { return }
    if view.look.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    view.show(.open, animated: true); schedule()
  }
  /// Opens it with the keyboard in it. Returns whether there is a panel to open.
  func takeKeyboard() -> Bool {
    guard let panel, let view else { return false }
    origin = NSApp.keyWindow
    panel.keyed = true
    if view.stage == .open { view.show(.open, animated: false) } else { open() }
    panel.makeKey(); panel.makeFirstResponder(view); view.focus(0)
    return true
  }
  func leave(restoring: Bool) {
    guard let panel, panel.keyed else { return }
    panel.keyed = false; view?.focus(-1)
    if restoring { origin?.makeKey() }
    origin = nil
    view?.show(rest, animated: true); schedule()
  }
  private weak var origin: NSWindow?
  func clicked() { if view?.stage != .open { opening?.invalidate(); opening = nil; open() } }
  func choose(_ choice: String) {
    chosen.append(choice)
    if ["new-window", "overview", "settings"].contains(choice) { NSApp.activate(ignoringOtherApps: true) } // or it opens behind the app in front
    if !choice.hasPrefix("answer ") { view?.show(rest, animated: true); schedule() }
    glfwPostEmptyEvent()
  }
  func remove() {
    [timer, opening, closing].forEach { $0?.invalidate() }
    timer = nil; opening = nil; closing = nil; inside = false; serial = 0; chosen = []
    if let observer { NotificationCenter.default.removeObserver(observer) }
    if let switched { NSWorkspace.shared.notificationCenter.removeObserver(switched) }
    observer = nil; switched = nil
    panel?.orderOut(nil); panel?.close(); panel = nil; view = nil
  }
}
@MainActor private let kiwiNotch = Notch()

/// Show the panel with this JSON listing, or remove it for NULL.
@MainActor @_cdecl("kiwi_notch_set")
public func kiwi_notch_set(_ json: UnsafePointer<CChar>?) -> Int32 {
  guard let json else { kiwiNotch.remove(); return 1 }
  guard let listing = try? JSONDecoder().decode(Listing.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiNotch.set(listing)
  return 1
}

/// The next choice: an entry's number, "new-window", "quick-terminal", "overview", "settings", "answer TOKEN NUMBER", or NULL.
@MainActor @_cdecl("kiwi_notch_take")
public func kiwi_notch_take() -> UnsafePointer<CChar>? {
  guard !kiwiNotch.chosen.isEmpty else { return nil }
  free(kiwiNotch.handedOver)
  kiwiNotch.handedOver = strdup(kiwiNotch.chosen.removeFirst())
  return UnsafePointer(kiwiNotch.handedOver)
}

@MainActor @_cdecl("kiwi_notch_focus") public func kiwi_notch_focus() -> Int32 { kiwiNotch.takeKeyboard() ? 1 : 0 }

/// For the checks. "describe"; "enter" and "leave" move the pointer; "press N" and "choose NAME" click.
/// "picture STAGE notch|plain PATH JSON" draws a stage without a window.
@MainActor @_cdecl("kiwi_notch_test")
public func kiwi_notch_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 4).map(String.init)
  var answer = ""
  switch parts.first ?? "" {
  case "enter": kiwiNotch.pointer(inside: true)
  case "leave": kiwiNotch.pointer(inside: false)
  case "press": kiwiNotch.view?.rows.first { $0.entry.id == Int(parts[1]) }?.action?()
  case "choose": kiwiNotch.choose(parts[1])
  case "picture":
    guard parts.count == 5, let stage = Stage(rawValue: parts[1]), let listing = try? JSONDecoder().decode(Listing.self, from: Data(parts[4].utf8)) else { return nil }
    let size = NSSize(width: 640, height: 600), view = NotchView(frame: NSRect(origin: .zero, size: size))
    view.notch = parts[2] == "notch" ? NSSize(width: 179, height: 32) : NSSize(width: 12, height: 24); view.real = parts[2] == "notch"
    view.listing = listing; view.receivedAt = monotonic(); view.look = listing.look ?? NotchLook()
    KiwiDisplay.pretend = []; view.show(stage, animated: false); view.layoutSubtreeIfNeeded(); kiwiAudit(view)
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: image) else { return nil }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: 2, y: 2)
    NSColor(srgbRed: 0.42, green: 0.55, blue: 0.72, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
    NSColor(white: 1, alpha: 0.25).setFill(); NSRect(x: 0, y: 600 - view.notch.height, width: 640, height: view.notch.height).fill()
    context.cgContext.addPath(view.shape.path!); NSColor.black.setFill(); context.cgContext.fillPath()
    for part in view.content.subviews { // one by one: the mask layer is not drawn here
      part.layoutSubtreeIfNeeded()
      guard let drawn = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(part.bounds.width * 2), pixelsHigh: Int(part.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
      drawn.size = part.bounds.size
      part.cacheDisplay(in: part.bounds, to: drawn)
      drawn.draw(in: part.frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    NSGraphicsContext.restoreGraphicsState()
    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[3]))
  default:
    guard let view = kiwiNotch.view else { answer = "closed"; break }
    answer = view.stage.rawValue + "\n" + (view.wing.map { "beside: \($0.2.title) \($0.1.stringValue)\n" } ?? "")
      + view.rows.map { "\($0.entry.id)|\($0.entry.kind)|\($0.title.stringValue)|\($0.detail.stringValue)|\($0.time.stringValue)|\($0.buttons.map(\.title).joined(separator: "/"))" }.joined(separator: "\n")
  }
  free(kiwiNotch.handedOver)
  kiwiNotch.handedOver = strdup(answer)
  return UnsafePointer(kiwiNotch.handedOver)
}
