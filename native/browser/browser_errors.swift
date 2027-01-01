// The errors of the page, in a drawer below it, and where they can go: the prompt, the notes or an agent's pane.
//
// A page can write anything into its errors, also words meant for an agent or a shell. So the drawer shows exactly what
// would be handed over, as src/kiwi/app/page_errors.lua cleaned and marked it, and nothing it hands over ever runs.
import AppKit

struct BrowserError { var kind: String, text: String, file: String, line: Int }
struct BrowserHandover: Decodable { struct Agent: Decodable { var id: Int, title: String }; var text: String, agents: [Agent] }

/// Without characters that a reader cannot see or that turn the text around.
private func visible(_ text: String) -> String {
  String(String.UnicodeScalarView(text.unicodeScalars.filter { ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }))
}

private final class ErrorRow: NSTableCellView {
  let icon = NSImageView(), words = NSTextField(labelWithString: ""), place = NSTextField(labelWithString: "")
  override var isFlipped: Bool { true }
  init() {
    super.init(frame: .zero)
    words.font = .systemFont(ofSize: 11.5); words.lineBreakMode = .byTruncatingTail; words.maximumNumberOfLines = 1
    place.font = .monospacedSystemFont(ofSize: 10, weight: .regular); place.textColor = .secondaryLabelColor; place.lineBreakMode = .byTruncatingHead
    for part in [icon, words, place] as [NSView] { addSubview(part) }
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    icon.frame = NSRect(x: 4, y: 5, width: 14, height: 14)
    words.frame = NSRect(x: 24, y: 3, width: bounds.width - 30, height: 16); place.frame = NSRect(x: 24, y: 19, width: bounds.width - 30, height: 13)
  }
}

@MainActor final class BrowserErrors: NSView, NSTableViewDataSource, NSTableViewDelegate {
  private weak var panel: BrowserPanel?
  private let heading = NSTextField(labelWithString: ""), note = NSTextField(labelWithString: "Written by the page. Nothing runs until you press Return."), close = NSButton(), line = NSBox()
  let table = NSTableView(), words = NSTextView()
  private let list = NSScrollView(), box = NSScrollView(), prompt = NSButton(), notes = NSButton(), copy = NSButton(), agent = NSPopUpButton(frame: .zero, pullsDown: true)
  private var shown: [BrowserError] = [], waiting = false
  private(set) var handover: BrowserHandover?
  override var isFlipped: Bool { true }

  init(_ panel: BrowserPanel) {
    self.panel = panel
    super.init(frame: .zero)
    heading.font = .systemFont(ofSize: 12, weight: .semibold); note.font = .systemFont(ofSize: 10.5); note.textColor = .secondaryLabelColor; note.lineBreakMode = .byTruncatingTail
    close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Errors")?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium)); close.isBordered = false; close.contentTintColor = .secondaryLabelColor
    close.toolTip = "Close Errors"; close.setAccessibilityLabel("Close Errors"); close.target = self; close.action = #selector(finish)
    line.boxType = .separator
    let column = NSTableColumn(identifier: .init("error")); column.resizingMask = .autoresizingMask
    table.addTableColumn(column); table.headerView = nil; table.rowHeight = 35; table.allowsMultipleSelection = true; table.allowsEmptySelection = true; table.style = .plain; table.backgroundColor = .clear
    table.dataSource = self; table.delegate = self; table.setAccessibilityLabel("Errors of the page")
    list.documentView = table; list.hasVerticalScroller = true; list.drawsBackground = false
    words.isEditable = false; words.isRichText = false; words.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular); words.textContainerInset = NSSize(width: 5, height: 5); words.drawsBackground = false
    words.isVerticallyResizable = true; words.autoresizingMask = [.width]; words.textContainer?.widthTracksTextView = true; words.setAccessibilityLabel("What is handed over")
    words.isAutomaticLinkDetectionEnabled = false; words.isAutomaticDataDetectionEnabled = false
    box.documentView = words; box.hasVerticalScroller = true; box.borderType = .lineBorder; box.backgroundColor = .textBackgroundColor
    for (button, title, tip, action) in [(prompt, "At the Prompt", "Put it in quotes at the prompt, without running it", #selector(toPrompt)), (notes, "Add to Notes", "Add it to the notes", #selector(toNotes)), (copy, "Copy", "Copy it", #selector(toClipboard))] {
      button.title = title; button.toolTip = tip; button.bezelStyle = .push; button.controlSize = .small; button.font = .systemFont(ofSize: 11); button.target = self; button.action = action
    }
    copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")?.withSymbolConfiguration(.init(pointSize: 10, weight: .medium)); copy.imagePosition = .imageOnly
    agent.controlSize = .small; agent.font = .systemFont(ofSize: 11); agent.target = self; agent.action = #selector(toAgent); agent.toolTip = "Put it in the input of a coding agent, without sending it"
    for part in [line, heading, note, close, list, box, prompt, notes, agent, copy] as [NSView] { addSubview(part) }
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Errors")
    offer(false)
    refresh()
  }
  required init?(coder: NSCoder) { nil }

  override func draw(_ dirty: NSRect) { NSColor.windowBackgroundColor.setFill(); bounds.fill() }
  override func layout() {
    super.layout()
    let width = bounds.width, height = bounds.height, text = min(86, max(48, height * 0.3))
    line.frame = NSRect(x: 0, y: 0, width: width, height: 1)
    heading.sizeToFit(); heading.frame = NSRect(x: 12, y: 8, width: min(heading.frame.width + 4, width - 50), height: 16)
    close.frame = NSRect(x: width - 32, y: 6, width: 24, height: 20)
    list.frame = NSRect(x: 8, y: 28, width: width - 16, height: max(0, height - 28 - text - 60)); table.sizeLastColumnToFit()
    box.frame = NSRect(x: 12, y: list.frame.maxY + 6, width: width - 24, height: text)
    note.frame = NSRect(x: 12, y: box.frame.maxY + 4, width: width - 24, height: 14)
    var x: CGFloat = 10
    for button in [prompt, notes, agent, copy] as [NSButton] where !button.isHidden { button.sizeToFit(); button.setFrameOrigin(NSPoint(x: x, y: note.frame.maxY + 4)); x = button.frame.maxX + 4 }
  }

  override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); name() }
  /// Short names in the sidebar at its narrowest. Not in layout(), which a new title would start again.
  private func name() {
    let narrow = bounds.width < 360
    guard prompt.title != (narrow ? "Prompt" : "At the Prompt") || agent.numberOfItems > 0 && agent.itemTitle(at: 0) != (narrow ? "Agent" : "Give to Agent") else { return }
    prompt.title = narrow ? "Prompt" : "At the Prompt"; notes.title = narrow ? "Notes" : "Add to Notes"
    if agent.numberOfItems > 0 { agent.item(at: 0)?.title = narrow ? "Agent" : "Give to Agent" }
    needsLayout = true
  }
  /// A page can write many in a moment.
  func changed() {
    guard !waiting else { return }
    waiting = true
    let timer = Timer(timeInterval: 0.2, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.waiting = false; self?.refresh() } }
    RunLoop.main.add(timer, forMode: .common)
  }
  private func refresh() {
    guard let panel else { return }
    let chosen = table.selectedRowIndexes
    let same = panel.errors.count >= shown.count && !zip(shown, panel.errors).contains { $0.text != $1.text }
    shown = panel.errors
    let warnings = shown.count { $0.kind == "warn" }
    heading.stringValue = [(panel.errorCount, "error"), (warnings, "warning")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: ", ")
    if heading.stringValue.isEmpty { heading.stringValue = "No errors" }
    table.reloadData()
    if same { table.selectRowIndexes(chosen, byExtendingSelection: false) }
    needsLayout = true
    ask()
  }
  /// Kiwi makes the text that is handed over: of the chosen ones, or of all.
  private func ask() {
    guard let panel else { return }
    let rows = table.selectedRowIndexes, chosen = rows.isEmpty ? shown : rows.filter { $0 < shown.count }.map { shown[$0] }
    browser.report("errors \(panel.target?.window ?? 0)\n" + json(["total": rows.isEmpty ? shown.count : chosen.count, "errors": chosen.suffix(20).map { ["kind": $0.kind, "text": $0.text, "file": $0.file, "line": $0.line] }] as [String: Any]))
  }
  func offer(_ next: BrowserHandover) {
    handover = next
    words.string = next.text
    agent.removeAllItems(); agent.addItem(withTitle: "Give to Agent")
    for entry in next.agents { agent.addItem(withTitle: entry.title); agent.lastItem?.tag = entry.id }
    name()
    offer(!next.text.isEmpty)
    needsLayout = true
  }
  private func offer(_ ready: Bool) { for button in [prompt, notes, copy, agent] as [NSButton] { button.isEnabled = ready }; agent.isHidden = handover?.agents.isEmpty != false }
  private func give(_ place: String) { browser.report("give \(panel?.target?.window ?? 0) \(place)") }
  @objc private func toPrompt() { give("prompt") }
  @objc private func toNotes() { give("notes") }
  @objc private func toAgent() { if let item = agent.selectedItem, item.tag > 0 { give("agent \(item.tag)") } }
  @objc private func toClipboard() { if let handover { browser.pasteboard.clearContents(); browser.pasteboard.setString(handover.text, forType: .string) } }
  @objc func finish() { panel?.toggleErrors(false) }
  override func cancelOperation(_ sender: Any?) { finish() }

  func numberOfRows(in table: NSTableView) -> Int { shown.count }
  func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let view = table.makeView(withIdentifier: .init("row"), owner: nil) as? ErrorRow ?? { let made = ErrorRow(); made.identifier = .init("row"); return made }()
    let entry = shown[row], bad = entry.kind == "error"
    view.icon.image = NSImage(systemSymbolName: bad ? "xmark.octagon.fill" : "exclamationmark.triangle.fill", accessibilityDescription: bad ? "Error" : "Warning"); view.icon.contentTintColor = bad ? .systemRed : .systemOrange
    view.words.stringValue = entry.text.split(separator: "\n").first.map { visible(String($0.prefix(300))) } ?? ""; view.words.toolTip = entry.text.prefix(2000).split(separator: "\n").map { visible(String($0)) }.joined(separator: "\n")
    view.place.stringValue = visible(entry.file.isEmpty ? "no file given" : (URL(string: entry.file)?.path).map { $0.count > 1 ? $0 : entry.file }.map { entry.line > 0 ? "\($0):\(entry.line)" : $0 } ?? entry.file)
    return view
  }
  func tableViewSelectionDidChange(_ note: Notification) { ask() }
}

extension BrowserPanel {
  func toggleErrors(_ wanted: Bool? = nil) {
    if wanted ?? (drawer == nil) {
      guard drawer == nil, target != nil else { return }
      let made = BrowserErrors(self); drawer = made; addSubview(made, positioned: .above, relativeTo: notice)
    } else {
      guard let old = drawer else { return }
      let key = (window?.firstResponder as? NSView)?.isDescendant(of: old) == true
      drawer = nil; old.removeFromSuperview()
      if key { focus() }
    }
    needsLayout = true
  }
}
/// The text for the chosen errors, and the agents that could take it.
@MainActor @_cdecl("kiwi_browser_handover")
public func kiwi_browser_handover(_ pointer: UnsafeMutableRawPointer?, _ text: UnsafePointer<CChar>) { autoreleasepool {
  guard let window = pointer.flatMap({ Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }), let next = try? JSONDecoder().decode(BrowserHandover.self, from: Data(String(cString: text).utf8)) else { return }
  panel(window)?.drawer?.offer(next)
} }
