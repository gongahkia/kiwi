// Draws one widget into RGBA pixels at the display's resolution. Lua decides what a widget holds
// and where it goes (src/kiwi/terminal/widgets.lua); this file only draws it, in the system font
// and the terminal theme's colors. The background stays clear, so selection and a translucent
// window show through.
import Accelerate
import CoreGraphics
import CoreText
import Foundation

private struct Ink {
  let color: (CGFloat, CGFloat, CGFloat)
  func at(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: alpha) }
  var luminance: CGFloat { 0.2126 * pow(color.0, 2.2) + 0.7152 * pow(color.1, 2.2) + 0.0722 * pow(color.2, 2.2) }
}

private enum Side { case left, center, right }

private struct Canvas {
  let context: CGContext
  let width, height, cellWidth, cellHeight: CGFloat
  let ink, accent: Ink
  let unit: CGFloat // about one point

  var size: CGFloat { min(cellHeight * 0.62, cellWidth * 1.72) }

  func line(_ text: String, size: CGFloat, weight: CGFloat, color: CGColor, digits: Bool) -> CTLine {
    var attributes: [CFString: Any] = [kCTFontTraitsAttribute: [kCTFontWeightTrait: weight]]
    if digits { // figures that change must not move
      attributes[kCTFontFeatureSettingsAttribute] = [[kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                                                      kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector]]
    }
    let base = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let font = CTFontCreateCopyWithAttributes(base, size, nil, CTFontDescriptorCreateWithAttributes(attributes as CFDictionary))
    let string = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary)!
    return CTLineCreateWithAttributedString(string)
  }

  func measure(_ text: String, size: CGFloat? = nil) -> CGFloat {
    CGFloat(CTLineGetTypographicBounds(line(text, size: size ?? self.size, weight: 0, color: ink.at(1), digits: true), nil, nil, nil)).rounded(.up)
  }

  /// Draw text centered on y, cut with an ellipsis at `room`. Returns the width it took.
  @discardableResult
  func text(_ text: String, x: CGFloat, y: CGFloat, room: CGFloat, side: Side = .left, size: CGFloat? = nil, weight: CGFloat = 0,
            color: CGColor? = nil, digits: Bool = false) -> CGFloat {
    guard !text.isEmpty, room > cellWidth * 0.5 else { return 0 }
    let size = size ?? self.size, color = color ?? ink.at(1)
    var line = line(text, size: size, weight: weight, color: color, digits: digits)
    var taken = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    if taken > room {
      guard let cut = CTLineCreateTruncatedLine(line, Double(room), .end, self.line("…", size: size, weight: weight, color: color, digits: false)) else { return 0 }
      line = cut
      taken = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
    let left = side == .left ? x : side == .right ? x - taken : x - taken / 2
    context.textPosition = CGPoint(x: left.rounded(), y: (y - size * 0.355).rounded()) // half the height of a capital
    CTLineDraw(line, context)
    return taken
  }

  func fill(_ rect: CGRect, radius: CGFloat, _ color: CGColor) {
    guard rect.width > 0, rect.height > 0 else { return }
    let radius = min(radius, rect.width / 2, rect.height / 2)
    context.setFillColor(color)
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.fillPath()
  }

  func outline(_ rect: CGRect, radius: CGFloat, _ color: CGColor) {
    let line = max(1, unit.rounded(.down))
    let rect = rect.insetBy(dx: line / 2, dy: line / 2)
    guard rect.width > 2 * radius, rect.height > 2 * radius else { return }
    context.setStrokeColor(color)
    context.setLineWidth(line)
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.strokePath()
  }

  func middle(ofRow row: Int) -> CGFloat { height - (CGFloat(row) + 0.5) * cellHeight }

  func progress(_ label: String, _ figure: String, _ note: String, fraction: CGFloat, known: Bool, rows: Int) {
    let tall = rows > 1
    let top = middle(ofRow: 0), track = (cellHeight * 0.30).rounded()
    var left: CGFloat = 0, right = width
    if known {
      let widest = measure("100%") // hold the bar still as digits appear
      text(figure, x: width, y: top, room: widest, side: .right, color: ink.at(0.75), digits: true)
      right -= widest + cellWidth
    }
    if !note.isEmpty { right -= text(note, x: right, y: top, room: right * 0.4, side: .right, color: ink.at(0.6), digits: true) + cellWidth }
    let labelled = text(label, x: 0, y: top, room: tall ? right : right * 0.55, weight: 0.23)
    if labelled > 0 { left = labelled + cellWidth }
    let bar = tall ? CGRect(x: 0, y: middle(ofRow: 1) - track / 2, width: width, height: track)
      : CGRect(x: left, y: top - track / 2, width: right - left, height: track)
    guard bar.width > track else { return }
    fill(bar, radius: track / 2, ink.at(0.16))
    if known && fraction > 0 {
      fill(CGRect(x: bar.minX, y: bar.minY, width: max(track, bar.width * fraction), height: track), radius: track / 2, accent.at(1))
    }
  }

  func ring(_ label: String, _ figure: String, _ note: String, fraction: CGFloat, known: Bool) {
    let side = min(height, width) - 2 * unit, line = max(2 * unit, side * 0.11)
    let center = CGPoint(x: side / 2 + unit, y: height / 2)
    let radius = (side - line) / 2
    context.setLineWidth(line)
    context.setStrokeColor(ink.at(0.16))
    context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    if known && fraction > 0 {
      context.setLineCap(.round)
      context.setStrokeColor(accent.at(1))
      context.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * min(fraction, 0.9999), clockwise: true)
      context.strokePath()
    }
    let inside = side > size * 3
    if inside {
      text(figure, x: center.x, y: center.y, room: side - 2 * line, side: .center, size: min(size, side * 0.27), weight: 0.3, digits: true)
    }
    let x = side + 2 * unit + cellWidth, room = width - x
    let under = inside ? note : figure + (note.isEmpty ? "" : "  " + note)
    if label.isEmpty || under.isEmpty || height < 1.6 * cellHeight {
      let used = text(label, x: x, y: center.y, room: room, weight: 0.23)
      text(under, x: x + (used > 0 ? used + cellWidth : 0), y: center.y, room: room - used - cellWidth, color: ink.at(0.65), digits: true)
    } else {
      text(label, x: x, y: center.y + size * 0.68, room: room, weight: 0.3)
      text(under, x: x, y: center.y - size * 0.68, room: room, color: ink.at(0.65), digits: true)
    }
  }

  func curve(_ points: [CGPoint], base: CGFloat, dot: Bool) {
    guard let first = points.first, let last = points.last else { return }
    let path = CGMutablePath()
    path.addLines(between: points)
    if points.count > 1 {
      let area = path.mutableCopy()!
      area.addLine(to: CGPoint(x: last.x, y: base)); area.addLine(to: CGPoint(x: first.x, y: base)); area.closeSubpath()
      context.saveGState()
      context.addPath(area); context.clip()
      let box = path.boundingBox
      if let shade = CGGradient(colorsSpace: context.colorSpace, colors: [accent.at(0.28), accent.at(0.02)] as CFArray, locations: nil) {
        context.drawLinearGradient(shade, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: base), options: [])
      }
      context.restoreGState()
      context.setLineWidth(max(1, 1.6 * unit)); context.setLineJoin(.round); context.setLineCap(.round)
      context.setStrokeColor(accent.at(1))
      context.addPath(path); context.strokePath()
    }
    if dot {
      let radius = 2.4 * unit
      context.setFillColor(accent.at(1))
      context.fillEllipse(in: CGRect(x: last.x - radius, y: last.y - radius, width: radius * 2, height: radius * 2))
    }
  }

  func points(_ values: [Double], in plot: CGRect, bottom: Double, top: Double) -> [CGPoint] {
    let step = values.count > 1 ? plot.width / CGFloat(values.count - 1) : 0
    return values.enumerated().map { index, value in
      let level = min(1, max(0, (value - bottom) / (top - bottom)))
      return CGPoint(x: values.count > 1 ? plot.minX + CGFloat(index) * step : plot.maxX, y: plot.minY + CGFloat(level) * plot.height)
    }
  }

  func bars(_ values: [Double], in plot: CGRect, bottom: Double, top: Double) {
    // Enough bars to fill the width, so a series that starts grows from the right.
    let count = min(max(values.count, 12), max(1, Int(plot.width / (3 * unit)))), shown = values.suffix(count)
    let slot = plot.width / CGFloat(count), gap = min(2 * unit, slot * 0.3), radius = min(3 * unit, (slot - gap) / 2)
    let zero = plot.minY + plot.height * CGFloat(min(1, max(0, (0 - bottom) / (top - bottom))))
    for (offset, value) in shown.enumerated() {
      let level = plot.minY + plot.height * CGFloat(min(1, max(0, (value - bottom) / (top - bottom))))
      let x = plot.maxX - CGFloat(shown.count - offset) * slot + gap / 2
      let bar = CGRect(x: x, y: min(zero, level), width: slot - gap, height: max(unit, abs(level - zero)))
      context.saveGState()
      context.clip(to: bar)
      let up = level >= zero // round only the end away from zero
      fill(CGRect(x: bar.minX, y: up ? bar.minY - radius : bar.minY, width: bar.width, height: bar.height + radius), radius: radius,
           accent.at(offset == shown.count - 1 ? 1 : 0.62))
      context.restoreGState()
    }
  }

  func chart(kind: Int32, _ label: String, _ figure: String, _ note: String, _ high: String, _ low: String, values: [Double], bottom: Double, top: Double, rows: Int) {
    let head = middle(ofRow: 0), empty = values.isEmpty
    var right = width
    if rows == 1 {
      right -= text(figure, x: width, y: head, room: width * 0.4, side: .right, color: ink.at(empty ? 0.5 : 0.8), digits: true) + cellWidth
      let used = text(label, x: 0, y: head, room: right * 0.5, weight: 0.23)
      let left = used > 0 ? used + cellWidth : 0
      let plot = CGRect(x: left + unit, y: cellHeight * 0.14, width: right - left - 4 * unit, height: cellHeight * 0.72)
      guard plot.width > 0 else { return }
      if kind == 5 { bars(values, in: plot, bottom: bottom, top: top) }
      else if empty { fill(CGRect(x: plot.minX, y: plot.minY, width: plot.width, height: unit), radius: 0, ink.at(0.16)) }
      else { curve(points(values, in: plot, bottom: bottom, top: top), base: plot.minY, dot: true) }
      return
    }
    let used = text(label, x: 0, y: head, room: width * 0.6, weight: 0.3)
    if !note.isEmpty { text(note, x: used > 0 ? used + cellWidth : 0, y: head, room: width * 0.35, color: ink.at(0.6), digits: true) }
    text(figure, x: width, y: head, room: width * 0.35, side: .right, weight: 0.3, color: ink.at(empty ? 0.5 : 1), digits: true)
    let small = size * 0.78, axis = empty ? 0 : max(measure(high, size: small), measure(low, size: small)) + cellWidth * 0.8
    let plot = CGRect(x: 0, y: cellHeight * 0.28, width: width - axis, height: height - cellHeight * 1.5)
    guard plot.width > 0, plot.height > 0 else { return }
    let hair = max(1, (unit * 0.75).rounded())
    let zero = kind == 5 && bottom < 0 && top > 0 ? CGFloat(-bottom / (top - bottom)) : 0 // bars stand on this line
    for level in Set([0, 0.5, 1, zero]) {
      fill(CGRect(x: 0, y: (plot.minY + plot.height * level - hair / 2).rounded(), width: plot.width, height: hair), radius: 0,
           ink.at(level == zero ? 0.28 : 0.12))
    }
    guard !empty else { return }
    text(high, x: width, y: plot.maxY, room: axis, side: .right, size: small, color: ink.at(0.6), digits: true)
    text(low, x: width, y: plot.minY, room: axis, side: .right, size: small, color: ink.at(0.6), digits: true)
    if kind == 5 { bars(values, in: plot, bottom: bottom, top: top) }
    else { curve(points(values, in: plot.insetBy(dx: 3 * unit, dy: 0), bottom: bottom, top: top), base: plot.minY, dot: true) }
  }

  func card(_ label: String, items: [String], keyColumns: Int) {
    let box = CGRect(x: 0, y: 0, width: width, height: height)
    let radius = min(6 * unit, cellHeight * 0.3)
    fill(box, radius: radius, ink.at(0.06))
    outline(box, radius: radius, ink.at(0.18))
    let left = cellWidth
    var row = 0
    if !label.isEmpty {
      text(label, x: left, y: middle(ofRow: 0), room: width - 2 * left, weight: 0.4)
      row = 1
    }
    let value = min(width * 0.6, left + CGFloat(keyColumns + 2) * cellWidth)
    for index in stride(from: 0, to: items.count, by: 2) where CGFloat(row + 1) * cellHeight <= height + 1 {
      text(items[index], x: left, y: middle(ofRow: row), room: value - left - cellWidth * 0.5, color: ink.at(0.62))
      if index + 1 < items.count { text(items[index + 1], x: value, y: middle(ofRow: row), room: width - value - left, digits: true) }
      row += 1
    }
  }

  func buttons(_ label: String, _ labels: [String], places: [(column: Int, row: Int, width: Int)], live: Bool, hover: Int, pressed: Int, done: Int) {
    text(label, x: 0, y: middle(ofRow: 0), room: width, weight: 0.23)
    for (index, place) in places.enumerated() where index < labels.count {
      let cell = CGRect(x: CGFloat(place.column) * cellWidth, y: height - CGFloat(place.row + 1) * cellHeight,
                        width: CGFloat(place.width) * cellWidth, height: cellHeight)
      guard cell.minY >= -1 else { continue }
      let box = cell.insetBy(dx: unit, dy: max(unit, cellHeight * 0.05)), radius = min(5 * unit, box.height * 0.3)
      let number = index + 1, chosen = number == done
      var name = labels[index], color = ink.at(0.4)
      if chosen {
        fill(box, radius: radius, accent.at(0.22)); outline(box, radius: radius, accent.at(0.8))
        name = "✓ " + name; color = ink.at(1)
      } else if !live {
        outline(box, radius: radius, ink.at(0.18)) // nothing to press: no fill, faint text
      } else if number == pressed {
        fill(box, radius: radius, accent.at(1))
        color = accent.luminance > 0.35 ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
      } else {
        let hovered = number == hover
        fill(box, radius: radius, ink.at(hovered ? 0.26 : 0.15)); outline(box, radius: radius, ink.at(hovered ? 0.45 : 0.22))
        color = ink.at(1)
      }
      text(name, x: box.midX, y: box.midY, room: box.width - cellWidth, side: .center, weight: chosen || live ? 0.23 : 0, color: color)
    }
  }
}

/// `numbers` and `values` are laid out in src/kiwi/renderer/widget_picture.lua. Returns 0 if nothing was drawn.
@_cdecl("kiwi_widget_draw")
public func kiwi_widget_draw(_ numbers: UnsafePointer<Int32>, _ values: UnsafePointer<Double>, _ valueCount: Int32,
                             _ text: UnsafePointer<UInt8>, _ textBytes: Int32, _ pixels: UnsafeMutablePointer<UInt8>) -> Int32 {
  let n = { (index: Int) in Int(numbers[index]) }
  let width = n(1), height = n(2), rows = n(4)
  guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
  context.clear(CGRect(x: 0, y: 0, width: width, height: height))
  context.setShouldSmoothFonts(false) // coverage without color fringes: the picture is blended later
  let ink = { (index: Int) in Ink(color: (CGFloat(numbers[index]) / 255, CGFloat(numbers[index + 1]) / 255, CGFloat(numbers[index + 2]) / 255)) }
  let texts = UnsafeBufferPointer(start: text, count: Int(textBytes)).split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
  guard texts.count >= 5 else { return 0 }
  let canvas = Canvas(context: context, width: CGFloat(width), height: CGFloat(height), cellWidth: values[0], cellHeight: values[1],
                      ink: ink(10), accent: ink(16), unit: max(1, CGFloat(values[1]) / 19))
  let label = texts[0], figure = texts[1], note = texts[2], items = Array(texts.dropFirst(5))
  autoreleasepool {
    switch numbers[0] {
    case 1: canvas.progress(label, figure, note, fraction: values[2], known: n(19) != 0, rows: rows)
    case 2: canvas.ring(label, figure, note, fraction: values[2], known: n(19) != 0)
    case 6: canvas.card(label, items: items, keyColumns: n(9))
    case 7:
      let places = (0..<n(20)).map { (column: n(21 + $0 * 3), row: n(22 + $0 * 3), width: n(23 + $0 * 3)) }
      canvas.buttons(label, items, places: places, live: n(5) != 0, hover: n(6), pressed: n(7), done: n(8))
    default:
      let series = Array(UnsafeBufferPointer(start: values + 5, count: Int(valueCount)))
      canvas.chart(kind: numbers[0], label, figure, note, texts[3], texts[4], values: series, bottom: values[3], top: values[4], rows: rows)
    }
  }
  context.flush()
  // Images are blended with straight alpha.
  var picture = vImage_Buffer(data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
  return vImageUnpremultiplyData_RGBA8888(&picture, &picture, vImage_Flags(kvImageNoFlags)) == kvImageNoError ? 1 : 0
}
