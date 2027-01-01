// How the user wants the Mac to look, from System Settings > Accessibility > Display, and what Kiwi says to VoiceOver.
// Everything asks here, and everything is drawn again as soon as one of them changes.
import Accessibility
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

/// Draws colors into layers, which do not follow the system by themselves.
@objc protocol KiwiRestyled { @MainActor func kiwiRestyle() }

@MainActor enum KiwiDisplay {
  static var pretend: Set<String>? // for the checks, instead of what the Mac is set to: "still", "solid", "contrast", "shapes", "steady"
  private static func asked(_ name: String, _ real: @autoclosure () -> Bool) -> Bool { pretend.map { $0.contains(name) } ?? real() }
  static var still: Bool { asked("still", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) } // Reduce Motion
  static var solid: Bool { asked("solid", NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) } // Reduce Transparency
  static var contrast: Bool { asked("contrast", NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast) } // Increase Contrast
  static var shapes: Bool { asked("shapes", NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor) } // Differentiate Without Color

  static var steady: Bool { asked("steady", { if #available(macOS 15, *) { AccessibilitySettings.prefersNonBlinkingTextInsertionIndicator } else { false } }()) } // Prefer non-blinking cursor

  private static var watching = false
  static func watch() {
    guard !watching else { return }
    watching = true
    let changed: @Sendable (Notification) -> Void = { _ in MainActor.assumeIsolated { restyle() } }
    NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: changed)
    if #available(macOS 15, *) { NotificationCenter.default.addObserver(forName: AccessibilitySettings.prefersNonBlinkingTextInsertionIndicatorDidChangeNotification, object: nil, queue: .main, using: changed) }
    NotificationCenter.default.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main, using: changed) // the accent color too
  }
  static func restyle() {
    for window in NSApp.windows {
      if let content = window.contentView { restyle(content) }
      if let mark = window.tab.accessoryView { restyle(mark) }
    }
    kiwiMenuBarRestyle()
    glfwPostEmptyEvent() // the terminal follows Reduce Transparency and Reduce Motion
  }
  static func restyle(_ view: NSView) {
    (view as? KiwiRestyled)?.kiwiRestyle()
    view.needsDisplay = true
    for child in view.subviews { restyle(child) }
  }
}

extension NSColor {
  /// With this opacity in light and in dark: withAlphaComponent keeps the color of the appearance it is called in.
  func faded(_ alpha: CGFloat) -> NSColor {
    NSColor(name: nil) { appearance in
      var made = self
      appearance.performAsCurrentDrawingAppearance { made = (self.usingColorSpace(.sRGB) ?? self).withAlphaComponent(alpha) }
      return made
    }
  }
  /// A wash of this color behind something; it is stronger with Increase Contrast.
  @MainActor func wash(_ alpha: CGFloat) -> NSColor { faded(KiwiDisplay.contrast ? min(1, alpha * 1.3 + 0.02) : alpha) }
}
/// The line around a card or a field.
@MainActor var kiwiHairline: NSColor { KiwiDisplay.contrast ? .labelColor.faded(0.65) : .separatorColor }
/// Words beside a title, such as a place or a time.
@MainActor var kiwiSoft: NSColor { KiwiDisplay.contrast ? .labelColor.faded(0.85) : .secondaryLabelColor }
/// Less important words, which Increase Contrast makes as plain as the rest of them.
@MainActor var kiwiFaint: NSColor { KiwiDisplay.contrast ? kiwiSoft : .tertiaryLabelColor }

/// Lines across a filled shape, so that it can be told from its neighbors without its color.
@MainActor func kiwiHatch(_ shape: NSBezierPath) {
  NSGraphicsContext.saveGraphicsState()
  shape.addClip()
  NSColor.white.withAlphaComponent(0.75).setStroke()
  let area = shape.bounds, lines = NSBezierPath()
  for x in stride(from: area.minX - area.height, to: area.maxX, by: 5) { lines.move(to: NSPoint(x: x, y: area.minY)); lines.line(to: NSPoint(x: x + area.height, y: area.maxY)) }
  lines.lineWidth = 1.5
  lines.stroke()
  NSGraphicsContext.restoreGraphicsState()
}
/// Where the keyboard is, around a part that AppKit draws no ring for.
@MainActor func kiwiRing(_ area: NSRect, _ radius: CGFloat) {
  NSColor.keyboardFocusIndicatorColor.setStroke()
  let ring = NSBezierPath(roundedRect: area.insetBy(dx: 1.5, dy: 1.5), xRadius: radius, yRadius: radius)
  ring.lineWidth = KiwiDisplay.contrast ? 4 : 3
  ring.stroke()
}

/// The same around a whole view that holds the keyboard and has no chosen row yet. Lies on top and takes no clicks.
final class KiwiFocusEdge: NSView {
  override init(frame: NSRect) { super.init(frame: frame); isHidden = true }
  required init?(coder: NSCoder) { nil }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirty: NSRect) { kiwiRing(bounds, 2) }
  /// Only for the keyboard: a click says by itself where the keyboard goes.
  func follow(_ focused: Bool) { isHidden = !(focused && NSApp.currentEvent?.type == .keyDown) }
}

// MARK: VoiceOver

/// Names a control. AppKit hands a control's cell to VoiceOver and a pop-up button's does not take the name over.
@MainActor func kiwiName(_ control: NSControl, _ name: String, _ help: String? = nil) {
  control.setAccessibilityLabel(name); control.cell?.setAccessibilityLabel(name)
  if let help { control.setAccessibilityHelp(help); control.cell?.setAccessibilityHelp(help) }
}

@MainActor private(set) var kiwiAnnounced: [String] = [] // the last few, for the checks
@MainActor private var announcedText: UnsafeMutablePointer<CChar>?
@MainActor private var waiting: [String: DispatchWorkItem] = [:]

/// Says something that changed without the user having moved there.
@MainActor func kiwiSay(_ text: String, urgent: Bool = false) {
  guard !text.isEmpty else { return }
  kiwiAnnounced.append(text)
  if kiwiAnnounced.count > 50 { kiwiAnnounced.removeFirst() }
  NSAccessibility.post(element: NSApp.keyWindow ?? NSApp as Any, notification: .announcementRequested,
    userInfo: [.announcement: text, .priority: (urgent ? NSAccessibilityPriorityLevel.high : .medium).rawValue])
}
/// The same once it has stopped changing, such as the number of results while a query is typed: only the last is said.
@MainActor func kiwiSaySoon(_ topic: String, _ text: String, after: Double = 0.7) {
  waiting.removeValue(forKey: topic)?.cancel()
  guard !text.isEmpty else { return }
  let work = DispatchWorkItem { MainActor.assumeIsolated { waiting[topic] = nil; kiwiSay(text) } }
  waiting[topic] = work
  DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: work)
}
/// A row that a view draws itself, for VoiceOver.
final class KiwiSpokenRow: NSAccessibilityElement {
  weak var view: NSView?
  var area: () -> NSRect = { .zero }, press: () -> Void = {}, chosen: () -> Bool = { false }
  @MainActor init(_ view: NSView, _ role: NSAccessibility.Role, _ label: String, _ help: String?, _ area: @escaping () -> NSRect) {
    self.view = view; self.area = area
    super.init()
    setAccessibilityParent(view); setAccessibilityRole(role); setAccessibilityLabel(label); setAccessibilityHelp(help)
  }
  override func accessibilityFrame() -> NSRect { MainActor.assumeIsolated { view.flatMap { view in view.window?.convertToScreen(view.convert(area(), to: nil)) } ?? .zero } }
  override func isAccessibilitySelected() -> Bool { chosen() }
  override func isAccessibilityFocused() -> Bool { chosen() }
  override func accessibilityPerformPress() -> Bool { press(); return true }
}
/// The keyboard moved to another row of a list that is one view: VoiceOver goes there and reads it.
@MainActor func kiwiMoved(to row: Any?) { if let row { NSAccessibility.post(element: row, notification: .focusedUIElementChanged) } }

// MARK: for the rest of Kiwi

/// 0 Reduce Motion, 1 Reduce Transparency, 2 Increase Contrast, 3 Differentiate Without Color.
@MainActor @_cdecl("kiwi_display")
public func kiwi_display(_ which: Int32) -> Int32 {
  switch which { case 0: KiwiDisplay.still ? 1 : 0; case 1: KiwiDisplay.solid ? 1 : 0; case 2: KiwiDisplay.contrast ? 1 : 0; case 4: KiwiDisplay.steady ? 1 : 0; default: KiwiDisplay.shapes ? 1 : 0 }
}
@_cdecl("kiwi_double_click_seconds") public func kiwi_double_click_seconds() -> Double { NSEvent.doubleClickInterval }
@MainActor @_cdecl("kiwi_display_watch") public func kiwi_display_watch() { KiwiDisplay.watch() }
@MainActor @_cdecl("kiwi_say_soon") public func kiwi_say_soon(_ topic: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>) { kiwiSaySoon(String(cString: topic), String(cString: text)) }
/// For the checks: the names of the settings to pretend, or NULL for what the Mac has. Returns what was said since the last call.
@MainActor @_cdecl("kiwi_display_test")
public func kiwi_display_test(_ settings: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
  KiwiDisplay.pretend = settings.map { Set(String(cString: $0).split(separator: " ").map(String.init)) }
  KiwiDisplay.restyle()
  let end = Date(timeIntervalSinceNow: 2)
  while !waiting.isEmpty && Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
  free(announcedText); announcedText = strdup(kiwiAnnounced.joined(separator: "\n")); kiwiAnnounced = []
  return UnsafePointer(announcedText)
}
