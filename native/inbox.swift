// The sidebar on the left of a window: what waits for the user, what runs, what is over, and a
// search through every tab. Styled after T3 Code's sidebar. Lua decides what it holds
// (src/kiwi/app/inbox.lua) and how much room it has; what the user does waits here until taken.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

struct KiwiInbox: Decodable, Equatable {
  struct Choice: Decodable, Equatable { var number: Int, label: String }
  struct Item: Decodable, Equatable {
    var id: Int, title: String, place: String?, state: String, label: String, note: String?, since: Double?
    var token: Int?, approve: Int?, decline: Int?, choices: [Choice]?, reply: Bool?, settles: Bool?, progress: Double?
  }
  struct Match: Decodable, Equatable { var before: String, match: String, after: String }
  struct Group: Decodable, Equatable { var title: String, place: String?, total: Int, matches: [Match] }
  struct Search: Decodable, Equatable { var query: String, pending: Bool, groups: [Group] }
  var needs: [Item] = [], working: [Item] = [], settled: [Item] = []
}

private let looks: [String: NSColor] = [ // T3 Code's amber, indigo, sky, red and emerald
  "permission": .systemOrange, "question": .systemIndigo, "working": .systemBlue, "failed": .systemRed, "done": .systemGreen, "idle": .tertiaryLabelColor,
]

private func age(_ seconds: Double) -> (String, next: Double) {
  let total = Int(max(0, seconds)), part = max(0, seconds) - floor(max(0, seconds))
  if total < 60 { return ("\(total)s", 1 - part) }
  if total < 3600 { return ("\(total / 60)m", Double(60 - total % 60) - part) }
  if total < 86400 { return ("\(total / 3600)h", Double(3600 - total % 3600) - part) }
  return ("\(total / 86400)d", 3600)
}
private func spokenAge(_ seconds: Double) -> String {
  let format = DateComponentsFormatter()
  format.unitsStyle = .full; format.maximumUnitCount = 1; format.allowedUnits = [.day, .hour, .minute, .second]
  return format.string(from: max(0, seconds)) ?? ""
}

private func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor, lines: Int = 1) -> NSTextField {
  let field = lines == 1 ? NSTextField(labelWithString: string) : NSTextField(wrappingLabelWithString: string)
  field.font = .systemFont(ofSize: size, weight: weight)
  field.textColor = color
  field.maximumNumberOfLines = lines
  field.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
  field.cell?.truncatesLastVisibleLine = true
  field.isSelectable = false
  return field
}

/// The colored dot of a status; it breathes while something works.
private final class Dot: NSView {
  let color: NSColor, breathes: Bool
  init(_ color: NSColor, breathes: Bool) { self.color = color; self.breathes = breathes; super.init(frame: .zero); wantsLayer = true }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    layer?.cornerRadius = bounds.height / 2
    layer?.backgroundColor = color.cgColor
    if !breathes || KiwiDisplay.still { layer?.removeAnimation(forKey: "breathe"); return }
    guard layer?.animation(forKey: "breathe") == nil else { return }
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = 1; animation.toValue = 0.35; animation.duration = 1; animation.autoreverses = true; animation.repeatCount = .infinity
    if #available(macOS 12, *) { animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12) }
    layer?.add(animation, forKey: "breathe")
  }
}

/// A label on a rounded fill, for what a program wants to do.
private final class Quote: NSView {
  let label: NSTextField
  init(_ string: String, code: Bool) {
    label = text(string, 11, .regular, .labelColor, lines: 0)
    if code { label.font = .monospacedSystemFont(ofSize: 11, weight: .regular) }
    super.init(frame: .zero)
    addSubview(label)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var isFlipped: Bool { true }
  /// All of it: nobody should approve what they cannot read.
  func height(_ width: CGFloat) -> CGFloat { ceil(label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width - 16, height: 10000)).height) + 12 }
  override func layout() { super.layout(); label.frame = bounds.insetBy(dx: 8, dy: 6) }
  override func draw(_ dirty: NSRect) {
    NSColor.labelColor.wash(0.06).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
  }
}

/// One of the answers to a question, with all of its words: nobody should choose what they cannot read.
private final class ChoiceButton: NSButton {
  let words: NSAttributedString
  init(_ choice: KiwiInbox.Choice, target: AnyObject, action: Selector) {
    let style = NSMutableParagraphStyle(); style.headIndent = 17; style.tabStops = [NSTextTab(textAlignment: .left, location: 17)]
    words = NSAttributedString(string: "\(choice.number)\t\(choice.label)", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
    super.init(frame: .zero)
    title = "\(choice.number)  \(choice.label)"; tag = choice.number; isBordered = false; refusesFirstResponder = true
    self.target = target; self.action = action
    setAccessibilityLabel(choice.label); setAccessibilityHelp("In the list, press \(choice.number)")
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  func height(_ width: CGFloat) -> CGFloat { ceil(words.boundingRect(with: NSSize(width: width - 18, height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 9 }
  override func draw(_ dirty: NSRect) {
    NSColor.labelColor.wash(isHighlighted ? 0.2 : 0.1).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    NSGraphicsContext.current?.cgContext.setAlpha(isEnabled ? 1 : 0.4)
    words.draw(with: NSRect(x: 9, y: 4, width: bounds.width - 18, height: bounds.height - 8), options: [.usesLineFragmentOrigin, .usesFontLeading])
  }
}

/// One thing in the list. `press` is a click on it or Return.
private class Row: NSView {
  var selected = false { didSet { if selected != oldValue { needsDisplay = true } } }
  var press: () -> Void = {}, said = ""
  var focused: Bool { selected && (superview as? List)?.focused == true }
  private(set) var hovered = false
  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  func height(_ width: CGFloat) -> CGFloat { 0 }
  func tick(_ now: Double) -> Double? { nil } // seconds until it reads differently
  func hover(_ on: Bool) {}
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { press() } }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = true; hover(true); needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovered = false; hover(false); needsDisplay = true }
  var fill: NSColor? { selected ? .selectedContentBackgroundColor.wash(0.22) : hovered ? .labelColor.wash(0.06) : nil }
  override func draw(_ dirty: NSRect) {
    guard let fill else { return }
    fill.setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    if selected { kiwiRing(bounds, 6) }
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { accessibilityChildren()?.isEmpty == false ? .group : .button }
  override func accessibilityLabel() -> String? { said }
  override func accessibilityHelp() -> String? { "In the list, press Return to show its tab" }
  override func accessibilityChildren() -> [Any]? { [] }
  override func isAccessibilitySelected() -> Bool { selected }
  override func isAccessibilityFocused() -> Bool { selected }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}

private final class Heading: Row {
  let label: NSTextField
  init(_ string: String) { label = text(string, 11, .semibold, .secondaryLabelColor); super.init(frame: .zero); said = string; addSubview(label) }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var fill: NSColor? { nil }
  override func height(_ width: CGFloat) -> CGFloat { 26 }
  override func layout() { super.layout(); label.frame = NSRect(x: 10, y: 9, width: bounds.width - 20, height: 15) }
  override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
  override func accessibilityHelp() -> String? { nil }
  override func mouseUp(with event: NSEvent) {}
}

private final class Note: Row {
  let label: NSTextField
  init(_ string: String) { label = text(string, 12, .regular, .secondaryLabelColor, lines: 4); label.alignment = .center; super.init(frame: .zero); said = string; addSubview(label) }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var fill: NSColor? { nil }
  override func height(_ width: CGFloat) -> CGFloat { 84 }
  override func layout() { super.layout(); label.frame = NSRect(x: 14, y: 22, width: bounds.width - 28, height: 60) }
  override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
  override func accessibilityHelp() -> String? { nil }
  override func mouseUp(with event: NSEvent) {}
}

@MainActor private final class ItemRow: Row, NSTextFieldDelegate, KiwiRestyled {
  let item: KiwiInbox.Item, card: Bool, slim: Bool
  let title: NSTextField, status: NSTextField, clock = text("", 11, .regular, .secondaryLabelColor), dot: Dot
  var quote: Quote?, buttons: [NSButton] = [], more: NSButton?, choices: [ChoiceButton] = [], field: NSTextField?, settle: NSButton?

  init(_ item: KiwiInbox.Item, section: String) {
    self.item = item
    card = section == "needs"
    slim = section == "settled"
    title = text(item.title, slim ? 12 : 13, slim ? .regular : .medium, slim ? .secondaryLabelColor : .labelColor)
    let color = looks[item.state] ?? .tertiaryLabelColor // the dot keeps it with Increase Contrast, the words do not
    dot = Dot(slim ? color.withAlphaComponent(0.6) : color, breathes: item.state == "working")
    status = text("", 11)
    clock.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    clock.alignment = .right
    super.init(frame: .zero)
    kiwiRestyle()
    said = ([item.title, item.label, item.place.map { ($0 as NSString).lastPathComponent }, card ? nil : item.note] as [String?]).compactMap { $0 }.joined(separator: ", ")
    for view in [title, status, clock, dot] as [NSView] { addSubview(view); kiwiDecoration(view) } // the row says it
    toolTip = [item.title, item.place, item.note].compactMap { $0 }.joined(separator: "\n")
    if item.settles == true {
      let button = NSButton(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: "Settle") ?? NSImage(), target: self, action: #selector(settled))
      button.isBordered = false; button.refusesFirstResponder = true; button.toolTip = "Settle (S)"; button.setAccessibilityHelp("In the list, press S"); button.isHidden = true; button.contentTintColor = .secondaryLabelColor
      addSubview(button); settle = button
    }
    guard card else { return }
    if let note = item.note, !note.isEmpty { let view = Quote(note, code: item.state == "permission"); quote = view; addSubview(view) }
    guard item.token != nil else { return }
    if item.approve != nil && item.decline != nil {
      for (label, number) in [("Decline", item.decline!), ("Approve", item.approve!)] {
        let button = NSButton(title: label, target: self, action: #selector(chosen(_:)))
        button.tag = number; button.bezelStyle = .rounded; button.controlSize = .regular; button.refusesFirstResponder = true
        if label == "Approve" { button.bezelColor = .controlAccentColor }
        button.setAccessibilityHelp("In the list, press " + label.prefix(1)); button.toolTip = "\(label) (\(label.prefix(1)))"
        addSubview(button); buttons.append(button)
      }
      if item.choices?.isEmpty == false {
        let button = NSButton(image: NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil) ?? NSImage(), target: self, action: #selector(others(_:)))
        button.bezelStyle = .rounded; button.refusesFirstResponder = true; button.setAccessibilityLabel("More choices"); button.setAccessibilityHelp("In the list, press M"); button.toolTip = "More Choices (M)"
        addSubview(button); more = button
      }
    } else {
      for choice in item.choices ?? [] {
        let button = ChoiceButton(choice, target: self, action: #selector(chosen(_:)))
        addSubview(button); choices.append(button)
      }
      if item.reply == true {
        let entry = NSTextField(string: "")
        entry.placeholderString = "Reply…"; entry.font = .systemFont(ofSize: 12); entry.bezelStyle = .roundedBezel; entry.delegate = self
        entry.setAccessibilityLabel("Reply to \(item.title)")
        addSubview(entry); field = entry
      }
    }
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  func kiwiRestyle() {
    let color = looks[item.state] ?? .tertiaryLabelColor, place = item.place.map { ($0 as NSString).lastPathComponent }
    let line = NSMutableAttributedString(string: item.label, attributes: [.foregroundColor: slim || KiwiDisplay.contrast ? kiwiSoft : color, .font: NSFont.systemFont(ofSize: 11, weight: .medium)])
    for part in [place, card ? nil : item.note].compactMap({ $0 }) where !part.isEmpty {
      line.append(NSAttributedString(string: " · " + part, attributes: [.foregroundColor: kiwiSoft, .font: NSFont.systemFont(ofSize: 11)]))
    }
    status.attributedStringValue = line; clock.textColor = kiwiSoft; if slim { title.textColor = kiwiSoft }
  }

  @objc func settled() { kiwiInbox.report("settle \(item.id)") }
  @objc func chosen(_ sender: NSButton) { choose(sender.tag) }
  func choose(_ number: Int) {
    guard let token = item.token else { return }
    for button in buttons + choices as [NSButton] { button.isEnabled = false }
    more?.isEnabled = false
    kiwiInbox.report("answer \(token) \(number)")
  }
  @objc func others(_ sender: NSButton) {
    let menu = NSMenu()
    for choice in item.choices ?? [] {
      let entry = NSMenuItem(title: choice.label, action: #selector(picked(_:)), keyEquivalent: "")
      entry.target = self; entry.tag = choice.number; menu.addItem(entry)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
  }
  @objc func picked(_ sender: NSMenuItem) { choose(sender.tag) }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if textView.hasMarkedText() { return false }
    if selector == #selector(NSResponder.cancelOperation(_:)) { list?.takeFocus(); return true }
    guard selector == #selector(NSResponder.insertNewline(_:)), let token = item.token else { return false }
    let answer = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
    if answer.isEmpty { NSSound.beep(); return true }
    field?.isEnabled = false
    kiwiInbox.report("answer \(token) \(answer.replacingOccurrences(of: "\n", with: " "))")
    list?.takeFocus()
    return true
  }
  var list: List? { superview as? List }

  override var fill: NSColor? { super.fill ?? (card ? .labelColor.wash(0.035) : nil) }
  override func draw(_ dirty: NSRect) {
    super.draw(dirty)
    guard card, !selected else { return }
    kiwiHairline.setStroke()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).stroke()
  }
  override func hover(_ on: Bool) { settle?.isHidden = !on; clock.isHidden = on && settle != nil }
  override func tick(_ now: Double) -> Double? {
    guard let since = item.since else { return nil }
    let (string, next) = age(now - since)
    if clock.stringValue != string { clock.stringValue = string }
    return next
  }
  override func height(_ width: CGFloat) -> CGFloat {
    if slim { return 42 }
    if !card { return 46 }
    var height: CGFloat = 46
    if let quote { height += quote.height(width - 20) + 8 }
    if !buttons.isEmpty { height += 32 }
    for button in choices { height += button.height(width - 20) + 4 }
    if field != nil { height += choices.isEmpty ? 32 : 36 }
    return height + 2
  }
  override func layout() {
    super.layout()
    let inner = NSRect(x: 10, y: 0, width: bounds.width - 20, height: bounds.height)
    clock.frame = NSRect(x: inner.maxX - 36, y: 9, width: 36, height: 14)
    settle?.frame = NSRect(x: inner.maxX - 18, y: 7, width: 18, height: 18)
    title.frame = NSRect(x: inner.minX, y: 7, width: inner.width - 42, height: 17)
    dot.frame = NSRect(x: inner.minX + 1, y: 29, width: 7, height: 7)
    status.frame = NSRect(x: inner.minX + 14, y: 25, width: inner.width - 14, height: 15)
    var y: CGFloat = 46
    if let quote { let tall = quote.height(inner.width); quote.frame = NSRect(x: inner.minX, y: y, width: inner.width, height: tall); y += tall + 8 }
    if !buttons.isEmpty {
      let extra: CGFloat = more == nil ? 0 : 38, each = (inner.width - extra - 6) / 2
      for (index, button) in buttons.enumerated() { button.frame = NSRect(x: inner.minX + CGFloat(index) * (each + 6), y: y, width: each, height: 24) }
      more?.frame = NSRect(x: inner.maxX - 32, y: y, width: 32, height: 24)
    }
    for button in choices { let tall = button.height(inner.width); button.frame = NSRect(x: inner.minX, y: y, width: inner.width, height: tall); y += tall + 4 }
    if !choices.isEmpty { y += 4 }
    field?.frame = NSRect(x: inner.minX, y: y, width: inner.width, height: 24)
  }
  override func accessibilityChildren() -> [Any]? { NSAccessibility.unignoredChildren(from: [quote?.label].compactMap { $0 } + buttons + choices as [NSView] + ([more, field] as [NSView?]).compactMap { $0 }) } // on macOS 15 a button's cell speaks for it
  override func accessibilityValue() -> Any? {
    let parts = [item.progress.map { "\(Int($0)) percent" }, item.since.map { spokenAge(kiwiInbox.clock() - $0) }].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
  override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { // "Settle" is only drawn under the pointer
    item.settles == true ? [NSAccessibilityCustomAction(name: "Settle") { [weak self] in self?.settled(); return true }] : []
  }
}

private final class MatchRow: Row {
  let label: NSTextField
  init(_ match: KiwiInbox.Match, press: @escaping () -> Void) {
    label = text("", 11)
    super.init(frame: .zero)
    self.press = press
    said = match.before + match.match + match.after
    toolTip = said
    let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    let line = NSMutableAttributedString(string: match.before, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: font])
    line.append(NSAttributedString(string: match.match, attributes: [.foregroundColor: NSColor.labelColor, .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35)]))
    line.append(NSAttributedString(string: match.after, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: font]))
    line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
    label.attributedStringValue = line
    addSubview(label); kiwiDecoration(label)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func height(_ width: CGFloat) -> CGFloat { 24 }
  override func layout() { super.layout(); label.frame = NSRect(x: 10, y: 5, width: bounds.width - 18, height: 15) }
}

/// The rows, and the keyboard while they have it.
@MainActor private final class List: NSView {
  var rows: [Row] = [], keep: [String: ItemRow] = [:], chosen: Row?
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  var sidebar: KiwiInboxView? { enclosingScrollView?.superview as? KiwiInboxView }
  var focused: Bool { window?.firstResponder === self }
  private var stops: [Row] { rows.filter { !($0 is Heading) && !($0 is Note) } }

  func takeFocus() { window?.makeFirstResponder(self) }
  override func becomeFirstResponder() -> Bool { if chosen == nil { chosen = stops.first }; mark(true); return true } // VoiceOver reads the chosen row, see accessibilityFocusedUIElement
  override func resignFirstResponder() -> Bool { mark(false); return true }
  func mark(_ on: Bool) { for row in rows { row.selected = on && row === chosen } }

  func fill(_ next: [Row]) {
    let at = stops.firstIndex { $0 === chosen }
    for row in rows where !next.contains(where: { $0 === row }) { row.removeFromSuperview() }
    rows = next
    for row in rows where row.superview !== self { addSubview(row) }
    if let old = chosen, !rows.contains(where: { $0 === old }) { // the next one takes its place, so a row of answers needs no arrows
      let same = (old as? ItemRow).flatMap { old in rows.first { ($0 as? ItemRow)?.item.id == old.item.id && ($0 as? ItemRow)?.card == old.card } }
      chosen = same ?? at.flatMap { stops.isEmpty ? nil : stops[min($0, stops.count - 1)] }
    }
    mark(focused)
    place()
  }
  func place() {
    guard let scroll = enclosingScrollView else { return }
    let width = scroll.contentSize.width
    var y: CGFloat = 2
    for row in rows {
      let tall = row.height(width - 16)
      row.frame = NSRect(x: 8, y: y, width: width - 16, height: tall)
      y += tall + ((row as? ItemRow)?.card == true ? 6 : 1)
    }
    setFrameSize(NSSize(width: width, height: max(y + 8, scroll.contentSize.height)))
  }
  func move(_ step: Int) {
    let stops = self.stops
    guard !stops.isEmpty else { return }
    let at = stops.firstIndex { $0 === chosen } ?? (step > 0 ? -1 : stops.count)
    if at + step < 0 { sidebar?.focusSearch(); return }
    chosen = stops[min(stops.count - 1, at + step)]
    mark(true)
    kiwiMoved(to: chosen)
    scrollToVisible(chosen!.frame.insetBy(dx: 0, dy: -20))
  }
  override func keyDown(with event: NSEvent) {
    let item = (chosen as? ItemRow), key = event.charactersIgnoringModifiers?.lowercased() ?? ""
    switch event.keyCode {
    case 53: sidebar?.leave(); return
    case 125: move(1); return
    case 126: move(-1); return
    case 48: sidebar?.focusSearch(); return
    case 36, 76: if let field = item?.field { window?.makeFirstResponder(field) } else { chosen?.press() }; return
    default: break
    }
    guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { super.keyDown(with: event); return }
    if event.isARepeat { return } // the next question takes this one's place: a held key must not answer that too
    if let item, let number = Int(key), item.item.token != nil,
       ([item.item.approve, item.item.decline].compactMap { $0 } + (item.item.choices ?? []).map(\.number)).contains(number) { item.choose(number) }
    else if key == "a", let item, let number = item.item.approve { item.choose(number) }
    else if key == "d", let item, let number = item.item.decline { item.choose(number) }
    else if key == "m", let item, let more = item.more, more.isEnabled { item.others(more) }
    else if key == "s", let item, item.item.settles == true { item.settled() }
    else if key == "/" { sidebar?.focusSearch() }
    else { NSSound.beep() }
  }
  override func mouseDown(with event: NSEvent) { takeFocus() }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .list }
  override func accessibilityLabel() -> String? { "What programs are doing" }
  override func accessibilityHelp() -> String? { "Arrow keys choose, Return shows the tab" }
  override func accessibilityChildren() -> [Any]? { rows }
  override func accessibilitySelectedChildren() -> [Any]? { focused ? [chosen].compactMap { $0 } : [] }
  override var accessibilityFocusedUIElement: Any? { focused ? chosen ?? self : nil }
}

@MainActor final class KiwiInboxView: NSVisualEffectView, NSSearchFieldDelegate {
  private let scroll = NSScrollView(), list = List(), edge = NSBox()
  let search = NSSearchField()
  private var shown: KiwiInbox?, found: KiwiInbox.Search?, timer: Timer?
  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .sidebar
    blendingMode = .withinWindow
    state = .followsWindowActiveState
    search.placeholderString = "Search all tabs"
    search.sendsSearchStringImmediately = true
    search.delegate = self
    search.setAccessibilityLabel("Search all tabs")
    edge.boxType = .separator
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.documentView = list
    for view in [search, scroll, edge] { addSubview(view) }
    setAccessibilityRole(.group)
    setAccessibilityLabel("Inbox")
  }
  required init?(coder: NSCoder) { fatalError("not used") }

  override func layout() {
    super.layout()
    search.frame = NSRect(x: 10, y: 10, width: bounds.width - 21, height: 28)
    scroll.frame = NSRect(x: 0, y: 46, width: bounds.width - 1, height: max(0, bounds.height - 46))
    edge.frame = NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
    list.place()
  }
  // Clicks and scrolling here must not reach the terminal.
  override func mouseDown(with event: NSEvent) { list.takeFocus() }
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}
  override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

  /// Takes what there is to show, if this tab is the one in view.
  func refresh(force: Bool = false) {
    guard force || window?.occlusionState.contains(.visible) == true || window?.isKeyWindow == true else { return }
    let model = kiwiInbox.model, search = kiwiInbox.search
    if shown != model || found != search {
      shown = model; found = search
      if let search { list.fill(results(search)) } else { list.fill(items(model)) }
      if let search, !search.pending, self.search.currentEditor() != nil {
        let total = search.groups.reduce(0) { $0 + $1.total }, tabs = search.groups.count
        kiwiSaySoon("inbox", total == 0 ? "No matches in any tab" : "\(total) match\(total == 1 ? "" : "es") in \(tabs) tab\(tabs == 1 ? "" : "s")")
      }
    }
    if self.search.currentEditor() == nil { self.search.stringValue = search?.query ?? "" }
    tick()
  }
  private func items(_ model: KiwiInbox) -> [Row] {
    var rows: [Row] = [], keep: [String: ItemRow] = [:]
    for (name, title, items) in [("needs", "Needs You", model.needs), ("working", "Working", model.working), ("settled", "Settled", model.settled)] where !items.isEmpty {
      rows.append(Heading(name == "needs" ? "\(title)  \(items.count)" : title))
      for item in items {
        let key = "\(name) \(item.id)", old = list.keep[key]
        let row = old?.item == item ? old! : ItemRow(item, section: name) // the same row keeps a reply being typed
        row.press = { kiwiInbox.report("show \(item.id)") }
        keep[key] = row; rows.append(row)
      }
    }
    list.keep = keep
    return rows.isEmpty ? [Note("Nothing needs you.\nAgents, long commands and failures show up here.")] : rows
  }
  private func results(_ search: KiwiInbox.Search) -> [Row] {
    var rows: [Row] = []
    for (index, group) in search.groups.enumerated() {
      let place = group.place.map { ($0 as NSString).lastPathComponent }
      rows.append(Heading([group.title, place].compactMap { $0 }.joined(separator: " · ") + "  \(group.total)"))
      for (at, match) in group.matches.enumerated() { rows.append(MatchRow(match) { kiwiInbox.report("open \(index + 1) \(at + 1)") }) }
      if group.total > group.matches.count { let more = Heading("\(group.total - group.matches.count) older"); more.label.font = .systemFont(ofSize: 11); rows.append(more) }
    }
    return rows.isEmpty ? [Note(search.pending ? "Searching…" : "No matches in any tab.")] : rows
  }

  /// Ages change at different times: wake only when the next one does.
  func tick() {
    timer?.invalidate(); timer = nil
    let now = kiwiInbox.clock()
    guard let next = list.rows.compactMap({ $0.tick(now) }).min(), window?.occlusionState.contains(.visible) == true else { return }
    let timer = Timer(timeInterval: max(0.05, next), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    timer.tolerance = min(5, next * 0.1)
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    let names = [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification]
    for name in names { NotificationCenter.default.removeObserver(self, name: name, object: nil) } // only these: the search field tells its delegate this way too
    guard let window else { timer?.invalidate(); timer = nil; return }
    for name in names {
      NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: name, object: window)
    }
    refresh()
  }
  @objc private func cameBack() { refresh() }

  func focusSearch() { window?.makeFirstResponder(search); search.currentEditor()?.selectAll(nil) }
  func focusList() { list.takeFocus() }
  func leave() { window?.makeFirstResponder(window?.contentView); kiwiInbox.report("leave") }
  var holdsFocus: Bool {
    guard let view = window?.firstResponder as? NSView else { return false }
    return view.isDescendant(of: self)
  }
  func edit(_ selector: Selector) -> Bool {
    guard let editor = window?.firstResponder as? NSTextView, editor.isDescendant(of: self) else { return false }
    return NSApp.sendAction(selector, to: editor, from: nil)
  }
  func controlTextDidChange(_ notification: Notification) {
    if (search.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
    kiwiInbox.report("query " + search.stringValue.replacingOccurrences(of: "\n", with: " "))
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if textView.hasMarkedText() { return false }
    switch selector {
    case #selector(NSResponder.cancelOperation(_:)):
      if search.stringValue.isEmpty { leave() } else { search.stringValue = ""; kiwiInbox.report("query ") }
    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): list.chosen = nil; list.takeFocus()
    case #selector(NSResponder.insertNewline(_:)):
      if let first = list.rows.first(where: { $0 is MatchRow }) { first.press() }
    default: return false
    }
    return true
  }

  func describe() -> String {
    list.rows.map { row in
      if let row = row as? ItemRow {
        let buttons = (row.buttons + row.choices as [NSButton]).map(\.title) + (row.more == nil ? [] : ["…"]) + (row.field == nil ? [] : ["Reply…"]) + (row.settle == nil ? [] : ["Settle"])
        return "  " + ([row.item.title, row.status.stringValue, row.card ? row.item.note ?? "" : "", buttons.joined(separator: "/")]).joined(separator: "|") + (row.selected ? "|selected" : "")
      }
      return (row is MatchRow ? "  " : "") + row.said + (row.selected ? "|selected" : "")
    }.joined(separator: "\n")
  }
  fileprivate func row(_ number: Int) -> Row? {
    let rows = list.rows.filter { !($0 is Heading) && !($0 is Note) }
    return number >= 1 && number <= rows.count ? rows[number - 1] : nil
  }
}

@MainActor final class KiwiInboxModel {
  var model = KiwiInbox(), search: KiwiInbox.Search?, choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  var clock: () -> Double = { Date().timeIntervalSince1970 }
  let views = NSHashTable<KiwiInboxView>.weakObjects()
  func report(_ choice: String) { choices.append(choice); glfwPostEmptyEvent() }
  func refresh() { for view in views.allObjects { view.refresh() } }
}
@MainActor private let kiwiInbox = KiwiInboxModel()
private var sidebarKey: UInt8 = 0

@MainActor private func sidebar(_ pointer: UnsafeMutableRawPointer?) -> KiwiInboxView? {
  guard let window = pointer.flatMap({ Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }) else { return nil }
  return objc_getAssociatedObject(window, &sidebarKey) as? KiwiInboxView
}

/// Put the sidebar on the left of this window, `width` points wide; 0 takes it away.
@MainActor @_cdecl("kiwi_inbox_place")
public func kiwi_inbox_place(_ pointer: UnsafeMutableRawPointer?, _ width: Double) {
  guard let window = pointer.flatMap({ Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }), let content = window.contentView else { return }
  let existing = sidebar(pointer)
  if width <= 0 {
    guard let existing, existing.superview != nil else { return }
    if existing.holdsFocus { window.makeFirstResponder(content) }
    existing.removeFromSuperview()
    return
  }
  let view = existing ?? KiwiInboxView(frame: .zero)
  if existing == nil { objc_setAssociatedObject(window, &sidebarKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC); kiwiInbox.views.add(view) }
  view.frame = NSRect(x: content.bounds.minX, y: content.bounds.minY, width: width, height: content.bounds.height)
  view.autoresizingMask = [.height, .maxXMargin]
  if view.superview == nil { content.addSubview(view); view.refresh(force: true) }
}

/// "list" or "search" gets the keyboard; "terminal" gives it back.
@MainActor @_cdecl("kiwi_inbox_focus")
public func kiwi_inbox_focus(_ pointer: UnsafeMutableRawPointer?, _ part: UnsafePointer<CChar>) {
  guard let view = sidebar(pointer), view.superview != nil else { return }
  switch String(cString: part) {
  case "list": view.focusList()
  case "search": view.focusSearch()
  default: if view.holdsFocus { view.window?.makeFirstResponder(view.window?.contentView) }
  }
}
@MainActor @_cdecl("kiwi_inbox_has_focus")
public func kiwi_inbox_has_focus(_ pointer: UnsafeMutableRawPointer?) -> Int32 { sidebar(pointer)?.holdsFocus == true ? 1 : 0 }

/// Copy, paste and select all for a field of the sidebar; 0 when it does not have the keyboard.
@MainActor @_cdecl("kiwi_inbox_edit_action")
public func kiwi_inbox_edit_action(_ pointer: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>) -> Int32 {
  sidebar(pointer)?.edit(NSSelectorFromString(String(cString: name))) == true ? 1 : 0
}

@MainActor @_cdecl("kiwi_inbox_set")
public func kiwi_inbox_set(_ json: UnsafePointer<CChar>) -> Int32 {
  guard let model = try? JSONDecoder().decode(KiwiInbox.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiInbox.model = model
  kiwiInbox.refresh()
  return 1
}
/// What was found so far, or NULL when nothing is searched for.
@MainActor @_cdecl("kiwi_inbox_found")
public func kiwi_inbox_found(_ json: UnsafePointer<CChar>?) -> Int32 {
  var search: KiwiInbox.Search?
  if let json {
    guard let decoded = try? JSONDecoder().decode(KiwiInbox.Search.self, from: Data(String(cString: json).utf8)) else { return 0 }
    search = decoded
  }
  kiwiInbox.search = search
  kiwiInbox.refresh()
  return 1
}

/// What the user did since the last call, or NULL.
@MainActor @_cdecl("kiwi_inbox_take")
public func kiwi_inbox_take() -> UnsafePointer<CChar>? {
  guard !kiwiInbox.choices.isEmpty else { return nil }
  free(kiwiInbox.handedOver)
  kiwiInbox.handedOver = strdup(kiwiInbox.choices.removeFirst())
  return UnsafePointer(kiwiInbox.handedOver)
}

/// For checks: "describe", "press N" clicks row N, "button N TITLE" a button in it, "reply N TEXT", "type TEXT" searches,
/// "picture WIDTH HEIGHT light|dark PATH" draws it without a window.
@MainActor @_cdecl("kiwi_inbox_test")
public func kiwi_inbox_test(_ pointer: UnsafeMutableRawPointer?, _ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 2).map(String.init)
  let view = sidebar(pointer)
  view?.refresh(force: true)
  var answer = ""
  switch parts.first ?? "" {
  case "press": view?.row(Int(parts[1]) ?? 0)?.press()
  case "button":
    guard let row = view?.row(Int(parts[1]) ?? 0) as? ItemRow else { break }
    (row.buttons + row.choices as [NSButton] + [row.settle].compactMap { $0 }).first { $0.title == parts[2] || parts[2] == "Settle" && $0 === row.settle }?.performClick(nil)
  case "reply":
    guard let row = view?.row(Int(parts[1]) ?? 0) as? ItemRow, let field = row.field else { break }
    view?.window?.makeFirstResponder(field)
    (field.currentEditor() as? NSTextView)?.insertText(parts[2], replacementRange: NSRange(location: NSNotFound, length: 0))
    (field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
  case "type":
    view?.focusSearch()
    (view?.search.currentEditor() as? NSTextView)?.insertText(parts.dropFirst().joined(separator: " "), replacementRange: NSRange(location: NSNotFound, length: 0))
  case "picture":
    let rest = String(cString: request).split(separator: " ", maxSplits: 4).map(String.init)
    let size = NSSize(width: Double(rest[1])!, height: Double(rest[2])!)
    let drawn = KiwiInboxView(frame: NSRect(origin: .zero, size: size))
    answer = drawOffscreen(drawn, look: rest[3], to: rest.count > 4 ? rest[4] : "") { drawn.refresh(force: true); drawn.layoutSubtreeIfNeeded(); drawn.refresh(force: true) } ? "drawn" : "failed"
  default: answer = view?.superview == nil ? "closed" : "open\n" + view!.describe()
  }
  free(kiwiInbox.handedOver)
  kiwiInbox.handedOver = strdup(answer)
  return UnsafePointer(kiwiInbox.handedOver)
}
