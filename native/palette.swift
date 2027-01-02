// The command palette and every list that looks like it (sessions, profiles, projects, windows).
// Lua decides what is in it (src/kiwi/app/palette.lua). What is typed is matched here, so that
// thousands of entries answer each key at once. One is open at a time.
import AppKit

typealias KiwiPaletteCallback = @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Void

/// Letters without case and accents, one for each scalar, so a match says which scalars to mark.
struct KiwiFolded {
  var letters: [UInt32] = [], bonus: [Int16] = []
  static let limit = 512

  init(_ text: String) {
    letters.reserveCapacity(text.utf8.count)
    bonus.reserveCapacity(text.utf8.count)
    var previous = Kind.space
    for scalar in text.unicodeScalars.prefix(Self.limit) {
      let value = scalar.value, kind: Kind
      if value < 128 {
        switch value {
        case 65...90: kind = .upper; letters.append(value + 32)
        case 97...122: kind = .lower; letters.append(value)
        case 48...57: kind = .digit; letters.append(value)
        case 32, 9: kind = .space; letters.append(32)
        default: kind = .mark; letters.append(value)
        }
      } else {
        let plain = String(scalar).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.first
        letters.append(plain?.value ?? 0) // 0: an accent of its own, which nothing typed can meet
        kind = scalar.properties.isUppercase ? .upper : scalar.properties.isAlphabetic ? .lower : .mark
      }
      switch (previous, kind) { // where a word starts
      case (.space, .mark): bonus.append(7)
      case (.space, _): bonus.append(10)
      case (.mark, .upper), (.mark, .lower), (.mark, .digit): bonus.append(8)
      case (.lower, .upper), (.lower, .digit): bonus.append(7)
      default: bonus.append(kind == .mark ? 4 : 0)
      }
      previous = kind
    }
  }
  private enum Kind { case space, mark, upper, lower, digit }
}

/// Finds the letters of a query in order in a text, and how good a find it is: runs of letters
/// and starts of words count most. Nil when they are missing or too scattered to be meant.
struct KiwiFuzzy {
  private static let none = Int32.min / 4
  private var ending: [Int32] = [], skipped: [Int32] = [], above: [Int32] = [], from: [Int32] = []

  mutating func match(_ query: [UInt32], _ text: KiwiFolded, places: UnsafeMutablePointer<[Int]>? = nil) -> Int? {
    let rows = query.count, columns = text.letters.count
    guard rows > 0, rows <= columns else { return nil }
    return query.withUnsafeBufferPointer { query in text.letters.withUnsafeBufferPointer { letters in
      var at = 0, first = -1
      for column in 0..<columns where letters[column] == query[at] { // most texts end here
        if at == 0 { first = column }
        at += 1
        if at == rows { break }
      }
      guard at == rows else { return nil }
      return score(query, letters, text.bonus, first, places)
    } }
  }

  private mutating func score(_ query: UnsafeBufferPointer<UInt32>, _ letters: UnsafeBufferPointer<UInt32>, _ bonus: [Int16], _ first: Int, _ places: UnsafeMutablePointer<[Int]>?) -> Int? {
    let rows = query.count, columns = letters.count
    if ending.count < columns { ending = [Int32](repeating: 0, count: columns); above = ending }
    if places != nil { from = [Int32](repeating: -1, count: rows * columns) }
    for row in 0..<rows {
      var gap = Self.none, gapFrom = -1 // the best way here that leaves letters out
      for column in first..<columns {
        if row > 0 && column >= first + 2 {
          gap -= 1
          let fresh = above[column - 2] - 3
          if fresh > gap { gap = fresh; gapFrom = column - 2 }
        }
        guard letters[column] == query[row] else { ending[column] = Self.none; continue }
        let start = Int32(bonus[column])
        if row == 0 { ending[column] = 16 + start * 2 - Int32(min(column, 12) / 3); continue }
        let run = column > first ? above[column - 1] : Self.none
        let along = run == Self.none ? Self.none : run + 16 + max(start, 7), apart = gap <= Self.none / 2 ? Self.none : gap + 16 + start
        ending[column] = max(along, apart)
        if places != nil { from[row * columns + column] = Int32(along >= apart ? column - 1 : gapFrom) }
      }
      swap(&ending, &above)
    }
    var best = Self.none, place = -1
    for column in first..<columns where above[column] > best { best = above[column]; place = column }
    guard place >= 0, best >= Int32(rows * 13) else { return nil }
    if let places {
      for row in stride(from: rows - 1, through: 0, by: -1) { places.pointee.append(place); if row > 0 { place = Int(from[row * columns + place]) } }
    }
    return Int(best)
  }
}

private final class PaletteEntry {
  let index: Int, kind: String, title: String, detail: String, shortcut: String, icon: String, weight: Int, first: Bool
  lazy var folded = KiwiFolded(title)
  lazy var foldedDetail = KiwiFolded(detail)
  /// A line of `kiwi_palette_show`'s text: kind, title, detail, shortcut, icon, weight, and 1 when it is listed before anything is typed.
  init?(_ index: Int, _ line: Substring.UTF8View) {
    let parts = line.split(separator: 0x1f, omittingEmptySubsequences: false).map { Substring($0) }
    guard parts.count == 7, !parts[1].isEmpty else { return nil }
    self.index = index
    kind = String(parts[0]); title = String(parts[1]); detail = String(parts[2]); shortcut = String(parts[3]); icon = String(parts[4])
    weight = Int(parts[5]) ?? 0; first = parts[6] == "1"
  }
  var spoken: String { [title, detail, label].filter { !$0.isEmpty }.joined(separator: ", ") }
  var isPath: Bool { detail.hasPrefix("/") || detail.hasPrefix("~") }
  var label: String { shortcut.isEmpty ? ["command": "Recent", "tab": "Tab", "project": "Project", "setting": "Settings"][kind] ?? "" : shortcut }
}

private enum PaletteRow { case heading(String), entry(PaletteEntry) }

private let paletteSections = ["command": "Recent Commands", "tab": "Open Tabs", "action": "Actions", "project": "Projects", "setting": "Settings"]
private let paletteVerbs = ["command": "Type at Prompt", "tab": "Go to Tab", "action": "Run", "project": "Open Project", "setting": "Open Settings"]

/// What the query finds, best first. Every word must be found, in the title or as it is in the detail.
private func paletteSearch(_ entries: [PaletteEntry], _ query: String) -> [PaletteEntry] {
  let words = query.split(separator: " ").map { KiwiFolded(String($0)).letters }
  var fuzzy = KiwiFuzzy(), found: [(score: Int, entry: PaletteEntry)] = []
  let whole = KiwiFolded(query.trimmingCharacters(in: .whitespaces)).letters
  for entry in entries {
    var total = 0, all = true
    for word in words {
      if let score = fuzzy.match(word, entry.folded) { total += score }
      else if word.count > 1, let at = find(word, entry.foldedDetail.letters) { total += word.count * (entry.foldedDetail.bonus[at] > 0 ? 10 : 6) }
      else { all = false; break }
    }
    guard all else { continue }
    if entry.folded.letters.starts(with: whole) { total += entry.folded.letters.count == whole.count ? 60 : 20 }
    found.append((total * 4 + entry.weight - min(entry.folded.letters.count, 120) / 4, entry))
  }
  found.sort { $0.score != $1.score ? $0.score > $1.score : $0.entry.index < $1.entry.index }
  return found.prefix(200).map(\.entry)
}
private func find(_ word: [UInt32], _ text: [UInt32]) -> Int? {
  guard word.count <= text.count else { return nil }
  outer: for start in 0...(text.count - word.count) where text[start] == word[0] {
    for index in 1..<word.count where text[start + index] != word[index] { continue outer }
    return start
  }
  return nil
}

private final class PaletteRowView: NSTableRowView {
  override var isEmphasized: Bool { get { true } set {} } // the keyboard stays in the search field
  override func drawSelection(in dirtyRect: NSRect) {
    NSColor.selectedContentBackgroundColor.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 0), xRadius: 7, yRadius: 7).fill()
  }
}

private final class PaletteHeading: NSTableCellView {
  let label = NSTextField(labelWithString: "")
  override init(frame: NSRect) {
    super.init(frame: frame)
    label.font = .systemFont(ofSize: 11, weight: .semibold); label.textColor = .secondaryLabelColor
    addSubview(label)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override func layout() { super.layout(); label.frame = NSRect(x: 20, y: 3, width: bounds.width - 40, height: 15) }
}

private final class PaletteCell: NSTableCellView {
  let icon = NSImageView(), title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: ""), key = NSTextField(labelWithString: "")
  var entry: PaletteEntry?, places: [Int] = []
  override init(frame: NSRect) {
    super.init(frame: frame)
    for field in [title, detail, key] { field.lineBreakMode = .byTruncatingTail; field.cell?.truncatesLastVisibleLine = true; addSubview(field) }
    detail.font = .systemFont(ofSize: 12)
    key.alignment = .right
    icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
    addSubview(icon)
    kiwiDecoration(icon, title, detail, key) // the cell says all of it at once
    setAccessibilityElement(true); setAccessibilityRole(.staticText)
  }
  required init?(coder: NSCoder) { fatalError("not used") }
  override var backgroundStyle: NSView.BackgroundStyle { didSet { paint() } }

  func show(_ entry: PaletteEntry, words: [[UInt32]]) {
    self.entry = entry
    places = []
    var fuzzy = KiwiFuzzy()
    for word in words { _ = fuzzy.match(word, entry.folded, places: &places) }
    icon.image = NSImage(systemSymbolName: entry.icon, accessibilityDescription: nil)
    detail.stringValue = entry.detail; detail.lineBreakMode = entry.isPath ? .byTruncatingMiddle : .byTruncatingTail
    key.stringValue = words.isEmpty ? entry.shortcut : entry.label; // the headings say the kind
    key.font = .systemFont(ofSize: entry.shortcut.isEmpty ? 11 : 13)
    setAccessibilityLabel(entry.spoken)
    paint(); needsLayout = true
  }
  private func paint() {
    guard let entry else { return }
    let on = backgroundStyle == .emphasized, size: CGFloat = 13
    func font(_ weight: NSFont.Weight) -> NSFont { entry.kind == "command" ? .monospacedSystemFont(ofSize: 12, weight: weight) : .systemFont(ofSize: size, weight: weight) }
    let plain: NSColor = on ? .alternateSelectedControlTextColor.withAlphaComponent(places.isEmpty ? 1 : 0.82) : .labelColor
    let text = NSMutableAttributedString(string: entry.title, attributes: [.font: font(.regular), .foregroundColor: plain])
    if !places.isEmpty {
      let marked = Set(places)
      var at = 0
      for (index, scalar) in entry.title.unicodeScalars.enumerated() {
        let length = scalar.value > 0xffff ? 2 : 1
        if marked.contains(index) { text.addAttributes([.font: font(.bold), .foregroundColor: on ? NSColor.alternateSelectedControlTextColor : .controlAccentColor], range: NSRange(location: at, length: length)) }
        at += length
      }
    }
    let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
    text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
    title.attributedStringValue = text
    let quiet: NSColor = on ? .alternateSelectedControlTextColor.withAlphaComponent(0.75) : .secondaryLabelColor
    detail.textColor = quiet; key.textColor = quiet; icon.contentTintColor = on ? .alternateSelectedControlTextColor : .secondaryLabelColor
  }
  override func layout() {
    super.layout()
    let height = bounds.height, right = bounds.width - 20, keyWidth = key.stringValue.isEmpty ? 0 : ceil(key.intrinsicContentSize.width) + 6
    func line(_ field: NSTextField, _ x: CGFloat, _ width: CGFloat) { let tall = ceil(field.intrinsicContentSize.height); field.frame = NSRect(x: x, y: round((height - tall) / 2), width: max(0, width), height: tall) }
    icon.frame = NSRect(x: 18, y: (height - 20) / 2, width: 22, height: 20)
    line(key, right - keyWidth, keyWidth)
    let from: CGFloat = 48, room = right - keyWidth - (keyWidth > 0 ? 14 : 0) - from
    let wanted = ceil(title.attributedStringValue.size().width) + 6, name = min(wanted, detail.stringValue.isEmpty ? room : max(room * 0.6, room - detail.intrinsicContentSize.width - 10))
    line(title, from, name)
    line(detail, from + name + 8, room - name - 8)
    detail.isHidden = room - name - 8 < 40
  }
}

@MainActor final class KiwiPalette: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
  static let size = NSSize(width: 660, height: 424)
  private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
  let panel: NSPanel, search = NSTextField(), table = NSTableView(), empty = NSTextField(labelWithString: "Nothing Found"), hint = NSTextField(labelWithString: ""), glass = NSTextField(labelWithString: "")
  fileprivate var entries: [PaletteEntry] = [], rows: [PaletteRow] = [], words: [[UInt32]] = []
  weak var parent: NSWindow?
  var callback: KiwiPaletteCallback?, userdata: UnsafeMutableRawPointer?, handedOver: UnsafeMutablePointer<CChar>?

  override init() {
    panel = Panel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
    super.init()
    panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true; panel.isMovable = false
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { panel.standardWindowButton(button)?.isHidden = true }
    panel.hidesOnDeactivate = true; panel.isReleasedWhenClosed = false; panel.delegate = self; panel.animationBehavior = .none
    let content = NSVisualEffectView(frame: NSRect(origin: .zero, size: Self.size))
    content.material = .menu; content.blendingMode = .behindWindow; content.state = .active
    panel.contentView = content
    let lens = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage())
    kiwiDecoration(lens, hint) // what Return does is the field's help
    lens.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular); lens.contentTintColor = .secondaryLabelColor
    search.isBordered = false; search.drawsBackground = false; search.focusRingType = .none; search.font = .systemFont(ofSize: 20); search.delegate = self
    search.cell?.isScrollable = true; search.cell?.wraps = false
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column); table.headerView = nil; table.style = .plain; table.backgroundColor = .clear
    table.intercellSpacing = .zero; table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle; table.dataSource = self; table.delegate = self
    table.target = self; table.action = #selector(clicked); table.refusesFirstResponder = true; table.setAccessibilityLabel("Results")
    let scroll = NSScrollView()
    scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
    scroll.automaticallyAdjustsContentInsets = false; scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 6, right: 0)
    empty.font = .systemFont(ofSize: 15, weight: .medium); empty.textColor = .secondaryLabelColor; empty.alignment = .center
    hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor; hint.alignment = .right; glass.font = hint.font; glass.textColor = .secondaryLabelColor
    let lines = [NSBox(), NSBox()]
    for line in lines { line.boxType = .separator }
    let width = Self.size.width, height = Self.size.height
    lens.frame = NSRect(x: 16, y: height - 40, width: 26, height: 26); search.frame = NSRect(x: 48, y: height - 41, width: width - 68, height: 27)
    lines[0].frame = NSRect(x: 0, y: height - 53, width: width, height: 1); lines[1].frame = NSRect(x: 0, y: 28, width: width, height: 1)
    scroll.frame = NSRect(x: 0, y: 29, width: width, height: height - 82); empty.frame = NSRect(x: 20, y: height / 2 - 20, width: width - 40, height: 22)
    hint.frame = NSRect(x: width / 2, y: 7, width: width / 2 - 20, height: 15); glass.frame = NSRect(x: 20, y: 7, width: width / 2 - 20, height: 15)
    for view in [lens, search, scroll, empty, hint, glass] + lines as [NSView] { view.autoresizingMask = view === scroll ? [.width, .height] : view === hint ? [.minXMargin] : view === lens || view === glass ? [] : [.width]; content.addSubview(view) }
    for view in [lens, search, lines[0]] as [NSView] { view.autoresizingMask.insert(.minYMargin) }
  }

  /// The first line holds the heading and the text in the empty field; then a line for each entry.
  func fill(_ text: String) -> Bool {
    let lines = text.utf8.split(separator: 0x1e), head = lines.first?.split(separator: 0x1f, omittingEmptySubsequences: false).map { Substring($0) } ?? []
    guard head.count == 2, lines.count > 1 else { return false }
    let made = lines.dropFirst().enumerated().compactMap { PaletteEntry($0.offset + 1, $0.element) }
    guard made.count == lines.count - 1 else { return false }
    entries = made
    panel.title = String(head[0]); search.placeholderString = String(head[1]); search.stringValue = ""
    search.setAccessibilityLabel(String(head[1]))
    refresh()
    return true
  }

  func show(over window: NSWindow) {
    parent = window
    panel.appearance = window.effectiveAppearance // the window's theme can differ from the system's
    let frame = window.frame, width = min(Self.size.width, max(360, frame.width - 40)), height = min(Self.size.height, max(240, frame.height - 80))
    let top = frame.maxY - min(frame.height * 0.18, 140) // the upper third, as Spotlight
    panel.setFrame(NSRect(x: round(frame.midX - width / 2), y: round(max(frame.minY + 20, top - height)), width: width, height: height), display: false)
    window.addChildWindow(panel, ordered: .above)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(search)
  }
  func close() {
    let held = panel.isKeyWindow // not after a click in another window, which keeps the keyboard
    parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    if held { parent?.makeKey() } // macOS does not always choose the window below
    entries = []; rows = []
    table.reloadData() // or a late layout asks for rows that are gone
  }
  func windowDidResignKey(_ notification: Notification) { if panel.isVisible { close() } } // it goes away when the user clicks elsewhere

  func refresh() {
    let query = search.stringValue
    words = query.split(separator: " ").map { KiwiFolded(String($0)).letters }
    rows = []
    if words.isEmpty {
      var kind = ""
      let kinds = Set(entries.map(\.kind))
      for entry in entries where entry.first {
        if entry.kind != kind, kinds.count > 1, let title = paletteSections[entry.kind] { rows.append(.heading(title)) }
        kind = entry.kind
        rows.append(.entry(entry))
      }
    } else { rows = paletteSearch(entries, query).map { .entry($0) } }
    table.reloadData()
    empty.isHidden = !rows.isEmpty
    if rows.isEmpty, panel.isVisible { kiwiSaySoon("palette", "Nothing found") }
    glass.stringValue = words.isEmpty ? "" : rows.count == 200 ? "First 200 results" : rows.count == 1 ? "1 result" : "\(rows.count) results"
    if let first = rows.firstIndex(where: { if case .entry = $0 { return true }; return false }) { select(first) } else { hint.stringValue = "" }
    glass.isHidden = glass.stringValue.isEmpty
    if !rows.isEmpty { table.scrollRowToVisible(0) }
  }
  fileprivate var chosen: PaletteEntry? { if rows.indices.contains(table.selectedRow), case .entry(let entry) = rows[table.selectedRow] { return entry }; return nil }
  func select(_ row: Int) {
    table.selectRowIndexes([row], byExtendingSelection: false)
    table.scrollRowToVisible(row == 1 ? 0 : row) // with its heading
  }
  private func move(_ step: Int) {
    guard !rows.isEmpty else { return }
    var row = table.selectedRow, last = row
    for _ in 0..<abs(step) {
      row += step.signum()
      while rows.indices.contains(row), case .heading = rows[row] { row += step.signum() }
      if !rows.indices.contains(row) { break }
      last = row
    }
    moving = true; select(last); moving = false
  }
  private var moving = false // with the arrows, not by typing
  func invoke() {
    guard let entry = chosen else { NSSound.beep(); return }
    let index = UInt32(entry.index)
    close()
    callback?(userdata, index)
  }

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { if case .heading = rows[row] { return 24 }; return 32 }
  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { if case .entry = rows[row] { return true }; return false }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PaletteRowView() }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    switch rows[row] {
    case .heading(let title):
      let id = NSUserInterfaceItemIdentifier("heading"), view = tableView.makeView(withIdentifier: id, owner: nil) as? PaletteHeading ?? PaletteHeading(frame: .zero)
      view.identifier = id; view.label.stringValue = title
      return view
    case .entry(let entry):
      let id = NSUserInterfaceItemIdentifier("entry"), view = tableView.makeView(withIdentifier: id, owner: nil) as? PaletteCell ?? PaletteCell(frame: .zero)
      view.identifier = id; view.show(entry, words: words)
      return view
    }
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    guard let entry = chosen else { return }
    let verb = paletteVerbs[entry.kind] ?? "Choose"
    hint.stringValue = "↩  " + verb
    search.setAccessibilityHelp("Arrow keys choose a result, Return: \(verb)")
    guard panel.isVisible else { return } // the keyboard is in the field, so nobody else would say it
    if moving { kiwiSay(entry.spoken, urgent: true) } else { kiwiSaySoon("palette", words.isEmpty ? entry.spoken : "\(entry.spoken), \(glass.stringValue)", after: 0.5) }
  }
  @objc func clicked() { if table.clickedRow >= 0, table.clickedRow == table.selectedRow { invoke() } }
  func controlTextDidChange(_ notification: Notification) { refresh() }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if textView.hasMarkedText() { return false }
    switch selector {
    case #selector(NSResponder.moveDown(_:)): move(1)
    case #selector(NSResponder.moveUp(_:)): move(-1)
    case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): move(9)
    case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): move(-9)
    case #selector(NSResponder.moveToEndOfDocument(_:)): move(rows.count)
    case #selector(NSResponder.moveToBeginningOfDocument(_:)): move(-rows.count)
    case #selector(NSResponder.insertNewline(_:)): invoke()
    case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
    case #selector(NSResponder.cancelOperation(_:)): close()
    default: return false
    }
    return true
  }

  func describe() -> String {
    ([panel.isVisible ? "open" : "closed"] + rows.map { row in
      switch row { case .heading(let title): return "# " + title; case .entry(let entry): return [entry.kind, entry.title, entry.detail, entry.label].joined(separator: "|") }
    }).joined(separator: "\n")
  }
  func picture(_ name: String, _ path: String) {
    guard let content = panel.contentView else { return }
    _ = drawOffscreen(content, look: name, to: path) { content.layoutSubtreeIfNeeded(); table.layoutSubtreeIfNeeded() }
  }
}
@MainActor private let kiwiPalette = KiwiPalette()

/// Open the palette over a window, or only fill it when there is none, for the checks. `text`: see `fill`.
/// `callback` gets the number of the entry that was chosen, from 1, after the palette has closed.
@MainActor @_cdecl("kiwi_palette_show")
public func kiwi_palette_show(_ window: UnsafeMutableRawPointer?, _ text: UnsafePointer<CChar>, _ callback: (@convention(c) (UnsafeMutableRawPointer?, UInt32) -> Void)?, _ userdata: UnsafeMutableRawPointer?) -> Int32 {
  let it = kiwiPalette
  if it.panel.isVisible { it.close() }
  guard it.fill(String(cString: text)) else { return 0 }
  it.callback = callback; it.userdata = userdata
  if let window { it.show(over: Unmanaged<NSWindow>.fromOpaque(window).takeUnretainedValue()) }
  return 1
}

/// Close it if it belongs to this window, which is going away.
@MainActor @_cdecl("kiwi_palette_remove")
public func kiwi_palette_remove(_ window: UnsafeMutableRawPointer) {
  guard kiwiPalette.parent === Unmanaged<NSWindow>.fromOpaque(window).takeUnretainedValue() else { return }
  kiwiPalette.close(); kiwiPalette.callback = nil; kiwiPalette.parent = nil
}

/// For the checks: "describe", "type QUERY", "invoke" (the first action), "probe TITLE", "choose TITLE" or "picture light|dark PATH". NULL when it cannot.
@MainActor @_cdecl("kiwi_palette_test")
public func kiwi_palette_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init), rest = parts.count > 1 ? parts[1] : "", it = kiwiPalette
  var answer = ""
  func row(_ wanted: (PaletteEntry) -> Bool) -> Int? { it.rows.firstIndex { if case .entry(let entry) = $0 { return wanted(entry) }; return false } }
  switch parts[0] {
  case "type": it.search.stringValue = rest; it.refresh(); answer = it.describe()
  case "invoke":
    guard it.panel.isVisible, let found = row({ $0.kind == "action" }) ?? row({ _ in true }) else { return nil }
    it.select(found); it.invoke()
  case "probe", "choose":
    guard it.panel.isVisible, !rest.isEmpty else { return nil }
    it.search.stringValue = rest; it.refresh()
    guard let found = row({ $0.title == rest }) else { return nil }
    it.select(found)
    if parts[0] == "choose" { it.invoke() }
  case "picture":
    let place = rest.split(separator: " ", maxSplits: 1).map(String.init)
    guard place.count == 2 else { return nil }
    it.picture(place[0], place[1])
  default: answer = it.describe()
  }
  free(it.handedOver)
  it.handedOver = strdup(answer)
  return UnsafePointer(it.handedOver)
}
