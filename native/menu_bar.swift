// The menu bar item. Lua sends the list of panes when it changes (src/kiwi/app/menu_bar.lua);
// this file draws the icon, builds the menu when it opens and counts the seconds while it is open.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct Pane: Decodable {
  var id: Int, group: String, kind: String, title: String
  var note: String?, place: String?, elapsed: Double?, ago: Double?, progress: Int?, seen: Bool?
  var token: Int?, options: [String]? // a question that can be answered from here
}
private struct Listing: Decodable { var icon: String, summary: String, count: Int?, idle: Bool?, look: MenuBarLook?, items: [Pane] }
/// The `menu-bar-*` settings. What is missing is as it comes.
struct MenuBarLook: Decodable {
  var icon = "filled", badge = "color", moves = true, text = "none", hides = false, length = 8, failedFor = 600.0
  var show = ["waiting", "running", "failed", "new-window", "quick-terminal"]
}

private func monotonic() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

private func clockText(_ seconds: Double) -> String { // as in command_status.lua
  let whole = Int(seconds)
  return whole >= 3600 ? String(format: "%dh %02dm", whole / 3600, whole / 60 % 60) : String(format: "%d:%02d", whole / 60, whole % 60)
}
private func agoText(_ seconds: Double) -> String {
  seconds < 60 ? "now" : seconds < 3600 ? "\(Int(seconds / 60))m ago" : "\(Int(seconds / 3600))h ago"
}
private func shortened(_ text: String, _ limit: Int) -> String {
  text.count <= limit ? text : text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
}
/// A menu does not wrap by itself. Breaks between words, and inside one only when it fills a line.
private func wrapped(_ text: String, _ width: Int) -> String {
  var lines: [String] = [], line = ""
  for word in text.split(separator: " ", omittingEmptySubsequences: false) {
    var rest = String(word)
    if !line.isEmpty && line.count + 1 + rest.count > width { lines.append(line); line = "" } else if !line.isEmpty { line += " " }
    while rest.count > width { lines.append(String(rest.prefix(width))); rest = String(rest.dropFirst(width)) }
    line += rest
  }
  return (lines + [line]).joined(separator: "\n")
}
private func pathTail(_ path: String) -> String { // keeps the end, which tells folders apart
  path.count <= 34 ? path : "…" + path.suffix(33)
}

/// Always the same size, so the icons beside it never move. macOS tints this image to suit a light, dark or
/// colored menu bar. A solid terminal, or its outline; while something runs its prompt turns into a bar that fills, or into
/// dots (`phase`, 0 to 2, says how many). Room is cut out for the badge, which has a color of its own.
@MainActor func kiwiMenuBarIcon(_ state: String, progress: Int? = nil, phase: Int = 2, look: MenuBarLook = MenuBarLook()) -> NSImage {
  let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
    NSColor.black.set()
    let outline = look.icon == "outline"
    if outline {
      let frame = NSBezierPath(roundedRect: NSRect(x: 2.25, y: 2.75, width: 16.5, height: 12.5), xRadius: 3.25, yRadius: 3.25)
      frame.lineWidth = 1.5; frame.stroke()
    } else { NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2, width: 18, height: 14), xRadius: 3.75, yRadius: 3.75).fill() }
    NSGraphicsContext.current?.compositingOperation = outline ? .sourceOver : .destinationOut // drawn on the outline, cut out of the solid one
    if state == "running", let progress {
      let track = NSRect(x: 4.5, y: 7.25, width: 12, height: 3.5)
      NSColor(white: 0, alpha: 0.4).set()
      NSBezierPath(roundedRect: track, xRadius: 1.75, yRadius: 1.75).fill()
      NSColor.black.set()
      NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: max(3.5, track.width * CGFloat(min(progress, 100)) / 100), height: 3.5), xRadius: 1.75, yRadius: 1.75).fill()
    } else if state == "running" {
      for dot in 0...2 {
        NSColor(white: 0, alpha: dot <= phase ? 1 : 0.35).set()
        NSBezierPath(ovalIn: NSRect(x: 5 + CGFloat(dot) * 4.25, y: 7.6, width: 2.8, height: 2.8)).fill()
      }
    } else {
      let prompt = NSBezierPath()
      prompt.move(to: NSPoint(x: 5, y: 12)); prompt.line(to: NSPoint(x: 8, y: 9)); prompt.line(to: NSPoint(x: 5, y: 6))
      if state == "idle" { prompt.move(to: NSPoint(x: 10.25, y: 6)); prompt.line(to: NSPoint(x: 15, y: 6)) }
      prompt.lineWidth = outline ? 1.5 : 1.7; prompt.lineCapStyle = .round; prompt.lineJoinStyle = .round
      prompt.stroke()
    }
    guard state == "waiting" || state == "failed" else { return true }
    NSColor.black.set()
    NSGraphicsContext.current?.compositingOperation = .destinationOut
    NSBezierPath(ovalIn: kiwiMenuBarBadge.insetBy(dx: -1.25, dy: -1.25)).fill()
    if look.badge == "plain" {
      NSGraphicsContext.current?.compositingOperation = .sourceOver; NSBezierPath(ovalIn: kiwiMenuBarBadge).fill()
      NSGraphicsContext.current?.compositingOperation = .destinationOut; badgeMark(state)
    }
    return true
  }
  image.isTemplate = true
  return image
}
private let kiwiMenuBarBadge = NSRect(x: 11.5, y: 0.5, width: 10, height: 10)

private func badgeMark(_ state: String) {
  let center = NSPoint(x: kiwiMenuBarBadge.midX, y: kiwiMenuBarBadge.midY), mark = NSBezierPath()
  if state == "failed" {
    mark.move(to: NSPoint(x: center.x - 1.9, y: center.y - 1.9)); mark.line(to: NSPoint(x: center.x + 1.9, y: center.y + 1.9))
    mark.move(to: NSPoint(x: center.x - 1.9, y: center.y + 1.9)); mark.line(to: NSPoint(x: center.x + 1.9, y: center.y - 1.9))
  } else {
    mark.move(to: NSPoint(x: center.x, y: center.y + 2.7)); mark.line(to: NSPoint(x: center.x, y: center.y - 0.2))
    NSBezierPath(ovalIn: NSRect(x: center.x - 0.85, y: center.y - 3.4, width: 1.7, height: 1.7)).fill()
  }
  mark.lineWidth = 1.5; mark.lineCapStyle = .round
  mark.stroke()
}

/// The badge over the icon, or nil: orange with an exclamation mark when something needs you, red with a
/// cross when something failed. The mark says it too, for people who cannot tell the colors apart.
@MainActor func kiwiMenuBarBadgeImage(_ state: String, look: MenuBarLook = MenuBarLook()) -> NSImage? {
  guard state == "waiting" || state == "failed", look.badge == "color" else { return nil }
  return NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
    (state == "failed" ? NSColor.systemRed : NSColor.systemOrange).setFill()
    NSBezierPath(ovalIn: kiwiMenuBarBadge).fill()
    NSColor.white.set(); badgeMark(state)
    return true
  }
}

private final class BadgeView: NSImageView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil } // the button under it opens the menu
}

@MainActor private final class MenuBarItem: NSObject, NSMenuDelegate {
  var item: NSStatusItem?
  let menu = NSMenu()
  var listing = Listing(icon: "idle", summary: "", count: nil, idle: nil, look: nil, items: [])
  var receivedAt = 0.0
  var ticking: [(NSMenuItem, Pane)] = []
  var timer: Timer?, dots: Timer?, seconds: Timer?, phase = 2, isOpen = false
  let badge = BadgeView()
  var chosen: String?, handedOver: UnsafeMutablePointer<CChar>?

  var look: MenuBarLook { listing.look ?? MenuBarLook() }

  func show(_ next: Listing) {
    if next.look?.hides == true && next.idle == true && !isOpen { listing = next; return hide() }
    if item == nil {
      let created = NSStatusBar.system.statusItem(withLength: 28)
      created.autosaveName = "KiwiStatus"
      created.behavior = [] // dragging it off the menu bar would leave the setting saying otherwise
      menu.delegate = self
      menu.autoenablesItems = false
      created.menu = menu
      if let button = created.button {
        badge.frame = button.bounds; badge.autoresizingMask = [.width, .height]; badge.imageScaling = .scaleNone
        badge.setAccessibilityElement(false) // the button's label says it
        button.addSubview(badge)
      }
      item = created
    }
    listing = next
    receivedAt = monotonic()
    draw()
    item?.button?.toolTip = "Kiwi: " + next.summary // counts only; a command can hold a secret
    item?.button?.setAccessibilityLabel("Kiwi, " + next.summary)
  }

  /// The running command with a known progress, if it is the only one: a bar for several would say nothing.
  var progress: Int? {
    let running = listing.items.filter { $0.group == "running" }
    return running.count == 1 ? running[0].progress : nil
  }
  /// The dots move only while that means something: not for a server that has run for an hour.
  var moves: Bool {
    guard listing.icon == "running", look.moves, progress == nil, !KiwiDisplay.still else { return false }
    let waited = monotonic() - receivedAt
    return listing.items.contains { $0.group == "running" && ($0.elapsed ?? 0) + waited < 3600 }
  }
  func draw() {
    if moves && dots == nil {
      let made = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { kiwiMenuBar.phase = (kiwiMenuBar.phase + 1) % 3; kiwiMenuBar.draw() } }
      made.tolerance = 0.1
      RunLoop.main.add(made, forMode: .common); dots = made
    } else if !moves { dots?.invalidate(); dots = nil; phase = 2 }
    guard let item, let button = item.button else { return }
    button.image = kiwiMenuBarIcon(listing.icon, progress: progress, phase: phase, look: look)
    badge.image = kiwiMenuBarBadgeImage(listing.icon, look: look)
    write()
  }

  /// The words beside the icon: how many there are of what it shows, or the progress or time of the command
  /// that has run longest, not counting one that has run for an hour, most likely a server.
  func words(_ waited: Double) -> String {
    if look.text == "count" { return (listing.count ?? 0) > 0 ? String(listing.count!) : "" }
    guard look.text == "time" else { return "" }
    let running = listing.items.filter { $0.group == "running" && ($0.elapsed ?? 0) + waited < 3600 }.max { ($0.elapsed ?? 0) < ($1.elapsed ?? 0) }
    if let progress = running?.progress { return "\(progress)%" }
    if let elapsed = running?.elapsed { return clockText(elapsed + waited) }
    return ""
  }
  func write() {
    guard let item, let button = item.button else { return }
    let text = words(monotonic() - receivedAt)
    if text.isEmpty {
      button.title = ""; button.imagePosition = .imageOnly; item.length = 28
      badge.frame = button.bounds
    } else {
      button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      button.title = text; button.imagePosition = .imageLeft; item.length = NSStatusItem.variableLength
      badge.frame = (button.cell as? NSButtonCell)?.imageRect(forBounds: button.bounds) ?? button.bounds
    }
    let counts = look.text == "time" && text.contains(":")
    if counts && seconds == nil {
      let made = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { kiwiMenuBar.write() } }
      made.tolerance = 0.1
      RunLoop.main.add(made, forMode: .common); seconds = made
    } else if !counts { seconds?.invalidate(); seconds = nil }
  }

  func hide() {
    dots?.invalidate(); dots = nil; seconds?.invalidate(); seconds = nil; badge.removeFromSuperview()
    if let item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
    timer?.invalidate(); timer = nil; ticking = []; isOpen = false
  }

  func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
  func menuWillOpen(_ menu: NSMenu) {
    isOpen = true
    guard !ticking.isEmpty else { return }
    let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { kiwiMenuBar.tick() } }
    RunLoop.main.add(timer, forMode: .common) // an open menu runs its own loop
    self.timer = timer
  }
  func menuDidClose(_ menu: NSMenu) {
    timer?.invalidate(); timer = nil; ticking = []; isOpen = false
    if look.hides && listing.idle == true { DispatchQueue.main.async { MainActor.assumeIsolated { if kiwiMenuBar.look.hides && kiwiMenuBar.listing.idle == true { kiwiMenuBar.hide() } } } } // it waited for the menu
  }

  func fill(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.minimumWidth = 300
    ticking = []
    let waited = monotonic() - receivedAt
    let look = self.look
    let recent = listing.items.filter { look.show.contains($0.group) && ($0.seen != true || ($0.ago ?? 0) + waited < look.failedFor) }
    for (group, title) in [("waiting", "Waiting for you"), ("running", "Running"), ("failed", "Recently failed")] {
      let panes = recent.filter { $0.group == group }
      if panes.isEmpty { continue }
      menu.addItem(header(title))
      for pane in panes.prefix(look.length) { menu.addItem(row(pane)) }
      if panes.count > look.length {
        let more = NSMenuItem(title: "\(panes.count - look.length) more", action: nil, keyEquivalent: "")
        more.isEnabled = false
        menu.addItem(more)
      }
    }
    if recent.isEmpty && ["waiting", "running", "failed"].contains(where: look.show.contains) {
      let none = NSMenuItem(title: "Nothing is running", action: nil, keyEquivalent: "")
      none.isEnabled = false
      menu.addItem(none)
    }
    let buttons = [("Show Kiwi", "macwindow", "show-kiwi"), ("New Window", "macwindow.badge.plus", "new-window"),
      ("Quick Terminal", "rectangle.topthird.inset.filled", "quick-terminal"), ("Pane Overview", "square.grid.2x2", "overview")].filter { look.show.contains($0.2) }
    if !menu.items.isEmpty { menu.addItem(.separator()) }
    for (title, symbol, choice) in buttons { menu.addItem(command(title, symbol, choice)) }
    if !buttons.isEmpty { menu.addItem(.separator()) }
    if look.show.contains("about") { menu.addItem(command("About Kiwi", "info.circle", "about")) }
    menu.addItem(command("Settings…", "gearshape", "settings", key: ","))
    menu.addItem(.separator())
    menu.addItem(command("Quit Kiwi", "power", "quit", key: "q"))
    tick()
  }

  private func header(_ title: String) -> NSMenuItem {
    if #available(macOS 14.0, *) { return .sectionHeader(title: title) }
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  private func command(_ title: String, _ symbol: String, _ choice: String, key: String = "") -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: key)
    item.target = self
    item.representedObject = choice
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    return item
  }

  private func row(_ pane: Pane) -> NSMenuItem {
    let looks: [String: (String, NSColor)] = [
      "permission": ("hand.raised.fill", .systemOrange), "question": ("questionmark.bubble.fill", .systemOrange),
      "auth": ("key.fill", .systemOrange), "blocked": ("exclamationmark.bubble.fill", .systemOrange),
      "done": ("checkmark.circle.fill", .systemGreen), "running": ("play.circle.fill", .systemBlue),
    ]
    let (symbol, color) = looks[pane.kind] ?? ("xmark.circle.fill", .systemRed)
    let item = command(shortened(pane.title, 44), symbol, String(pane.id))
    item.image = item.image?.withSymbolConfiguration(.init(paletteColors: pane.kind == "done" || pane.group != "waiting" ? [.white, color] : [color]))
    let detail = [pane.note.map { shortened($0, 60) }, pane.place.map(pathTail)].compactMap { $0 }.joined(separator: " · ")
    if #available(macOS 14.4, *) { item.subtitle = detail } else if !detail.isEmpty { item.title += " — " + shortened(detail, 48) }
    item.setAccessibilityHelp("Shows this pane")
    if let token = pane.token { item.submenu = answers(pane, token) }
    ticking.append((item, pane))
    return item
  }

  /// The choices the program shows, a line of text, or the pane itself.
  private func answers(_ pane: Pane, _ token: Int) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    func whole(_ item: NSMenuItem, _ color: NSColor) { // the submenu shows all of it, whatever its length
      item.attributedTitle = NSAttributedString(string: wrapped(item.title, 64), attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: color])
    }
    if let note = pane.note {
      let question = NSMenuItem(title: note, action: nil, keyEquivalent: "")
      question.isEnabled = false
      whole(question, .secondaryLabelColor)
      menu.addItem(question); menu.addItem(.separator())
    }
    for (index, option) in (pane.options ?? []).enumerated() {
      let item = command("\(index + 1). " + option, "", "answer \(token) \(index + 1)")
      if item.title.count > 64 { whole(item, .labelColor) }
      menu.addItem(item)
    }
    if (pane.options ?? []).isEmpty {
      let item = command("Reply…", "arrowshape.turn.up.left", "reply \(token)")
      item.toolTip = (pane.title) + "\n" + (pane.note ?? "Needs you")
      menu.addItem(item)
    } else { menu.addItem(.separator()) }
    menu.addItem(command("Show Pane", "macwindow", String(pane.id)))
    return menu
  }

  /// The time sits in the badge at the right edge, so counting moves nothing else.
  func tick() {
    let waited = monotonic() - receivedAt
    for (item, pane) in ticking {
      var parts: [String] = []
      if let progress = pane.progress { parts.append("\(progress)%") }
      if let elapsed = pane.elapsed { parts.append(clockText(elapsed + waited)) }
      if let ago = pane.ago { parts.append(agoText(ago + waited)) }
      if parts.isEmpty { continue }
      let text = parts.joined(separator: " · ")
      if #available(macOS 14.0, *) { item.badge = NSMenuItemBadge(string: text) } else { item.title = shortened(pane.title, 44) + "   " + text }
    }
  }

  @objc func choose(_ sender: NSMenuItem) {
    chosen = sender.representedObject as? String
    if let choice = chosen, choice.hasPrefix("reply ") {
      chosen = nil
      let token = choice.dropFirst(6), about = (sender.toolTip ?? "").split(separator: "\n", maxSplits: 1).map(String.init)
      kiwiReplyPanel.ask(about.first ?? "Program", about.count > 1 ? about[1] : "") { text in
        if let text { kiwiMenuBar.chosen = "answer \(token) \(text)"; glfwPostEmptyEvent() }
      }
      return
    }
    if let choice = chosen, ["new-window", "show-kiwi", "overview", "settings", "about", "quit"].contains(choice) { NSApp.activate(ignoringOtherApps: true) } // or it opens behind the app in front
    if chosen == "about" { chosen = nil; NSApp.orderFrontStandardAboutPanel(nil); return }
    glfwPostEmptyEvent()
  }
}
@MainActor private let kiwiMenuBar = MenuBarItem()

/// Show the item with this JSON listing, or remove it for NULL.
@MainActor @_cdecl("kiwi_menu_bar_set")
public func kiwi_menu_bar_set(_ json: UnsafePointer<CChar>?) -> Int32 {
  guard let json else { kiwiMenuBar.hide(); return 1 }
  guard let listing = try? JSONDecoder().decode(Listing.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiMenuBar.show(listing)
  return 1
}

@MainActor func kiwiMenuBarRestyle() { if kiwiMenuBar.item != nil { kiwiMenuBar.draw() } }

/// What the user chose since the last call: a pane's number, the name of a button, an answer, or NULL.
@MainActor @_cdecl("kiwi_menu_bar_take")
public func kiwi_menu_bar_take() -> UnsafePointer<CChar>? {
  guard let chosen = kiwiMenuBar.chosen else { return nil }
  kiwiMenuBar.chosen = nil
  free(kiwiMenuBar.handedOver)
  kiwiMenuBar.handedOver = strdup(chosen)
  return UnsafePointer(kiwiMenuBar.handedOver)
}

/// For the live check. "describe" lists the open menu's rows, "open SECONDS" opens the real menu
/// for that long, "choose TITLE" picks a row, "menu JSON" lists the rows for a listing without an item. Returns text valid until the next call.
@MainActor @_cdecl("kiwi_menu_bar_test")
public func kiwi_menu_bar_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let text = String(cString: request), bar = kiwiMenuBar
  var answer = ""
  func rows(_ menu: NSMenu) -> [String] {
    menu.items.filter { !$0.isSeparatorItem }.map { item in
      var line = item.title
      if #available(macOS 14.4, *) { line += "|" + (item.subtitle ?? "") + "|" + (item.badge?.stringValue ?? "") }
      for answer in item.submenu?.items ?? [] where !answer.isSeparatorItem { line += "|" + answer.title }
      return line
    }
  }
  if text.hasPrefix("menu ") {
    guard bar.item == nil, let listing = try? JSONDecoder().decode(Listing.self, from: Data(text.dropFirst(5).utf8)) else { return nil }
    let menu = NSMenu()
    bar.listing = listing; bar.receivedAt = monotonic(); bar.fill(menu); bar.ticking = []
    free(bar.handedOver); bar.handedOver = strdup(([bar.words(0)] + rows(menu)).joined(separator: "\n"))
    return UnsafePointer(bar.handedOver)
  }
  guard let button = bar.item?.button else { return nil }
  if text.hasPrefix("open "), let seconds = Double(text.dropFirst(5)) {
    let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { kiwiMenuBar.menu.cancelTracking() } }
    RunLoop.main.add(timer, forMode: .common)
    button.performClick(nil)
  } else {
    let menu = NSMenu()
    bar.fill(menu)
    if text.hasPrefix("choose ") {
      let rows = menu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }
      guard let row = rows.first(where: { $0.title.hasPrefix(text.dropFirst(7)) && $0.action != nil }) else { return nil }
      bar.choose(row)
    }
    if text.hasPrefix("type "), kiwiReplyPanel.panel != nil { kiwiReplyPanel.field.stringValue = String(text.dropFirst(5)); kiwiReplyPanel.submit() }
    answer = ([bar.listing.icon, "\(button.frame.width)", button.toolTip ?? ""] + rows(menu)).joined(separator: "\n")
    if bar.timer == nil { bar.ticking = [] }
  }
  free(bar.handedOver)
  bar.handedOver = strdup(answer)
  return UnsafePointer(bar.handedOver)
}

/// The item in each of its states, on a strip of menu bar, for the Settings window.
final class MenuBarSample: NSView {
  var look = MenuBarLook() { didSet { needsDisplay = true } }
  static let states: [(icon: String, progress: Int?, text: String, name: String)] =
    [("idle", nil, "", "Nothing going on"), ("running", nil, "1:23", "Running"), ("running", 40, "40%", "With progress"), ("waiting", nil, "", "Needs you"), ("failed", nil, "", "Failed")]
  override func draw(_ dirty: NSRect) {
    let shape = NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState(); shape.addClip()
    NSGradient(colors: [.systemTeal, .systemBlue, .systemIndigo])?.draw(in: bounds, angle: -35)
    NSColor(white: 1, alpha: 0.28).setFill(); NSRect(x: 0, y: bounds.maxY - 32, width: bounds.width, height: 32).fill(using: .sourceOver)
    let each = bounds.width / CGFloat(Self.states.count)
    for (index, state) in Self.states.enumerated() {
      let words = look.text == "count" ? (state.icon == "idle" ? "" : "1") : look.text == "time" ? state.text : ""
      let text = NSAttributedString(string: words, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
      let wide = 22 + (words.isEmpty ? 0 : ceil(text.size().width) + 4), middle = (CGFloat(index) + 0.5) * each
      let place = NSRect(x: (middle - wide / 2).rounded(), y: bounds.maxY - 25, width: 22, height: 18)
      let shown = state.icon == "running" && !(look.moves || state.progress != nil) ? 2 : state.progress == nil ? 1 : 2
      let icon = kiwiMenuBarIcon(state.icon, progress: state.progress, phase: shown, look: look)
      NSImage(size: place.size, flipped: false) { box in icon.draw(in: box); NSColor.white.set(); box.fill(using: .sourceIn); return true }.draw(in: place)
      kiwiMenuBarBadgeImage(state.icon, look: look)?.draw(in: place)
      text.draw(at: NSPoint(x: place.maxX + 4, y: place.midY - text.size().height / 2))
      let name = NSAttributedString(string: state.name, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
      name.draw(at: NSPoint(x: middle - name.size().width / 2, y: (bounds.height - 32) / 2 - name.size().height / 2))
    }
    NSGraphicsContext.restoreGraphicsState()
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .image }
  override func accessibilityLabel() -> String? { "The menu bar icon in each of its states" }
}
