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

/// Always the same size, so the icons beside it never move. The state is a shape and not a color:
/// macOS tints the image to suit a light, dark or colored menu bar.
@MainActor func kiwiMenuBarIcon(_ state: String) -> NSImage {
  let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
    func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight) -> NSImage? {
      NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
    if let base = symbol("terminal", 14, .regular) {
      base.draw(at: NSPoint(x: (22 - base.size.width) / 2 - 1, y: (18 - base.size.height) / 2 + 0.5), from: .zero, operation: .sourceOver, fraction: 1)
    }
    let badge = ["waiting": "exclamationmark.circle.fill", "failed": "xmark.circle.fill", "running": "circle.fill"][state]
    guard let badge, let mark = symbol(badge, state == "running" ? 6 : 9.5, .bold) else { return true }
    let center = NSPoint(x: 16.5, y: 5.25), size = mark.size
    let ring = max(size.width, size.height) / 2 + 1 // cut out of the terminal so the mark stands apart
    NSGraphicsContext.current?.compositingOperation = .destinationOut
    NSBezierPath(ovalIn: NSRect(x: center.x - ring, y: center.y - ring, width: ring * 2, height: ring * 2)).fill()
    NSGraphicsContext.current?.compositingOperation = .sourceOver
    mark.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), from: .zero, operation: .sourceOver, fraction: 1)
    return true
  }
  image.isTemplate = true
  return image
}

@MainActor private final class MenuBarItem: NSObject, NSMenuDelegate {
  var item: NSStatusItem?
  let menu = NSMenu()
  var listing = Listing(icon: "idle", summary: "", items: [])
  var receivedAt = 0.0
  var ticking: [(NSMenuItem, Pane)] = []
  var timer: Timer?
  var chosen: String?, handedOver: UnsafeMutablePointer<CChar>?

  func show(_ next: Listing) {
    if item == nil {
      let created = NSStatusBar.system.statusItem(withLength: 28)
      created.autosaveName = "KiwiStatus"
      created.behavior = [] // dragging it off the menu bar would leave the setting saying otherwise
      menu.delegate = self
      menu.autoenablesItems = false
      created.menu = menu
      item = created
    }
    if listing.icon != next.icon || item?.button?.image == nil { item?.button?.image = kiwiMenuBarIcon(next.icon) }
    listing = next
    receivedAt = monotonic()
    item?.button?.toolTip = "Kiwi: " + next.summary // counts only; a command can hold a secret
    item?.button?.setAccessibilityLabel("Kiwi, " + next.summary)
  }

  func hide() {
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
