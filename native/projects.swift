// The sheets of project spaces, folder bookmarks, and the message between two copies of Kiwi.
// Lua decides everything (src/kiwi/app/projects.lua). A sheet's answer waits here until Lua takes
// it after an event wait, so no AppKit call ever reaches Lua.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

struct KiwiProjectRequest: Decodable {
  struct Pane: Decodable { var id: Int, directory: String, running: String?, command: String?, profile: String? }
  var kind: String
  var title: String?, text: String?, buttons: [String]? // ask
  var prompt: String?, message: String? // choose
  var folder: String?, home: String?, tabs: [[Pane]]?, saved: [String]?, update: Bool?, save_on_close: Bool? // save
}
private struct Answer: Encodable {
  struct Command: Encodable { var id: Int, command: String }
  var kind = "answer", button: Int?, folder: String?, commands: [Command]?, save_on_close: Bool?
}

@MainActor private final class ProjectState {
  var answers: [String] = [], handedOver: UnsafeMutablePointer<CChar>?
  var sheet: NSWindow?, controller: KiwiProjectSheet?
  var listening = false

  func post(_ answer: Answer) {
    if let data = try? JSONEncoder().encode(answer) { answers.append(String(decoding: data, as: UTF8.self)) }
    glfwPostEmptyEvent()
  }
  func handOver(_ text: String?) -> UnsafePointer<CChar>? {
    guard let text else { return nil }
    free(handedOver)
    handedOver = strdup(text)
    return UnsafePointer(handedOver)
  }
}
@MainActor private let projects = ProjectState()

private func shortPath(_ path: String, _ home: String?) -> String {
  guard let home, home.count > 1 else { return path }
  return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

/// "Save Project": the folder, each pane with the command the user wants it to start with, and
/// whether closing the window saves it again.
@MainActor final class KiwiProjectSheet: NSObject {
  let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
  private let request: KiwiProjectRequest
  private(set) var folder: String
  private let name = NSTextField(labelWithString: ""), place = NSTextField(labelWithString: "")
  private let note = NSTextField(wrappingLabelWithString: "")
  private let again = NSButton(checkboxWithTitle: "Save again when the window closes", target: nil, action: nil)
  private(set) var fields: [(id: Int, field: NSTextField)] = []
  private var suggestions: [(button: NSButton, field: NSTextField, command: String)] = []
  private let finished: (KiwiProjectSheet, Bool) -> Void

  init(_ request: KiwiProjectRequest, finished: @escaping (KiwiProjectSheet, Bool) -> Void) {
    self.request = request
    self.finished = finished
    folder = request.folder ?? "/"
    super.init()
    build()
    showFolder()
  }

  private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImageView {
    let view = NSImageView()
    view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .regular))
    view.contentTintColor = color
    view.setContentHuggingPriority(.required, for: .horizontal)
    kiwiDecoration(view)
    return view
  }

  private func build() {
    let width: CGFloat = 460
    let title = NSTextField(labelWithString: request.update == true ? "Update Project" : "Save Project")
    title.font = .systemFont(ofSize: 15, weight: .semibold)
    let purpose = NSTextField(wrappingLabelWithString: "Opening this folder as a project brings back these tabs, splits and directories with fresh shells.")
    purpose.textColor = .secondaryLabelColor
    purpose.font = .systemFont(ofSize: 12)

    name.font = .systemFont(ofSize: 13, weight: .medium)
    place.font = .systemFont(ofSize: 11)
    place.textColor = .secondaryLabelColor
    for label in [name, place] { label.lineBreakMode = .byTruncatingMiddle; label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
    let names = NSStackView(views: [name, place])
    names.orientation = .vertical
    names.alignment = .leading
    names.spacing = 1
    let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseFolder))
    choose.setContentHuggingPriority(.required, for: .horizontal)
    let folderRow = NSStackView(views: [symbol("folder.fill", 24, .controlAccentColor), names, choose])
    folderRow.spacing = 10
    folderRow.distribution = .fill
    names.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let rows = NSStackView()
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 6
    let inner = width - 28
    let tabs = request.tabs ?? []
    for (index, tab) in tabs.enumerated() {
      let heading = NSTextField(labelWithString: tabs.count == 1 ? "Panes" : "Tab \(index + 1)")
      heading.font = .systemFont(ofSize: 11, weight: .semibold)
      heading.textColor = .secondaryLabelColor
      if index > 0 { rows.setCustomSpacing(14, after: rows.arrangedSubviews.last!) }
      rows.addArrangedSubview(heading)
      for pane in tab {
        let row = self.row(pane)
        rows.addArrangedSubview(row)
        row.widthAnchor.constraint(equalToConstant: inner).isActive = true
      }
    }
    rows.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
    let scroll = NSScrollView()
    let clip = FlippedClip()
    clip.drawsBackground = false
    scroll.contentView = clip
    scroll.documentView = rows
    rows.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([rows.topAnchor.constraint(equalTo: clip.topAnchor), rows.leadingAnchor.constraint(equalTo: clip.leadingAnchor)])
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    let box = NSBox()
    box.boxType = .custom
    box.cornerRadius = 8
    box.borderColor = .separatorColor
    box.fillColor = .quaternarySystemFill
    box.contentViewMargins = .zero
    box.contentView = scroll
    let rowsHeight = rows.fittingSize.height
    box.heightAnchor.constraint(equalToConstant: min(rowsHeight + 2, 270)).isActive = true

    let safety = NSTextField(wrappingLabelWithString: "A command runs in its pane each time the project opens. Panes without one get a plain shell, whatever is running in them now.")
    for label in [safety, note] { label.font = .systemFont(ofSize: 11); label.textColor = .secondaryLabelColor }
    again.state = request.save_on_close == true ? .on : .off
    again.toolTip = "Keeps the tabs, splits and directories as you leave them"

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
    cancel.keyEquivalent = "\u{1b}"
    let save = NSButton(title: request.update == true ? "Update" : "Save", target: self, action: #selector(save))
    save.keyEquivalent = "\r"
    let gap = NSView()
    gap.setContentHuggingPriority(.init(1), for: .horizontal)
    let buttons = NSStackView(views: [gap, cancel, save])
    buttons.distribution = .fill
    for button in [cancel, save] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true }

    let stack = NSStackView(views: [title, purpose, folderRow, note, box, safety, again, buttons])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.setCustomSpacing(4, after: title)
    stack.setCustomSpacing(6, after: box)
    stack.setCustomSpacing(18, after: again)
    stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
    for view in [purpose, folderRow, note, box, safety, buttons] { view.widthAnchor.constraint(equalToConstant: width).isActive = true }
    for label in [purpose, note, safety] { label.preferredMaxLayoutWidth = width }
    panel.title = "Save Project"
    panel.contentView = stack
    panel.initialFirstResponder = save
    fit()
  }

  private func row(_ pane: KiwiProjectRequest.Pane) -> NSView {
    let shown = shortPath(pane.directory, request.home)
    let label = NSTextField(labelWithString: relative(pane.directory))
    label.font = .systemFont(ofSize: 12)
    label.lineBreakMode = .byTruncatingHead
    label.toolTip = shown
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.widthAnchor.constraint(equalToConstant: 140).isActive = true
    let field = NSTextField(string: pane.command ?? "")
    field.placeholderString = "No command"
    field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    field.usesSingleLineMode = true
    field.lineBreakMode = .byTruncatingTail
    field.cell?.isScrollable = true
    field.setAccessibilityLabel("Command for the pane in \(shown)")
    fields.append((pane.id, field))
    let line = NSStackView(views: [symbol("terminal", 12, .secondaryLabelColor), label, field])
    line.spacing = 6
    line.distribution = .fill
    guard let running = pane.running, running != pane.command else { return line }
    let use = NSButton(title: "", target: self, action: #selector(useRunning(_:)))
    use.image = NSImage(systemSymbolName: "arrow.down.left.circle", accessibilityDescription: "Use the running command")
    use.isBordered = false
    use.contentTintColor = .controlAccentColor
    let short = running.count > 36 ? running.prefix(35) + "…" : running
    use.title = " Use running command: \(short)"
    use.imagePosition = .imageLeading
    use.imageHugsTitle = true
    use.alignment = .left
    use.font = .systemFont(ofSize: 11)
    use.toolTip = running
    kiwiName(use, "Use running command: \(running)", "For the pane in \(shown)")
    use.tag = suggestions.count
    suggestions.append((use, field, running))
    let both = NSStackView(views: [line, use])
    both.orientation = .vertical
    both.alignment = .trailing
    both.spacing = 3
    line.widthAnchor.constraint(equalTo: both.widthAnchor).isActive = true
    use.leadingAnchor.constraint(equalTo: field.leadingAnchor).isActive = true
    return both
  }

  private func relative(_ path: String) -> String {
    path == folder ? "Project folder" : path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : shortPath(path, request.home)
  }

  private func fit() { panel.setContentSize(panel.contentView!.fittingSize) }

  private func showFolder() {
    name.stringValue = (folder as NSString).lastPathComponent
    place.stringValue = shortPath(folder, request.home)
    place.toolTip = folder
    let replaces = request.saved?.contains(folder) == true
    note.stringValue = replaces ? "“\(name.stringValue)” already has saved tabs. Saving replaces them." : ""
    note.isHidden = !replaces
    fit()
  }

  @objc private func useRunning(_ sender: NSButton) {
    let suggestion = suggestions[sender.tag]
    suggestion.field.stringValue = suggestion.command
    panel.makeFirstResponder(suggestion.field)
  }

  @objc private func chooseFolder() {
    let chooser = NSOpenPanel()
    chooser.canChooseDirectories = true
    chooser.canChooseFiles = false
    chooser.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
    chooser.prompt = "Choose"
    chooser.message = "Which folder do these tabs belong to?"
    chooser.beginSheetModal(for: panel) { [weak self] response in
      MainActor.assumeIsolated {
        guard response == .OK, let path = chooser.url?.path, let self else { return }
        self.folder = (path as NSString).resolvingSymlinksInPath
        self.showFolder()
      }
    }
  }

  @objc private func cancel() { finished(self, false) }
  @objc private func save() {
    panel.makeFirstResponder(nil) // ends editing, which commits the last field
    finished(self, true)
  }

  /// Only what is in the fields: a pasted line break would otherwise run a command early.
  fileprivate var answer: Answer {
    let commands = fields.compactMap { entry -> Answer.Command? in
      let parts = entry.field.stringValue.components(separatedBy: .controlCharacters.union(.newlines))
      let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
      return text.isEmpty ? nil : .init(id: entry.id, command: text)
    }
    return Answer(folder: folder, commands: commands, save_on_close: again.state == .on)
  }
}

private final class FlippedClip: NSClipView { override var isFlipped: Bool { true } }

/// Show a sheet on this window for a JSON request. Returns 0 when it has one already.
@MainActor @_cdecl("kiwi_project_begin")
public func kiwi_project_begin(_ pointer: UnsafeMutableRawPointer?, _ json: UnsafePointer<CChar>) -> Int32 {
  guard let pointer, let window = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? NSWindow,
        window.isVisible, window.attachedSheet == nil, projects.sheet == nil,
        let request = try? JSONDecoder().decode(KiwiProjectRequest.self, from: Data(String(cString: json).utf8)) else { return 0 }
  NSApp.activate(ignoringOtherApps: true)
  switch request.kind {
  case "save":
    let sheet = KiwiProjectSheet(request) { sheet, accepted in
      window.endSheet(sheet.panel, returnCode: accepted ? .OK : .cancel)
    }
    projects.controller = sheet
    projects.sheet = sheet.panel
    window.beginSheet(sheet.panel) { response in
      let answer = response == .OK ? sheet.answer : Answer()
      projects.controller = nil
      projects.sheet = nil
      sheet.panel.orderOut(nil)
      projects.post(answer)
    }
  case "choose":
    let chooser = NSOpenPanel()
    chooser.canChooseDirectories = true
    chooser.canChooseFiles = false
    chooser.prompt = request.prompt
    chooser.message = request.message
    projects.sheet = chooser
    chooser.beginSheetModal(for: window) { response in
      MainActor.assumeIsolated {
        projects.sheet = nil
        projects.post(Answer(folder: response == .OK ? chooser.url?.path : nil))
      }
    }
  default:
    let alert = NSAlert()
    alert.messageText = request.title ?? ""
    alert.informativeText = request.text ?? ""
    for title in request.buttons ?? ["OK"] {
      let button = alert.addButton(withTitle: title)
      if title.hasPrefix("Forget") { button.hasDestructiveAction = true }
    }
    projects.sheet = alert.window
    alert.beginSheetModal(for: window) { response in
      MainActor.assumeIsolated {
        projects.sheet = nil
        projects.post(Answer(button: response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 1))
      }
    }
  }
  return 1
}

/// Draws the sheet for the checks, without showing it.
@MainActor @_cdecl("kiwi_project_picture")
public func kiwi_project_picture(_ json: UnsafePointer<CChar>, _ look: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32 {
  guard let request = try? JSONDecoder().decode(KiwiProjectRequest.self, from: Data(String(cString: json).utf8)) else { return 0 }
  let sheet = KiwiProjectSheet(request) { _, _ in }
  return drawOffscreen(sheet.panel.contentView!, look: String(cString: look), to: String(cString: path)) ? 1 : 0
}

/// The window is closing: take its sheet away. Lua no longer waits for the answer.
@MainActor @_cdecl("kiwi_project_cancel")
public func kiwi_project_cancel(_ pointer: UnsafeMutableRawPointer?) {
  guard let sheet = projects.sheet else { return }
  if let inner = sheet.attachedSheet { sheet.endSheet(inner, returnCode: .cancel) }
  sheet.sheetParent?.endSheet(sheet, returnCode: .cancel)
  sheet.orderOut(nil)
  projects.sheet = nil
  projects.controller = nil
}

/// The next answer or request to come forward, as JSON, or NULL.
@MainActor @_cdecl("kiwi_project_take")
public func kiwi_project_take() -> UnsafePointer<CChar>? {
  projects.answers.isEmpty ? nil : projects.handOver(projects.answers.removeFirst())
}

/// A bookmark finds the folder again after it is moved or renamed. Reads nothing inside it.
@MainActor @_cdecl("kiwi_project_bookmark")
public func kiwi_project_bookmark(_ path: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let url = URL(fileURLWithPath: String(cString: path), isDirectory: true)
  return projects.handOver(try? url.bookmarkData(options: .minimalBookmark).base64EncodedString())
}

@MainActor @_cdecl("kiwi_project_resolve")
public func kiwi_project_resolve(_ bookmark: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  guard let data = Data(base64Encoded: String(cString: bookmark)) else { return nil }
  var stale = false
  return projects.handOver(try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale).path)
}

private let forwardNotice = Notification.Name("io.github.gongahkia.kiwi.show-project")

/// Ask the copy of Kiwi that has this folder open to bring it forward.
@MainActor @_cdecl("kiwi_project_announce")
public func kiwi_project_announce(_ path: UnsafePointer<CChar>) {
  DistributedNotificationCenter.default().postNotificationName(forwardNotice, object: String(cString: path), userInfo: nil, deliverImmediately: true)
}

@MainActor @_cdecl("kiwi_project_listen")
public func kiwi_project_listen() {
  if projects.listening { return }
  projects.listening = true
  DistributedNotificationCenter.default().addObserver(forName: forwardNotice, object: nil, queue: .main) { notice in
    let folder = notice.object as? String
    MainActor.assumeIsolated {
      guard let folder, let data = try? JSONEncoder().encode(["kind": "show", "folder": folder]) else { return }
      if projects.answers.count < 32 { projects.answers.append(String(decoding: data, as: UTF8.self)) }
      glfwPostEmptyEvent()
    }
  }
}

/// For the live check: "describe", "type PANE TEXT" or "press TITLE". Returns the sheet's window number
/// and what it shows, or "" when there is no such sheet, field or button.
@MainActor @_cdecl("kiwi_project_test")
public func kiwi_project_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 2).map(String.init)
  guard let sheet = projects.sheet, let content = sheet.contentView else { return projects.handOver("") }
  var views = [content], buttons: [NSButton] = [], labels: [String] = []
  while let view = views.popLast() {
    if let button = view as? NSButton { buttons.append(button) }
    else if let field = view as? NSTextField, !field.isHidden { labels.append(field.stringValue) }
    views += view.subviews
  }
  switch parts.first {
  case "type":
    guard parts.count == 3, let field = projects.controller?.fields.first(where: { String($0.id) == parts[1] })?.field else { return projects.handOver("") }
    field.stringValue = parts[2]
  case "press":
    let title = parts.dropFirst().joined(separator: " ")
    guard let button = buttons.first(where: { $0.title == title }) ?? buttons.first(where: { $0.title.trimmingCharacters(in: .whitespaces).hasPrefix(title) }) else { return projects.handOver("") }
    button.performClick(nil)
  default: break
  }
  return projects.handOver((["\(sheet.windowNumber)"] + labels + buttons.map { "[\($0.title)]" }).joined(separator: "\n"))
}
