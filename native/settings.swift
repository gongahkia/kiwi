// The Settings window: a page for each area, with a control for each line of the settings file that has one.
// Lua keeps the list and writes the file (src/kiwi/app/settings.lua); this file shows it and reports changes.
import AppKit
import UniformTypeIdentifiers

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct Option: Decodable, Equatable { var value: String, title: String }
private struct Item: Decodable {
  var name: String, key: String, title: String, detail: String?, kind: String, value: String?, custom: String?, line: String?
  var minimum: Double?, maximum: Double?, step: Double?, unit: String?, zero: String?, percent: Bool?
  var written: Bool, enabled: Bool, overridden: Bool?, options: [Option]?, button: String?
}
private struct Section: Decodable { var title: String?, items: [Item] }
private struct Page: Decodable { var id: String, title: String, icon: String, color: String, preview: String?, file: Bool?, groups: [Section] }
private struct Theme: Decodable { var foreground: String, background: String, palette: [String], font: String, size: Double, opacity: Double, cursor: String }
private struct Listing: Decodable { var pages: [Page], problem: String?, welcome: Bool?, path: String?, exists: Bool, page: String?, others: [String], theme: Theme, menu_bar: MenuBarLook, notch: NotchLook }

private func color(_ hex: String) -> NSColor {
  let value = Int(hex.dropFirst(), radix: 16) ?? 0
  return NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
}
private func tint(_ name: String) -> NSColor {
  ["gray": .systemGray, "purple": .systemPurple, "black": NSColor(white: 0.22, alpha: 1), "blue": .systemBlue, "teal": .systemTeal, "green": .systemGreen, "indigo": .systemIndigo,
   "orange": .systemOrange, "red": .systemRed, "pink": .systemPink][name] ?? .systemGray
}
@MainActor private func words(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
  let field = NSTextField(wrappingLabelWithString: string)
  field.font = .systemFont(ofSize: size, weight: weight); field.textColor = color; field.isSelectable = false
  return field
}
@MainActor private func height(_ field: NSTextField, _ width: CGFloat) -> CGFloat { ceil(field.sizeThatFits(NSSize(width: width, height: 2000)).height) }
private func shortText(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

/// An SF Symbol on a colored tile, as in System Settings.
private final class Tile: NSView {
  let symbol: String, fill: NSColor
  init(_ symbol: String, _ fill: NSColor) { self.symbol = symbol; self.fill = fill; super.init(frame: .zero) }
  required init?(coder: NSCoder) { fatalError() }
  override func draw(_ dirty: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds, xRadius: bounds.width * 0.26, yRadius: bounds.width * 0.26)
    NSGradient(starting: fill.blended(withFraction: 0.18, of: .white) ?? fill, ending: fill)?.draw(in: shape, angle: -90)
    guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: bounds.width * 0.5, weight: .medium).applying(.init(paletteColors: [.white]))) else { return }
    let fit = min(1, bounds.width * 0.72 / max(image.size.width, image.size.height)), size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
    image.draw(in: NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height))
  }
}

/// Click it and press the keys. Escape leaves it as it was, Delete clears it.
private final class Recorder: NSButton {
  var text = "" { didSet { refresh() } }
  var recording = false { didSet { refresh() } }
  var chosen: (String) -> Void = { _ in }
  static let names: [UInt16: String] = [50: "grave", 43: "comma", 24: "equal", 27: "minus", 42: "backslash", 36: "enter", 49: "space", 48: "tab", 53: "escape",
    123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "page_up", 121: "page_down",
    122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12"]
  static let signs = ["grave": "`", "comma": ",", "equal": "=", "minus": "-", "backslash": "\\", "enter": "↩", "space": "Space", "tab": "⇥", "left": "←", "right": "→", "down": "↓", "up": "↑"]
  override var acceptsFirstResponder: Bool { true }
  override var canBecomeKeyView: Bool { true }
  static func shown(_ text: String) -> String {
    if text.isEmpty { return "Record Shortcut" }
    var signs = "", key = ""
    let parts = text.split(separator: "+").map(String.init)
    for (names, sign) in [(["ctrl", "control"], "⌃"), (["alt", "opt", "option"], "⌥"), (["shift"], "⇧"), (["cmd", "command", "super"], "⌘")] where parts.contains(where: names.contains) { signs += sign }
    key = parts.last ?? ""
    return signs + (Self.signs[key] ?? key.replacingOccurrences(of: "_", with: " ").capitalized)
  }
  func refresh() {
    title = recording ? "Press the keys…" : Self.shown(text); superview?.needsLayout = true
    for part in [self, cell].compactMap({ $0 }) as [NSAccessibilityProtocol] { part.setAccessibilityValue(recording ? title : text.isEmpty ? "None" : title) }
    if recording { kiwiSay("Press the keys. Escape stops, Delete clears.", urgent: true) }
  }
  override func mouseDown(with event: NSEvent) { guard isEnabled else { return }; recording = true; window?.makeFirstResponder(self) }
  override func resignFirstResponder() -> Bool { recording = false; return super.resignFirstResponder() }
  override func performKeyEquivalent(with event: NSEvent) -> Bool { if recording { take(event); return true }; return super.performKeyEquivalent(with: event) }
  override func keyDown(with event: NSEvent) { if recording { take(event) } else if event.keyCode == 49 { recording = true } else { super.keyDown(with: event) } }
  private func take(_ event: NSEvent) {
    let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
    if event.keyCode == 53 && flags.isEmpty { recording = false; return }
    if event.keyCode == 51 && flags.isEmpty { recording = false; chosen("none"); return }
    guard let key = Self.names[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return }
    var parts: [String] = []
    if flags.contains(.control) { parts.append("ctrl") }
    if flags.contains(.option) { parts.append("alt") }
    if flags.contains(.shift) { parts.append("shift") }
    if flags.contains(.command) { parts.append("cmd") }
    recording = false
    chosen((parts + [key]).joined(separator: "+"))
  }
}

@MainActor private let monospacedFamilies: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
  guard !family.hasPrefix("."), let members = NSFontManager.shared.availableMembers(ofFontFamily: family), let name = members.first?[0] as? String else { return false }
  return NSFont(name: name, size: 12)?.isFixedPitch == true
}

/// A color that is told about once the choice rests, because each one is written to the file.
@MainActor private final class ColorWell: NSColorWell {
  var chosen: (String) -> Void = { _ in }
  private var shown = "", due: DispatchWorkItem?
  private static func text(_ color: NSColor) -> String? {
    guard let plain = color.usingColorSpace(.sRGB) else { return nil }
    let part = { (value: CGFloat) in Int((min(1, max(0, value)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", part(plain.redComponent), part(plain.greenComponent), part(plain.blueComponent))
  }
  func show(_ value: String?) {
    guard due == nil else { return }
    shown = value ?? "none"
    color = shown == "none" ? .clear : KiwiNative.color(shown)
    say()
    target = self; action = #selector(changed)
  }
  private func say() { for part in [self, cell].compactMap({ $0 }) as [NSAccessibilityProtocol] { part.setAccessibilityValue(shown == "none" ? "From the theme" : shown) } }
  @objc private func changed() {
    due?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.due = nil
      if let text = Self.text(self.color), text != self.shown { self.shown = text; self.say(); self.chosen(text) }
    }
    due = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
  }
}

/// One setting: its words, its control, and how it stands in the file.
@MainActor private final class Row: NSView {
  override var isFlipped: Bool { true }
  var item: Item
  let title: NSTextField, detail: NSTextField, key: NSTextField, reset = NSButton()
  var control: NSView = NSView(), label: NSTextField?
  var hovered = false { didSet { key.animator().alphaValue = hovered ? 1 : 0 } }
  init(_ item: Item) {
    self.item = item
    title = words(item.title, 13); detail = words("", 11, .regular, .secondaryLabelColor)
    key = words(item.key, 10, .regular, .secondaryLabelColor); key.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
    super.init(frame: .zero)
    build()
    reset.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: "Reset")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
    reset.isBordered = false; reset.contentTintColor = .secondaryLabelColor; reset.target = self; reset.action = #selector(clear)
    reset.toolTip = "Use the default, and take “\(item.key)” out of the settings file"
    reset.setAccessibilityLabel("Reset \(item.title)")
    key.alphaValue = 0
    [title, detail, key, control, reset].forEach(addSubview)
    if let label { addSubview(label) }
    if let control = control as? NSControl { kiwiName(control, item.button ?? item.title) }
    kiwiDecoration(title, detail, key) // the control's name and help
    let menu = NSMenu()
    let copy = NSMenuItem(title: "Copy Line for Settings File", action: #selector(copyLine), keyEquivalent: ""); copy.target = self
    menu.addItem(copy)
    self.menu = menu
    update(item)
  }
  required init?(coder: NSCoder) { fatalError() }

  private func build() {
    switch item.kind {
    case "switch":
      let made = NSSwitch(); made.controlSize = .small; made.target = self; made.action = #selector(flipped(_:)); control = made
    case "choice", "font", "file":
      let made = NSPopUpButton(frame: .zero, pullsDown: false); made.target = self; made.action = #selector(picked(_:)); control = made
    case "color":
      let made = ColorWell(frame: .zero); made.colorWellStyle = .minimal; made.supportsAlpha = false
      made.chosen = { [weak self] text in self?.send(text) }
      control = made
    case "text":
      let made = NSTextField(string: ""); made.font = .monospacedSystemFont(ofSize: 11, weight: .regular); made.alignment = .right; made.lineBreakMode = .byTruncatingTail
      made.target = self; made.action = #selector(wrote(_:)); made.placeholderString = item.zero; control = made
    case "button":
      let made = NSButton(title: item.button ?? item.title, target: self, action: #selector(pressed)); made.bezelStyle = .rounded; made.controlSize = .small; control = made
    case "shortcut":
      let made = Recorder(title: "", target: nil, action: nil); made.bezelStyle = .rounded
      made.chosen = { [weak self] text in self?.send(text) }
      control = made
    default:
      let made = NSSlider(value: 0, minValue: item.minimum ?? 0, maxValue: item.maximum ?? 1, target: self, action: #selector(slid(_:)))
      made.controlSize = .small; made.isContinuous = true; control = made
      let field = NSTextField(string: ""); field.alignment = .right; field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
      field.isBordered = false; field.drawsBackground = false; field.focusRingType = .exterior; field.target = self; field.action = #selector(typed(_:))
      kiwiName(field, item.title + ", number")
      label = field
    }
  }

  func number(_ value: Double) -> String {
    if value == 0, let zero = item.zero { return zero }
    if item.percent == true { return "\(Int((value * 100).rounded()))%" }
    let text = value == value.rounded() ? Int(value).formatted() : String(format: "%g", value)
    return item.unit == nil ? text : item.unit == "%" ? text + "%" : text + " " + item.unit!
  }

  func update(_ next: Item) {
    item = next
    var notes = [next.detail].compactMap { $0 }
    if let custom = next.custom { notes.append("The file says “\(custom)”.") }
    if next.overridden == true { notes.append("Something else decides this now: a launch option or the environment.") }
    detail.stringValue = notes.joined(separator: " ")
    detail.textColor = next.overridden == true ? .systemOrange : .secondaryLabelColor
    detail.isHidden = notes.isEmpty
    title.textColor = next.enabled ? .labelColor : .tertiaryLabelColor
    if let control = control as? NSControl { kiwiName(control, next.button ?? next.title, control is Recorder ? [detail.stringValue, "Press Space, then the keys"].filter { !$0.isEmpty }.joined(separator: " ") : detail.stringValue) }
    reset.isHidden = !next.written
    (control as? NSControl)?.isEnabled = next.enabled
    switch control {
    case let made as NSSwitch: let state: NSControl.StateValue = next.value == "true" ? .on : .off; if made.state != state { made.state = state }
    case let made as NSPopUpButton:
      var options = item.kind == "file" ? files(next.value) : next.options ?? monospacedFamilies.map { Option(value: $0, title: $0) }
      if item.kind == "font", let zero = next.zero { options.insert(Option(value: "none", title: zero), at: 0) }
      if let value = next.value, !options.contains(where: { $0.value == value }) { options.insert(Option(value: value, title: value), at: 0) }
      if let custom = next.custom { options.insert(Option(value: "", title: custom), at: 0) }
      if made.itemArray.map({ $0.representedObject as? String }) != options.map({ $0.value }) {
        made.removeAllItems()
        for option in options { made.menu?.addItem({ let entry = NSMenuItem(title: option.title, action: nil, keyEquivalent: ""); entry.representedObject = option.value; return entry }()) }
      }
      made.selectItem(at: options.firstIndex { $0.value == (next.value ?? "") } ?? 0)
    case let made as ColorWell: made.show(next.value)
    case let made as NSTextField where item.kind == "text": if made.currentEditor() == nil { made.stringValue = next.value == "none" ? "" : next.value ?? "" }
    case let made as Recorder: made.text = next.value ?? ""
    case let made as NSSlider:
      let value = Double(next.value ?? "") ?? made.minValue
      if !dragging { made.doubleValue = value }
      made.setAccessibilityValueDescription(number(value)); made.cell?.setAccessibilityValueDescription(number(value))
      if label?.currentEditor() == nil { label?.stringValue = next.custom ?? number(value) }
      label?.isEnabled = next.enabled; label?.textColor = next.enabled ? .secondaryLabelColor : .tertiaryLabelColor
    default: break
    }
    needsLayout = true
  }

  var dragging: Bool { NSApp.currentEvent.map { [.leftMouseDown, .leftMouseDragged].contains($0.type) } ?? false }
  func send(_ value: String) { kiwiSettings.choose("set \(item.name) \(value)") }
  @objc func wrote(_ sender: NSTextField) {
    let text = sender.stringValue.trimmingCharacters(in: .whitespaces)
    if (text.isEmpty ? "none" : text) != item.value { send(text.isEmpty ? "none" : text) }
  }
  @objc func pressed() { kiwiSettings.choose("press \(item.name)") }
  @objc func flipped(_ sender: NSSwitch) { send(sender.state == .on ? "true" : "false") }
  func files(_ value: String?) -> [Option] {
    let own = value == nil || value == "none" ? [] : [Option(value: value!, title: (value! as NSString).lastPathComponent)]
    return [Option(value: "none", title: "None")] + own + [Option(value: "choose", title: "Choose…")]
  }
  private func chooseFile() {
    let chooser = NSOpenPanel()
    chooser.canChooseDirectories = false; chooser.canChooseFiles = true
    if let type = UTType(filenameExtension: "wgsl") { chooser.allowedContentTypes = [type] }
    if let value = item.value, value != "none" { chooser.directoryURL = URL(fileURLWithPath: value).deletingLastPathComponent() }
    chooser.prompt = "Use"; chooser.message = "Choose a shader written in WGSL."
    guard let window else { return }
    chooser.beginSheetModal(for: window) { [weak self] response in
      MainActor.assumeIsolated { if response == .OK, let path = chooser.url?.path { self?.send(path) } }
    }
  }
  @objc func picked(_ sender: NSPopUpButton) {
    if item.kind == "file" && sender.selectedItem?.representedObject as? String == "choose" { update(item); return chooseFile() }
    if let value = sender.selectedItem?.representedObject as? String, !value.isEmpty { send(value) }
  }
  @objc func slid(_ sender: NSSlider) {
    let step = item.step ?? 1, value = min(sender.maxValue, max(sender.minValue, (sender.doubleValue / step).rounded() * step))
    label?.stringValue = number(value)
    if !dragging { sender.doubleValue = value; send(String(format: "%g", value)) } // the file is written once, when the knob is let go
  }
  @objc func typed(_ sender: NSTextField) {
    let text = sender.stringValue.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
    let digits = text.prefix { $0.isNumber || $0 == "." }
    if let value = Double(digits) { let wanted = item.percent == true && (text.hasSuffix("%") || value > 1) ? value / 100 : value; if String(format: "%g", wanted) != item.value { send(String(format: "%.10g", wanted)) } }
    window?.makeFirstResponder(nil)
    update(item)
  }
  @objc func clear() { kiwiSettings.choose("reset \(item.name)") }
  @objc func copyLine() {
    let text = item.line ?? "\(item.key) = \(item.value ?? item.custom ?? "")"
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
  }

  var controlWidth: CGFloat {
    switch control {
    case is NSSwitch: return control.intrinsicContentSize.width
    case is NSSlider: return 210
    case is ColorWell: return 44
    case is NSTextField: return 180
    default: return min(240, max(120, control.intrinsicContentSize.width))
    }
  }
  func high(_ width: CGFloat) -> CGFloat {
    let room = width - controlWidth - 62
    return max(44, height(title, room) + (detail.isHidden ? 0 : height(detail, room) + 1) + 20)
  }
  override func layout() {
    super.layout()
    let wide = controlWidth, room = bounds.width - wide - 62, first = height(title, room), second = detail.isHidden ? 0 : height(detail, room)
    let top = (bounds.height - first - (second > 0 ? second + 1 : 0)) / 2
    let shown = min(room, ceil(title.sizeThatFits(NSSize(width: 1000, height: 30)).width))
    title.frame = NSRect(x: 14, y: top, width: room, height: first)
    detail.frame = NSRect(x: 14, y: top + first + 1, width: room, height: second)
    let size = ceil(key.sizeThatFits(NSSize(width: 1000, height: 20)).width)
    key.frame = NSRect(x: 14 + shown + 6, y: top + 2, width: size + 2, height: 13)
    key.isHidden = shown + size + 10 > room
    reset.frame = NSRect(x: bounds.width - wide - 40, y: (bounds.height - 20) / 2, width: 20, height: 20)
    let x = bounds.width - wide - 14
    if let label {
      label.frame = NSRect(x: bounds.width - 14 - 72, y: (bounds.height - 17) / 2, width: 72, height: 17)
      control.frame = NSRect(x: x, y: (bounds.height - 20) / 2, width: wide - 78, height: 20)
    } else {
      let tall = control is ColorWell ? 24 : control.intrinsicContentSize.height
      control.frame = NSRect(x: x, y: (bounds.height - tall) / 2, width: wide, height: tall)
    }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
  }
  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }
}

private final class Card: NSView {
  override var isFlipped: Bool { true }
  var lines: [CGFloat] = []
  override func draw(_ dirty: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    NSColor.labelColor.wash(0.04).setFill(); path.fill()
    kiwiHairline.setStroke(); path.stroke()
    NSColor.separatorColor.setFill()
    for y in lines { NSRect(x: 14, y: y, width: bounds.width - 28, height: 1).fill(using: .sourceOver) }
  }
}

/// A few lines of a terminal in the chosen colors, font and cursor.
private final class ThemePreview: NSView {
  override var isFlipped: Bool { true }
  var theme: Theme? { didSet { needsDisplay = true } }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .image }
  override func accessibilityLabel() -> String? { "Sample of the colors, font and cursor" }
  override func draw(_ dirty: NSRect) {
    guard let theme else { return }
    let shape = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState(); shape.addClip()
    NSGradient(starting: .systemIndigo, ending: .systemPink)?.draw(in: bounds, angle: 30) // seen through a background that is not solid
    color(theme.background).withAlphaComponent(theme.opacity).setFill(); bounds.fill(using: .sourceOver)
    let size = CGFloat(min(20, max(9, theme.size * 0.7))) // Kiwi's sizes are pixels of a sharp display
    let font = (theme.font.isEmpty ? nil : NSFontManager.shared.font(withFamily: theme.font, traits: [], weight: 5, size: size)) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    let plain = color(theme.foreground), colors = theme.palette.map(color)
    func line(_ parts: [(String, NSColor)], _ row: CGFloat) -> NSPoint {
      let text = NSMutableAttributedString()
      for (word, tint) in parts { text.append(NSAttributedString(string: word, attributes: [.font: font, .foregroundColor: tint])) }
      text.draw(at: NSPoint(x: 16, y: 12 + row * size * 1.45))
      return NSPoint(x: 16 + text.size().width, y: 12 + row * size * 1.45)
    }
    _ = line([("~/code/kiwi ", colors[4]), ("main ", colors[5]), ("$ ", colors[2]), ("make test", plain)], 0)
    _ = line([("PASS ", colors[2]), ("1209 tests ", plain), ("in 3.1 s", colors[8])], 1)
    _ = line([("warn ", colors[3]), ("slow: search_all ", plain), ("error ", colors[1]), ("none", colors[6])], 2)
    let end = line([("~/code/kiwi ", colors[4]), ("main ", colors[5]), ("$ ", colors[2])], 3)
    let cell = NSSize(width: NSAttributedString(string: "m", attributes: [.font: font]).size().width, height: size * 1.3)
    plain.setFill()
    switch theme.cursor {
    case "bar": NSRect(x: end.x, y: end.y, width: 2, height: cell.height).fill()
    case "underline": NSRect(x: end.x, y: end.y + cell.height - 2, width: cell.width, height: 2).fill()
    default: NSRect(x: end.x, y: end.y, width: cell.width, height: cell.height).fill()
    }
    for (index, tint) in colors.enumerated() {
      tint.setFill()
      NSBezierPath(ovalIn: NSRect(x: bounds.width - 16 - CGFloat(8 - index % 8) * 16, y: bounds.height - 42 + CGFloat(index / 8) * 16, width: 11, height: 11)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    NSColor.separatorColor.setStroke(); shape.stroke()
  }
}

@MainActor private final class PageView: NSView {
  override var isFlipped: Bool { true }
  static let width: CGFloat = 560
  var rows: [Row] = [], theme: ThemePreview?, bar: MenuBarSample?, notch: NSView?, shape = ""

  /// Build the page again only if its rows changed, so that no control jumps while it is used.
  func show(_ pages: [Page], _ listing: Listing, searching: Bool) {
    let next = pages.map { page in page.id + ":" + page.groups.flatMap(\.items).map(\.name).joined(separator: ",") }.joined(separator: ";") + "|\(searching)|\(listing.others.count)|\(listing.exists)"
    if next != shape { shape = next; build(pages, listing, searching) }
    let items = pages.flatMap(\.groups).flatMap(\.items)
    let before = rows.map { $0.high(Self.width - 40) }
    for (row, item) in zip(rows, items) { row.update(item) }
    theme?.theme = listing.theme; bar?.look = listing.menu_bar; kiwiNotchPreview(notch, listing.notch)
    guard before != rows.map({ $0.high(Self.width - 40) }) else { return } // a note came or went
    let used = (window?.firstResponder as? NSView).flatMap { used in rows.first { used.isDescendant(of: $0) } }
    build(pages, listing, searching)
    if let used, let row = rows.first(where: { $0.item.name == used.item.name }) { window?.makeFirstResponder(row.control) } // the keyboard stays where it was
  }

  private func build(_ pages: [Page], _ listing: Listing, _ searching: Bool) {
    subviews.forEach { $0.removeFromSuperview() }
    rows = []; theme = nil; bar = nil; notch = nil
    let inner = Self.width - 40
    var y: CGFloat = 12
    func place(_ view: NSView, _ tall: CGFloat, _ x: CGFloat = 20, _ wide: CGFloat? = nil) { view.frame = NSRect(x: x, y: y, width: wide ?? inner, height: tall); addSubview(view); y += tall }
    func heading(_ text: String) { let field = words(text, 13, .semibold); place(field, height(field, inner - 4), 22, inner - 4); y += 7 }
    if listing.welcome == true && !searching && pages.first?.id == "general" {
      let field = words("Welcome to Kiwi. Have a look around: the Notch and Menu Bar pages show what runs while you are in other apps. You can open this any time with Command-comma.", 13, .regular, .secondaryLabelColor)
      place(field, height(field, inner - 4), 22, inner - 4); y += 16
    }
    for page in pages {
      if page.preview == "theme" && !searching { let made = ThemePreview(); made.theme = listing.theme; theme = made; place(made, 130); y += 20 }
      if page.preview == "menu-bar" && !searching { let made = MenuBarSample(frame: .zero); made.look = listing.menu_bar; bar = made; place(made, 76); y += 20 }
      if page.preview == "notch" && !searching { let made = kiwiNotchPreview(NSSize(width: inner, height: 120)); notch = made; kiwiNotchPreview(made, listing.notch); place(made, 120); y += 20 }
      if page.preview == "mascot" && !searching { place(kiwiMascotPreview(NSSize(width: inner, height: 120)), 120); y += 20 }
      for group in page.groups where !group.items.isEmpty {
        if let title = searching ? page.title : group.title { heading(title) }
        let card = Card()
        var low: CGFloat = 0
        for (index, item) in group.items.enumerated() {
          if index > 0 { card.lines.append(low) }
          let row = Row(item), tall = row.high(inner)
          row.frame = NSRect(x: 0, y: low, width: inner, height: tall); card.addSubview(row); rows.append(row)
          low += tall
        }
        place(card, low); y += 20
      }
      if page.file == true && !searching {
        let path = words(listing.path.map(shortText) ?? "", 12, .regular, .secondaryLabelColor); path.isSelectable = true
        heading(listing.exists ? "Every change here is a line in this file" : "Your first change creates this file")
        place(path, height(path, inner - 4), 22, inner - 4); y += 10
        var x: CGFloat = 20
        for (title, request) in [("Open in Editor", "open"), ("Show in Finder", "reveal")] {
          let button = NSButton(title: title, target: self, action: #selector(ask(_:))); button.bezelStyle = .rounded; button.identifier = .init(request)
          button.sizeToFit(); button.setFrameOrigin(NSPoint(x: x, y: y)); addSubview(button); x += button.frame.width + 8
        }
        y += 44
        heading("Only in the file")
        let text = listing.others.isEmpty ? "Key bindings, launch profiles, single colors, font features, imports and scripts have no control here. Add them to the file; the User Guide lists them all."
          : listing.others.prefix(40).joined(separator: "\n")
        let field = words(text, listing.others.isEmpty ? 12 : 11, .regular, .secondaryLabelColor)
        if !listing.others.isEmpty { field.font = .monospacedSystemFont(ofSize: 11, weight: .regular); field.isSelectable = true }
        place(field, height(field, inner - 4), 22, inner - 4); y += 20
      }
    }
    if pages.allSatisfy({ $0.groups.allSatisfy(\.items.isEmpty) }) { let none = words("No setting matches", 13, .regular, .secondaryLabelColor); none.alignment = .center; y += 40; place(none, 20) }
    setFrameSize(NSSize(width: Self.width, height: y))
  }
  @objc func ask(_ sender: NSButton) { kiwiSettings.choose(sender.identifier!.rawValue) }
}

@MainActor private final class SettingsWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
  var window: NSWindow?, choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  var listing: Listing?, page = "general"
  let view = PageView(frame: .zero), table = NSTableView(), search = NSSearchField(), scroll = NSScrollView(), problem = words("", 12, .medium, .systemRed)
  var problemHeight: NSLayoutConstraint?, pageWidth: NSLayoutConstraint?

  func choose(_ request: String) { choices.append(request); glfwPostEmptyEvent() }

  func show(_ next: Listing, front: Bool) {
    listing = next
    if window == nil && front { make() }
    refresh()
    guard front else { return }
    window?.makeKeyAndOrderFront(nil)
  }

  var query: String { search.stringValue.trimmingCharacters(in: .whitespaces) }
  func refresh() {
    guard let listing else { return }
    if table.numberOfRows != listing.pages.count { table.reloadData() }
    if query.isEmpty {
      if let row = listing.pages.firstIndex(where: { $0.id == page }) {
        if table.selectedRow != row { table.selectRowIndexes([row], byExtendingSelection: false) }
        window?.title = listing.pages[row].title
        view.show([listing.pages[row]], listing, searching: false)
      }
    } else {
      window?.title = "Search"
      view.show(listing.pages.compactMap { page in
        let items = page.groups.flatMap(\.items).filter { item in
          [item.title, item.detail ?? "", item.key, page.title].contains { $0.localizedCaseInsensitiveContains(query) } || (item.options ?? []).contains { $0.title.localizedCaseInsensitiveContains(query) }
        }
        if items.isEmpty { return nil }
        var found = page; found.groups = [Section(title: nil, items: items)]
        return found
      }, listing, searching: true)
    }
    if let said = listing.problem, said != problem.stringValue, window?.isVisible == true { kiwiSay(said, urgent: true) }
    problem.stringValue = listing.problem ?? ""; problem.isHidden = listing.problem == nil
    problemHeight?.constant = listing.problem == nil ? 0 : height(problem, PageView.width - 44) + 10
  }

  func make() {
    let split = NSSplitViewController(), side = NSViewController(), main = NSViewController()
    let column = NSView(frame: NSRect(x: 0, y: 0, width: 210, height: 600))
    search.placeholderString = "Search"; search.delegate = self; search.sendsSearchStringImmediately = true
    table.addTableColumn(NSTableColumn(identifier: .init("page"))); table.headerView = nil; table.style = .sourceList; table.rowHeight = 30
    table.dataSource = self; table.delegate = self; table.backgroundColor = .clear; table.allowsEmptySelection = true
    table.setAccessibilityLabel("Settings pages")
    let list = NSScrollView(); list.documentView = table; list.drawsBackground = false; list.hasVerticalScroller = true; list.autohidesScrollers = true
    for part in [search, list] { part.translatesAutoresizingMaskIntoConstraints = false; column.addSubview(part) }
    NSLayoutConstraint.activate([
      search.topAnchor.constraint(equalTo: column.safeAreaLayoutGuide.topAnchor, constant: 6), search.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 12),
      search.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -12), list.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
      list.leadingAnchor.constraint(equalTo: column.leadingAnchor), list.trailingAnchor.constraint(equalTo: column.trailingAnchor), list.bottomAnchor.constraint(equalTo: column.bottomAnchor),
    ])
    side.view = column
    let body = NSView(frame: NSRect(x: 0, y: 0, width: PageView.width, height: 600))
    scroll.documentView = view; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
    for part in [problem, scroll] { part.translatesAutoresizingMaskIntoConstraints = false; body.addSubview(part) }
    let high = problem.heightAnchor.constraint(equalToConstant: 0), wide = body.widthAnchor.constraint(equalToConstant: PageView.width); problemHeight = high; pageWidth = wide
    NSLayoutConstraint.activate([
      problem.topAnchor.constraint(equalTo: body.safeAreaLayoutGuide.topAnchor), problem.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 22),
      problem.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -22), high, scroll.topAnchor.constraint(equalTo: problem.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor),
      wide,
    ])
    main.view = body
    let sidebar = NSSplitViewItem(sidebarWithViewController: side); sidebar.minimumThickness = 210; sidebar.maximumThickness = 210; sidebar.canCollapse = false
    split.addSplitViewItem(sidebar); split.addSplitViewItem(NSSplitViewItem(viewController: main))
    let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 210 + PageView.width, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    made.isReleasedWhenClosed = false; made.tabbingMode = .disallowed; made.delegate = self; made.identifier = .init("KiwiSettings")
    made.toolbar = NSToolbar(identifier: "KiwiSettings"); made.toolbarStyle = .unified
    made.contentViewController = split
    window = made
    made.setContentSize(NSSize(width: 211 + PageView.width, height: 600))
    fit()
    NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { kiwiSettings.fit() } }
    made.center(); made.setFrameAutosaveName("KiwiSettings"); fit()
  }
  /// Scroll bars that stay visible get room of their own beside the page.
  func fit() {
    guard let window else { return }
    let page = PageView.width + (NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0)
    pageWidth?.constant = page
    window.contentMinSize = NSSize(width: 211 + page, height: 400); window.contentMaxSize = NSSize(width: 211 + page, height: 1600)
    window.setContentSize(NSSize(width: 211 + page, height: window.contentRect(forFrameRect: window.frame).height))
  }

  func numberOfRows(in tableView: NSTableView) -> Int { listing?.pages.count ?? 0 }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let page = listing?.pages[row] else { return nil }
    let cell = NSTableCellView(), tile = Tile(page.icon, tint(page.color)), name = NSTextField(labelWithString: page.title)
    tile.frame = NSRect(x: 2, y: 4, width: 22, height: 22); name.frame = NSRect(x: 32, y: 6, width: 150, height: 17); name.lineBreakMode = .byTruncatingTail
    cell.addSubview(tile); cell.addSubview(name); cell.textField = name
    return cell
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    guard table.selectedRow >= 0, let chosen = listing?.pages[table.selectedRow].id, chosen != page || !query.isEmpty else { return }
    page = chosen; search.stringValue = ""
    refresh(); scroll.documentView?.scroll(.zero)
  }
  func controlTextDidChange(_ notification: Notification) {
    if !query.isEmpty { table.deselectAll(nil) }
    refresh(); scroll.documentView?.scroll(.zero)
    let found = view.rows.count
    kiwiSaySoon("settings", query.isEmpty ? "" : found == 0 ? "No setting matches" : found == 1 ? "1 setting" : "\(found) settings")
  }
  func windowWillClose(_ notification: Notification) { window?.makeFirstResponder(nil); choose("closed") }
}
@MainActor private let kiwiSettings = SettingsWindow()

/// Fill the window with this JSON, and bring it forward when `front` is not 0.
@MainActor @_cdecl("kiwi_settings_show")
public func kiwi_settings_show(_ json: UnsafePointer<CChar>, _ front: Int32) -> Int32 {
  guard let listing = try? JSONDecoder().decode(Listing.self, from: Data(String(cString: json).utf8)) else { return 0 }
  if let page = listing.page { kiwiSettings.page = page; kiwiSettings.search.stringValue = "" }
  kiwiSettings.show(listing, front: front != 0)
  return 1
}

/// "set NAME VALUE", "reset NAME", "open", "reveal" or "closed", or NULL.
@MainActor @_cdecl("kiwi_settings_take")
public func kiwi_settings_take() -> UnsafePointer<CChar>? {
  guard !kiwiSettings.choices.isEmpty else { return nil }
  free(kiwiSettings.handedOver)
  kiwiSettings.handedOver = strdup(kiwiSettings.choices.removeFirst())
  return UnsafePointer(kiwiSettings.handedOver)
}

/// Show the file in the Finder.
@MainActor @_cdecl("kiwi_settings_reveal")
public func kiwi_settings_reveal(_ path: UnsafePointer<CChar>) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: String(cString: path))]) }

/// For the checks: "describe", "page ID", "search TEXT", "flip NAME", "pick NAME TITLE", "type NAME TEXT", "reset NAME",
/// "close", or "picture PAGE light|dark PATH", which needs no window on screen.
@MainActor @_cdecl("kiwi_settings_test")
public func kiwi_settings_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 3).map(String.init), it = kiwiSettings
  func rest(_ from: Int) -> String { parts.dropFirst(from).joined(separator: " ") }
  let row = parts.count > 1 ? it.view.rows.first { $0.item.name == parts[1] } : nil
  var answer = ""
  switch parts.first ?? "" {
  case "page": it.page = parts[1]; it.search.stringValue = ""; it.refresh()
  case "search": it.search.stringValue = rest(1); it.refresh()
  case "flip": (row?.control as? NSSwitch)?.performClick(nil)
  case "pick": if let popup = row?.control as? NSPopUpButton { popup.selectItem(withTitle: rest(2)); row?.picked(popup) }
  case "type": if let field = row?.label { field.stringValue = rest(2); row?.typed(field) }
  case "reset": if row?.reset.isHidden == false { row?.clear() }
  case "close": it.window?.close()
  case "picture":
    if it.window == nil { it.make() }
    guard let window = it.window, let content = window.contentView else { break }
    window.appearance = kiwiAppearance(parts[2])
    KiwiDisplay.pretend = parts[2].hasSuffix("-contrast") ? ["contrast", "shapes", "solid", "still"] : []
    it.page = parts[1]; it.search.stringValue = ""
    if parts[1].hasPrefix("?") { it.search.stringValue = String(parts[1].dropFirst()) }
    it.refresh()
    window.setFrameAutosaveName(""); window.setContentSize(NSSize(width: 211 + (it.pageWidth?.constant ?? PageView.width), height: min(1600, max(600, it.view.frame.height + 60)))) // all of the page
    content.layoutSubtreeIfNeeded(); it.table.layoutSubtreeIfNeeded()
    guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { break }
    window.appearance?.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      NSColor.windowBackgroundColor.setFill(); content.bounds.fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    content.cacheDisplay(in: content.bounds, to: image)
    kiwiAudit(content)
    window.appearance?.performAsCurrentDrawingAppearance { // the sidebar's material needs a window on screen; its list does not
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      NSColor.underPageBackgroundColor.setFill(); NSRect(x: 0, y: 0, width: 216, height: content.bounds.height).fill()
      for part in [it.table, it.search] as [NSView] {
        guard let drawn = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(part.bounds.width * 2), pixelsHigh: Int(part.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
        drawn.size = part.bounds.size; part.cacheDisplay(in: part.bounds, to: drawn)
        let place = part.convert(part.bounds, to: nil)
        drawn.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      }
      NSGraphicsContext.restoreGraphicsState()
    }
    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[3]))
  default:
    answer = (it.window?.isVisible == true ? "open " : "closed ") + (it.window?.title ?? "") + "\n" + it.view.rows.map { row in
      row.item.name + " = " + (row.item.value ?? "(" + (row.item.custom ?? "") + ")") + (row.item.written ? " written" : "") + (row.item.enabled ? "" : " disabled") + (row.item.overridden == true ? " overridden" : "")
    }.joined(separator: "\n") + (it.problem.stringValue.isEmpty ? "" : "\n" + it.problem.stringValue)
  }
  free(it.handedOver)
  it.handedOver = strdup(answer)
  return UnsafePointer(it.handedOver)
}
