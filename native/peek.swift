// Peek: a small panel that shows the file, folder, color or commit under the pointer. Lua finds the
// item and says it is on this Mac (src/kiwi/app/peek.lua). This file reads it on its own threads,
// with every size bounded, and shows it in a panel that never takes the keyboard or a click.
import AppKit
import ImageIO
import UniformTypeIdentifiers

private struct Request: Decodable, Sendable {
  struct Place: Decodable, Sendable { var path: String, line: Int? }
  struct Tint: Decodable, Sendable { var r: Double, g: Double, b: Double, a: Double, hex: String, rgb: String, hsl: String }
  var paths: [Place]?, hash: String?, color: Tint?, base: String?, home: String?
}

private struct Preview: @unchecked Sendable { // written by one reader, then only read
  struct Row { var number: Int?, text: String, symbol: String?, marked = false
    init(number: Int? = nil, text: String, symbol: String? = nil, marked: Bool = false) { self.number = number; self.text = text; self.symbol = symbol; self.marked = marked } }
  enum Body { case color(Request.Tint), image(CGImage, CGSize), text([Row], digits: Int), folder([Row], more: Int), commit([String]), note }
  var symbol: String, title: String, detail: String, body: Body
}

// MARK: Reading

/// Only regular files and folders on a local disk are opened, and never waited for.
private enum Reader {
  static let head = 64 << 10, reach = 4 << 20, picture = 32 << 20, entries = 2000, width = 400
  static let jobs = DispatchQueue(label: "kiwi.peek", qos: .userInitiated, attributes: .concurrent)
  static let dataless: UInt32 = 0x4000_0000 // SF_DATALESS: iCloud holds the content

  static func load(_ request: Request) -> Preview? {
    setiopolicy_np(3, 1, 1) // IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, for this thread, off: nothing is downloaded
    if let color = request.color { return Preview(symbol: "paintpalette", title: color.hex, detail: "", body: .color(color)) }
    let base = request.base
    for place in request.paths ?? [] {
      if let found = resolve(place.path, base: base, home: request.home), let preview = item(found.path, found.info, line: place.line, home: request.home) { return preview }
    }
    if let hash = request.hash, let base, local(base) { return commit(hash, base) }
    return nil
  }

  private static func resolve(_ path: String, base: String?, home: String?) -> (path: String, info: stat)? {
    guard !path.utf8.contains(0) else { return nil }
    if path.hasPrefix("/") { return look(path) }
    if path.hasPrefix("~/"), let home { return look(home + path.dropFirst()) }
    guard let base else { return nil }
    if let found = look(base + "/" + path) { return found }
    // Git prints paths from the top of the repository.
    guard path.contains("/"), !path.hasPrefix(".") else { return nil }
    var folder = base
    while folder.count > 1 {
      if look(folder + "/.git") != nil { return folder == base ? nil : look(folder + "/" + path) }
      folder = (folder as NSString).deletingLastPathComponent
    }
    return nil
  }

  private static func look(_ path: String) -> (path: String, info: stat)? {
    let clean = (path as NSString).standardizingPath
    // Automounters contact a server for a mere look.
    for place in ["/net/", "/Network/", "/home/", "/dev/"] where clean.hasPrefix(place) || path.hasPrefix(place) { return nil }
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return (path, info)
  }

  private static func local(_ path: String) -> Bool {
    var volume = statfs()
    return statfs(path, &volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) != 0
  }

  private static func short(_ path: String, _ home: String?) -> String {
    let clean = (path as NSString).standardizingPath
    guard let home, clean == home || clean.hasPrefix(home + "/") else { return clean }
    return "~" + clean.dropFirst(home.count)
  }

  private static func item(_ path: String, _ info: stat, line: Int?, home: String?) -> Preview? {
    let full = short(path, home), name = (full as NSString).lastPathComponent, parent = (full as NSString).deletingLastPathComponent
    let kind = info.st_mode & S_IFMT
    func note(_ symbol: String, _ text: String) -> Preview { Preview(symbol: symbol, title: name, detail: [parent, text].filter { !$0.isEmpty }.joined(separator: "  ·  "), body: .note) }
    switch kind {
    case S_IFREG, S_IFDIR: break
    case S_IFIFO: return note("pipe.and.drop", "Named pipe, not opened")
    case S_IFSOCK: return note("point.3.connected.trianglepath.dotted", "Socket, not opened")
    default: return note("cpu", "Device, not opened")
    }
    guard local(path) else { return note("externaldrive.connected.to.line.below", "On a network volume, not read") }
    if info.st_flags & dataless != 0 { return note("icloud.and.arrow.down", "In iCloud, not downloaded") }
    if kind == S_IFDIR { return folder(path, name: name, parent: parent) }
    return file(path, info, line: line, name: name, parent: parent, note: note)
  }

  private static func folder(_ path: String, name: String, parent: String) -> Preview? {
    guard let handle = opendir(path) else { return Preview(symbol: "folder", title: name, detail: parent + "  ·  No permission to list it", body: .note) }
    defer { closedir(handle) }
    var folders: [String] = [], files: [String] = [], hidden = 0, count = 0
    while count < entries, let entry = readdir(handle) {
      let type = entry.pointee.d_type
      let label = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
      if label == "." || label == ".." { continue }
      count += 1
      if label.hasPrefix(".") { hidden += 1; continue }
      if type == DT_DIR { folders.append(label) } else { files.append(label) }
    }
    let order: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
    let rows = folders.sorted(by: order).map { Preview.Row(text: clean($0), symbol: "folder.fill") }
      + files.sorted(by: order).map { Preview.Row(text: clean($0), symbol: symbol(for: $0)) }
    let total = folders.count + files.count
    var detail = total == 1 ? "1 item" : count == entries ? "Over \(entries) items" : "\(total) items"
    if hidden > 0 { detail += ", \(hidden) hidden" }
    return Preview(symbol: "folder", title: name, detail: parent + "  ·  " + detail, body: rows.isEmpty ? .note : .folder(Array(rows.prefix(16)), more: max(0, rows.count - 16)))
  }

  private static func symbol(for name: String) -> String {
    let ending = (name as NSString).pathExtension
    guard !ending.isEmpty, let type = UTType(filenameExtension: ending) else { return "doc" }
    if type.conforms(to: .image) { return "photo" }
    if type.conforms(to: .audiovisualContent) { return "film" }
    if type.conforms(to: .archive) { return "doc.zipper" }
    if type.conforms(to: .sourceCode) { return "chevron.left.forwardslash.chevron.right" }
    return type.conforms(to: .text) ? "doc.text" : "doc"
  }

  static func clean(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control || $0.properties.isBidiControl ? "\u{FFFD}" : $0 })) }

  private static func file(_ path: String, _ expected: stat, line: Int?, name: String, parent: String, note: (String, String) -> Preview) -> Preview? {
    let bytes = ByteCountFormatter.string(fromByteCount: expected.st_size, countStyle: .file)
    let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
    guard descriptor >= 0 else { return note("lock.doc", "No permission to read it  ·  " + bytes) }
    defer { close(descriptor) }
    var info = stat() // it may have been swapped since
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_dev == expected.st_dev, info.st_ino == expected.st_ino else { return nil }
    let ending = UTType(filenameExtension: (path as NSString).pathExtension)
    if let ending, ending.conforms(to: .image), !ending.conforms(to: .svg), info.st_size > 0 {
      guard info.st_size <= picture else { return note("photo", "Image too large to preview  ·  " + bytes) }
      if let data = read(descriptor, picture), let found = image(data) {
        return Preview(symbol: "photo", title: name, detail: "\(parent)  ·  \(Int(found.1.width)) × \(Int(found.1.height))  ·  \(bytes)", body: .image(found.0, found.1))
      }
      return note("photo", "Not a readable image  ·  " + bytes)
    }
    guard let start = read(descriptor, head) else { return nil }
    if start.isEmpty { return note("doc", "Empty") }
    if start.prefix(8192).contains(0) { return note(symbol(for: path), [ending?.localizedDescription ?? "Binary file", bytes].joined(separator: "  ·  ")) }
    return text(descriptor, start, info, line: line, name: name, parent: parent, bytes: bytes)
  }

  private static func read(_ descriptor: Int32, _ limit: Int) -> Data? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 256 << 10)
    while data.count < limit {
      let count = Darwin.read(descriptor, &chunk, min(chunk.count, limit - data.count))
      if count < 0 { return nil }
      if count == 0 { break }
      data.append(contentsOf: chunk[0..<count])
    }
    return data
  }

  private static func image(_ data: Data) -> (CGImage, CGSize)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double,
          width > 0, height > 0, width * height <= 120e6 else { return nil }
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 960] as CFDictionary
    guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    let turned = (picture.width > picture.height) != (width > height) && picture.width != picture.height
    return (picture, turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height))
  }

  private static func text(_ descriptor: Int32, _ start: Data, _ info: stat, line: Int?, name: String, parent: String, bytes: String) -> Preview {
    let before = 5, shown = 14
    let first = max(1, (line ?? 1) - before)
    var data = start, more = data.count == head
    // Read on only to reach the line that was named.
    func breaks() -> Int { data.withUnsafeBytes { bytes in bytes.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } } }
    if let line, more, line < 1_000_000 {
      while data.count < reach, breaks() < line + shown, let next = read(descriptor, 512 << 10), !next.isEmpty { data.append(next) }
      more = data.count < info.st_size
    }
    let total = breaks() + (data.last == 10 ? 0 : 1)
    var rows: [Preview.Row] = [], number = 1, at = data.startIndex
    let target = line.map { min($0, total) }
    let from = line != nil && first > total ? max(1, total - shown + 1) : first
    while at < data.endIndex, rows.count < shown {
      let end = data[at...].firstIndex(of: 10) ?? data.endIndex
      if number >= from {
        let slice = data[at..<min(end, at + width * 4)]
        var content = String(decoding: slice, as: UTF8.self).replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\t", with: "    ")
        if content.count > width { content = String(content.prefix(width)) + "…" }
        rows.append(Preview.Row(number: number, text: clean(content), symbol: nil, marked: line != nil && number == target && line! <= total))
      }
      number += 1
      at = end == data.endIndex ? end : end + 1
    }
    var facts = [parent]
    if !more { facts.append(total == 1 ? "1 line" : "\(total) lines") }
    facts.append(bytes)
    if let line, line > total { facts.append(more ? "Line \(line) is too far in" : "No line \(line)") }
    return Preview(symbol: symbol(for: name) == "doc" ? "doc.text" : symbol(for: name), title: line.map { "\(name):\($0)" } ?? name, detail: facts.joined(separator: "  ·  "),
                   body: .text(rows, digits: String(rows.last?.number ?? 1).count))
  }

  // MARK: git

  /// A real git: /usr/bin/git may offer to install developer tools.
  private static let git = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git",
                            "/Applications/Xcode.app/Contents/Developer/usr/bin/git"].first { (path: String) in access(path, X_OK) == 0 }

  /// `git show --stat` and nothing else: no hooks, pager, external diff, text conversion, signature
  /// program or network, whatever the repository's own configuration asks for.
  static func arguments(_ hash: String, _ folder: String) -> [String] {
    ["--no-pager", "--no-optional-locks", "-C", folder, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "core.pager=cat", "-c", "diff.external=",
     "-c", "log.showSignature=false", "-c", "protocol.allow=never", "-c", "diff.submodule=short", "-c", "safe.bareRepository=explicit",
     "show", "--stat=72,46,12", "--no-ext-diff", "--no-textconv", "--no-color", "--no-show-signature", "--no-notes", "--format=%h%x00%s%x00%an%x00%ar%x00", hash + "^{commit}", "--"]
  }

  private static func commit(_ hash: String, _ folder: String) -> Preview? {
    guard let git, hash.count >= 7, hash.count <= 40, hash.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: git)
    task.arguments = arguments(hash, folder)
    task.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_NO_LAZY_FETCH": "1",
                        "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_NO_REPLACE_OBJECTS": "1", "GIT_PAGER": "cat"]
    task.standardInput = FileHandle.nullDevice; task.standardError = FileHandle.nullDevice; task.standardOutput = pipe
    guard (try? task.run()) != nil else { return nil }
    let output = pipe.fileHandleForReading.fileDescriptor, deadline = Date(timeIntervalSinceNow: 2)
    var data = Data(), buffer = [UInt8](repeating: 0, count: 16 << 10), finished = false
    while data.count < head {
      var poller = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
      let left = deadline.timeIntervalSinceNow
      guard left > 0, poll(&poller, 1, Int32(left * 1000)) > 0 else { break }
      let count = Darwin.read(output, &buffer, buffer.count)
      if count <= 0 { finished = count == 0; break }
      data.append(contentsOf: buffer[0..<count])
    }
    if !finished { kill(task.processIdentifier, SIGKILL) }
    task.waitUntilExit()
    guard finished && task.terminationStatus == 0 || data.count >= head else { return nil }
    let parts = String(decoding: data, as: UTF8.self).components(separatedBy: "\0")
    guard parts.count >= 5 else { return nil }
    let stat = parts[4].split(separator: "\n").map { clean(String($0)) }
    let subject = clean(parts[1])
    return Preview(symbol: "arrow.triangle.branch", title: subject.isEmpty ? parts[0] : subject, detail: [parts[0], clean(parts[2]), parts[3]].joined(separator: "  ·  "),
                   body: stat.isEmpty ? .note : .commit(stat.count > 12 ? stat.prefix(10) + [" and \(stat.count - 11) more files", stat.last!] : stat))
  }
}

// MARK: Drawing

private final class PeekView: NSView {
  override var isFlipped: Bool { true }
  static let edge: CGFloat = 14, line: CGFloat = 17, widest: CGFloat = 620
  private static let mono = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
  let preview: Preview
  private let header: CGFloat

  init(_ preview: Preview) {
    self.preview = preview
    header = preview.detail.isEmpty ? 34 : 50
    super.init(frame: .zero)
    setFrameSize(size())
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(spoken)
  }
  required init?(coder: NSCoder) { nil }

  var spoken: String {
    if case .color(let tint) = preview.body { return "Color \(tint.hex), \(tint.rgb), \(tint.hsl)" }
    var words = [preview.title, preview.detail.replacingOccurrences(of: "  ·  ", with: ", ")]
    if case .text(let rows, _) = preview.body, let marked = rows.first(where: \.marked) { words.append("line \(marked.number ?? 0): \(marked.text)") }
    if case .folder(let rows, _) = preview.body { words.append(rows.prefix(6).map(\.text).joined(separator: ", ")) }
    if case .commit(let stat) = preview.body, let last = stat.last { words.append(last) }
    return words.joined(separator: ", ")
  }

  private static func wide(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
  private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold), detailFont = NSFont.systemFont(ofSize: 11)

  private func size() -> CGSize {
    if case .color = preview.body { return CGSize(width: 246, height: 84) }
    var width = max(Self.wide(preview.title, Self.titleFont), Self.wide(preview.detail, Self.detailFont)) + 26, body: CGFloat = 0
    switch preview.body {
    case .color, .note: body = -6
    case .image(let image, _):
      let shown = fitted(image)
      width = max(width, shown.width); body = shown.height + 12
    case .text(let rows, let digits):
      let gutter = Self.wide(String(repeating: "0", count: digits), Self.mono) + 14
      width = max(width, gutter + (rows.map { Self.wide($0.text, Self.mono) }.max() ?? 0)); body = CGFloat(rows.count) * Self.line + 18
    case .folder(let rows, let more):
      let lines = (rows.count + 1) / 2
      width = max(width, 2 * column(rows) + 12); body = CGFloat(rows.count > 6 ? lines : rows.count) * 20 + (more > 0 ? 20 : 0) + 14
      if rows.count <= 6 { width = max(width / 2, max(Self.wide(preview.title, Self.titleFont), Self.wide(preview.detail, Self.detailFont)) + 26) }
    case .commit(let stat):
      width = max(width, stat.map { Self.wide($0, Self.mono) }.max() ?? 0); body = CGFloat(stat.count) * Self.line + 18
    }
    return CGSize(width: min(Self.widest, max(200, width + 2 * Self.edge)).rounded(.up), height: (header + body + 8).rounded(.up))
  }

  private func column(_ rows: [Preview.Row]) -> CGFloat { min(260, (rows.map { Self.wide($0.text, .systemFont(ofSize: 12)) }.max() ?? 0) + 28) }

  private func fitted(_ image: CGImage) -> CGSize {
    let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2), scale = min(1, 420 / size.width, 300 / size.height)
    return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
  }

  private func put(_ text: String, _ font: NSFont, _ color: NSColor, _ rect: CGRect, cut: NSLineBreakMode = .byTruncatingTail) {
    let style = NSMutableParagraphStyle(); style.lineBreakMode = cut
    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  }

  private func icon(_ name: String, _ size: CGFloat, _ color: NSColor, center: CGPoint) {
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: [color]))) else { return }
    image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero,
               operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }

  override func draw(_ dirty: NSRect) {
    let edge = Self.edge, inner = bounds.width - 2 * edge
    if case .color(let tint) = preview.body { return swatch(tint) }
    icon(preview.symbol, 14, .controlAccentColor, center: CGPoint(x: edge + 8, y: 20))
    put(preview.title, Self.titleFont, .labelColor, CGRect(x: edge + 26, y: 11, width: inner - 26, height: 18), cut: .byTruncatingMiddle)
    put(preview.detail, Self.detailFont, .secondaryLabelColor, CGRect(x: edge + 26, y: 29, width: inner - 26, height: 15), cut: .byTruncatingMiddle)
    var y = header + 2
    if case .note = preview.body { return }
    NSColor.separatorColor.setFill()
    CGRect(x: 0, y: header, width: bounds.width, height: 0.5).fill()
    y += 7
    switch preview.body {
    case .color, .note: break
    case .image(let image, _):
      let size = fitted(image), rect = CGRect(x: (bounds.width - size.width) / 2, y: header + 11, width: size.width, height: size.height)
      NSGraphicsContext.saveGraphicsState()
      let clip = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
      clip.addClip()
      if image.alphaInfo != .none && image.alphaInfo != .noneSkipLast && image.alphaInfo != .noneSkipFirst { checks(rect) }
      NSImage(cgImage: image, size: size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
      NSGraphicsContext.restoreGraphicsState()
      NSColor.separatorColor.setStroke(); clip.lineWidth = 0.5; clip.stroke()
    case .text(let rows, let digits):
      let gutter = Self.wide(String(repeating: "0", count: digits), Self.mono)
      for row in rows {
        if row.marked {
          NSColor.controlAccentColor.withAlphaComponent(0.2).setFill()
          NSBezierPath(roundedRect: CGRect(x: 6, y: y, width: bounds.width - 12, height: Self.line), xRadius: 4, yRadius: 4).fill()
        }
        let number = String(row.number ?? 0)
        put(number, Self.mono, row.marked ? .controlAccentColor : .secondaryLabelColor, CGRect(x: edge + gutter - Self.wide(number, Self.mono), y: y + 1.5, width: gutter + 4, height: Self.line))
        put(row.text, Self.mono, .labelColor, CGRect(x: edge + gutter + 14, y: y + 1.5, width: inner - gutter - 14, height: Self.line))
        y += Self.line
      }
    case .folder(let rows, let more):
      let two = rows.count > 6, lines = two ? (rows.count + 1) / 2 : rows.count, wide = two ? (inner - 12) / 2 : inner
      for (index, row) in rows.enumerated() {
        let x = edge + (index >= lines ? wide + 12 : 0), top = y + CGFloat(index % lines) * 20
        icon(row.symbol ?? "doc", 11.5, row.symbol == "folder.fill" ? .systemBlue : .secondaryLabelColor, center: CGPoint(x: x + 8, y: top + 9))
        put(row.text, .systemFont(ofSize: 12), .labelColor, CGRect(x: x + 22, y: top + 1, width: wide - 22, height: 17), cut: .byTruncatingMiddle)
      }
      if more > 0 { put("and \(more) more", .systemFont(ofSize: 11), .secondaryLabelColor, CGRect(x: edge + 22, y: y + CGFloat(lines) * 20 + 2, width: inner - 22, height: 16)) }
    case .commit(let stat):
      for (index, text) in stat.enumerated() {
        let shown = NSMutableAttributedString(string: text, attributes: [.font: Self.mono, .foregroundColor: index == stat.count - 1 ? NSColor.secondaryLabelColor : .labelColor])
        if index < stat.count - 1, let bar = text.lastIndex(of: "|") {
          for at in text[bar...].indices where text[at] == "+" || text[at] == "-" {
            shown.addAttribute(.foregroundColor, value: text[at] == "+" ? NSColor.systemGreen : .systemRed, range: NSRange(at...at, in: text))
          }
        }
        shown.draw(with: CGRect(x: edge - Self.wide(" ", Self.mono), y: y + 1.5, width: inner + 8, height: Self.line), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        y += Self.line
      }
    }
  }

  private func checks(_ rect: CGRect) {
    NSColor.white.setFill(); rect.fill()
    NSColor(white: 0.86, alpha: 1).setFill()
    for row in 0...Int(rect.height / 7) { for column in 0...Int(rect.width / 7) where (row + column) % 2 == 0 {
      CGRect(x: rect.minX + CGFloat(column) * 7, y: rect.minY + CGFloat(row) * 7, width: 7, height: 7).fill()
    } }
  }

  private func swatch(_ tint: Request.Tint) {
    let rect = CGRect(x: 12, y: 12, width: 60, height: 60), path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    if tint.a < 1 { checks(rect) }
    NSColor(srgbRed: tint.r / 255, green: tint.g / 255, blue: tint.b / 255, alpha: tint.a).setFill(); rect.fill(using: .sourceOver)
    NSGraphicsContext.restoreGraphicsState()
    NSColor.labelColor.withAlphaComponent(0.2).setStroke(); path.lineWidth = 0.5; path.stroke()
    put(tint.hex, .monospacedSystemFont(ofSize: 14, weight: .semibold), .labelColor, CGRect(x: 84, y: 13, width: 154, height: 20))
    put(tint.rgb, .monospacedSystemFont(ofSize: 11, weight: .regular), .secondaryLabelColor, CGRect(x: 84, y: 36, width: 156, height: 16))
    put(tint.hsl, .monospacedSystemFont(ofSize: 11, weight: .regular), .secondaryLabelColor, CGRect(x: 84, y: 53, width: 156, height: 16))
  }
}

// MARK: The panel

@objc(KiwiPeekPanel) final class KiwiPeekPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

private func frosted(_ view: PeekView) -> NSVisualEffectView {
  let back = NSVisualEffectView(frame: view.bounds)
  back.material = .popover; back.blendingMode = .behindWindow; back.state = .active
  let radius: CGFloat = 11
  back.maskImage = {
    let image = NSImage(size: NSSize(width: 2 * radius + 1, height: 2 * radius + 1), flipped: false) { rect in
      NSColor.black.setFill(); NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill(); return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius); image.resizingMode = .stretch
    return image
  }()
  back.addSubview(view)
  return back
}

@MainActor private final class Peek {
  var panel: KiwiPeekPanel?
  private var turn = 0, reading = 0, monitors: [Any] = [], observer: NSObjectProtocol?, start = NSPoint.zero
  private weak var source: NSWindow?
  private static let latest: TimeInterval = 2.5, readers = 3

  func show(_ request: Request, _ window: NSWindow, _ item: CGRect, stays: Bool) {
    hide()
    guard reading < Self.readers else { return } // a volume that does not answer holds at most these
    let turn = turn, asked = Date()
    source = window; start = NSEvent.mouseLocation
    watch(stays: stays)
    reading += 1
    Reader.jobs.async {
      let preview = Reader.load(request)
      DispatchQueue.main.async { MainActor.assumeIsolated {
        self.reading -= 1
        guard self.turn == turn, -asked.timeIntervalSinceNow < Self.latest, window.isVisible else { return }
        if let preview { self.present(preview, window, item, stays: stays) } else { self.hide() }
      } }
    }
  }

  private func present(_ preview: Preview, _ window: NSWindow, _ item: CGRect, stays: Bool) {
    guard let content = window.contentView else { return }
    let view = PeekView(preview)
    let place = window.convertToScreen(content.convert(content.isFlipped ? item : CGRect(x: item.minX, y: content.bounds.height - item.maxY, width: item.width, height: item.height), to: nil))
    let area = (window.screen ?? NSScreen.main)?.visibleFrame ?? place, size = view.frame.size
    var origin = CGPoint(x: min(max(area.minX + 8, place.minX - PeekView.edge), area.maxX - size.width - 8), y: place.minY - 6 - size.height)
    if origin.y < area.minY + 8 { origin.y = place.maxY + 6 }
    if origin.y + size.height > area.maxY { origin.y = max(area.minY + 8, area.maxY - size.height - 8) }
    let panel = KiwiPeekPanel(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
    panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = true; panel.animationBehavior = .none; panel.isExcludedFromWindowsMenu = true
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    panel.appearance = window.effectiveAppearance
    panel.contentView = frosted(view)
    panel.alphaValue = 0
    window.addChildWindow(panel, ordered: .above)
    self.panel = panel
    NSAnimationContext.runAnimationGroup { $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12; panel.animator().alphaValue = 1 }
    if stays { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: view.spoken, .priority: NSAccessibilityPriorityLevel.high.rawValue]) }
  }

  /// Any key, click, scroll, or letting go of Command ends it, before the event goes where it was going.
  private func watch(stays: Bool) {
    let kinds: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .magnify, .mouseMoved, .leftMouseDragged]
    monitors = [NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] event in
      nonisolated(unsafe) let seen = event
      let taken = MainActor.assumeIsolated { self?.noticed(seen, stays: stays) ?? false }
      return taken ? nil : event
    } as Any]
    // Other apps' events, once the pointer has left Kiwi. Watching the mouse needs no permission.
    if let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel], handler: { [weak self] _ in
      MainActor.assumeIsolated { self?.hide() }
    }) { monitors.append(elsewhere) }
    observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: source, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.hide() }
    }
  }

  private func noticed(_ event: NSEvent, stays: Bool) -> Bool {
    switch event.type {
    case .flagsChanged: if !stays, !event.modifierFlags.contains(.command) { hide() }
    case .mouseMoved: if stays, hypot(NSEvent.mouseLocation.x - start.x, NSEvent.mouseLocation.y - start.y) > 4 { hide() } // Lua follows the pointer otherwise
    case .keyDown:
      if stays, event.keyCode == 49 { return false } // Space closes it from Lua, which would open it again
      let shown = panel != nil
      hide()
      return stays && shown && event.keyCode == 53 // Escape closes only this
    default: hide()
    }
    return false
  }

  func hide() {
    turn += 1
    monitors.forEach(NSEvent.removeMonitor); monitors = []
    observer.map(NotificationCenter.default.removeObserver); observer = nil
    guard let panel else { return }
    self.panel = nil
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    panel.close()
  }
}
@MainActor private let peek = Peek()

// MARK: Called from Lua

/// Read what the JSON names and show it by a rectangle of the window, in points from its content's top left.
@MainActor @_cdecl("kiwi_peek_show")
public func kiwi_peek_show(_ pointer: UnsafeMutableRawPointer?, _ json: UnsafePointer<UInt8>, _ bytes: Int, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ stays: Int32) {
  guard let pointer, let window = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? NSWindow,
        let request = try? JSONDecoder().decode(Request.self, from: Data(bytes: json, count: bytes)) else { return }
  peek.show(request, window, CGRect(x: x, y: y, width: width, height: height), stays: stays != 0)
}

@MainActor @_cdecl("kiwi_peek_hide") public func kiwi_peek_hide() { peek.hide() }

/// The panel's window number, or 0 when nothing is shown.
@MainActor @_cdecl("kiwi_peek_visible") public func kiwi_peek_visible() -> Int32 { peek.panel.map { Int32($0.windowNumber) } ?? 0 }

/// Whether this window is under the pointer and no key was pressed in the last `seconds`, as for Command-C.
@MainActor @_cdecl("kiwi_peek_ready")
public func kiwi_peek_ready(_ pointer: UnsafeMutableRawPointer?, _ seconds: Double) -> Int32 {
  guard let pointer, let window = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? NSWindow, window.attachedSheet == nil else { return 0 }
  if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < seconds { return 0 }
  return NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber ? 1 : 0
}

/// Read what the JSON names on this thread and say what it is, for tests: kind, title, detail and rows, one per line.
@MainActor @_cdecl("kiwi_peek_describe")
public func kiwi_peek_describe(_ json: UnsafePointer<UInt8>, _ bytes: Int, _ output: UnsafeMutablePointer<CChar>, _ capacity: Int) -> Int32 {
  guard let request = try? JSONDecoder().decode(Request.self, from: Data(bytes: json, count: bytes)) else { return -1 }
  var lines = ["nothing"]
  if let preview = Reader.load(request) {
    switch preview.body {
    case .color(let tint): lines = ["color", tint.hex]
    case .note: lines = ["note", preview.title, preview.detail]
    case .image(let image, let size): lines = ["image", preview.title, preview.detail, "\(image.width)x\(image.height) of \(Int(size.width))x\(Int(size.height))"]
    case .text(let rows, _): lines = ["text", preview.title, preview.detail] + rows.map { "\($0.number ?? 0)\($0.marked ? ">" : " ")\($0.text)" }
    case .folder(let rows, let more): lines = ["folder", preview.title, preview.detail] + rows.map { ($0.symbol ?? "") + " " + $0.text } + ["\(more) more"]
    case .commit(let stat): lines = ["commit", preview.title, preview.detail] + stat
    }
  }
  return Int32(strlcpy(output, lines.joined(separator: "\n"), capacity))
}

/// Draw the panel's content into a PNG without a window, to look at.
@MainActor @_cdecl("kiwi_peek_picture")
public func kiwi_peek_picture(_ json: UnsafePointer<UInt8>, _ bytes: Int, _ path: UnsafePointer<CChar>, _ dark: Int32) -> Int32 {
  _ = NSApplication.shared
  guard let request = try? JSONDecoder().decode(Request.self, from: Data(bytes: json, count: bytes)), let preview = Reader.load(request) else { return 0 }
  let view = PeekView(preview)
  view.appearance = NSAppearance(named: dark != 0 ? .darkAqua : .aqua)
  let size = view.bounds.size
  guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 0 }
  bitmap.size = size
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  NSColor(white: dark != 0 ? 0.17 : 0.96, alpha: 1).setFill() // about what the popover material gives
  CGRect(origin: .zero, size: size).fill()
  NSGraphicsContext.restoreGraphicsState()
  view.cacheDisplay(in: view.bounds, to: bitmap)
  return (try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(cString: path)))) != nil ? 1 : 0
}
