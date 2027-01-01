// The menu bar item. Lua sends the list of panes when it changes (src/kiwi/app/menu_bar.lua);
// this file draws the icon, builds the menu when it opens and counts the seconds while it is open.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct Pane: Decodable {
  var id: Int, group: String, kind: String, title: String
  var note: String?, place: String?, elapsed: Double?, ago: Double?, progress: Int?, seen: Bool?
  var token: Int?, options: [String]? // a question that can be answered from here
}
private struct Listing: Decodable { var icon: String, summary: String, items: [Pane] }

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
/// colored menu bar. A solid terminal; while something runs its prompt turns into a bar that fills, or into
/// dots (`phase`, 0 to 2, says how many). Room is cut out for the badge, which has a color of its own.
@MainActor func kiwiMenuBarIcon(_ state: String, progress: Int? = nil, phase: Int = 2) -> NSImage {
  let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
    NSColor.black.set()
    NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2, width: 18, height: 14), xRadius: 3.75, yRadius: 3.75).fill()
    NSGraphicsContext.current?.compositingOperation = .destinationOut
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
      prompt.lineWidth = 1.7; prompt.lineCapStyle = .round; prompt.lineJoinStyle = .round
      prompt.stroke()
    }
    if state == "waiting" || state == "failed" { NSBezierPath(ovalIn: kiwiMenuBarBadge.insetBy(dx: -1.25, dy: -1.25)).fill() }
    return true
  }
  image.isTemplate = true
  return image
}
private let kiwiMenuBarBadge = NSRect(x: 11.5, y: 0.5, width: 10, height: 10)

/// The badge over the icon, or nil: orange with an exclamation mark when something needs you, red with a
/// cross when something failed. The mark says it too, for people who cannot tell the colors apart.
@MainActor func kiwiMenuBarBadgeImage(_ state: String) -> NSImage? {
  guard state == "waiting" || state == "failed" else { return nil }
  return NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
    let center = NSPoint(x: kiwiMenuBarBadge.midX, y: kiwiMenuBarBadge.midY), mark = NSBezierPath()
    (state == "failed" ? NSColor.systemRed : NSColor.systemOrange).setFill()
    NSBezierPath(ovalIn: kiwiMenuBarBadge).fill()
    NSColor.white.set()
    if state == "failed" {
      mark.move(to: NSPoint(x: center.x - 1.9, y: center.y - 1.9)); mark.line(to: NSPoint(x: center.x + 1.9, y: center.y + 1.9))
      mark.move(to: NSPoint(x: center.x - 1.9, y: center.y + 1.9)); mark.line(to: NSPoint(x: center.x + 1.9, y: center.y - 1.9))
    } else {
      mark.move(to: NSPoint(x: center.x, y: center.y + 2.7)); mark.line(to: NSPoint(x: center.x, y: center.y - 0.2))
      NSBezierPath(ovalIn: NSRect(x: center.x - 0.85, y: center.y - 3.4, width: 1.7, height: 1.7)).fill()
    }
    mark.lineWidth = 1.5; mark.lineCapStyle = .round
    mark.stroke()
    return true
  }
}

private final class BadgeView: NSImageView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil } // the button under it opens the menu
}

@MainActor private final class MenuBarItem: NSObject, NSMenuDelegate {
  var item: NSStatusItem?
  let menu = NSMenu()
  var listing = Listing(icon: "idle", summary: "", items: [])
  var receivedAt = 0.0
  var ticking: [(NSMenuItem, Pane)] = []
  var timer: Timer?, dots: Timer?, phase = 2
  let badge = BadgeView()
  var chosen: String?, handedOver: UnsafeMutablePointer<CChar>?

  func show(_ next: Listing) {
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
    listing.icon == "running" && progress == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      && listing.items.contains { $0.group == "running" && ($0.elapsed ?? 0) + monotonic() - receivedAt < 3600 }
  }
  func draw() {
    if moves && dots == nil {
      let made = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { kiwiMenuBar.phase = (kiwiMenuBar.phase + 1) % 3; kiwiMenuBar.draw() } }
      made.tolerance = 0.1
      RunLoop.main.add(made, forMode: .common); dots = made
    } else if !moves { dots?.invalidate(); dots = nil; phase = 2 }
    item?.button?.image = kiwiMenuBarIcon(listing.icon, progress: progress, phase: phase)
    badge.image = kiwiMenuBarBadgeImage(listing.icon)
  }

  func hide() {
    dots?.invalidate(); dots = nil; badge.removeFromSuperview()
    if let item { NSStatusBar.system.removeStatusItem(item) }
    item = nil
    menuDidClose(menu)
  }

  func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
  func menuWillOpen(_ menu: NSMenu) {
    guard !ticking.isEmpty else { return }
    let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { kiwiMenuBar.tick() } }
    RunLoop.main.add(timer, forMode: .common) // an open menu runs its own loop
    self.timer = timer
  }
  func menuDidClose(_ menu: NSMenu) { timer?.invalidate(); timer = nil; ticking = [] }

  func fill(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.minimumWidth = 300
    ticking = []
    let waited = monotonic() - receivedAt
    let recent = listing.items.filter { $0.seen != true || ($0.ago ?? 0) + waited < 600 }
    for (group, title) in [("waiting", "Waiting for you"), ("running", "Running"), ("failed", "Recently failed")] {
      let panes = recent.filter { $0.group == group }
      if panes.isEmpty { continue }
      menu.addItem(header(title))
      for pane in panes.prefix(8) { menu.addItem(row(pane)) }
      if panes.count > 8 {
        let more = NSMenuItem(title: "\(panes.count - 8) more", action: nil, keyEquivalent: "")
        more.isEnabled = false
        menu.addItem(more)
      }
    }
    if recent.isEmpty {
      let none = NSMenuItem(title: "Nothing is running", action: nil, keyEquivalent: "")
      none.isEnabled = false
      menu.addItem(none)
    }
    menu.addItem(.separator())
    menu.addItem(command("New Window", "macwindow.badge.plus", "new-window"))
    menu.addItem(command("Quick Terminal", "rectangle.topthird.inset.filled", "quick-terminal"))
    tick()
  }

  private func header(_ title: String) -> NSMenuItem {
    if #available(macOS 14.0, *) { return .sectionHeader(title: title) }
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  private func command(_ title: String, _ symbol: String, _ choice: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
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
    if chosen == "new-window" { NSApp.activate(ignoringOtherApps: true) } // or it opens behind the app in front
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

/// What the user chose since the last call: a pane's number, "new-window", "quick-terminal", or NULL.
@MainActor @_cdecl("kiwi_menu_bar_take")
public func kiwi_menu_bar_take() -> UnsafePointer<CChar>? {
  guard let chosen = kiwiMenuBar.chosen else { return nil }
  kiwiMenuBar.chosen = nil
  free(kiwiMenuBar.handedOver)
  kiwiMenuBar.handedOver = strdup(chosen)
  return UnsafePointer(kiwiMenuBar.handedOver)
}

/// For the live check. "describe" lists the open menu's rows, "open SECONDS" opens the real menu
/// for that long, "choose TITLE" picks a row. Returns text valid until the next call.
@MainActor @_cdecl("kiwi_menu_bar_test")
public func kiwi_menu_bar_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let text = String(cString: request), bar = kiwiMenuBar
  guard let button = bar.item?.button else { return nil }
  var answer = ""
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
    answer = ([bar.listing.icon, "\(button.frame.width)", button.toolTip ?? ""] + menu.items.map { item in
      var line = item.title
      if #available(macOS 14.4, *) { line += "|" + (item.subtitle ?? "") + "|" + (item.badge?.stringValue ?? "") }
      for answer in item.submenu?.items ?? [] where !answer.isSeparatorItem { line += "|" + answer.title }
      return line
    }).joined(separator: "\n")
    if bar.timer == nil { bar.ticking = [] }
  }
  free(bar.handedOver)
  bar.handedOver = strdup(answer)
  return UnsafePointer(bar.handedOver)
}
