// The Command Stats window: what the finished commands add up to. Lua does the sums
// (src/kiwi/app/command_stats.lua); what the user chooses waits here until it is taken.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct StatsListing: Decodable {
  struct Folder: Decodable { var path: String, title: String }
  struct Line: Decodable { var name: String, count: Int, judged: Int, failed: Int, seconds: Double, typical: Double?, last: Double }
  struct Bar: Decodable { var label: String, hint: String, count: Int, failed: Int }
  struct Totals: Decodable { var count: Int, judged: Int, failed: Int, seconds: Double, typical: Double?, different: Int }
  var period: String, sort: String, by: String, folder: String?, folders: [Folder], rows: [Line], chart: [Bar], totals: Totals
  var recorded: Int, mode: String, days: Int, saved: Bool, problem: String?
}

private func length(_ seconds: Double?) -> String {
  guard let seconds else { return "–" }
  if seconds < 0.1 { return "<0.1 s" }
  if seconds < 10 { return String(format: "%.1f s", seconds) }
  if seconds < 60 { return "\(Int(seconds)) s" }
  let total = Int(seconds)
  if total < 3600 { return "\(total / 60)m \(String(format: "%02d", total % 60))s" }
  return "\(total / 3600)h \(String(format: "%02d", total / 60 % 60))m"
}
private func share(_ part: Int, _ whole: Int) -> String { whole == 0 ? "–" : part == 0 ? "0%" : Double(part) / Double(whole) < 0.01 ? "<1%" : "\(Int((Double(part) / Double(whole) * 100).rounded()))%" }
private func times(_ count: Int, _ word: String) -> String { "\(NumberFormatter.localizedString(from: count as NSNumber, number: .decimal)) \(word)\(count == 1 ? "" : "s")" }
private func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor) -> NSTextField {
  let field = NSTextField(labelWithString: string)
  field.font = .systemFont(ofSize: size, weight: weight); field.textColor = color; field.lineBreakMode = .byTruncatingTail
  return field
}

/// A number with its name above and what it means below, on a card.
private final class StatsTile: NSView {
  let name: NSTextField, value = text("", 22, .semibold), note = text("", 11, .regular, .secondaryLabelColor)
  init(_ title: String) {
    name = text(title, 11, .medium, .secondaryLabelColor)
    super.init(frame: .zero)
    value.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
    for view in [name, value, note] { addSubview(view) }
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var isFlipped: Bool { true }
  func set(_ number: String, _ words: String) {
    value.stringValue = number; note.stringValue = words; toolTip = words
    setAccessibilityLabel("\(name.stringValue): \(number), \(words)")
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
  override func layout() {
    super.layout()
    name.frame = NSRect(x: 12, y: 9, width: bounds.width - 24, height: 14); value.frame = NSRect(x: 12, y: 24, width: bounds.width - 24, height: 28)
    note.frame = NSRect(x: 12, y: 53, width: bounds.width - 24, height: 14)
  }
  override func draw(_ dirty: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.05).setFill()
    NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
  }
}

/// A bar for each hour, day, week or month; the part that failed is red and at the bottom.
private final class StatsChart: NSView {
  var bars: [StatsListing.Bar] = [] { didSet { refresh() } }
  private var hovered: Int?
  override var isFlipped: Bool { true }
  private static let top: CGFloat = 16, bottom: CGFloat = 18
  private func slot(_ index: Int) -> NSRect {
    let width = bounds.width / CGFloat(max(1, bars.count))
    return NSRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
  }
  func refresh() {
    removeAllToolTips()
    for index in bars.indices { addToolTip(slot(index), owner: self, userData: nil) }
    needsDisplay = true
  }
  override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); refresh() }
  func hint(_ bar: StatsListing.Bar) -> String { "\(bar.hint): \(times(bar.count, "command"))" + (bar.failed > 0 ? ", \(bar.failed) failed" : "") }
  @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
    bars.indices.contains(Int(point.x / slot(0).width)) ? hint(bars[Int(point.x / slot(0).width)]) : ""
  }
  override func draw(_ dirty: NSRect) {
    let most = CGFloat(max(1, bars.map(\.count).max() ?? 1)), floor = bounds.height - Self.bottom, tall = floor - Self.top
    let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
    NSColor.separatorColor.setFill()
    NSRect(x: 0, y: floor, width: bounds.width, height: 1).fill()
    var free: CGFloat = -1000 // where the last label ended
    for (index, bar) in bars.enumerated() {
      let place = slot(index), width = max(2, min(38, place.width * 0.68)), x = place.midX - width / 2
      if bar.count > 0 {
        let height = max(3, CGFloat(bar.count) / most * tall), failed = bar.failed == 0 ? 0 : max(2, height * CGFloat(bar.failed) / CGFloat(bar.count)), radius = min(4, width / 3)
        let whole = NSRect(x: x, y: floor - height, width: width, height: height), shape = NSBezierPath()
        shape.move(to: NSPoint(x: whole.minX, y: whole.maxY)) // rounded at the top only
        shape.appendArc(from: NSPoint(x: whole.minX, y: whole.minY), to: NSPoint(x: whole.midX, y: whole.minY), radius: min(radius, height))
        shape.appendArc(from: NSPoint(x: whole.maxX, y: whole.minY), to: NSPoint(x: whole.maxX, y: whole.maxY), radius: min(radius, height))
        shape.line(to: NSPoint(x: whole.maxX, y: whole.maxY)); shape.close()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSColor.controlAccentColor.setFill(); whole.fill()
        NSColor.systemRed.setFill(); NSRect(x: x, y: floor - failed, width: width, height: failed).fill()
        NSGraphicsContext.restoreGraphicsState()
        if CGFloat(bar.count) == most { // the scale
          let words = "\(bar.count)" as NSString, size = words.size(withAttributes: small)
          words.draw(at: NSPoint(x: min(max(0, place.midX - size.width / 2), bounds.width - size.width), y: whole.minY - 14), withAttributes: small)
        }
      }
      let words = bar.label as NSString, size = words.size(withAttributes: small), at = place.midX - size.width / 2
      if at >= free + 8, at + size.width <= bounds.width + 2 { words.draw(at: NSPoint(x: at, y: floor + 4), withAttributes: small); free = at + size.width }
    }
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .image }
  override func accessibilityLabel() -> String? { "Commands over time. " + bars.filter { $0.count > 0 }.map(hint).joined(separator: ". ") }
}

private final class StatsTable: NSTableView {
  override func keyDown(with event: NSEvent) { if event.keyCode == 36 || event.keyCode == 76 { kiwiStats.typeRow() } else { super.keyDown(with: event) } }
  @objc func copy(_ sender: Any?) {
    guard selectedRow >= 0, let row = kiwiStats.listing?.rows[selectedRow] else { return }
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(row.name, forType: .string)
  }
}
private final class StatsCanvas: NSView { override var isFlipped: Bool { true }; override func layout() { super.layout(); kiwiStats.place() } }

private let statsPeriods = [("day", "Today"), ("week", "7 Days"), ("month", "30 Days"), ("all", "All")]
private let statsSorts = [("used", "Most Used"), ("slow", "Slowest"), ("failed", "Fail Most"), ("time", "Most Time")]
private let statsColumns: [(id: String, title: String, width: CGFloat)] = [("name", "Command", 320), ("count", "Runs", 64), ("typical", "Usually Takes", 100), ("failed", "Failed", 92), ("seconds", "Total Time", 92)]

@MainActor final class KiwiStatsWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
  var window: NSWindow?, choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  fileprivate var listing: StatsListing?
  private let canvas = StatsCanvas(), chart = StatsChart(), table = StatsTable(), scroll = NSScrollView(), folders = NSPopUpButton()
  private let period = NSSegmentedControl(), sort = NSSegmentedControl(), by = NSSegmentedControl()
  private let tiles = [StatsTile("Commands"), StatsTile("Time in Commands"), StatsTile("Usually Takes"), StatsTile("Failed")]
  private let empty = text("", 14, .medium, .secondaryLabelColor), kept = text("", 11, .regular, .secondaryLabelColor)
  private let keep = NSButton(title: "Keep on This Mac", target: nil, action: nil), clear = NSButton(title: "Clear History…", target: nil, action: nil)

  func report(_ choice: String) { choices.append(choice); glfwPostEmptyEvent() }

  private func make() {
    let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    made.title = "Command Stats"; made.isReleasedWhenClosed = false; made.tabbingMode = .disallowed; made.contentMinSize = NSSize(width: 640, height: 480); made.delegate = self
    for (control, items, name) in [(period, statsPeriods.map(\.1), "Period"), (sort, statsSorts.map(\.1), "Order"), (by, ["Commands", "Programs"], "Group by")] {
      control.segmentCount = items.count
      for (index, item) in items.enumerated() { control.setLabel(item, forSegment: index) }
      control.trackingMode = .selectOne; control.target = self; control.action = #selector(chosen); control.setAccessibilityLabel(name); control.sizeToFit()
    }
    folders.target = self; folders.action = #selector(chosen); folders.setAccessibilityLabel("Folder"); (folders.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
    for column in statsColumns {
      let made = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
      made.title = column.title; made.width = column.width; made.minWidth = column.id == "name" ? 160 : column.width
      made.resizingMask = column.id == "name" ? .autoresizingMask : []
      if column.id != "name" { made.headerCell.alignment = .right }
      table.addTableColumn(made)
    }
    table.style = .inset; table.rowHeight = 26; table.usesAlternatingRowBackgroundColors = false; table.backgroundColor = .clear; table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(typeRow); table.allowsColumnReordering = false
    table.setAccessibilityLabel("Commands")
    scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false
    empty.alignment = .center; empty.maximumNumberOfLines = 3; empty.lineBreakMode = .byWordWrapping
    for button in [keep, clear] { button.target = self; button.bezelStyle = .rounded; button.controlSize = .small; button.font = .systemFont(ofSize: 11) }
    keep.action = #selector(keepIt); clear.action = #selector(ask)
    for view in [period, folders, chart, sort, by, scroll, empty, kept, keep, clear] + tiles as [NSView] { canvas.addSubview(view) }
    made.contentView = canvas
    made.center(); made.setFrameAutosaveName("KiwiCommandStats")
    window = made
  }

  fileprivate func show(_ next: StatsListing, front: Bool) {
    if window == nil { make() }
    let same = listing.map { ($0.rows.map(\.name)) == next.rows.map(\.name) } ?? false, row = table.selectedRow
    listing = next
    period.selectedSegment = statsPeriods.firstIndex { $0.0 == next.period } ?? 1
    sort.selectedSegment = statsSorts.firstIndex { $0.0 == next.sort } ?? 0
    by.selectedSegment = next.by == "program" ? 1 : 0
    folders.removeAllItems(); folders.addItem(withTitle: "All Folders")
    if !next.folders.isEmpty { folders.menu?.addItem(.separator()) }
    for folder in next.folders {
      let item = NSMenuItem(title: folder.title, action: nil, keyEquivalent: "")
      item.representedObject = folder.path; folders.menu?.addItem(item)
      if folder.path == next.folder { folders.select(item) }
    }
    let totals = next.totals, other = next.by == "program" ? "program" : "command"
    tiles[0].set(NumberFormatter.localizedString(from: totals.count as NSNumber, number: .decimal), totals.count == 0 ? "None" : times(totals.different, "different \(other)"))
    tiles[1].set(totals.count == 0 ? "–" : length(totals.seconds), "Without editors and pagers")
    tiles[2].set(length(totals.typical), "Half take less, half more")
    tiles[3].set(share(totals.failed, totals.judged), "\(totals.failed) of \(totals.judged), without ⌃C")
    chart.bars = next.chart
    table.tableColumns[0].title = next.by == "program" ? "Program" : "Command"
    table.reloadData()
    if same, row >= 0, row < next.rows.count { table.selectRowIndexes([row], byExtendingSelection: false) }
    empty.stringValue = next.mode == "off" ? "Kiwi is not recording commands.\nTurn it on in Settings, under Palette & History." : totals.count == 0 && next.recorded > 0 ? "No Commands Here in This Time" : totals.count == 0 ? "No commands yet.\nThey appear here as they finish, if the shell reports them to Kiwi." : next.sort == "failed" ? "Nothing Failed" : "Nothing to Time"
    empty.isHidden = !next.rows.isEmpty
    let days = next.days == 0 ? "until you clear it" : times(next.days, "day")
    kept.stringValue = next.problem ?? (next.mode == "saved" ? "Kept in a private file on this Mac " + (next.days == 0 ? days : "for \(days)") + "." : next.mode == "session" ? "Forgotten when Kiwi quits." + (next.saved ? " An older file is still on this Mac." : "") : next.saved ? "An older file is still on this Mac." : "")
    kept.textColor = next.problem == nil ? .secondaryLabelColor : .systemRed; kept.toolTip = kept.stringValue
    keep.isHidden = next.mode == "saved"; clear.isEnabled = next.recorded > 0 || next.saved
    place()
    if front, let window { window.makeKeyAndOrderFront(nil); window.makeFirstResponder(table) }
  }

  func place() {
    let width = canvas.bounds.width, height = canvas.bounds.height, side: CGFloat = 20, inner = width - side * 2
    period.frame = NSRect(x: side, y: 16, width: period.fittingSize.width, height: 24)
    let most = min(280, inner - period.frame.width - 20)
    folders.frame = NSRect(x: width - side - most, y: 16, width: most, height: 25)
    let each = (inner - 30) / 4
    for (index, tile) in tiles.enumerated() { tile.frame = NSRect(x: side + CGFloat(index) * (each + 10), y: 54, width: each, height: 76) }
    chart.frame = NSRect(x: side, y: 140, width: inner, height: 122)
    sort.frame = NSRect(x: side, y: 274, width: sort.fittingSize.width, height: 24); by.frame = NSRect(x: width - side - by.fittingSize.width, y: 274, width: by.fittingSize.width, height: 24)
    scroll.frame = NSRect(x: side - 10, y: 306, width: inner + 20, height: max(60, height - 306 - 42)); table.sizeLastColumnToFit(); table.sizeToFit()
    empty.frame = NSRect(x: side, y: scroll.frame.midY - 10, width: inner, height: 54)
    clear.sizeToFit(); keep.sizeToFit()
    clear.setFrameOrigin(NSPoint(x: width - side - clear.frame.width, y: height - 32)); keep.setFrameOrigin(NSPoint(x: clear.frame.minX - keep.frame.width - 6, y: height - 32))
    kept.frame = NSRect(x: side, y: height - 29, width: (keep.isHidden ? clear : keep).frame.minX - side - 10, height: 15)
  }

  @objc func chosen() {
    let folder = folders.selectedItem?.representedObject as? String ?? ""
    report("query \(statsPeriods[max(0, period.selectedSegment)].0) \(statsSorts[max(0, sort.selectedSegment)].0) \(by.selectedSegment == 1 ? "program" : "command") \(folder)")
  }
  @objc func typeRow() { if table.selectedRow >= 0, listing?.by != "program" { report("type \(table.selectedRow + 1)") } else { NSSound.beep() } }
  @objc func keepIt() { report("keep saved") }
  @objc func ask() {
    guard let window else { return }
    let alert = NSAlert()
    alert.messageText = "Clear the command history?"
    alert.informativeText = "Command Stats and the palette's recent commands start again from nothing. Your shell's own history stays."
    alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { answer in if answer == .alertFirstButtonReturn { MainActor.assumeIsolated { kiwiStats.report("clear") } } }
  }
  func windowWillClose(_ notification: Notification) { report("closed") }

  func numberOfRows(in tableView: NSTableView) -> Int { listing?.rows.count ?? 0 }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    guard let column, let line = listing?.rows[row] else { return nil }
    let id = column.identifier, name = id.rawValue == "name"
    let cell = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? {
      let cell = NSTableCellView(), field = text("", 12)
      field.font = name ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
      field.alignment = name ? .left : .right; field.translatesAutoresizingMaskIntoConstraints = false
      cell.identifier = id; cell.addSubview(field); cell.textField = field
      NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2), field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
      return cell
    }()
    cell.textField?.stringValue = value(line, id.rawValue)
    cell.textField?.textColor = id.rawValue == "failed" && line.failed > 0 ? .systemRed : name ? .labelColor : .secondaryLabelColor
    if name {
      let date = DateFormatter(); date.dateStyle = .medium; date.timeStyle = .short
      cell.toolTip = line.name + "\nLast run " + date.string(from: Date(timeIntervalSince1970: line.last))
    }
    return cell
  }
  private func value(_ line: StatsListing.Line, _ column: String) -> String {
    switch column {
    case "name": return line.name
    case "count": return "\(line.count)"
    case "typical": return length(line.typical)
    case "failed": return line.failed == 0 ? line.judged == 0 ? "–" : "0" : "\(line.failed) (\(share(line.failed, line.judged)))"
    default: return line.typical == nil ? "–" : length(line.seconds)
    }
  }

  func describe() -> String {
    guard let listing else { return "closed" }
    return ([window?.isVisible == true ? "open" : "closed"] + tiles.map { $0.accessibilityLabel() ?? "" } + [kept.stringValue, empty.isHidden ? "" : empty.stringValue.replacingOccurrences(of: "\n", with: " ")]
      + listing.rows.map { line in statsColumns.map { value(line, $0.id) }.joined(separator: "|") }).joined(separator: "\n")
  }
  func picture(_ name: String, _ path: String) {
    guard let window else { return }
    window.appearance = NSAppearance(named: name == "dark" ? .darkAqua : .aqua)
    canvas.layoutSubtreeIfNeeded(); table.layoutSubtreeIfNeeded()
    guard let image = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { return }
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
      NSColor.windowBackgroundColor.setFill(); canvas.bounds.fill()
      NSGraphicsContext.restoreGraphicsState()
    }
    canvas.cacheDisplay(in: canvas.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
  }
  /// For the checks: a click on a control by its title, or a row by its number.
  func press(_ title: String) {
    if let index = statsPeriods.firstIndex(where: { $0.1 == title }) { period.selectedSegment = index; chosen() }
    else if let index = statsSorts.firstIndex(where: { $0.1 == title }) { sort.selectedSegment = index; chosen() }
    else if title == "Commands" || title == "Programs" { by.selectedSegment = title == "Programs" ? 1 : 0; chosen() }
    else if title == "Keep on This Mac", !keep.isHidden { keepIt() }
    else if let row = Int(title), row >= 1, row <= table.numberOfRows { table.selectRowIndexes([row - 1], byExtendingSelection: false); typeRow() }
    else if folders.itemTitles.contains(title) { folders.selectItem(withTitle: title); chosen() }
  }
}
@MainActor private let kiwiStats = KiwiStatsWindow()

/// Fill the window with this JSON, and open it in front when `front` is not 0.
@MainActor @_cdecl("kiwi_stats_show")
public func kiwi_stats_show(_ json: UnsafePointer<CChar>, _ front: Int32) -> Int32 {
  guard let listing = try? JSONDecoder().decode(StatsListing.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiStats.show(listing, front: front != 0)
  return 1
}

/// "query PERIOD SORT BY FOLDER", "type ROW", "keep saved", "clear" or "closed", or NULL.
@MainActor @_cdecl("kiwi_stats_take")
public func kiwi_stats_take() -> UnsafePointer<CChar>? {
  guard !kiwiStats.choices.isEmpty else { return nil }
  free(kiwiStats.handedOver)
  kiwiStats.handedOver = strdup(kiwiStats.choices.removeFirst())
  return UnsafePointer(kiwiStats.handedOver)
}

/// For the checks: "describe", "press TITLE", "close" or "picture light|dark PATH", which needs no window on screen.
@MainActor @_cdecl("kiwi_stats_test")
public func kiwi_stats_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 1).map(String.init), rest = parts.count > 1 ? parts[1] : ""
  var answer = ""
  switch parts.first ?? "" {
  case "press": kiwiStats.press(rest)
  case "close": kiwiStats.window?.close()
  case "picture":
    let place = rest.split(separator: " ", maxSplits: 1).map(String.init)
    if place.count == 2 { kiwiStats.picture(place[0], place[1]) }
  default: answer = kiwiStats.describe()
  }
  free(kiwiStats.handedOver)
  kiwiStats.handedOver = strdup(answer)
  return UnsafePointer(kiwiStats.handedOver)
}
