// The notes sidebar: a real text view on the right of a window, one plain text file per project or one for all.
// Kiwi (src/kiwi/app/notes.lua) says which file a window shows; what is typed is kept and saved here.
//
// Every window that shows a file shares one NSTextStorage, so they cannot disagree. Another program, or a second
// Kiwi, can still write the file: a save swaps the new file with the old one and looks at what it got back. If that
// is not what Kiwi last saw, it is kept beside the note instead of being overwritten.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct NotesStyle: Decodable { var size = 13.0, mono = true, spelling = true }
private struct NotesPlace: Decodable { var window: Int, shared: String, project: String?, title: String?, scope: String }

/// What a file holds and how it is replaced, off the main thread.
enum NoteFile {
  enum Outcome { case saved, kept(String), failed(String) }
  static let maximum = 4 * 1024 * 1024

  /// nil: there is no such file.
  static func read(_ path: String) throws -> Data? {
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    return try Data(contentsOf: URL(fileURLWithPath: path))
  }

  /// Puts `data` in the file in one step and on the disk. `expected` is what the file should have held.
  static func write(_ data: Data, to path: String, expected: Data?) -> Outcome {
    let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path, folder = (target as NSString).deletingLastPathComponent
    do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    catch { return .failed("the notes folder cannot be made") }
    let temporary = folder + "/.kiwi-note-" + UUID().uuidString
    var facts = stat()
    let exists = stat(target, &facts) == 0
    if exists && access(target, W_OK) != 0 { return .failed("the file is read-only") }
    let file = open(temporary, O_WRONLY | O_CREAT | O_EXCL, exists ? facts.st_mode & 0o777 : 0o600)
    if file < 0 { return .failed(reason(errno)) }
    var problem: Int32 = 0
    data.withUnsafeBytes { bytes in
      var sent = 0
      while sent < bytes.count {
        let count = Darwin.write(file, bytes.baseAddress! + sent, bytes.count - sent)
        if count < 0 { if errno == EINTR { continue }; problem = errno; return }
        sent += count
      }
    }
    if problem == 0 && fcntl(file, F_FULLFSYNC) != 0 && fsync(file) != 0 { problem = errno } // not every disk knows the first
    if close(file) != 0 && problem == 0 { problem = errno }
    if problem != 0 { unlink(temporary); return .failed(reason(problem)) }
    if exists { copyfile(target, temporary, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) }
    for _ in 0..<4 { // the file can come or go in between
      if renamex_np(temporary, target, UInt32(RENAME_EXCL)) == 0 { sync(folder); return .saved }
      if errno == ENOTSUP || errno == EINVAL { return replace(temporary, target, data, expected) }
      if errno != EEXIST { let code = errno; unlink(temporary); return .failed(reason(code)) }
      if renamex_np(temporary, target, UInt32(RENAME_SWAP)) == 0 {
        sync(folder)
        let before = try? Data(contentsOf: URL(fileURLWithPath: temporary)) // what was there until now
        if let before, before == expected || before == data { unlink(temporary); return .saved }
        return keep(temporary, target)
      }
      if errno == ENOTSUP || errno == EINVAL { return replace(temporary, target, data, expected) }
      if errno != ENOENT { let code = errno; unlink(temporary); return .failed(reason(code)) }
    }
    unlink(temporary)
    return .failed("another program keeps changing the file")
  }

  /// For a disk that cannot swap two files.
  private static func replace(_ temporary: String, _ target: String, _ data: Data, _ expected: Data?) -> Outcome {
    var kept: String?
    if let before = try? read(target), before != expected, before != data {
      let copy = free(target)
      do { try FileManager.default.copyItem(atPath: target, toPath: copy) } catch { unlink(temporary); return .failed("the other version cannot be kept") }
      kept = copy
    }
    if rename(temporary, target) != 0 { let code = errno; unlink(temporary); return .failed(reason(code)) }
    sync(folder(target))
    return kept.map { .kept(($0 as NSString).lastPathComponent) } ?? .saved
  }
  private static func keep(_ temporary: String, _ target: String) -> Outcome {
    let copy = free(target)
    return .kept(((renamex_np(temporary, copy, UInt32(RENAME_EXCL)) == 0 ? copy : temporary) as NSString).lastPathComponent)
  }
  private static func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
  private static func free(_ target: String) -> String {
    let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let stem = (target as NSString).deletingPathExtension + " (other version " + format.string(from: Date()), ending = (target as NSString).pathExtension
    var path = stem + ")." + ending, number = 2
    while FileManager.default.fileExists(atPath: path) { path = stem + " \(number))." + ending; number += 1 }
    return path
  }
  private static func sync(_ folder: String) { let file = open(folder, O_RDONLY); if file >= 0 { fsync(file); close(file) } }
  private static func reason(_ code: Int32) -> String { String(cString: strerror(code)).lowercased() }
}

@MainActor final class SharedNote: NSObject, NSTextStorageDelegate, NSTextViewDelegate {
  static let queue = DispatchQueue(label: "kiwi.notes")
  let path: String, storage = NSTextStorage(), undo = UndoManager()
  /// A view of no window, so that what Kiwi adds can be undone like typing.
  private(set) var hand: NSTextView!
  private var disk: Data?, timer: Timer?, firstChange: Date?, loading = false
  private(set) var dirty = false, saving = false, readOnly = false, unread = false, problem: String?

  init(_ path: String) {
    self.path = path
    super.init()
    hand = attach(NSTextView.self)
    storage.delegate = self
    reload()
    undo.removeAllActions()
  }

  func attach<View: NSTextView>(_ type: View.Type) -> View {
    let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
    layout.allowsNonContiguousLayout = true
    storage.addLayoutManager(layout); layout.addTextContainer(container)
    let view = View(frame: NSRect(x: 0, y: 0, width: 300, height: 100), textContainer: container)
    view.isRichText = false; view.importsGraphics = false; view.allowsUndo = true; view.delegate = self
    return view
  }
  var text: String { storage.string }

  func undoManager(for view: NSTextView) -> UndoManager? { undo }
  nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
    guard mask.contains(.editedCharacters) else { return }
    MainActor.assumeIsolated { if !loading { changed() } }
  }

  private func changed() {
    dirty = true
    let now = Date(), first = firstChange ?? now
    firstChange = first
    schedule(min(0.6, max(0.05, 2 - now.timeIntervalSince(first)))) // while typing goes on, at least every two seconds
    for panel in kiwiNotes.panels.allObjects where panel.note === self { panel.text.needsDisplay = true }
  }
  private func schedule(_ seconds: Double) {
    timer?.invalidate()
    let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.save() } }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  func save() {
    timer?.invalidate(); timer = nil
    guard dirty, !saving, !readOnly else { return }
    let data = Data(text.utf8), expected = disk, path = self.path
    dirty = false; firstChange = nil
    if data == expected || data.isEmpty && expected == nil { say(nil); return }
    saving = true; disk = data
    Self.queue.async {
      let outcome = NoteFile.write(data, to: path, expected: expected)
      DispatchQueue.main.async { MainActor.assumeIsolated { self.saved(outcome, expected) } }
    }
  }
  private func saved(_ outcome: NoteFile.Outcome, _ before: Data?) {
    saving = false
    switch outcome {
    case .saved: say(nil)
    case .kept(let name): say("Something else changed this note too. Its version is kept as “\(name)”.")
    case .failed(let reason):
      disk = before; dirty = true
      say("Not saved: \(reason). Kiwi keeps trying.")
      schedule(5)
      return
    }
    if dirty { schedule(0.6) }
  }
  /// When Kiwi quits: waits until all of it is on the disk.
  func finish() {
    Self.queue.sync {}
    timer?.invalidate(); timer = nil
    let data = Data(text.utf8)
    guard !readOnly, dirty || saving, !(data.isEmpty && disk == nil) else { return }
    dirty = false
    if case .failed(let reason) = NoteFile.write(data, to: path, expected: disk) { FileHandle.standardError.write(Data("Kiwi could not save \(path): \(reason)\n".utf8)) }
    disk = data
  }

  /// Takes over what another program wrote, unless something typed here is still to be saved: then the save finds out.
  func reload() {
    guard !dirty, !saving else { return }
    var found: Data?
    do { found = try NoteFile.read(path) } catch { readOnly = true; unread = true; say("This note cannot be read."); return }
    if unread { unread = false; readOnly = false; say(nil) } // it can again, perhaps with the same text
    if let found, found == disk { return }
    guard let found else { disk = nil; return } // a deleted file comes back with the next change
    readOnly = found.count > NoteFile.maximum
    if readOnly { say("This file is too long for the sidebar. Kiwi leaves it alone."); return }
    let text = String(data: found, encoding: .utf8)
    readOnly = text == nil
    say(readOnly ? "This file is not plain UTF-8 text, so it can only be read." : nil)
    loading = true
    replace(NSRange(location: 0, length: storage.length), text ?? String(decoding: found, as: UTF8.self))
    loading = false
    disk = found
  }
  func replace(_ range: NSRange, _ text: String) {
    undo.beginUndoGrouping()
    if hand.shouldChangeText(in: range, replacementString: text) {
      storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: kiwiNotes.attributes))
      hand.didChangeText()
    }
    undo.endUndoGrouping()
  }
  /// Adds lines at the end, with an empty line before them.
  func add(_ added: String) -> Bool {
    guard !readOnly, added.utf8.count + text.utf8.count <= NoteFile.maximum else { return false }
    let before = text.isEmpty ? "" : text.hasSuffix("\n\n") ? "" : text.hasSuffix("\n") ? "\n" : "\n\n"
    hand.breakUndoCoalescing()
    replace(NSRange(location: storage.length, length: 0), before + added + (added.hasSuffix("\n") ? "" : "\n"))
    save()
    for panel in kiwiNotes.panels.allObjects where panel.note === self { panel.text.scrollToEndOfDocument(nil) }
    return true
  }
  private func say(_ text: String?) {
    problem = text
    for panel in kiwiNotes.panels.allObjects where panel.note === self { panel.refresh() }
  }

  func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSTextView.complete(_:)), let panel = (view as? NotesText)?.panel else { return false }
    panel.leave()
    return true
  }
}

final class NotesText: NSTextView {
  weak var panel: NotesPanel?
  override func draw(_ dirty: NSRect) {
    super.draw(dirty)
    guard string.isEmpty, let panel else { return }
    let style = NSMutableParagraphStyle(); style.lineSpacing = 3
    let inset = textContainerInset, hint = panel.hint
    hint.draw(with: NSRect(x: inset.width + 5, y: inset.height, width: bounds.width - 2 * inset.width - 10, height: 200), options: [.usesLineFragmentOrigin],
      attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = super.menu(for: event) ?? NSMenu()
    for (index, entry) in (panel?.entries() ?? []).enumerated() { menu.insertItem(entry, at: index) }
    return menu
  }
  override func becomeFirstResponder() -> Bool { panel?.note?.reload(); return super.becomeFirstResponder() }
  override func resignFirstResponder() -> Bool { panel?.note?.save(); return super.resignFirstResponder() }
}

/// The left edge, which changes the width.
private final class NotesEdge: NSView {
  override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {
    guard let content = window?.contentView else { return }
    kiwiNotes.report("width \(Int((content.bounds.maxX - content.convert(event.locationInWindow, from: nil).x).rounded()))")
  }
}

@MainActor final class NotesPanel: NSVisualEffectView {
  private let scope = NSSegmentedControl(labels: ["", "Shared"], trackingMode: .selectOne, target: nil, action: nil)
  private let send = NSButton(), more = NSButton(), close = NSButton(), message = NSTextField(wrappingLabelWithString: ""), scroll = NSScrollView()
  private let line = NSBox(), edge = NotesEdge()
  private(set) var text = NotesText(), note: SharedNote?
  private var place: NotesPlace?, spots: [String: (NSRange, NSPoint)] = [:]
  override var isFlipped: Bool { true }

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .sidebar; blendingMode = .withinWindow; state = .followsWindowActiveState
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Notes")
    scope.segmentStyle = .rounded; scope.controlSize = .small; scope.font = .systemFont(ofSize: 11); scope.target = self; scope.action = #selector(picked)
    scope.setAccessibilityLabel("Which notes")
    for (button, symbol, label, action) in [(send, "text.insert", "Put at Prompt (⌘↩)", #selector(insert)), (more, "ellipsis.circle", "More", #selector(showMore)), (close, "xmark", "Close Notes", #selector(shut))] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
      button.isBordered = false; button.contentTintColor = .secondaryLabelColor; button.toolTip = label; button.setAccessibilityLabel(label)
      button.target = self; button.action = action
      addSubview(button)
    }
    message.font = .systemFont(ofSize: 11); message.textColor = .secondaryLabelColor; message.isSelectable = true
    scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false; scroll.borderType = .noBorder; scroll.findBarPosition = .aboveContent
    line.boxType = .separator
    for part in [scope, scroll, message, line, edge] as [NSView] { addSubview(part) }
  }
  required init?(coder: NSCoder) { nil }
  deinit { // the shared text would keep the view of a closed window
    MainActor.assumeIsolated { if let note, let layout = text.layoutManager { note.save(); note.storage.removeLayoutManager(layout) } }
  }

  override func layout() {
    super.layout()
    let width = bounds.width
    line.frame = NSRect(x: 0, y: 0, width: 1, height: bounds.height)
    edge.frame = NSRect(x: 0, y: 0, width: 5, height: bounds.height)
    for (index, button) in [close, more, send].enumerated() { button.frame = NSRect(x: width - 32 - CGFloat(index) * 26, y: 8, width: 24, height: 22) }
    scope.sizeToFit()
    scope.frame = NSRect(x: 12, y: 8, width: min(scope.frame.width, width - 12 - 92), height: 22)
    message.preferredMaxLayoutWidth = width - 28
    let high = message.isHidden ? 0 : ceil(message.sizeThatFits(NSSize(width: width - 28, height: 200)).height)
    message.frame = NSRect(x: 14, y: bounds.height - high - 10, width: width - 28, height: high)
    scroll.frame = NSRect(x: 1, y: 38, width: width - 1, height: max(0, (high > 0 ? message.frame.minY - 6 : bounds.height) - 38))
    window?.invalidateCursorRects(for: edge)
  }

  fileprivate func show(_ place: NotesPlace) {
    self.place = place
    scope.segmentCount = place.project == nil ? 1 : 2
    if let title = place.title, place.project != nil { scope.setLabel(title, forSegment: 0) }
    scope.setLabel("Shared", forSegment: scope.segmentCount - 1)
    scope.selectedSegment = shared ? scope.segmentCount - 1 : 0
    scope.setToolTip("One note for every folder", forSegment: scope.segmentCount - 1)
    for index in 0..<scope.segmentCount { scope.setWidth(0, forSegment: index) }
    if scope.segmentCount == 2 { scope.sizeToFit(); let most = bounds.width - 112 - 60; if scope.frame.width > most + 60 { scope.setWidth(max(40, most), forSegment: 0) } }
    open(kiwiNotes.note(shared ? place.shared : place.project!))
  }
  private var shared: Bool { place?.project == nil || place?.scope == "shared" }
  var hint: String { (shared ? "Notes for every project." : "Notes for \(place?.title ?? "this project").") + "\n⌘↩ puts a line or the selection at the prompt, without running it." }

  private func open(_ next: SharedNote) {
    defer { refresh() }
    if next === note { next.reload(); return }
    let focused = holdsFocus
    if let note {
      spots[note.path] = (text.selectedRange(), scroll.contentView.bounds.origin)
      note.save()
      if let layout = text.layoutManager { note.storage.removeLayoutManager(layout) }
    }
    next.reload()
    note = next
    text = next.attach(NotesText.self)
    text.panel = self
    text.drawsBackground = false; text.textContainerInset = NSSize(width: 9, height: 4)
    text.minSize = .zero; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    text.isVerticallyResizable = true; text.isHorizontallyResizable = false; text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
    text.usesFindBar = true; text.isIncrementalSearchingEnabled = true
    text.isAutomaticQuoteSubstitutionEnabled = false; text.isAutomaticDashSubstitutionEnabled = false // a command must stay as typed
    text.isAutomaticTextReplacementEnabled = false; text.isAutomaticSpellingCorrectionEnabled = false; text.isAutomaticLinkDetectionEnabled = false
    text.setAccessibilityLabel("Note")
    style()
    text.frame = NSRect(origin: .zero, size: scroll.contentSize)
    scroll.documentView = text
    if let (range, origin) = spots[next.path], NSMaxRange(range) <= next.storage.length { text.setSelectedRange(range); text.scroll(origin) }
    if focused { focus() }
  }
  func style() {
    text.typingAttributes = kiwiNotes.attributes; text.font = kiwiNotes.font; text.textColor = .labelColor
    text.isContinuousSpellCheckingEnabled = kiwiNotes.style.spelling; text.isGrammarCheckingEnabled = false
  }
  func refresh() {
    message.stringValue = note?.problem ?? ""; message.isHidden = message.stringValue.isEmpty
    text.isEditable = note?.readOnly != true
    needsLayout = true
  }
  func say(_ words: String) { message.stringValue = words; message.isHidden = false; needsLayout = true }

  func focus() { window?.makeFirstResponder(text) }
  func leave() { window?.makeFirstResponder(window?.contentView) }
  var holdsFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

  /// The selection, or the line with the cursor.
  var chosen: String {
    let all = text.string as NSString, range = text.selectedRange()
    return all.substring(with: range.length > 0 ? range : all.lineRange(for: range))
  }
  @objc func insert() { kiwiNotes.report("insert \(place?.window ?? 0)\n\(chosen)") }
  @objc private func shut() { kiwiNotes.report("close \(place?.window ?? 0)") }
  @objc private func picked() {
    guard scope.segmentCount == 2, let place else { return }
    kiwiNotes.report("scope " + (scope.selectedSegment == 1 ? "shared" : "project"))
    var next = place; next.scope = scope.selectedSegment == 1 ? "shared" : "project"
    show(next)
  }
  func entries() -> [NSMenuItem] {
    func item(_ title: String, _ name: String) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: #selector(compare(_:)), keyEquivalent: ""); item.target = self; item.representedObject = name; return item
    }
    let put = NSMenuItem(title: "Put at Prompt", action: #selector(insert), keyEquivalent: "\r"); put.keyEquivalentModifierMask = .command; put.target = self
    return [put, .separator(), item("Compare From Here", "from"), item("Compare With This", "with"), item("Compare With Clipboard", "clipboard"), .separator()]
  }
  /// The selection, or else the whole note.
  @objc private func compare(_ sender: NSMenuItem) {
    let range = text.selectedRange(), name = range.length > 0 ? "Selection in notes" : shared ? "Shared notes" : "Notes for \(place?.title ?? "project")"
    kiwiNotes.report("compare \(sender.representedObject as? String ?? "from") \(place?.window ?? 0)\n\(name)\n" + (range.length > 0 ? (text.string as NSString).substring(with: range) : text.string))
  }
  @objc private func showMore() {
    let menu = NSMenu()
    for entry in entries() { menu.addItem(entry) }
    let reveal = NSMenuItem(title: "Show in Finder", action: #selector(reveal), keyEquivalent: ""); reveal.target = self
    menu.addItem(reveal)
    menu.popUp(positioning: nil, at: NSPoint(x: more.frame.minX, y: more.frame.maxY + 4), in: self)
  }
  @objc private func reveal() {
    guard let note else { return }
    note.save(); SharedNote.queue.sync {}
    let file = URL(fileURLWithPath: note.path)
    if FileManager.default.fileExists(atPath: note.path) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    else { say("There is no file until something is written.") }
  }

  /// Keys the Kiwi menu does not have. The others come through the menu: see `edit`.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard holdsFocus, flags.contains(.command), !flags.contains(.option), !flags.contains(.control) else { return super.performKeyEquivalent(with: event) }
    switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
    case ("z", let again):
      guard let manager = (window?.firstResponder as? NSTextView)?.undoManager ?? note?.undo else { return true }
      if again { if manager.canRedo { manager.redo() } } else if manager.canUndo { manager.undo() }
    case ("x", false): NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
    case ("\r", false): insert()
    default: return super.performKeyEquivalent(with: event)
    }
    return true
  }
  func edit(_ name: String) -> Bool {
    guard holdsFocus else { return false }
    if name == "close" { shut(); return true } // not the terminal beside it
    let find: [String: NSTextFinder.Action] = ["search": .showFindInterface, "search-next": .nextMatch, "search-previous": .previousMatch]
    if let action = find[name] {
      let item = NSMenuItem(); item.tag = action.rawValue
      text.performTextFinderAction(item)
      return true
    }
    guard ["copy", "paste", "selectAll"].contains(name) else { return false }
    return NSApp.sendAction(NSSelectorFromString(name + ":"), to: window?.firstResponder, from: self)
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
    NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
    guard let window else { note?.save(); return }
    NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.addObserver(self, selector: #selector(went), name: NSWindow.didResignKeyNotification, object: window)
  }
  @objc private func cameBack() { note?.reload() }
  @objc private func went() { note?.save() }
  // The terminal below must not get these.
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func rightMouseUp(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}
}

@MainActor final class KiwiNotesModel {
  fileprivate var style = NotesStyle()
  private var notes: [String: SharedNote] = [:]
  var choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  let panels = NSHashTable<NotesPanel>.weakObjects()
  func report(_ choice: String) { choices.append(choice); glfwPostEmptyEvent() }
  func note(_ path: String) -> SharedNote { if let found = notes[path] { return found }; let made = SharedNote(path); notes[path] = made; return made }
  func finish() { for note in notes.values { note.finish() } }
  func forget() { finish(); notes = [:] }
  var font: NSFont { style.mono ? .monospacedSystemFont(ofSize: style.size, weight: .regular) : .systemFont(ofSize: style.size) }
  var attributes: [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: NSColor.labelColor] }
  func hand(_ text: String) -> UnsafePointer<CChar>? { free(handedOver); handedOver = strdup(text); return UnsafePointer(handedOver) }
}
@MainActor private let kiwiNotes = KiwiNotesModel()
private var notesKey: UInt8 = 0

@MainActor private func owner(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? { pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow } }
@MainActor private func panel(_ window: NSWindow?) -> NotesPanel? { window.flatMap { objc_getAssociatedObject($0, &notesKey) as? NotesPanel } }

/// Put the notes on the right of this window, `width` points wide; 0 takes them away.
@MainActor @_cdecl("kiwi_notes_place")
public func kiwi_notes_place(_ pointer: UnsafeMutableRawPointer?, _ width: Double) {
  guard let window = owner(pointer), let content = window.contentView else { return }
  let existing = panel(window)
  if width <= 0 {
    guard let existing, existing.superview != nil else { return }
    if existing.holdsFocus { window.makeFirstResponder(content) }
    existing.removeFromSuperview()
    return
  }
  let view = existing ?? NotesPanel(frame: .zero)
  if existing == nil { objc_setAssociatedObject(window, &notesKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC); kiwiNotes.panels.add(view) }
  view.frame = NSRect(x: content.bounds.maxX - width, y: content.bounds.minY, width: width, height: content.bounds.height)
  view.autoresizingMask = [.height, .minXMargin]
  if view.superview == nil { content.addSubview(view) }
}

/// Which notes this window shows, as JSON.
@MainActor @_cdecl("kiwi_notes_show")
public func kiwi_notes_show(_ pointer: UnsafeMutableRawPointer?, _ json: UnsafePointer<CChar>) -> Int32 {
  guard let place = try? JSONDecoder().decode(NotesPlace.self, from: Data(String(cString: json).utf8)) else { return 0 }
  panel(owner(pointer))?.show(place)
  return 1
}
@MainActor @_cdecl("kiwi_notes_style")
public func kiwi_notes_style(_ json: UnsafePointer<CChar>) -> Int32 {
  guard let style = try? JSONDecoder().decode(NotesStyle.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiNotes.style = style
  for panel in kiwiNotes.panels.allObjects { panel.style() }
  return 1
}
/// The keyboard goes to the notes for 1, back to the terminal for 0.
@MainActor @_cdecl("kiwi_notes_focus")
public func kiwi_notes_focus(_ pointer: UnsafeMutableRawPointer?, _ wanted: Int32) {
  guard let view = panel(owner(pointer)), view.superview != nil else { return }
  if wanted != 0 { view.focus() } else if view.holdsFocus { view.leave() }
}
@MainActor @_cdecl("kiwi_notes_has_focus")
public func kiwi_notes_has_focus(_ pointer: UnsafeMutableRawPointer?) -> Int32 { panel(owner(pointer))?.holdsFocus == true ? 1 : 0 }
/// Put the chosen line or selection at the prompt; 0 when this window shows no notes.
@MainActor @_cdecl("kiwi_notes_insert")
public func kiwi_notes_insert(_ pointer: UnsafeMutableRawPointer?) -> Int32 {
  guard let view = panel(owner(pointer)), view.superview != nil else { return 0 }
  view.insert()
  return 1
}
@MainActor @_cdecl("kiwi_notes_say")
public func kiwi_notes_say(_ pointer: UnsafeMutableRawPointer?, _ text: UnsafePointer<CChar>) { panel(owner(pointer))?.say(String(cString: text)) }
/// Add text at the end of a note; 0 when it cannot be changed or would get too long.
@MainActor @_cdecl("kiwi_notes_add")
public func kiwi_notes_add(_ path: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>) -> Int32 {
  let note = kiwiNotes.note(String(cString: path))
  note.reload()
  return note.add(String(cString: text)) ? 1 : 0
}
@MainActor @_cdecl("kiwi_notes_text")
public func kiwi_notes_text(_ path: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let note = kiwiNotes.note(String(cString: path))
  note.reload()
  return kiwiNotes.hand(note.text)
}
/// "insert WINDOW\nTEXT", "scope NAME", "width POINTS", "close WINDOW" or "compare HOW WINDOW\nTITLE\nTEXT", or NULL.
@MainActor @_cdecl("kiwi_notes_take")
public func kiwi_notes_take() -> UnsafePointer<CChar>? { kiwiNotes.choices.isEmpty ? nil : kiwiNotes.hand(kiwiNotes.choices.removeFirst()) }
/// When Kiwi quits.
@MainActor @_cdecl("kiwi_notes_finish")
public func kiwi_notes_finish() { kiwiNotes.finish() }

/// Menu commands such as "copy" or "search" for the notes or the compare window; 0 when neither has the keyboard.
@MainActor @_cdecl("kiwi_text_edit_action")
public func kiwi_text_edit_action(_ pointer: UnsafeMutableRawPointer?, _ name: UnsafePointer<CChar>) -> Int32 {
  let window = owner(pointer), name = String(cString: name)
  return panel(window)?.edit(name) == true || compareWindowEdit(window, name) ? 1 : 0
}

/// For checks, none of which needs a window: "text FILE", "state FILE", "type FILE\nTEXT", "undo FILE", "redo FILE", "forget" drops all notes
/// as a restart would, "spin SECONDS", "two FILE\nTEXT" types in one of two panels and says what the other shows,
/// "choose FILE START LENGTH" and what goes to the prompt, or "picture WIDTH HEIGHT light|dark PATH\nJSON".
@MainActor @_cdecl("kiwi_notes_test")
public func kiwi_notes_test(_ pointer: UnsafeMutableRawPointer?, _ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let whole = String(cString: request), cut = whole.firstIndex(of: "\n"), head = String(whole[..<(cut ?? whole.endIndex)])
  let body = cut.map { String(whole[whole.index(after: $0)...]) } ?? "", verb = head.prefix { $0 != " " }, rest = String(head.dropFirst(verb.count + 1))
  func made(_ path: String) -> NotesPanel {
    let view = NotesPanel(frame: NSRect(x: 0, y: 0, width: 320, height: 400)); kiwiNotes.panels.add(view)
    view.show(NotesPlace(window: 1, shared: path, project: nil, title: nil, scope: "shared")); return view
  }
  switch verb {
  case "text": return kiwiNotes.hand(kiwiNotes.note(rest).text)
  case "state": let note = kiwiNotes.note(rest); return kiwiNotes.hand((note.dirty ? "dirty" : note.saving ? "saving" : "saved") + (note.readOnly ? " read-only" : "") + (note.problem.map { "\n" + $0 } ?? ""))
  case "type": let note = kiwiNotes.note(rest); note.replace(NSRange(location: note.storage.length, length: 0), body)
  case "views": return kiwiNotes.hand("\(kiwiNotes.note(rest).storage.layoutManagers.count)")
  case "undo": kiwiNotes.note(rest).undo.undo()
  case "redo": kiwiNotes.note(rest).undo.redo()
  case "reload": kiwiNotes.note(rest).reload()
  case "save": kiwiNotes.note(rest).save()
  case "forget": kiwiNotes.forget()
  case "spin": RunLoop.main.run(until: Date(timeIntervalSinceNow: Double(rest) ?? 0))
  case "two":
    return autoreleasepool {
      let one = made(rest), other = made(rest)
      one.text.insertText(body, replacementRange: NSRange(location: one.text.string.utf16.count, length: 0))
      return kiwiNotes.hand(other.text.string)
    }
  case "choose":
    let parts = rest.components(separatedBy: " "), view = made(parts.dropLast(2).joined(separator: " "))
    view.text.setSelectedRange(NSRange(location: Int(parts[parts.count - 2])!, length: Int(parts.last!)!))
    return kiwiNotes.hand(view.chosen)
  case "picture":
    let parts = rest.split(separator: " ", maxSplits: 3).map(String.init), size = NSSize(width: Double(parts[0])!, height: Double(parts[1])!)
    guard let place = try? JSONDecoder().decode(NotesPlace.self, from: Data(body.utf8)) else { return nil }
    let view = NotesPanel(frame: NSRect(origin: .zero, size: size)); kiwiNotes.panels.add(view)
    return kiwiNotes.hand(drawOffscreen(view, dark: parts[2] == "dark", to: parts[3]) { view.show(place); view.refresh() } ? "drawn" : "failed")
  default: // in the window
    guard let view = panel(owner(pointer)), view.superview != nil else { return kiwiNotes.hand("closed") }
    if verb == "insert" { view.text.insertText(body, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    if verb == "key", let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: rest == "redo" ? [.command, .shift] : .command, timestamp: 0, windowNumber: view.window!.windowNumber,
      context: nil, characters: rest == "return" ? "\r" : "z", charactersIgnoringModifiers: rest == "return" ? "\r" : "z", isARepeat: false, keyCode: rest == "return" ? 36 : 6) { _ = view.performKeyEquivalent(with: event) }
    return kiwiNotes.hand("open\(view.holdsFocus ? " focused" : "") \(Int(view.frame.width))\n" + view.text.string)
  }
  return kiwiNotes.hand("")
}

/// Draws a view into a PNG file without showing a window.
@MainActor func drawOffscreen(_ view: NSView, dark: Bool, to path: String, prepare: () -> Void) -> Bool {
  let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.frame.size), styleMask: [.borderless], backing: .buffered, defer: true)
  window.isReleasedWhenClosed = false
  window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
  window.contentView = view
  prepare()
  view.layoutSubtreeIfNeeded()
  guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2), pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
  image.size = view.bounds.size
  window.appearance?.performAsCurrentDrawingAppearance {
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSColor.windowBackgroundColor.setFill(); view.bounds.fill()
    NSGraphicsContext.restoreGraphicsState()
  }
  view.cacheDisplay(in: view.bounds, to: image)
  return (try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
}
