// The Features window: a switch for each part of Kiwi that can be left out. Lua keeps the list and
// writes the settings file (src/kiwi/app/features.lua); this file shows it and reports a click.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct Feature: Decodable { var name: String, title: String, detail: String, on: Bool, enabled: Bool }
private struct Group: Decodable { var title: String, items: [Feature] }
private struct Features: Decodable { var sections: [Group], problem: String?, welcome: Bool? }

@MainActor private func words(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
  let field = NSTextField(wrappingLabelWithString: string)
  field.font = .systemFont(ofSize: size, weight: weight); field.textColor = color; field.isSelectable = false
  return field
}

private final class Card: NSView {
  override var isFlipped: Bool { true }
  var lines: [CGFloat] = []
  override func draw(_ dirty: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
    NSColor.labelColor.withAlphaComponent(0.04).setFill(); path.fill()
    NSColor.separatorColor.setStroke(); path.stroke()
    for y in lines { NSRect(x: 14, y: y, width: bounds.width - 28, height: 1).fill(using: .sourceOver) }
  }
}

@MainActor private final class FeaturesView: NSView {
  override var isFlipped: Bool { true }
  var switches: [String: NSSwitch] = [:], listing = Features(sections: [], problem: nil, welcome: nil)
  let problem = words("", 12, .medium, .systemRed)

  /// Change the switches where the list is the same, so none jumps back while it slides.
  func fill(_ next: Features, _ width: CGFloat) {
    let same = !switches.isEmpty && next.sections.map { $0.items.map(\.name) } == listing.sections.map { $0.items.map(\.name) }
    listing = Features(sections: next.sections, problem: next.problem, welcome: next.welcome ?? listing.welcome)
    if !same { build(width) }
    for item in next.sections.flatMap(\.items) {
      guard let control = switches[item.name] else { continue }
      let state: NSControl.StateValue = item.on ? .on : .off
      if control.state != state { control.state = state }
      control.isEnabled = item.enabled
    }
    problem.stringValue = next.problem ?? ""
    problem.isHidden = next.problem == nil
  }

  private func build(_ width: CGFloat) {
    subviews.forEach { $0.removeFromSuperview() }
    switches = [:]
    var y: CGFloat = 18
    func place(_ field: NSTextField, _ x: CGFloat, _ room: CGFloat, in view: NSView, at top: CGFloat) -> CGFloat {
      let high = ceil(field.sizeThatFits(NSSize(width: room, height: 1000)).height)
      field.frame = NSRect(x: x, y: top, width: room, height: high); view.addSubview(field)
      return high
    }
    if listing.welcome == true {
      y += place(words("Choose what Kiwi does", 20, .bold, .labelColor), 22, width - 44, in: self, at: y) + 4
      y += place(words("You can change all of this later in the Kiwi menu, under Features.", 13, .regular, .secondaryLabelColor), 22, width - 44, in: self, at: y) + 16
    }
    problem.frame = NSRect(x: 22, y: 2, width: width - 44, height: 16); addSubview(problem)
    for section in listing.sections {
      y += place(words(section.title, 13, .semibold, .labelColor), 22, width - 44, in: self, at: y) + 7
      let card = Card(), inner = width - 40
      var row: CGFloat = 0
      for (index, item) in section.items.enumerated() {
        if index > 0 { card.lines.append(row) }
        let control = NSSwitch()
        control.controlSize = .small; control.target = self; control.action = #selector(flip(_:)); control.identifier = .init(item.name)
        control.setAccessibilityLabel(item.title); control.setAccessibilityHelp(item.detail)
        let size = control.intrinsicContentSize, room = inner - 14 - size.width - 28
        let high = place(words(item.title, 13, .regular, .labelColor), 14, room, in: card, at: row + 9)
        let low = place(words(item.detail, 11, .regular, .secondaryLabelColor), 14, room, in: card, at: row + 10 + high)
        let total = high + low + 20
        control.frame = NSRect(x: inner - size.width - 14, y: row + (total - size.height) / 2, width: size.width, height: size.height)
        card.addSubview(control); switches[item.name] = control
        row += total
      }
      card.frame = NSRect(x: 20, y: y, width: inner, height: row)
      addSubview(card)
      y += row + 20
    }
    setFrameSize(NSSize(width: width, height: y))
  }
  @objc func flip(_ sender: NSSwitch) { kiwiFeatures.choices.append((sender.state == .on ? "on " : "off ") + sender.identifier!.rawValue); glfwPostEmptyEvent() }
}

@MainActor private final class FeaturesWindow: NSObject, NSWindowDelegate {
  static let width: CGFloat = 480
  var window: NSWindow?, choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  let view = FeaturesView()
  func show(_ features: Features, front: Bool) {
    view.fill(features, Self.width)
    guard front else { return }
    if window == nil {
      let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
      made.title = "Kiwi Features"; made.isReleasedWhenClosed = false; made.tabbingMode = .disallowed; made.delegate = self
      made.contentMinSize = NSSize(width: Self.width, height: 300); made.contentMaxSize = NSSize(width: Self.width, height: 2000)
      let scroll = NSScrollView()
      scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay; scroll.drawsBackground = false; scroll.documentView = view
      made.contentView = scroll
      made.center()
      window = made
    }
    window?.makeKeyAndOrderFront(nil)
  }
  func windowWillClose(_ notification: Notification) { choices.append("closed"); glfwPostEmptyEvent() }
}
@MainActor private let kiwiFeatures = FeaturesWindow()

/// Fill the window with this JSON, and bring it forward when `front` is not 0.
@MainActor @_cdecl("kiwi_features_show")
public func kiwi_features_show(_ json: UnsafePointer<CChar>, _ front: Int32) -> Int32 {
  guard let features = try? JSONDecoder().decode(Features.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiFeatures.show(features, front: front != 0)
  return 1
}

/// "on NAME", "off NAME" or "closed", or NULL.
@MainActor @_cdecl("kiwi_features_take")
public func kiwi_features_take() -> UnsafePointer<CChar>? {
  guard !kiwiFeatures.choices.isEmpty else { return nil }
  free(kiwiFeatures.handedOver)
  kiwiFeatures.handedOver = strdup(kiwiFeatures.choices.removeFirst())
  return UnsafePointer(kiwiFeatures.handedOver)
}

/// For the checks: "describe", "flip NAME", "close", or "picture light|dark PATH", which needs no window.
@MainActor @_cdecl("kiwi_features_test")
public func kiwi_features_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 2).map(String.init), view = kiwiFeatures.view
  var answer = ""
  switch parts.first ?? "" {
  case "flip": view.switches[parts[1]]?.performClick(nil)
  case "close": kiwiFeatures.window?.close()
  case "picture":
    let holder = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: true)
    holder.isReleasedWhenClosed = false; holder.appearance = NSAppearance(named: parts[1] == "dark" ? .darkAqua : .aqua)
    holder.contentView = view
    guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
    holder.appearance?.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      NSColor.windowBackgroundColor.setFill(); view.bounds.fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    view.cacheDisplay(in: view.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[2]))
  default:
    answer = (kiwiFeatures.window?.isVisible == true ? "open" : "closed") + "\n" + view.listing.sections.flatMap(\.items).map { item in
      let control = view.switches[item.name]!
      return item.name + (control.state == .on ? " on" : " off") + (control.isEnabled ? "" : " disabled")
    }.joined(separator: "\n") + (view.problem.isHidden ? "" : "\n" + view.problem.stringValue)
  }
  free(kiwiFeatures.handedOver)
  kiwiFeatures.handedOver = strdup(answer)
  return UnsafePointer(kiwiFeatures.handedOver)
}
