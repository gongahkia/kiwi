// The pane overview: every pane of every Kiwi window as a live card, like Mission Control. Lua says
// which panes there are and hands over their cells (src/kiwi/app/overview.lua). This file lays the
// cards out, paints them off the main thread, animates them and takes the input. It never calls
// Lua: choices wait in a queue and Lua is woken to fetch them.
import AppKit

@_silgen_name("kiwi_cocoa_wake") private func wakeLua()

private struct Pane: Decodable, Equatable {
  var id: Int32, group: Int, tab: Int
  var title: String, place: String, command: String, note: String
  var state: String, time: String, label: String, current: Bool
  var searchText: String { [title, place, command, note, state, state == "waiting" ? "waiting for you" : ""].joined(separator: "\n") }
}
private struct Group: Decodable, Equatable { var title: String, detail: String }
private struct Content: Decodable, Equatable { var groups: [Group] = [], panes: [Pane] = [] }

// MARK: Painting

/// One screen of cells: text (21 bits of code point, then style), foreground, background.
private struct Screen {
  static let bold: UInt32 = 1 << 21, italic: UInt32 = 1 << 22, faint: UInt32 = 1 << 23
  static let underline: UInt32 = 1 << 24, strike: UInt32 = 1 << 25, wide: UInt32 = 1 << 26
  var cells: [UInt32], columns: Int, rows: Int, cell: CGSize, background: UInt32
  var cursor: (column: Int, row: Int, color: UInt32)?
  /// One cell of margin all round, so text keeps clear of the rounded corners.
  var size: CGSize { CGSize(width: CGFloat(columns + 2) * cell.width, height: CGFloat(rows) * cell.height + 2 * cell.width) }
}

private func color(_ value: UInt32, alpha: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha)
}

/// The terminal's font, and stand-ins for what it lacks. Used from several paint threads.
private final class Fonts: @unchecked Sendable {
  let faces: [CTFont] // regular, bold, italic, both; 100 points each
  let advance: CGFloat
  private let lock = NSLock()
  private var fallback: [UInt32: CTFont] = [:]

  init(path: String) {
    let descriptors = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor]
    let regular = descriptors?.first.map { CTFontCreateWithFontDescriptor($0, 100, nil) }
      ?? NSFont.monospacedSystemFont(ofSize: 100, weight: .regular) as CTFont
    let styled: [CTFontSymbolicTraits] = [.traitBold, .traitItalic, [.traitBold, .traitItalic]]
    faces = [regular] + styled.map { CTFontCreateCopyWithSymbolicTraits(regular, 100, nil, $0, $0) ?? regular }
    var glyph = CGGlyph(), zero = UniChar(48), size = CGSize.zero
    CTFontGetGlyphsForCharacters(regular, &zero, &glyph, 1)
    CTFontGetAdvancesForGlyphs(regular, .horizontal, &glyph, &size, 1)
    advance = size.width > 0 ? size.width : 60
  }

  func standIn(for point: UInt32, text: String) -> CTFont {
    lock.lock(); defer { lock.unlock() }
    if let known = fallback[point] { return known }
    let found = CTFontCreateForString(faces[0], text as CFString, CFRange(location: 0, length: text.utf16.count))
    if fallback.count < 4096 { fallback[point] = found }
    return found
  }
}

private struct Run { var glyphs: [CGGlyph] = [], places: [CGPoint] = [] }

private func paint(_ screen: Screen, width: Int, height: Int, fonts: Fonts) -> CGImage? {
  guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
  else { return nil }
  let whole = CGSize(width: width, height: height)
  let scale = min(whole.width / screen.size.width, whole.height / screen.size.height)
  let cell = CGSize(width: screen.cell.width * scale, height: screen.cell.height * scale)
  let left = (whole.width - CGFloat(screen.columns) * cell.width) / 2
  let top = (whole.height - CGFloat(screen.rows) * cell.height) / 2
  context.setFillColor(color(screen.background))
  context.fill(CGRect(origin: .zero, size: whole))
  func block(_ row: Int, _ first: Int, _ last: Int) -> CGRect { // whole pixels, so neighbours leave no seam
    let x = (left + CGFloat(first) * cell.width).rounded(), y = (top + CGFloat(row) * cell.height).rounded()
    return CGRect(x: x, y: whole.height - (top + CGFloat(row + 1) * cell.height).rounded(),
                  width: (left + CGFloat(last) * cell.width).rounded() - x, height: (top + CGFloat(row + 1) * cell.height).rounded() - y)
  }
  let size = 100 * cell.width / fonts.advance
  let faces = fonts.faces.map { CTFontCreateCopyWithAttributes($0, size, nil, nil) }
  let ascent = CTFontGetAscent(faces[0]), descent = CTFontGetDescent(faces[0])
  var runs: [UInt64: Run] = [:], odd: [(CTFont, CGGlyph, CGPoint, UInt32)] = [], lines: [(CGRect, UInt32)] = []
  screen.cells.withUnsafeBufferPointer { cells in
    for row in 0..<screen.rows {
      var column = 0
      while column < screen.columns { // backgrounds
        let value = cells[(row * screen.columns + column) * 3 + 2]
        var last = column + 1
        while last < screen.columns, cells[(row * screen.columns + last) * 3 + 2] == value { last += 1 }
        if value != screen.background { context.setFillColor(color(value)); context.fill(block(row, column, last)) }
        column = last
      }
      let baseline = whole.height - (top + CGFloat(row) * cell.height + (cell.height + ascent - descent) / 2)
      for column in 0..<screen.columns {
        let at = (row * screen.columns + column) * 3
        let text = cells[at], point = text & 0x1fffff
        guard point > 32, let scalar = Unicode.Scalar(point) else { continue }
        let ink = cells[at + 1], place = CGPoint(x: left + CGFloat(column) * cell.width, y: baseline)
        if text & Screen.underline != 0 { lines.append((CGRect(x: place.x, y: baseline - max(1, size * 0.12), width: cell.width, height: max(0.5, size * 0.06)), ink)) }
        if text & Screen.strike != 0 { lines.append((CGRect(x: place.x, y: baseline + size * 0.28, width: cell.width, height: max(0.5, size * 0.06)), ink)) }
        let style = Int(text >> 21 & 3), faint = text & Screen.faint != 0
        var units = Array(String(Character(scalar)).utf16), glyphs = [CGGlyph](repeating: 0, count: units.count)
        if CTFontGetGlyphsForCharacters(faces[style], &units, &glyphs, units.count) {
          let key = UInt64(ink & 0xffffff) | UInt64(style) << 32 | (faint ? 1 << 40 : 0)
          runs[key, default: Run()].glyphs.append(glyphs[0])
          runs[key]!.places.append(place)
        } else {
          let found = fonts.standIn(for: point, text: String(Character(scalar)))
          let fitted = CTFontCreateCopyWithAttributes(found, text & Screen.wide != 0 ? min(size, cell.width * 1.6) : size, nil, nil)
          if CTFontGetGlyphsForCharacters(fitted, &units, &glyphs, units.count) { odd.append((fitted, glyphs[0], place, ink)) }
        }
      }
    }
  }
  if let cursor = screen.cursor, cursor.row < screen.rows, cursor.column < screen.columns {
    context.setFillColor(color(cursor.color, alpha: 0.6))
    context.fill(block(cursor.row, cursor.column, cursor.column + 1))
  }
  context.setShouldSmoothFonts(false)
  for (key, run) in runs {
    context.setFillColor(color(UInt32(key & 0xffffff), alpha: key >> 40 != 0 ? 0.55 : 1))
    CTFontDrawGlyphs(faces[Int(key >> 32 & 3)], run.glyphs, run.places, run.glyphs.count, context)
  }
  for (font, glyph, place, ink) in odd {
    var glyph = glyph, place = place
    context.setFillColor(color(ink))
    CTFontDrawGlyphs(font, &glyph, &place, 1, context)
  }
  for (line, ink) in lines { context.setFillColor(color(ink)); context.fill(line) }
  return context.makeImage()
}

private let paintQueue = DispatchQueue(label: "kiwi.overview.paint", qos: .userInitiated, attributes: .concurrent)

// MARK: Layout

/// Cards keep their pane's shape and share one height, the largest at which everything fits.
private enum Layout {
  static let caption: CGFloat = 50, sections: CGFloat = 48, header: CGFloat = 30
  static let smallest: CGFloat = 88, narrowest: CGFloat = 104

  struct Result {
    var cards: [CGRect] = [], trays: [CGRect] = [], headers: [CGRect] = [], size = CGSize.zero
    mutating func add(_ other: Result, at offset: CGPoint) {
      cards += other.cards.map { $0.offsetBy(dx: offset.x, dy: offset.y) }
      trays += other.trays.map { $0.offsetBy(dx: offset.x, dy: offset.y) }
      headers += other.headers.map { $0.offsetBy(dx: offset.x, dy: offset.y) }
    }
  }

  /// Boxes in reading order, wrapped at a width.
  private static func flow(_ boxes: [Result], width: CGFloat, gap: CGFloat, lineGap: CGFloat, centered: Bool) -> Result {
    var lines: [[Int]] = [[]], used: CGFloat = 0
    for (index, box) in boxes.enumerated() {
      if !lines[lines.count - 1].isEmpty, used + gap + box.size.width > width { lines.append([]); used = 0 }
      used += (lines[lines.count - 1].isEmpty ? 0 : gap) + box.size.width
      lines[lines.count - 1].append(index)
    }
    let widths = lines.map { line in line.reduce(0) { $0 + boxes[$1].size.width } + gap * CGFloat(max(0, line.count - 1)) }
    var result = Result(), y: CGFloat = 0
    result.size.width = widths.max() ?? 0
    for (line, lineWidth) in zip(lines, widths) {
      var x = centered ? (result.size.width - lineWidth) / 2 : 0
      for index in line { result.add(boxes[index], at: CGPoint(x: x, y: y)); x += boxes[index].size.width + gap }
      y += (line.map { boxes[$0].size.height }.max() ?? 0) + lineGap
    }
    result.size.height = max(0, y - lineGap)
    return result
  }

  /// Windows, their tabs, and the shape (width over height) of each pane in a tab.
  static func place(_ windows: [[[CGFloat]]], height: CGFloat, width: CGFloat) -> Result {
    let roomy = min(1, max(0, (height - smallest) / 80)) // small cards sit closer together
    let gap = 16 + 12 * roomy, inner = 10 + 6 * roomy, tray = 7 + 5 * roomy
    let alone = windows.count == 1, split = windows.contains { $0.contains { $0.count > 1 } }
    let boxes = windows.map { tabs -> Result in
      let units = tabs.map { shapes -> Result in
        let cards = shapes.map { shape -> Result in
          let size = CGSize(width: min(width - 2 * tray, max(narrowest, (height * min(2.6, max(0.62, shape))).rounded())), height: height + caption)
          return Result(cards: [CGRect(origin: .zero, size: size)], size: size)
        }
        guard cards.count > 1 else { // level with the cards that sit in a tray
          var unit = Result(size: CGSize(width: cards[0].size.width, height: cards[0].size.height + (split ? 2 * tray : 0)))
          unit.add(cards[0], at: CGPoint(x: 0, y: split ? tray : 0))
          return unit
        }
        let inside = flow(cards, width: width - 2 * tray, gap: inner, lineGap: inner, centered: false)
        var unit = Result(size: CGSize(width: inside.size.width + 2 * tray, height: inside.size.height + 2 * tray))
        unit.trays = [CGRect(origin: .zero, size: unit.size)]
        unit.add(inside, at: CGPoint(x: tray, y: tray))
        return unit
      }
      let body = flow(units, width: width, gap: gap, lineGap: gap, centered: alone)
      guard !alone else { return body }
      var section = Result(size: CGSize(width: max(body.size.width, 190), height: body.size.height + header))
      section.headers = [CGRect(x: 0, y: 0, width: section.size.width, height: header)]
      section.add(body, at: CGPoint(x: 0, y: header))
      return section
    }
    return flow(boxes, width: width, gap: sections, lineGap: 20 + 18 * roomy, centered: true)
  }

  static func fit(_ windows: [[[CGFloat]]], in area: CGSize) -> Result {
    var height = min(area.height * 0.72, 560).rounded()
    while true {
      let result = place(windows, height: height, width: area.width)
      if result.size.height <= area.height || height <= smallest { return result }
      height = max(smallest, (height * 0.96).rounded(.down))
    }
  }
}

// MARK: Views

private struct Look { var symbol: String, tint: NSColor, word: String }
private func look(_ state: String) -> Look {
  switch state {
  case "waiting": return Look(symbol: "hand.raised.fill", tint: .systemOrange, word: "Waiting for you")
  case "failed": return Look(symbol: "xmark.octagon.fill", tint: .systemRed, word: "Failed")
  case "running": return Look(symbol: "play.circle.fill", tint: .systemBlue, word: "Running")
  case "done": return Look(symbol: "checkmark.circle.fill", tint: .systemGreen, word: "Finished")
  default: return Look(symbol: "terminal", tint: .secondaryLabelColor, word: "")
  }
}

private func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight, tint: NSColor, mark: NSColor = .white) -> NSImage? {
  NSImage(systemSymbolName: name, accessibilityDescription: nil)?
    .withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: name.hasSuffix(".fill") && name != "hand.raised.fill" ? [mark, tint] : [tint])))
}

private class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Two lines under a card: what it is and for how long, then where and which command.
private final class CaptionView: FlippedView {
  var pane: Pane? { didSet { if pane != oldValue { needsDisplay = true } } }
  override func draw(_ dirty: NSRect) {
    guard let pane else { return }
    let look = look(pane.state), clip = NSMutableParagraphStyle(), middle = NSMutableParagraphStyle()
    clip.lineBreakMode = .byTruncatingTail; middle.lineBreakMode = .byTruncatingTail
    if let icon = symbol(look.symbol, size: 12.5, weight: .semibold, tint: look.tint) {
      icon.draw(in: NSRect(x: 2 + (16 - icon.size.width) / 2, y: 9 + (17 - icon.size.height) / 2, width: icon.size.width, height: icon.size.height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    var right = bounds.width - 2
    let tight = bounds.width < 140 // the title needs the first line
    if !pane.time.isEmpty, !tight {
      let time = NSAttributedString(string: pane.time, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: pane.state == "idle" ? kiwiFaint : pane.state == "running" ? .secondaryLabelColor : look.tint])
      let size = time.size()
      time.draw(at: NSPoint(x: right - size.width, y: 10))
      right -= size.width + 8
    }
    NSAttributedString(string: pane.title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
      .paragraphStyle: clip]).draw(in: NSRect(x: 24, y: 9, width: max(0, right - 24), height: 17))
    let asks = pane.state == "waiting" && !pane.note.isEmpty
    let detail = ((tight ? [pane.time] : []) + (asks ? [pane.note, pane.place] : [pane.place, pane.command])).filter { !$0.isEmpty && $0 != pane.title }.joined(separator: "  ·  ")
    NSAttributedString(string: detail, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: asks ? .medium : .regular),
      .foregroundColor: asks ? NSColor.labelColor : .secondaryLabelColor, .paragraphStyle: middle]).draw(in: NSRect(x: 24, y: 28, width: max(0, bounds.width - 26), height: 16))
  }
}

private final class HeaderView: FlippedView {
  var group = Group(title: "", detail: "") { didSet { if group != oldValue { needsDisplay = true } } }
  override func draw(_ dirty: NSRect) {
    if let icon = symbol(group.title == "Quick Terminal" ? "rectangle.topthird.inset.filled" : "macwindow", size: 13, weight: .medium, tint: .secondaryLabelColor) {
      icon.draw(in: NSRect(x: 3, y: 5 + (17 - icon.size.height) / 2, width: icon.size.width, height: icon.size.height), from: .zero, operation: .sourceOver,
                fraction: 1, respectFlipped: true, hints: nil)
    }
    let clip = NSMutableParagraphStyle(); clip.lineBreakMode = .byTruncatingTail
    let text = NSMutableAttributedString(string: group.title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
    text.append(NSAttributedString(string: "   " + group.detail, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor]))
    text.addAttribute(.paragraphStyle, value: clip, range: NSRange(location: 0, length: text.length))
    text.draw(in: NSRect(x: 26, y: 5, width: max(0, bounds.width - 28), height: 18))
  }
}

private final class CardView: FlippedView, KiwiRestyled {
  var pane: Pane
  weak var owner: OverviewView?
  /// The part that flies between its place in the window and its place here.
  let flight = CALayer()
  private let shade = CALayer(), picture = CALayer(), rim = CALayer(), ring = CALayer(), badge = CALayer()
  let caption = CaptionView()
  var screen: Screen? { didSet { repaint() } }
  var source: CGRect? // in the content's coordinates
  var selected = false { didSet { if selected != oldValue { restyle() } } }
  private var painting = false, stale = false, painted = CGSize.zero, badgeText = ""
  private let finishedLock = NSLock()
  private var finished: CGImage?

  var thumbnail: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: max(1, bounds.height - Layout.caption)) }
  var shape: CGFloat { screen.map { $0.size.width / $0.size.height } ?? 1.6 }

  init(_ pane: Pane, owner: OverviewView) {
    self.pane = pane; self.owner = owner
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = false
    for part in [shade, ring, picture, rim, badge] { flight.addSublayer(part) }
    layer?.addSublayer(flight)
    addSubview(caption)
    caption.wantsLayer = true
    picture.masksToBounds = true
    picture.contentsGravity = .resize
    picture.minificationFilter = .trilinear
    caption.pane = pane
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
  }
  required init?(coder: NSCoder) { nil }

  func update(_ pane: Pane) {
    guard pane != self.pane else { return }
    let restyles = pane.state != self.pane.state || pane.note != self.pane.note
    self.pane = pane
    caption.pane = pane
    if restyles { restyle() }
  }

  func arrange() {
    let area = thumbnail, radius = min(12, area.height * 0.06)
    flight.bounds = CGRect(origin: .zero, size: area.size)
    flight.position = CGPoint(x: area.midX, y: area.midY)
    for part in [shade, picture, rim] { part.frame = flight.bounds; part.cornerRadius = radius; part.cornerCurve = .continuous }
    ring.frame = flight.bounds.insetBy(dx: -5, dy: -5)
    ring.cornerRadius = radius + 5; ring.cornerCurve = .continuous
    shade.shadowPath = CGPath(roundedRect: flight.bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    caption.frame = CGRect(x: 0, y: area.maxY, width: bounds.width, height: Layout.caption)
    restyle()
    if painted != area.size { repaint() }
  }

  func kiwiRestyle() { restyle() }
  func restyle() {
    guard bounds.width > 0 else { return }
    let waiting = pane.state == "waiting", dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    effectiveAppearance.performAsCurrentDrawingAppearance {
      shade.backgroundColor = screen.map { color($0.background) } ?? NSColor.windowBackgroundColor.cgColor
      shade.shadowColor = waiting ? NSColor.systemOrange.cgColor : NSColor.black.cgColor
      shade.shadowOpacity = waiting ? 0.55 : dark ? 0.5 : 0.22
      shade.shadowRadius = waiting ? 16 : 12
      shade.shadowOffset = CGSize(width: 0, height: waiting ? 0 : 5)
      rim.borderWidth = (waiting ? 2.5 : pane.state == "failed" ? 1.5 : 1) + (KiwiDisplay.contrast ? 1 : 0)
      rim.borderColor = waiting ? NSColor.systemOrange.cgColor : pane.state == "failed" ? NSColor.systemRed.withAlphaComponent(0.75).cgColor
        : KiwiDisplay.contrast ? kiwiHairline.cgColor : (dark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.14)).cgColor
      ring.borderWidth = selected ? (KiwiDisplay.contrast ? 5 : 3.5) : 0
      ring.borderColor = NSColor.controlAccentColor.cgColor
      picture.backgroundColor = shade.backgroundColor
    }
    restyleBadge()
  }

  /// A capsule on the thumbnail for what needs the user, with the program's own words.
  private func restyleBadge() {
    let words = look(pane.state)
    guard pane.state == "waiting" || pane.state == "failed" || pane.state == "done" else { badge.isHidden = true; badgeText = ""; return }
    let text = pane.note.isEmpty || pane.state == "waiting" ? (thumbnail.width < 150 && pane.state == "waiting" ? "Waiting" : words.word) : pane.note
    let area = thumbnail, scale = owner?.pixelScale ?? 2, key = "\(text)|\(area.width)|\(pane.state)|\(scale)"
    guard key != badgeText else { return }
    badgeText = key
    badge.isHidden = area.width < 90
    let ink: NSColor = pane.state == "waiting" ? .black : .white
    // Orange with black and dark red with white both read well over any terminal colors.
    let fill: NSColor = pane.state == "waiting" ? NSColor(srgbRed: 1, green: 0.62, blue: 0.04, alpha: 1)
      : pane.state == "failed" ? NSColor(srgbRed: 0.8, green: 0.13, blue: 0.13, alpha: 1) : NSColor(srgbRed: 0.09, green: 0.5, blue: 0.23, alpha: 1)
    let icon = symbol(words.symbol, size: 11, weight: .bold, tint: ink, mark: fill), clip = NSMutableParagraphStyle()
    clip.lineBreakMode = .byTruncatingTail
    let label = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: ink, .paragraphStyle: clip])
    let size = CGSize(width: min(area.width - 16, ceil(label.size().width) + 37), height: 24)
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    fill.setFill()
    NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 12, yRadius: 12).fill()
    if let icon { icon.draw(in: CGRect(x: 9 + (14 - icon.size.width) / 2, y: (size.height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height)) }
    label.draw(with: CGRect(x: 27, y: 7.5, width: size.width - 36, height: 15), options: [])
    NSGraphicsContext.restoreGraphicsState()
    badge.contents = bitmap.cgImage
    badge.contentsScale = scale
    badge.frame = CGRect(x: 8, y: area.height - size.height - 8, width: size.width, height: size.height)
  }

  // MARK: thumbnail

  private func repaint() {
    guard let screen, let owner, bounds.width > 0 else { return }
    if painting { stale = true; return }
    painting = true; stale = false
    let area = thumbnail.size, scale = owner.pixelScale, fonts = owner.fonts
    painted = area
    owner.paints.enter()
    paintQueue.async { [weak self] in
      let image = paint(screen, width: Int(area.width * scale), height: Int(area.height * scale), fonts: fonts)
      if let self { self.finishedLock.lock(); self.finished = image; self.finishedLock.unlock() }
      owner.paints.leave()
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.showPainted() } }
    }
  }

  func showPainted() {
    finishedLock.lock(); let image = finished; finished = nil; finishedLock.unlock()
    guard let image else { return }
    painting = false
    CATransaction.begin(); CATransaction.setDisableActions(true)
    picture.contents = image
    CATransaction.commit()
    if stale { repaint() }
  }

  // MARK: motion

  /// The transform that puts the thumbnail over `rect`, in the content's coordinates.
  func placement(over rect: CGRect) -> CATransform3D {
    let here = thumbnail.offsetBy(dx: frame.minX, dy: frame.minY)
    guard here.width > 0, here.height > 0 else { return CATransform3DIdentity }
    return CATransform3DScale(CATransform3DMakeTranslation(rect.midX - here.midX, rect.midY - here.midY, 0), rect.width / here.width, rect.height / here.height, 1)
  }

  /// Where this card is on its way in: 0 in its window, 1 in the overview.
  func pose(_ progress: CGFloat, still: Bool) -> (transform: CATransform3D, opacity: Float) {
    let here = thumbnail.offsetBy(dx: frame.minX, dy: frame.minY)
    if still || progress >= 1 { return (CATransform3DIdentity, Float(progress)) }
    guard let from = source else { return (placement(over: here.insetBy(dx: here.width * 0.06 * (1 - progress), dy: here.height * 0.06 * (1 - progress))), Float(progress)) }
    func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
    return (placement(over: CGRect(x: between(from.minX, here.minX), y: between(from.minY, here.minY),
                                   width: between(from.width, here.width), height: between(from.height, here.height))), 1)
  }

  func move(to transform: CATransform3D, opacity: Float, details: Float, duration: CFTimeInterval, curve: CAMediaTimingFunction) {
    func animate(_ layer: CALayer, _ path: String, to value: Any) {
      if duration > 0 {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = (layer.animation(forKey: path) != nil ? layer.presentation() : layer)?.value(forKeyPath: path)
        animation.duration = duration; animation.timingFunction = curve
        layer.add(animation, forKey: path)
      } else { layer.removeAnimation(forKey: path) }
      layer.setValue(value, forKeyPath: path)
    }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    animate(flight, "transform", to: transform)
    animate(flight, "opacity", to: opacity)
    if let words = caption.layer { animate(words, "opacity", to: details) }
    animate(badge, "opacity", to: details)
    animate(ring, "opacity", to: details)
    CATransaction.commit()
  }

  // MARK: VoiceOver

  override func accessibilityLabel() -> String? { pane.label }
  override func accessibilityHelp() -> String? { "Goes to this pane. Arrow keys choose, or press Return" }
  override func isAccessibilitySelected() -> Bool { selected }
  override func accessibilityPerformPress() -> Bool { owner?.choose(self); return owner != nil }
}

private final class OverviewView: FlippedView, NSTextFieldDelegate, KiwiRestyled {
  let fonts: Fonts
  let paints = DispatchGroup()
  var pixelScale: CGFloat = 2
  var onChoose: ((Int32) -> Void)?, onCancel: (() -> Void)?
  let backdrop = NSVisualEffectView()
  private let scroll = NSScrollView(), body = FlippedView(), bar = FlippedView(), field = NSTextField(), glass = NSImageView(), counts = NSTextField(labelWithString: "")
  private let nothing = NSTextField(labelWithString: "")
  private var trays: [CALayer] = [], headers: [HeaderView] = []
  private(set) var cards: [Int32: CardView] = [:]
  private var content = Content(), shown: [CardView] = [] // in reading order
  private(set) var selection: Int32 = 0
  private var progress: CGFloat = 0
  var margins = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) { didSet { needsLayout = true } }
  private var still: Bool { KiwiDisplay.still }
  private var pointer: NSPoint?

  init(fonts: Fonts) {
    self.fonts = fonts
    super.init(frame: .zero)
    wantsLayer = true
    backdrop.material = .fullScreenUI; backdrop.blendingMode = .behindWindow; backdrop.state = .active
    addSubview(backdrop)
    scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.automaticallyAdjustsContentInsets = false
    scroll.borderType = .noBorder
    body.wantsLayer = true
    scroll.documentView = body
    addSubview(scroll)
    bar.wantsLayer = true
    bar.layer?.cornerRadius = 19; bar.layer?.cornerCurve = .continuous; bar.layer?.borderWidth = 1
    field.isBordered = false; field.isBezeled = false; field.drawsBackground = false; field.focusRingType = .none
    field.font = .systemFont(ofSize: 15); field.placeholderString = "Filter panes"; field.delegate = self
    field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true
    kiwiName(field, "Filter panes", "Arrow keys choose a pane. Return goes to it, Escape closes")
    glass.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
    glass.contentTintColor = .secondaryLabelColor
    kiwiDecoration(glass)
    bar.addSubview(glass); bar.addSubview(field)
    addSubview(bar)
    counts.font = .systemFont(ofSize: 12); counts.alignment = .center
    addSubview(counts)
    nothing.font = .systemFont(ofSize: 17, weight: .medium); nothing.textColor = .secondaryLabelColor; nothing.alignment = .center; nothing.isHidden = true
    addSubview(nothing)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Pane overview")
  }
  required init?(coder: NSCoder) { nil }

  var query: String {
    get { field.stringValue }
    set { field.stringValue = newValue; filter() }
  }
  func takeFocus() { window?.makeFirstResponder(field) }

  // MARK: content

  func update(_ new: Content) {
    guard new != content else { return }
    let moved = new.panes.map { [Int($0.id), $0.group, $0.tab] } != content.panes.map { [Int($0.id), $0.group, $0.tab] } || new.groups.count != content.groups.count
    let known = Set(new.panes.map(\.id))
    content = new
    for (id, card) in cards where !known.contains(id) { card.removeFromSuperview(); cards[id] = nil }
    for pane in new.panes {
      if let card = cards[pane.id] { card.update(pane) } else {
        let card = CardView(pane, owner: self)
        cards[pane.id] = card
        body.addSubview(card)
      }
    }
    if selection == 0 { select(new.panes.first(where: \.current)?.id ?? new.panes.first?.id ?? 0, speak: false) }
    if moved || !query.isEmpty { filter() } else { for (header, group) in zip(headers, visibleGroups().map { content.groups[$0] }) { header.group = group } }
    tally()
  }

  private func tally() {
    let waiting = content.panes.filter { $0.state == "waiting" }.count, failed = content.panes.filter { $0.state == "failed" }.count
    let line = NSMutableAttributedString(string: (shown.count < content.panes.count ? "\(shown.count) of " : "") + (content.panes.count == 1 ? "1 pane" : "\(content.panes.count) panes"), attributes: [.foregroundColor: NSColor.secondaryLabelColor])
    if waiting > 0 { line.append(NSAttributedString(string: "   ·   \(waiting) waiting for you", attributes: [.foregroundColor: NSColor.systemOrange, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])) }
    if failed > 0 { line.append(NSAttributedString(string: "   ·   \(failed) failed", attributes: [.foregroundColor: NSColor.systemRed])) }
    if waiting > 0 { line.append(NSAttributedString(string: "   ·   Tab to jump", attributes: [.foregroundColor: kiwiFaint])) }
    let center = NSMutableParagraphStyle(); center.alignment = .center
    line.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: line.length))
    if counts.attributedStringValue != line { counts.attributedStringValue = line }
  }

  private func matches(_ pane: Pane) -> Bool {
    let text = pane.searchText
    return query.split(separator: " ").allSatisfy { text.localizedStandardContains($0) }
  }
  private func visibleGroups() -> [Int] { shown.reduce(into: []) { if $0.last != $1.pane.group { $0.append($1.pane.group) } } }

  private var typing = false
  /// Show the panes that match and let them glide to their new places.
  func filter() {
    typing = true; defer { typing = false }
    let before = Dictionary(uniqueKeysWithValues: shown.map { ($0.pane.id, $0.thumbnail.offsetBy(dx: $0.frame.minX, dy: $0.frame.minY)) })
    shown = content.panes.filter(matches).compactMap { cards[$0.id] }
    let ids = Set(shown.map(\.pane.id))
    for (id, card) in cards { card.isHidden = !ids.contains(id) }
    nothing.stringValue = content.panes.isEmpty ? "No panes are open" : "No panes match “\(query)”"
    nothing.isHidden = !shown.isEmpty
    if !ids.contains(selection), let first = shown.first(where: { $0.pane.state == "waiting" }) ?? shown.first { select(first.pane.id, speak: true) }
    arrange()
    tally()
    if progress >= 1 { kiwiSaySoon("overview", shown.isEmpty ? nothing.stringValue : "\(shown.count) of \(content.panes.count) panes. \(selected?.pane.label ?? "")") }
    guard progress >= 1, window != nil else { return }
    let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
    for card in shown where !still {
      if let old = before[card.pane.id] {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        card.flight.removeAllAnimations(); card.flight.transform = card.placement(over: old)
        CATransaction.commit()
        card.move(to: CATransform3DIdentity, opacity: 1, details: 1, duration: 0.28, curve: curve)
      } else {
        CATransaction.begin(); CATransaction.setDisableActions(true); card.flight.opacity = 0; CATransaction.commit()
        card.move(to: CATransform3DIdentity, opacity: 1, details: 1, duration: 0.2, curve: curve)
      }
    }
  }

  override func layout() {
    super.layout()
    arrange()
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    tint()
  }

  func kiwiRestyle() { tint() }
  private func tint() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, lines = KiwiDisplay.contrast
      bar.layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.7)).cgColor
      bar.layer?.borderColor = lines ? kiwiHairline.cgColor : (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.1)).cgColor
      for tray in trays {
        tray.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.05)).cgColor
        tray.borderColor = lines ? kiwiHairline.cgColor : (dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)).cgColor
      }
    }
    for card in cards.values { card.restyle() }
  }

  private func arrange() {
    guard bounds.width > 0 else { return }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    backdrop.frame = bounds
    scroll.frame = bounds
    let wide = min(380, bounds.width - 80), middle = bounds.midX, top = margins.top + 26
    bar.frame = CGRect(x: middle - wide / 2, y: top, width: wide, height: 38)
    glass.frame = CGRect(x: 13, y: 9, width: 20, height: 20)
    field.frame = CGRect(x: 40, y: 9, width: wide - 56, height: 20)
    counts.frame = CGRect(x: middle - 300, y: top + 47, width: 600, height: 17)
    let above = top + 88, below = margins.bottom + 34, side: CGFloat = 56
    let area = CGSize(width: max(240, bounds.width - margins.left - margins.right - 2 * side), height: max(160, bounds.height - above - below))
    nothing.frame = CGRect(x: 40, y: above + area.height * 0.4, width: bounds.width - 80, height: 26)

    var windows: [[[CGFloat]]] = [], last: (Int, Int)?
    for card in shown {
      if last?.0 != card.pane.group { windows.append([]) }
      if last?.0 != card.pane.group || last?.1 != card.pane.tab { windows[windows.count - 1].append([]) }
      windows[windows.count - 1][windows[windows.count - 1].count - 1].append(card.shape)
      last = (card.pane.group, card.pane.tab)
    }
    let plan = windows.isEmpty ? Layout.Result() : Layout.fit(windows, in: area)
    let origin = CGPoint(x: margins.left + (bounds.width - margins.left - margins.right - plan.size.width) / 2, y: above + max(0, (area.height - plan.size.height) / 2.3))
    body.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, above + plan.size.height + below))
    for (card, frame) in zip(shown, plan.cards) { card.frame = frame.offsetBy(dx: origin.x, dy: origin.y).integral; card.arrange() }
    while trays.count > plan.trays.count { trays.removeLast().removeFromSuperlayer() }
    while trays.count < plan.trays.count {
      let tray = CALayer(); tray.cornerRadius = 18; tray.cornerCurve = .continuous; tray.borderWidth = 1; tray.zPosition = -1
      body.layer?.addSublayer(tray); trays.append(tray)
    }
    for (tray, frame) in zip(trays, plan.trays) { tray.frame = frame.offsetBy(dx: origin.x, dy: origin.y) }
    while headers.count > plan.headers.count { headers.removeLast().removeFromSuperview() }
    while headers.count < plan.headers.count { let header = HeaderView(); header.wantsLayer = true; headers.append(header); body.addSubview(header, positioned: .below, relativeTo: nil) }
    for ((header, frame), group) in zip(zip(headers, plan.headers), visibleGroups()) {
      header.frame = frame.offsetBy(dx: origin.x, dy: origin.y)
      header.group = content.groups.indices.contains(group) ? content.groups[group] : Group(title: "", detail: "")
      header.setAccessibilityElement(true); header.setAccessibilityRole(.staticText); header.setAccessibilityLabel(header.group.title + ", " + header.group.detail)
    }
    body.setAccessibilityChildren(shown)
    tint()
  }

  // MARK: selection

  var selected: CardView? { cards[selection] }

  func select(_ id: Int32, speak: Bool) {
    guard id != selection else { return }
    cards[selection]?.selected = false
    selection = id
    guard let card = cards[id] else { return }
    card.selected = true
    guard speak else { return }
    let extra = CGFloat(20)
    body.scrollToVisible(card.frame.insetBy(dx: -extra, dy: -extra).offsetBy(dx: 0, dy: card.frame.minY < scroll.documentVisibleRect.midY ? -80 : 0))
    if NSApp.currentEvent?.type == .keyDown, !typing { kiwiSay(card.pane.label, urgent: true) } // the keyboard stays in the field, so VoiceOver has to be told
  }

  func step(_ dx: Int, _ dy: Int) {
    guard let index = shown.firstIndex(where: { $0.pane.id == selection }) else { if let first = shown.first { select(first.pane.id, speak: true) }; return }
    if dx != 0 { select(shown[min(shown.count - 1, max(0, index + dx))].pane.id, speak: true); return }
    let here = shown[index].frame
    // The nearest row in that direction, then the card most nearly above or below.
    let rows = shown.filter { dy > 0 ? $0.frame.minY > here.maxY - 1 : $0.frame.maxY < here.minY + 1 }
    guard let edge = dy > 0 ? rows.map(\.frame.minY).min() : rows.map(\.frame.maxY).max() else { return }
    let row = rows.filter { abs((dy > 0 ? $0.frame.minY : $0.frame.maxY) - edge) < 60 }
    if let next = row.min(by: { abs($0.frame.midX - here.midX) < abs($1.frame.midX - here.midX) }) { select(next.pane.id, speak: true) }
  }

  /// The next pane that waits for the user, or simply the next one.
  func hop(_ direction: Int) {
    let waiting = shown.filter { $0.pane.state == "waiting" }, ring = waiting.isEmpty ? shown : waiting
    guard !ring.isEmpty else { return }
    let index = ring.firstIndex { $0.pane.id == selection }
    select(ring[((index ?? (direction > 0 ? -1 : 0)) + direction + ring.count) % ring.count].pane.id, speak: true)
  }

  func choose(_ card: CardView) { select(card.pane.id, speak: false); onChoose?(card.pane.id) }

  func controlTextDidChange(_ note: Notification) { filter() }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(moveLeft(_:)): step(-1, 0)
    case #selector(moveRight(_:)): step(1, 0)
    case #selector(moveUp(_:)): step(0, -1)
    case #selector(moveDown(_:)): step(0, 1)
    case #selector(insertTab(_:)): hop(1)
    case #selector(insertBacktab(_:)): hop(-1)
    case #selector(insertNewline(_:)): if let card = selected, !card.isHidden { onChoose?(card.pane.id) } else { NSSound.beep() }
    case #selector(cancelOperation(_:)): onCancel?()
    default: return false
    }
    return true
  }

  // MARK: pointer

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    return hit.isDescendant(of: bar) || hit is NSScroller ? hit : self
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
  }
  private func card(under event: NSEvent) -> CardView? {
    let point = body.convert(event.locationInWindow, from: nil)
    return shown.first { $0.frame.insetBy(dx: -6, dy: -6).contains(point) }
  }
  override func mouseMoved(with event: NSEvent) {
    let moved = pointer.map { hypot($0.x - event.locationInWindow.x, $0.y - event.locationInWindow.y) > 3 } ?? false
    if pointer == nil || moved { pointer = event.locationInWindow }
    guard moved, progress >= 1, let card = card(under: event), card.pane.id != selection else { return }
    select(card.pane.id, speak: false)
  }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    guard progress >= 1 else { return }
    if let card = card(under: event) { choose(card) } else if event.clickCount == 1 { onCancel?() }
  }
  override func scrollWheel(with event: NSEvent) { if body.frame.height > bounds.height { scroll.scrollWheel(with: event) } }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  // MARK: motion

  func setSource(_ id: Int32, _ rect: CGRect?) { cards[id]?.source = rect.map { body.convert($0, from: nil) } }

  /// Follow the fingers, or go the rest of the way in `duration`.
  func move(to progress: CGFloat, duration: CFTimeInterval = 0, onto chosen: Int32 = 0, then done: (() -> Void)? = nil) {
    self.progress = progress
    let curve = progress >= 1 ? CAMediaTimingFunction(controlPoints: 0.16, 0.95, 0.3, 1) : CAMediaTimingFunction(controlPoints: 0.3, 0.05, 0.2, 1)
    let details = max(0, progress * 2 - 1)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if let done { CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } } }
    for card in shown {
      let pose = chosen != 0 && card.pane.id != chosen ? (CATransform3DIdentity, Float(progress)) : card.pose(progress, still: still)
      card.layer?.zPosition = chosen == card.pane.id ? 3 : card.pane.current ? 2 : card.source != nil ? 1 : 0
      card.move(to: pose.0, opacity: pose.1, details: Float(details), duration: duration, curve: curve)
    }
    let faded = [bar.layer, counts.layer ?? counts.layer, nothing.layer] + trays + headers.map(\.layer)
    for case let layer? in faded {
      if duration > 0 {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity; fade.duration = duration * 0.7
        layer.add(fade, forKey: "opacity")
      } else { layer.removeAnimation(forKey: "opacity") }
      layer.opacity = Float(details)
    }
    CATransaction.commit()
    if duration > 0 {
      NSAnimationContext.runAnimationGroup { context in context.duration = duration * 0.85; context.timingFunction = curve; backdrop.animator().alphaValue = progress }
    } else { backdrop.alphaValue = progress }
  }

  func showPainted() { for card in cards.values { card.showPainted() } }
}

// MARK: The panel

@objc(KiwiOverviewPanel) final class KiwiOverviewPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  @objc private func toggled(_ sender: Any?) { MainActor.assumeIsolated { overview.cancel() } }
  /// Whether this is the shortcut of the overview's own item in the menu bar, which closes it again.
  private func toggles(_ event: NSEvent) -> Bool {
    func find(_ menu: NSMenu?) -> NSMenuItem? {
      for item in menu?.items ?? [] {
        if item.tag == 90, item.action == Selector(("invokeAction:")) { return item }
        if let found = item.submenu.flatMap({ find($0) }) { return found }
      }
      return nil
    }
    guard let item = find(NSApp.mainMenu), !item.keyEquivalent.isEmpty else { return false }
    let menu = NSMenu(), copy = NSMenuItem(title: "", action: #selector(toggled(_:)), keyEquivalent: item.keyEquivalent)
    copy.keyEquivalentModifierMask = item.keyEquivalentModifierMask
    copy.target = self
    menu.addItem(copy)
    return menu.performKeyEquivalent(with: event) // AppKit knows every keyboard layout
  }
  /// The menu acts on the pane behind the overview, so only what makes sense here reaches it.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown, isKeyWindow else { return super.performKeyEquivalent(with: event) }
    if toggles(event) { return true }
    let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
    guard flags.contains(.command) else { return super.performKeyEquivalent(with: event) }
    let editor = firstResponder as? NSText
    switch (flags, event.charactersIgnoringModifiers?.lowercased() ?? "") {
    case (.command, "w"), (.command, "."): MainActor.assumeIsolated { overview.cancel() }
    case (.command, "q"), (.command, "h"), (.command, ","): MainActor.assumeIsolated { overview.cancel() }; return false // and what the menu says
    case (.command, "a"): editor?.selectAll(nil)
    case (.command, "c"): editor?.copy(nil)
    case (.command, "x"): editor?.cut(nil)
    case (.command, "v"): editor?.paste(nil)
    case _ where [51, 117, 123, 124, 125, 126].contains(event.keyCode): editor?.interpretKeyEvents([event]) // Delete and arrows
    default: if editor == nil || !super.performKeyEquivalent(with: event) { NSSound.beep() }
    }
    return true
  }
}

@MainActor private final class Overview: NSObject, NSWindowDelegate {
  enum Phase { case hidden, preparing, moving, open, choosing, closing }
  var phase = Phase.hidden
  var panel: KiwiOverviewPanel?, view: OverviewView?
  weak var origin: NSWindow?
  private var events: [(Int32, Int32)] = []
  var monitor: Any?
  // The pinch in progress: how far the fingers came together, and whether it is ours yet.
  private var travel: CGFloat = 0, speed: CGFloat = 0, engaged = false, pinching = false, letGo: Bool?
  private static let threshold: CGFloat = 0.06, reach: CGFloat = 0.42

  func post(_ kind: Int32, _ pane: Int32 = 0) { events.append((kind, pane)); wakeLua() }
  func take() -> (Int32, Int32)? { events.isEmpty ? nil : events.removeFirst() }

  var still: Bool { KiwiDisplay.still }

  func begin(_ window: NSWindow?, fonts: Fonts) {
    let view = OverviewView(fonts: fonts)
    view.onChoose = { [weak self] id in self?.chosen(id) }
    view.onCancel = { [weak self] in self?.cancel() }
    self.view = view
    origin = window
    phase = .preparing
    guard let screen = window?.screen ?? NSScreen.main else { return }
    let panel = KiwiOverviewPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.isReleasedWhenClosed = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) // above the quick terminal, below the menu bar and Dock
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle, .transient]
    panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
    panel.hidesOnDeactivate = false; panel.isMovable = false; panel.animationBehavior = .none; panel.isExcludedFromWindowsMenu = true
    panel.appearance = window?.effectiveAppearance
    panel.title = "Pane Overview"
    panel.setAccessibilityTitle("Pane Overview")
    panel.contentView = view
    panel.setFrame(screen.frame, display: false)
    view.pixelScale = screen.backingScaleFactor
    let clear = screen.visibleFrame, all = screen.frame
    view.margins = NSEdgeInsets(top: all.maxY - clear.maxY, left: clear.minX - all.minX, bottom: clear.minY - all.minY, right: all.maxX - clear.maxX)
    self.panel = panel
  }

  /// Where a pane sits on the display, if it can be seen there.
  func place(_ id: Int32, _ window: NSWindow?, _ rect: CGRect) {
    guard let view, let panel, let window, let inside = window.contentView, window.isVisible, !window.isMiniaturized, window.isOnActiveSpace,
          window.tabGroup?.selectedWindow ?? window === window, rect.width > 0 else { view?.setSource(id, nil); return }
    let flipped = CGRect(x: rect.minX, y: inside.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    let onDisplay = window.convertToScreen(inside.convert(inside.isFlipped ? rect : flipped, to: nil))
    view.setSource(id, panel.convertFromScreen(onDisplay))
  }

  func present(following fingers: Bool) {
    guard let view, let panel, phase == .preparing else { return }
    view.layoutSubtreeIfNeeded()
    _ = view.paints.wait(timeout: .now() + 0.08) // a card without its picture would flash
    view.showPainted()
    phase = .moving
    view.move(to: 0)
    panel.delegate = self
    panel.orderFrontRegardless()
    panel.makeKey()
    view.takeFocus()
    if fingers, let stay = letGo { letGo = nil; settle(open: stay) }
    else if fingers, pinching { if still { settle(open: true) } else { follow() } }
    else { settle(open: true) }
  }

  func settle(open: Bool, onto pane: Int32 = 0) {
    guard let view else { return }
    phase = open ? .moving : pane != 0 ? .choosing : .closing
    if !open { panel?.ignoresMouseEvents = true }
    view.move(to: open ? 1 : 0, duration: still ? 0.16 : open ? 0.4 : 0.3, onto: pane) { [weak self, weak view] in
      guard let self, self.view === view else { return }
      if open { if self.phase == .moving { self.phase = .open } } else if self.phase == .closing || self.phase == .choosing { self.finish() }
    }
  }

  func finish() {
    let panel = panel
    phase = .hidden
    self.panel = nil; view = nil
    panel?.delegate = nil
    panel?.orderOut(nil)
    panel?.contentView = nil
    panel?.close()
    post(3)
  }

  func chosen(_ id: Int32) {
    guard phase == .open || phase == .moving else { return }
    phase = .choosing
    post(2, id)
  }

  /// Go back to where the user was.
  func cancel() {
    guard phase == .open || phase == .moving else { return }
    settle(open: false)
    if panel?.isKeyWindow == true, let origin, origin.isVisible { origin.makeKey() } // typing goes there at once
  }

  func windowDidResignKey(_ note: Notification) { if phase == .open || phase == .moving { settle(open: false) } }

  // MARK: pinch

  /// Whether the overview takes this part of a gesture.
  func pinched(_ amount: CGFloat, _ part: NSEvent.Phase) -> Bool {
    if part == .began || (part == [] && !pinching) { travel = 0; speed = 0; engaged = false; pinching = true; letGo = nil }
    guard pinching else { return engaged }
    travel += amount
    speed = speed * 0.5 + amount * 0.5
    let shown = phase != .hidden && phase != .preparing
    if !engaged {
      if phase == .hidden, travel < -Self.threshold { engaged = true; post(1) }
      else if phase == .open, travel > Self.threshold { engaged = true }
    }
    let over = part == .ended || part == .cancelled
    guard engaged else { if over { pinching = false }; return shown }
    if shown, !still, phase == .moving || phase == .open { follow() }
    if over {
      pinching = false; engaged = false
      let opening = travel < 0, far = min(1, max(0, (abs(travel) - Self.threshold) / Self.reach))
      let open = part == .cancelled ? !opening : opening ? far > 0.4 || speed < -0.012 : !(far > 0.4 || speed > 0.012)
      if phase == .hidden || phase == .preparing { letGo = open } else if open { settle(open: true) } else { phase = .open; cancel() }
    }
    return true
  }

  private func follow() {
    let far = min(1, max(0, (abs(travel) - Self.threshold) / Self.reach))
    phase = .moving
    view?.move(to: travel < 0 ? far : 1 - far)
  }
}
@MainActor private let overview = Overview()

// MARK: Called from Lua

private func window(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? {
  pointer.flatMap { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? NSWindow }
}

/// Open on a pinch, or stop.
@MainActor @_cdecl("kiwi_overview_watch_pinch")
public func kiwi_overview_watch_pinch(_ wanted: Int32) {
  if wanted == 0 { overview.monitor.map(NSEvent.removeMonitor); overview.monitor = nil; return }
  guard overview.monitor == nil else { return }
  overview.monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
    nonisolated(unsafe) let pinch = event
    let ours = MainActor.assumeIsolated { () -> Bool in
      guard let target = pinch.window, NSApp.modalWindow == nil, target.attachedSheet == nil,
            target is KiwiOverviewPanel || target is KiwiQuickPanel || NSStringFromClass(type(of: target)) == "GLFWWindow" else { return false }
      return overview.pinched(pinch.magnification, pinch.phase)
    }
    return ours ? nil : event
  }
}

/// The next thing the user did: 0 nothing, 1 pinched, 2 chose the pane, 3 the overview is gone.
@MainActor @_cdecl("kiwi_overview_take")
public func kiwi_overview_take(_ pane: UnsafeMutablePointer<Int32>) -> Int32 {
  guard let event = overview.take() else { return 0 }
  pane.pointee = event.1
  return event.0
}

/// Start building an overview on this window's display. Returns 0 if one is already up.
@MainActor @_cdecl("kiwi_overview_begin")
public func kiwi_overview_begin(_ pointer: UnsafeMutableRawPointer?, _ font: UnsafePointer<CChar>) -> Int32 {
  guard overview.phase == .hidden else { return 0 }
  overview.begin(window(pointer), fonts: Fonts(path: String(cString: font)))
  if overview.panel == nil { overview.view = nil; overview.phase = .hidden; return 0 } // no display
  return 1
}

/// The panes and their words, as JSON.
@MainActor @_cdecl("kiwi_overview_update")
public func kiwi_overview_update(_ json: UnsafePointer<UInt8>, _ bytes: Int) -> Int32 {
  guard let view = overview.view, let content = try? JSONDecoder().decode(Content.self, from: Data(bytes: json, count: bytes)) else { return 0 }
  view.update(content)
  return 1
}

/// Where a pane is in its window, in points from the top left of the content.
@MainActor @_cdecl("kiwi_overview_place")
public func kiwi_overview_place(_ id: Int32, _ pointer: UnsafeMutableRawPointer?, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
  overview.view?.layoutSubtreeIfNeeded()
  overview.place(id, window(pointer), CGRect(x: x, y: y, width: width, height: height))
}

/// What a pane shows now. The cells are copied.
@MainActor @_cdecl("kiwi_overview_screen")
public func kiwi_overview_screen(_ id: Int32, _ cells: UnsafePointer<UInt32>, _ columns: Int32, _ rows: Int32, _ cellWidth: Double, _ cellHeight: Double,
                                 _ background: UInt32, _ cursorColumn: Int32, _ cursorRow: Int32, _ cursorColor: UInt32) {
  guard let view = overview.view, let card = view.cards[id], columns > 0, rows > 0 else { return }
  let reshaped = card.screen.map { $0.columns != Int(columns) || $0.rows != Int(rows) } ?? true
  card.screen = Screen(cells: Array(UnsafeBufferPointer(start: cells, count: Int(columns) * Int(rows) * 3)), columns: Int(columns), rows: Int(rows),
                       cell: CGSize(width: cellWidth, height: cellHeight), background: background,
                       cursor: cursorColumn >= 0 ? (Int(cursorColumn), Int(cursorRow), cursorColor) : nil)
  if reshaped { view.needsLayout = true }
}

@MainActor @_cdecl("kiwi_overview_present")
public func kiwi_overview_present(_ fingers: Int32) { overview.present(following: fingers != 0) }

/// Close: onto the pane that was chosen, or back to where the user was for 0.
@MainActor @_cdecl("kiwi_overview_close")
public func kiwi_overview_close(_ pane: Int32) {
  if overview.phase == .preparing { overview.finish() } else if pane != 0, overview.phase == .choosing { overview.settle(open: false, onto: pane) }
  else if overview.phase == .choosing { overview.settle(open: false) } else { overview.cancel() }
}

/// Part of a pinch, for the live check: macOS lets no program make a real one. Parts are 0 began, 1 changed, 2 ended.
@MainActor @_cdecl("kiwi_overview_test_pinch")
public func kiwi_overview_test_pinch(_ amount: Double, _ part: Int32) { _ = overview.pinched(amount, part == 0 ? .began : part == 1 ? .changed : .ended) }

/// Bit 1: on screen. Bit 2: it has the keyboard. For the live check.
@MainActor @_cdecl("kiwi_overview_state")
public func kiwi_overview_state(_ selection: UnsafeMutablePointer<Int32>, _ number: UnsafeMutablePointer<Int32>) -> Int32 {
  selection.pointee = overview.view?.selection ?? 0
  number.pointee = Int32(overview.panel?.windowNumber ?? 0)
  guard let panel = overview.panel, panel.isVisible else { return 0 }
  return (overview.phase == .open ? 1 : 0) | (panel.isKeyWindow ? 2 : 0)
}

/// Draw the overview into a PNG without a window, to look at and to test. Call after begin, update and screen.
@MainActor @_cdecl("kiwi_overview_picture")
public func kiwi_overview_picture(_ path: UnsafePointer<CChar>, _ width: Double, _ height: Double, _ dark: Int32, _ query: UnsafePointer<CChar>, _ progress: Double) -> Int32 {
  guard let view = overview.view else { return 0 }
  _ = NSApplication.shared
  // Views only build their layers in a window; this one is never ordered in.
  let stage = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: true)
  stage.isReleasedWhenClosed = false
  overview.panel?.contentView = nil
  overview.panel = nil
  stage.contentView = view
  defer { overview.view = nil; overview.phase = .hidden; stage.contentView = nil }
  view.appearance = NSAppearance(named: dark != 0 ? .darkAqua : .aqua)
  view.margins = NSEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)
  view.backdrop.isHidden = true // there is nothing behind it to blur
  view.frame = CGRect(x: 0, y: 0, width: width, height: height)
  view.query = String(cString: query)
  view.layoutSubtreeIfNeeded()
  view.move(to: progress)
  for _ in 0..<3 { view.paints.wait(); view.showPainted() }
  stage.displayIfNeeded()
  kiwiAudit(view)
  CATransaction.flush()
  let scale = view.pixelScale
  guard let layer = view.layer, let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
  context.setFillColor(dark != 0 ? CGColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1) : CGColor(srgbRed: 0.85, green: 0.87, blue: 0.9, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
  context.scaleBy(x: scale, y: scale)
  if layer.isGeometryFlipped { context.translateBy(x: 0, y: height); context.scaleBy(x: 1, y: -1) }
  layer.render(in: context)
  guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return 0 }
  return (try? png.write(to: URL(fileURLWithPath: String(cString: path)))) != nil ? 1 : 0
}
