// The mark on a tab that says what its programs are doing: a ring that turns while an agent
// works, or fills with its progress, and a symbol when it needs you, failed or finished.
// Lua decides what to show (src/kiwi/app/activity.lua). The system turns the ring, not Kiwi.
import AppKit

private let symbols: [String: (name: String, color: NSColor)] = [
  "blocked": ("exclamationmark.circle.fill", .systemOrange), "error": ("xmark.circle.fill", .systemRed),
  "done": ("checkmark.circle.fill", .systemGreen), "paused": ("pause.circle.fill", .secondaryLabelColor),
]

@MainActor final class TabStatus: NSView, KiwiRestyled {
  private(set) var kind = "", progress = -1
  private let track = CAShapeLayer(), ring = CAShapeLayer(), picture = NSImageView()
  static let side: CGFloat = 16

  init() {
    super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
    wantsLayer = true
    for shape in [track, ring] {
      shape.frame = bounds
      shape.fillColor = nil
      shape.lineWidth = 2
      shape.lineCap = .round
      let path = CGMutablePath() // clockwise from the top
      path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: 5.5, startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
      shape.path = path
      layer?.addSublayer(shape)
    }
    picture.frame = bounds
    picture.autoresizingMask = [.width, .height]
    addSubview(picture)
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
  }
  required init?(coder: NSCoder) { nil }
  override var intrinsicContentSize: NSSize { NSSize(width: Self.side, height: Self.side) }
  override func hitTest(_ point: NSPoint) -> NSView? { nil } // a click still selects the tab
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); turn() }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); paint() }

  var turning: Bool { ring.animation(forKey: "turn") != nil }

  func show(_ kind: String, _ progress: Int, _ text: String) {
    setAccessibilityLabel(text)
    guard kind != self.kind || progress != self.progress else { return }
    (self.kind, self.progress) = (kind, progress)
    paint()
    turn()
  }
  func kiwiRestyle() { paint(); turn() }
  private func paint() {
    let symbol = symbols[kind]
    (track.isHidden, ring.isHidden, picture.isHidden) = (symbol != nil, symbol != nil, symbol == nil)
    if let symbol {
      picture.image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold).applying(.init(paletteColors: [.white, symbol.color])))
    }
    CATransaction.begin()
    CATransaction.setDisableActions(progress < 0)
    effectiveAppearance.performAsCurrentDrawingAppearance {
      track.strokeColor = NSColor.labelColor.wash(0.15).cgColor
      ring.strokeColor = NSColor.controlAccentColor.cgColor
    }
    ring.strokeEnd = progress < 0 ? 0.7 : max(0.03, CGFloat(min(progress, 100)) / 100)
    CATransaction.commit()
  }
  private func turn() {
    ring.removeAnimation(forKey: "turn")
    guard kind == "working", progress < 0, window != nil, !KiwiDisplay.still else { return }
    let animation = CABasicAnimation(keyPath: "transform.rotation.z")
    (animation.fromValue, animation.toValue, animation.duration) = (0, -CGFloat.pi * 2, 1.1)
    animation.repeatCount = .infinity
    animation.isRemovedOnCompletion = false // keeps turning after the window was hidden
    ring.add(animation, forKey: "turn")
  }
}

@MainActor private func owner(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? {
  pointer.map { Unmanaged<NSWindow>.fromOpaque($0).takeUnretainedValue() }
}

/// Where a tab's pane is, kept on its window. Tabs named by folder show the folder's own name: whole paths are cut off
/// at the end, where they differ.
@MainActor private final class TabPlace: NSObject {
  let lead: String, folder: String
  init(_ lead: String, _ folder: String) { self.lead = lead; self.folder = folder }
}
@MainActor private var placeKey = 0
@MainActor private func place(_ window: NSWindow) -> TabPlace? { objc_getAssociatedObject(window, &placeKey) as? TabPlace }

/// The last part of each path, with as many parts before it as tell apart folders of the same name.
func tabNames(_ folders: [String]) -> [String] {
  let parts = folders.map { $0.split(separator: "/").map(String.init) }
  func name(_ index: Int, _ depth: Int) -> String {
    parts[index].isEmpty ? folders[index] : parts[index].suffix(depth).joined(separator: "/")
  }
  return folders.indices.map { index in
    var depth = 1
    while depth < parts[index].count, folders.indices.contains(where: { folders[$0] != folders[index] && name($0, depth) == name(index, depth) }) { depth += 1 }
    return name(index, depth)
  }
}

/// Names the window's tab by its folder, after the text in `lead`. An empty folder leaves the window's title.
@MainActor @_cdecl("kiwi_tab_folder_set")
public func kiwi_tab_folder_set(_ pointer: UnsafeMutableRawPointer?, _ lead: UnsafePointer<CChar>, _ folder: UnsafePointer<CChar>) {
  guard let window = owner(pointer) else { return }
  let folder = String(cString: folder), marked = window.tab.accessoryView is TabStatus
  objc_setAssociatedObject(window, &placeKey, folder.isEmpty ? nil : TabPlace(String(cString: lead), folder), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  if folder.isEmpty { window.tab.title = window.title }
  if !marked { window.tab.toolTip = folder.isEmpty ? nil : folder }
  let named = (window.tabGroup?.windows ?? [window]).compactMap { tab in place(tab).map { (tab, $0) } }
  for ((tab, place), name) in zip(named, tabNames(named.map(\.1.folder))) where tab.tab.title != place.lead + name { tab.tab.title = place.lead + name }
}

/// For the tests: the names of folders given one to a line.
@MainActor private var namedTabs: UnsafeMutablePointer<CChar>?
@MainActor @_cdecl("kiwi_tab_names_test")
public func kiwi_tab_names_test(_ folders: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  free(namedTabs)
  namedTabs = strdup(tabNames(String(cString: folders).components(separatedBy: "\n")).joined(separator: "\n"))
  return UnsafePointer(namedTabs)
}

/// An empty kind removes the mark. Returns whether the tab bar is there to show it.
@MainActor @_cdecl("kiwi_tab_status_set")
public func kiwi_tab_status_set(_ pointer: UnsafeMutableRawPointer?, _ kind: UnsafePointer<CChar>, _ progress: Int32, _ text: UnsafePointer<CChar>) -> Int32 {
  guard let window = owner(pointer) else { return 0 }
  let kind = String(cString: kind), text = String(cString: text)
  if kind.isEmpty {
    if window.tab.accessoryView is TabStatus { window.tab.accessoryView = nil; window.tab.toolTip = place(window)?.folder }
  } else {
    let view = window.tab.accessoryView as? TabStatus ?? TabStatus()
    view.show(kind, Int(progress), text)
    if window.tab.accessoryView !== view { window.tab.accessoryView = view }
    window.tab.toolTip = text
  }
  return window.tabGroup?.isTabBarVisible == true ? 1 : 0
}

/// For the live check: what the tab shows, such as "working -1 turning|Claude Code is working".
@MainActor private var described: UnsafeMutablePointer<CChar>?
@MainActor @_cdecl("kiwi_tab_status_test")
public func kiwi_tab_status_test(_ pointer: UnsafeMutableRawPointer?) -> UnsafePointer<CChar>? {
  guard let window = owner(pointer) else { return nil }
  free(described)
  let view = window.tab.accessoryView as? TabStatus
  described = strdup(view.map { "\($0.kind) \($0.progress)\($0.turning ? " turning" : "")\($0.window == nil ? " unplaced" : "")|\(window.tab.toolTip ?? "")" } ?? "")
  return UnsafePointer(described)
}
