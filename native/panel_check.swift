// What VoiceOver and the keyboard find in a panel, read from its views without showing them. The checks draw
// every panel through `drawOffscreen` or end with `kiwiAudit`, and src/kiwi/test_panels.lua reads the result.
import AppKit

/// For test programs: they draw, but never become the active app or take the keyboard from somebody at work.
@MainActor @_cdecl("kiwi_never_activate") public func kiwi_never_activate() { NSApplication.shared.setActivationPolicy(.prohibited) }

/// Parts that a person may find by sight alone: not read aloud, and not missing either.
@MainActor private var decoration = NSHashTable<NSView>.weakObjects()
@MainActor func kiwiDecoration(_ views: NSView...) {
  for view in views { view.setAccessibilityElement(false); (view as? NSControl)?.cell?.setAccessibilityElement(false); decoration.add(view) }
}

@MainActor private var tree: [String] = [], problems: [String] = [], said: [String] = [], seen = Set<ObjectIdentifier>()
@MainActor private var auditText: UnsafeMutablePointer<CChar>?

private let pressed: Set<NSAccessibility.Role> = [.button, .popUpButton, .checkBox, .radioButton, .slider, .textField, .textArea, .menuButton, .comboBox, .incrementor, .link]
private let quiet: Set<NSAccessibility.Role> = [.group, .scrollArea, .list, .table, .outline, .row, .cell, .column, .window, .splitGroup, .splitter, .layoutArea, .unknown, .scrollBar, .valueIndicator, .toolbar]

private func words(_ value: Any?) -> String {
  switch value {
  case let text as String: return text
  case let text as NSAttributedString: return text.string
  case let number as NSNumber: return number.stringValue
  default: return ""
  }
}

@MainActor private func visit(_ element: Any, _ depth: Int, _ within: String, _ holder: Bool = false) {
  guard let object = element as? NSObject, let it = element as? NSAccessibilityProtocol, depth < 40, seen.insert(ObjectIdentifier(object)).inserted else { return }
  let view = element as? NSView ?? (element as? NSCell)?.controlView
  if let view { seen.insert(ObjectIdentifier(view)); if view.isHiddenOrHasHiddenAncestor { return } }
  if it.isAccessibilityElement(), let cell = (element as? NSControl)?.cell { seen.insert(ObjectIdentifier(cell)) }
  var place = within
  if it.isAccessibilityElement() {
    let role = it.accessibilityRole() ?? .unknown, value = words(it.accessibilityValue())
    let label = [it.accessibilityLabel(), view?.accessibilityLabel()].compactMap { $0 }.first { !$0.isEmpty } ?? "", title = it.accessibilityTitle() ?? "", help = [it.accessibilityHelp(), view?.accessibilityHelp()].compactMap { $0 }.first { !$0.isEmpty } ?? "" // AppKit hands out the cell, and what was set is on its control
    let titled = (it.accessibilityTitleUIElement() as? NSAccessibilityProtocol).map { words($0.accessibilityValue()) } ?? "", hint = (view as? NSTextField)?.placeholderString ?? ""
    let name = [label, title, titled, role == .staticText ? value : hint].first { !$0.isEmpty } ?? ""
    let control = view as? NSControl, off = control?.isEnabled == false
    let focus = holder || (view?.acceptsFirstResponder == true && control?.refusesFirstResponder != true) || (control != nil && control!.isEnabled && control!.refusesFirstResponder == false)
    place = within + "/" + (name.isEmpty ? role.rawValue : String(name.prefix(40)))
    tree.append(String(repeating: "  ", count: depth) + [role.rawValue, name, value == name ? "" : String(value.prefix(160)), help, pressed.contains(role) ? off ? "off" : focus ? "focus" : "key" : ""].joined(separator: " | ").replacingOccurrences(of: "\n", with: "⏎"))
    said += [label, title, titled, value] // macOS 15 names a button through a text field inside it
    if name.isEmpty && !quiet.contains(role) { problems.append("\(place): \(role.rawValue) has no name") }
    if role == .unknown { problems.append("\(place): has no role") }
    if pressed.contains(role) && role != .textArea {
      if !off && !focus && !help.localizedCaseInsensitiveContains("press") { problems.append("\(place): the keyboard cannot reach it and nothing says which key does the same") }
      if let size = view?.bounds.size, size.width < 14 || size.height < 12 { problems.append("\(place): \(Int(size.width))x\(Int(size.height)) points is too small to hit") }
    }
    if name.hasPrefix("NS") || name.contains(".fill") { problems.append("\(place): reads out an internal name") }
  }
  if it.accessibilityRole() == .scrollBar || view is NSSearchField { return } // the parts are the system's
  var inside = it.accessibilityChildren() ?? []
  if let table = view as? NSTableView, !inside.contains(where: { ($0 as? NSAccessibilityProtocol)?.accessibilityRole() == .row }) { // it makes its rows only for a screen reader
    table.enumerateAvailableRowViews { row, _ in inside.append(row) }
  }
  let group = (view as? NSSegmentedControl)?.refusesFirstResponder == false
  for child in inside { visit(child, it.isAccessibilityElement() ? depth + 1 : depth, place, group) }
}

/// Text and controls on screen that the tree leaves out, and whose words no element says.
@MainActor private func missing(_ view: NSView, _ heard: String) {
  if view.isHidden || view.alphaValue == 0 || decoration.contains(view) || view.bounds.width < 1 || view.bounds.height < 1 { return }
  let known = seen.contains(ObjectIdentifier(view)) || (view as? NSControl)?.cell.map { seen.contains(ObjectIdentifier($0)) } == true
  if !known {
    if let field = view as? NSTextField, !field.stringValue.isEmpty, !heard.contains(field.stringValue.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)) { problems.append("“\(field.stringValue.prefix(60))” is on screen and not read aloud") }
    if let button = view as? NSButton, button.isEnabled { problems.append("the button “\(button.title.isEmpty ? button.toolTip ?? "" : button.title)” is on screen and not in the tree") }
    if let image = view as? NSImageView, image.image != nil, image.isAccessibilityElement() { problems.append("a picture is neither named nor marked as decoration") }
  }
  if view is NSScroller || view is NSTableHeaderView || view is NSSearchField { return }
  for child in view.subviews { missing(child, heard) }
}

@MainActor func kiwiAudit(_ root: NSView) {
  tree = []; problems = []; said = []; seen = []
  root.layoutSubtreeIfNeeded()
  visit(root, 0, "")
  missing(root, said.joined(separator: "\n").replacingOccurrences(of: "\n", with: " "))
}

/// The last panel's tree, a line for each element, after a line for each thing that is wrong.
@MainActor @_cdecl("kiwi_panel_audit")
public func kiwi_panel_audit() -> UnsafePointer<CChar>? {
  free(auditText)
  auditText = strdup((problems.map { "PROBLEM " + $0 } + tree).joined(separator: "\n"))
  return UnsafePointer(auditText)
}

/// "light" or "dark", with "-contrast" for Increase Contrast.
func kiwiAppearance(_ look: String) -> NSAppearance? {
  NSAppearance(named: look.hasSuffix("-contrast") ? (look.hasPrefix("dark") ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua) : look.hasPrefix("dark") ? .darkAqua : .aqua)
}

/// Draws a view that is in no visible window, at twice its size, and audits it.
@MainActor func drawOffscreen(_ view: NSView, look: String, to path: String, prepare: () -> Void = {}) -> Bool {
  _ = NSApplication.shared
  let window = view.window ?? { // views only build some of their parts in a window; this one is never ordered in
    let made = NSWindow(contentRect: NSRect(origin: .zero, size: view.frame.size), styleMask: [.borderless], backing: .buffered, defer: true)
    made.isReleasedWhenClosed = false; made.contentView = view
    return made
  }()
  window.appearance = kiwiAppearance(look)
  KiwiDisplay.pretend = look.hasSuffix("-contrast") ? ["contrast", "shapes", "solid", "still"] : []
  KiwiDisplay.restyle(view)
  prepare()
  view.layoutSubtreeIfNeeded()
  kiwiAudit(view)
  if path.isEmpty { return true }
  guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
  image.size = view.bounds.size
  window.appearance?.performAsCurrentDrawingAppearance {
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSColor.windowBackgroundColor.setFill(); NSRect(origin: .zero, size: view.bounds.size).fill()
    NSGraphicsContext.restoreGraphicsState()
  }
  let drawn = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: image.pixelsWide, pixelsHigh: image.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  drawn.size = view.bounds.size
  view.cacheDisplay(in: view.bounds, to: drawn) // replaces what was there, so it goes on top afterwards
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
  drawn.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
  NSGraphicsContext.restoreGraphicsState()
  return (try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
}

/// The same for a view made elsewhere, such as in Objective-C.
@MainActor @_cdecl("kiwi_panel_draw")
public func kiwi_panel_draw(_ view: UnsafeMutableRawPointer?, _ look: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32 {
  guard let view = view.map({ Unmanaged<NSView>.fromOpaque($0).takeUnretainedValue() }) else { return 0 }
  return drawOffscreen(view, look: String(cString: look), to: String(cString: path)) ? 1 : 0
}
