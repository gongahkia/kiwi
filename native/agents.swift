// The Agent Timeline window and the small panel that takes an answer for a waiting program.
// Lua decides what they hold (src/kiwi/app/agent_timeline.lua, menu_bar.lua); what the user
// does waits here until Lua takes it after an event wait.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

struct KiwiTimeline: Decodable {
  struct Span: Decodable { var phase: String, start: Double, finish: Double? }
  struct Track: Decodable {
    var id: Int, title: String, place: String?, phase: String?, closed: Bool, spans: [Span], worked: Double, waited: Double
  }
  var tracks: [Track]
}

private let looks: [String: (String, NSColor)] = [
  "working": ("Working", .systemBlue), "blocked": ("Waiting for you", .systemOrange), "error": ("Failed", .systemRed),
  "done": ("Finished, not looked at", .systemGreen), "idle": ("Idle", .quaternaryLabelColor),
]

private func duration(_ seconds: Double) -> String {
  let total = Int(max(0, seconds))
  if total < 60 { return "\(total)s" }
  if total < 3600 { return "\(total / 60)m \(total % 60)s" }
  return "\(total / 3600)h \(total / 60 % 60)m"
}

/// One row for each pane, a bar for what it did when. Draws only what is in view.
@MainActor final class KiwiTimelineView: NSView {
  var tracks: [KiwiTimeline.Track] = [], selected: Int?
  var clock: () -> Double = { Date().timeIntervalSince1970 }
  static let row: CGFloat = 46, top: CGFloat = 30, names: CGFloat = 190, totals: CGFloat = 130, margin: CGFloat = 16
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  private var focused: Bool { window?.firstResponder === self && window?.isKeyWindow == true }
  override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
  override func resignFirstResponder() -> Bool { needsDisplay = true; return true }

  var bars: NSRect { NSRect(x: Self.names + Self.margin, y: Self.top, width: max(40, bounds.width - Self.names - Self.totals - Self.margin * 2), height: CGFloat(tracks.count) * Self.row) }
  /// From the first thing that happened, at most twelve hours ago, to now.
  var range: (from: Double, to: Double) {
    let now = clock()
    let first = tracks.compactMap { $0.spans.first?.start }.min() ?? now
    return (max(min(first, now - 300), now - 12 * 3600), now)
  }
  func x(_ time: Double) -> CGFloat {
    let (from, to) = range
    return bars.minX + bars.width * CGFloat(min(1, max(0, (time - from) / (to - from))))
  }

  func track(at point: NSPoint) -> KiwiTimeline.Track? {
    let index = Int((point.y - Self.top) / Self.row)
    return point.y >= Self.top && index < tracks.count ? tracks[index] : nil
  }
  func describe(_ track: KiwiTimeline.Track) -> String {
    let running = track.spans.last.flatMap { $0.finish == nil ? $0 : nil }
    let now = clock()
    let worked = track.worked + (running?.phase == "working" ? now - running!.start : 0)
    let waited = track.waited + (running.map { ["blocked", "error", "done"].contains($0.phase) } == true ? now - running!.start : 0)
    return "Worked \(duration(worked))\nWaited \(duration(waited))"
  }
  func state(_ track: KiwiTimeline.Track) -> String {
    track.closed ? "Closed" : track.phase.flatMap { looks[$0]?.0 } ?? "Idle"
  }

  override func draw(_ dirty: NSRect) {
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
    let digits: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
    if tracks.isEmpty {
      let text = "No agent has reported its work yet.\nClaude Code does so by itself when it runs in Kiwi." as NSString
      let style = NSMutableParagraphStyle(); style.alignment = .center
      text.draw(in: bounds.insetBy(dx: 20, dy: max(20, bounds.height / 2 - 20)), withAttributes: small.merging([.paragraphStyle: style, .font: NSFont.systemFont(ofSize: 13)]) { $1 })
      return
    }
    let bars = self.bars, (from, to) = range, formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    let steps = [60.0, 120, 300, 600, 900, 1800, 3600, 7200, 10800]
    let step = steps.first { (to - from) / $0 <= Double(max(2, bars.width / 70)) } ?? 10800
    let offset = Double(TimeZone.current.secondsFromGMT())
    var tick = ((from + offset) / step).rounded(.up) * step - offset
    while tick <= to {
      let at = x(tick)
      NSColor.separatorColor.setFill()
      NSRect(x: at, y: bars.minY - 4, width: 1, height: bars.height + 4).fill()
      let label = formatter.string(from: Date(timeIntervalSince1970: tick)) as NSString, size = label.size(withAttributes: digits)
      if at - size.width / 2 >= bars.minX - 8 && at + size.width / 2 <= bars.maxX + 8 { label.draw(at: NSPoint(x: at - size.width / 2, y: 7), withAttributes: digits) }
      tick += step
    }
    let clip = NSMutableParagraphStyle(); clip.lineBreakMode = .byTruncatingMiddle
    for (index, track) in tracks.enumerated() {
      let row = NSRect(x: 0, y: Self.top + CGFloat(index) * Self.row, width: bounds.width, height: Self.row)
      guard row.intersects(dirty) else { continue }
      if selected == track.id {
        NSColor.selectedContentBackgroundColor.wash(0.18).setFill()
        NSBezierPath(roundedRect: row.insetBy(dx: 6, dy: 2), xRadius: 6, yRadius: 6).fill()
        if focused { kiwiRing(row.insetBy(dx: 6, dy: 2), 6) }
      }
      let faded: CGFloat = track.closed && !KiwiDisplay.contrast ? 0.5 : 1
      let (_, color) = track.closed ? ("", NSColor.tertiaryLabelColor) : looks[track.phase ?? "idle"] ?? ("", .quaternaryLabelColor)
      (track.title as NSString).draw(in: NSRect(x: Self.margin, y: row.minY + 6, width: Self.names - 8, height: 17), withAttributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor.withAlphaComponent(faded), .paragraphStyle: clip])
      color.setFill()
      NSBezierPath(ovalIn: NSRect(x: Self.margin, y: row.minY + 28, width: 7, height: 7)).fill()
      let place = [state(track) == "Finished, not looked at" ? "Finished" : state(track), track.place.map { ($0 as NSString).lastPathComponent }].compactMap { $0 }.joined(separator: " · ")
      (place as NSString).draw(in: NSRect(x: Self.margin + 12, y: row.minY + 24, width: Self.names - 20, height: 15), withAttributes: small.merging([.paragraphStyle: clip]) { $1 })
      let lane = NSRect(x: bars.minX, y: row.minY + 13, width: bars.width, height: 20)
      NSColor.labelColor.wash(0.05).setFill()
      NSBezierPath(roundedRect: lane, xRadius: 4, yRadius: 4).fill()
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(roundedRect: lane, xRadius: 4, yRadius: 4).addClip()
      for span in track.spans where (span.finish ?? to) > from {
        let start = x(span.start), end = x(span.finish ?? to)
        (looks[span.phase]?.1 ?? .quaternaryLabelColor).withAlphaComponent(span.phase == "idle" ? 0.15 : faded).setFill()
        let height = span.phase == "idle" ? 4.0 : lane.height
        let bar = NSRect(x: start, y: lane.midY - height / 2, width: max(end - start, span.phase == "idle" ? 0 : 2), height: height)
        bar.fill()
        if KiwiDisplay.shapes && (span.phase == "blocked" || span.phase == "error") { kiwiHatch(NSBezierPath(rect: bar)) } // it waited here
      }
      NSGraphicsContext.restoreGraphicsState()
      (describe(track) as NSString).draw(in: NSRect(x: bounds.width - Self.totals, y: row.minY + 8, width: Self.totals - 10, height: 32), withAttributes: digits)
    }
  }

  func refresh() {
    spokenRows()
    removeAllToolTips()
    for (index, track) in tracks.enumerated() {
      for span in track.spans.suffix(200) where (span.finish ?? range.to) > range.from {
        let start = x(span.start), end = x(span.finish ?? range.to)
        addToolTip(NSRect(x: start, y: Self.top + CGFloat(index) * Self.row + 13, width: max(3, end - start), height: 20), owner: self, userData: nil)
      }
    }
    needsDisplay = true
  }
  @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { hint(at: point) ?? "" }
  func hint(at point: NSPoint) -> String? {
    guard let track = track(at: point) else { return nil }
    let now = range.to, formatter = DateFormatter()
    formatter.dateFormat = "HH:mm"
    guard let span = track.spans.last(where: { x($0.start) <= point.x + 1 && max(x($0.finish ?? now), x($0.start) + 3) >= point.x }) else { return nil }
    let end = span.finish.map { formatter.string(from: Date(timeIntervalSince1970: $0)) } ?? "now"
    return "\(looks[span.phase]?.0 ?? "Idle"), \(formatter.string(from: Date(timeIntervalSince1970: span.start))) to \(end) (\(duration((span.finish ?? now) - span.start)))"
  }

  override func mouseDown(with event: NSEvent) {
    guard let track = track(at: convert(event.locationInWindow, from: nil)) else { return }
    selected = track.id
    needsDisplay = true
    if !track.closed { kiwiTimeline.choose(track.id) }
  }
  override func keyDown(with event: NSEvent) {
    let index = tracks.firstIndex { $0.id == selected }
    switch event.keyCode {
    case 53: window?.performClose(nil)
    case 48: if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(nil) } else { window?.selectNextKeyView(nil) }
    case 125: if !tracks.isEmpty { selected = tracks[min(tracks.count - 1, (index ?? -1) + 1)].id }
    case 126: if !tracks.isEmpty { selected = tracks[max(0, (index ?? 1) - 1)].id }
    case 36, 76: if let index, !tracks[index].closed { kiwiTimeline.choose(tracks[index].id) }
    default: super.keyDown(with: event)
    }
    if let index = tracks.firstIndex(where: { $0.id == selected }) { scrollToVisible(NSRect(x: 0, y: Self.top + CGFloat(index) * Self.row, width: 1, height: Self.row)) }
    needsDisplay = true
    if event.keyCode == 125 || event.keyCode == 126, let selected { kiwiMoved(to: rows[selected]) }
  }

  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .list }
  override func accessibilityLabel() -> String? { tracks.isEmpty ? "No agent has reported its work yet" : "Agents" }
  override func accessibilityHelp() -> String? { "Arrow keys choose an agent. Return shows it." }
  override func accessibilityChildren() -> [Any]? { spokenRows() }
  override func accessibilitySelectedChildren() -> [Any]? { selected.flatMap { id in spokenRows(); return rows[id].map { [$0] } } ?? [] }
  override var accessibilityFocusedUIElement: Any? { selected.flatMap { rows[$0] } ?? self }
  /// The same element for an agent every time, or VoiceOver would lose its place each second.
  private var rows: [Int: KiwiSpokenRow] = [:]
  @discardableResult private func spokenRows() -> [KiwiSpokenRow] {
    rows = rows.filter { id, _ in tracks.contains { $0.id == id } }
    return tracks.map { track in
      let id = track.id, closed = track.closed
      let row = rows[id] ?? KiwiSpokenRow(self, .button, "", nil) { [weak self] in
        guard let self, let index = self.tracks.firstIndex(where: { $0.id == id }) else { return .zero }
        return NSRect(x: 0, y: Self.top + CGFloat(index) * Self.row, width: self.bounds.width, height: Self.row)
      }
      rows[id] = row
      row.setAccessibilityRole(closed ? .staticText : .button)
      row.chosen = { [weak self] in self?.selected == id }
      row.press = { if !closed { kiwiTimeline.choose(id) } }
      row.setAccessibilityLabel(track.title)
      row.setAccessibilityValue([state(track), track.place, describe(track).replacingOccurrences(of: "\n", with: ", ")].compactMap { $0 }.joined(separator: ", "))
      row.setAccessibilityHelp(closed ? "This pane is closed" : "Press Return to show its pane")
      return row
    }
  }
}

@MainActor final class KiwiTimelineWindow: NSObject, NSWindowDelegate {
  var window: NSPanel?, timer: Timer?, choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  let view = KiwiTimelineView(), scroll = NSScrollView()

  func show(_ timeline: KiwiTimeline, front: Bool) {
    if window == nil {
      let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 320), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
      panel.title = "Agent Timeline"
      panel.isReleasedWhenClosed = false
      panel.hidesOnDeactivate = false
      panel.becomesKeyOnlyIfNeeded = false
      panel.contentMinSize = NSSize(width: 520, height: 160)
      panel.tabbingMode = .disallowed
      panel.delegate = self
      scroll.hasVerticalScroller = true
      scroll.autohidesScrollers = true
      scroll.drawsBackground = false
      scroll.documentView = view
      panel.contentView = scroll
      panel.center()
      panel.setFrameAutosaveName("KiwiAgentTimeline")
      window = panel
    }
    view.tracks = timeline.tracks
    layout()
    if front, let window {
      window.makeKeyAndOrderFront(nil)
      window.makeFirstResponder(view)
      if timer == nil {
        let timer = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { kiwiTimeline.view.refresh() } }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
      }
    }
  }
  func layout() {
    let visible = scroll.contentSize
    view.setFrameSize(NSSize(width: visible.width, height: max(visible.height, KiwiTimelineView.top + CGFloat(view.tracks.count) * KiwiTimelineView.row + 8)))
    view.refresh()
  }
  func choose(_ id: Int) { choices.append("show \(id)"); glfwPostEmptyEvent() }
  func windowDidResize(_ notification: Notification) { layout() }
  func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil; choices.append("closed"); glfwPostEmptyEvent() }
}
@MainActor private let kiwiTimeline = KiwiTimelineWindow()

/// Fill the timeline with this JSON, and bring it forward when `front` is not 0.
@MainActor @_cdecl("kiwi_timeline_show")
public func kiwi_timeline_show(_ json: UnsafePointer<CChar>, _ front: Int32) -> Int32 {
  guard let timeline = try? JSONDecoder().decode(KiwiTimeline.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiTimeline.show(timeline, front: front != 0)
  return 1
}
@MainActor @_cdecl("kiwi_timeline_close")
public func kiwi_timeline_close() { kiwiTimeline.window?.close() }

/// "show ID" or "closed" since the last call, or NULL.
@MainActor @_cdecl("kiwi_timeline_take")
public func kiwi_timeline_take() -> UnsafePointer<CChar>? {
  guard !kiwiTimeline.choices.isEmpty else { return nil }
  free(kiwiTimeline.handedOver)
  kiwiTimeline.handedOver = strdup(kiwiTimeline.choices.removeFirst())
  return UnsafePointer(kiwiTimeline.handedOver)
}

/// For checks: "describe" gives a line for each row, "choose N" clicks row N, "picture PATH" draws the view.
@MainActor @_cdecl("kiwi_timeline_test")
public func kiwi_timeline_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let text = String(cString: request), view = kiwiTimeline.view
  var answer = ""
  if text.hasPrefix("choose "), let row = Int(text.dropFirst(7)), row >= 1, row <= view.tracks.count { kiwiTimeline.choose(view.tracks[row - 1].id) }
  else if text.hasPrefix("picture ") {
    let parts = text.split(separator: " ", maxSplits: 2).map(String.init)
    answer = drawOffscreen(view, look: parts[1], to: parts.count > 2 ? parts[2] : "") ? "drawn" : "failed"
  } else {
    answer = ([kiwiTimeline.window?.isVisible == true ? "open" : "closed"] + view.tracks.map { track in
      [track.title, view.state(track), track.spans.map(\.phase).joined(separator: " "), view.describe(track).replacingOccurrences(of: "\n", with: ", ")].joined(separator: "|")
    }).joined(separator: "\n")
  }
  free(kiwiTimeline.handedOver)
  kiwiTimeline.handedOver = strdup(answer)
  return UnsafePointer(kiwiTimeline.handedOver)
}

/// A line of text for a program that waits, without going to its pane.
@MainActor final class KiwiReplyPanel: NSObject, NSWindowDelegate {
  private(set) var panel: NSPanel?
  let field = NSTextField(string: "")
  private var send: ((String?) -> Void)?
  private var origin: NSWindow?, previous: NSRunningApplication? // where the user was typing

  private func make(_ title: String, _ question: String) -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 140), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "Reply to " + title
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.delegate = self
    let label = NSTextField(wrappingLabelWithString: question)
    label.maximumNumberOfLines = 6
    label.preferredMaxLayoutWidth = 360
    field.stringValue = ""
    field.placeholderString = "Your answer"
    kiwiName(field, "Your answer to \(title)", question)
    field.target = self
    field.action = #selector(submit)
    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel)), button = NSButton(title: "Send", target: self, action: #selector(submit))
    cancel.keyEquivalent = "\u{1b}"
    button.keyEquivalent = "\r"
    let buttons = NSStackView(views: [NSView(), cancel, button]), stack = NSStackView(views: [label, field, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
    for view in [field, buttons] { view.widthAnchor.constraint(equalToConstant: 360).isActive = true }
    panel.contentView = stack
    panel.setContentSize(stack.fittingSize)
    panel.center()
    return panel
  }
  /// For the checks.
  func picture(_ title: String, _ question: String, _ look: String, _ path: String) -> Bool { drawOffscreen(make(title, question).contentView!, look: look, to: path) }
  func ask(_ title: String, _ question: String, send: @escaping (String?) -> Void) {
    close()
    self.send = send
    let panel = make(title, question)
    self.panel = panel
    origin = NSApp.isActive ? NSApp.keyWindow ?? NSApp.mainWindow : nil
    previous = NSApp.isActive ? nil : NSWorkspace.shared.frontmostApplication
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(field)
  }
  @objc func submit() {
    let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { NSSound.beep(); return }
    let send = self.send
    close()
    send?(text)
  }
  @objc func cancel() { close() }
  func close() {
    guard let panel else { return }
    let typing = panel.isKeyWindow
    send = nil; panel.delegate = nil; panel.close(); self.panel = nil
    giveBack(typing)
  }
  func windowWillClose(_ notification: Notification) {
    let typing = panel?.isKeyWindow == true
    send = nil; panel = nil
    DispatchQueue.main.async { self.giveBack(typing) } // once it has closed
  }
  /// AppKit can leave no window key after a panel closes, and would not go back to another app.
  private func giveBack(_ typing: Bool) {
    defer { origin = nil; previous = nil }
    guard typing else { return } // the user has gone on to another window
    if let origin, origin.isVisible { origin.makeKeyAndOrderFront(nil) }
    else if let previous, !previous.isTerminated {
      if #available(macOS 14, *) { NSApp.yieldActivation(to: previous); previous.activate(from: .current) } else { previous.activate(options: []) }
    }
  }
}
@MainActor let kiwiReplyPanel = KiwiReplyPanel()

@MainActor @_cdecl("kiwi_reply_picture")
public func kiwi_reply_picture(_ title: UnsafePointer<CChar>, _ question: UnsafePointer<CChar>, _ look: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32 {
  kiwiReplyPanel.picture(String(cString: title), String(cString: question), String(cString: look), String(cString: path)) ? 1 : 0
}
