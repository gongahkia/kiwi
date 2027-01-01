// The compare window: any two texts side by side or in one column, with the changed words marked.
// src/kiwi/app/text_compare.lua fills the sides; the comparing happens here, away from the main thread, so that
// megabytes of output do not hold up a terminal. Only the rows in view are measured and drawn.
import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct CompareStyle: Decodable, Equatable { var view = "side", whitespace = "exact", context = 3, words = true, size = 12.0 }

/// Finds what changed. Holds no state, so it runs on any thread.
enum TextDiff {
  struct Block { var old: Range<Int>, new: Range<Int>, same: Bool }
  /// Steps left before it settles for a coarser answer: a whole stretch counts as changed.
  final class Budget { var steps: Int; let stop: () -> Bool; init(_ steps: Int, _ stop: @escaping () -> Bool = { false }) { self.steps = steps; self.stop = stop } }
  static let maximumEdits = 2000

  static func blocks(_ a: [Int32], _ b: [Int32], _ budget: Budget) -> [Block] {
    var pairs: [(Int, Int, Int)] = [] // old start, new start, length
    match(a, b, 0..<a.count, 0..<b.count, budget, &pairs)
    var blocks: [Block] = [], x = 0, y = 0
    for (old, new, length) in pairs where length > 0 {
      if old > x || new > y { blocks.append(Block(old: x..<old, new: y..<new, same: false)) }
      if let last = blocks.last, last.same, last.old.upperBound == old, last.new.upperBound == new {
        blocks[blocks.count - 1].old = last.old.lowerBound..<(old + length); blocks[blocks.count - 1].new = last.new.lowerBound..<(new + length)
      } else { blocks.append(Block(old: old..<(old + length), new: new..<(new + length), same: true)) }
      x = old + length; y = new + length
    }
    if x < a.count || y < b.count { blocks.append(Block(old: x..<a.count, new: y..<b.count, same: false)) }
    return blocks
  }

  private static func match(_ a: [Int32], _ b: [Int32], _ old: Range<Int>, _ new: Range<Int>, _ budget: Budget, _ pairs: inout [(Int, Int, Int)]) {
    var head = 0, tail = 0
    let most = min(old.count, new.count)
    while head < most && a[old.lowerBound + head] == b[new.lowerBound + head] { head += 1 }
    while tail < most - head && a[old.upperBound - 1 - tail] == b[new.upperBound - 1 - tail] { tail += 1 }
    if head > 0 { pairs.append((old.lowerBound, new.lowerBound, head)) }
    let middle = (old.lowerBound + head)..<(old.upperBound - tail), other = (new.lowerBound + head)..<(new.upperBound - tail)
    if !middle.isEmpty && !other.isEmpty && !shortest(a, b, middle, other, budget, &pairs) {
      var x = middle.lowerBound, y = other.lowerBound
      let anchors = unique(a, b, middle, other)
      for (i, j) in anchors {
        if i >= x && j >= y { match(a, b, x..<i, y..<j, budget, &pairs); pairs.append((i, j, 1)); x = i + 1; y = j + 1 }
      }
      if !anchors.isEmpty { match(a, b, x..<middle.upperBound, y..<other.upperBound, budget, &pairs) }
    }
    if tail > 0 { pairs.append((old.upperBound - tail, new.upperBound - tail, tail)) }
  }

  /// Myers: the fewest changes. False when that takes too many.
  private static func shortest(_ a: [Int32], _ b: [Int32], _ old: Range<Int>, _ new: Range<Int>, _ budget: Budget, _ pairs: inout [(Int, Int, Int)]) -> Bool {
    let n = old.count, m = new.count, limit = min(maximumEdits, n + m), x0 = old.lowerBound, y0 = new.lowerBound
    if abs(n - m) > limit { return false }
    var reach = [Int32](repeating: 0, count: 2 * limit + 3), trace: [[Int32]] = [], found = -1
    a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
      for depth in 0...limit {
        budget.steps -= depth + 1
        if budget.steps < 0 || depth & 63 == 0 && budget.stop() { return }
        trace.append(Array(reach[(limit + 1 - depth - 1)...(limit + 1 + depth + 1)])) // diagonals -depth-1 ... depth+1
        var k = -depth
        while k <= depth {
          let at = limit + 1 + k
          var x = k == -depth || k != depth && reach[at - 1] < reach[at + 1] ? Int(reach[at + 1]) : Int(reach[at - 1]) + 1, y = x - k
          if depth == 0 { x = 0; y = 0 }
          while x < n && y < m && a[x0 + x] == b[y0 + y] { x += 1; y += 1 }
          reach[at] = Int32(x)
          if x >= n && y >= m { found = depth; return }
          k += 2
        }
      }
    } }
    if found < 0 { return false }
    var x = n, y = m, runs: [(Int, Int, Int)] = []
    for depth in stride(from: found, through: 1, by: -1) {
      let before = trace[depth], k = x - y, middle = depth + 1
      let previous = k == -depth || k != depth && before[middle + k - 1] < before[middle + k + 1] ? k + 1 : k - 1
      let px = Int(before[middle + previous]), py = px - previous, start = previous == k + 1 ? px : px + 1
      if x > start { runs.append((x0 + start, y0 + start - k, x - start)) }
      x = px; y = py
    }
    if x > 0 { runs.append((x0, y0, x)) }
    pairs.append(contentsOf: runs.reversed())
    return true
  }

  /// Lines that stand once on both sides, in the longest run that keeps their order.
  private static func unique(_ a: [Int32], _ b: [Int32], _ old: Range<Int>, _ new: Range<Int>) -> [(Int, Int)] {
    var seen: [Int32: (old: Int, new: Int)] = [:] // -1: not seen, -2: more than once
    for i in old { let was = seen[a[i]]; seen[a[i]] = (was == nil ? i : -2, -1) }
    for j in new { if let was = seen[b[j]] { seen[b[j]] = (was.old, was.new == -1 ? j : -2) } }
    let pairs = seen.values.filter { $0.old >= 0 && $0.new >= 0 }.sorted { $0.old < $1.old }
    var tops: [Int] = [], back = [Int](repeating: -1, count: pairs.count)
    for (index, pair) in pairs.enumerated() {
      var low = 0, high = tops.count
      while low < high { let mid = (low + high) / 2; if pairs[tops[mid]].new < pair.new { low = mid + 1 } else { high = mid } }
      if low > 0 { back[index] = tops[low - 1] }
      if low == tops.count { tops.append(index) } else { tops[low] = index }
    }
    var result: [(Int, Int)] = [], at = tops.last ?? -1
    while at >= 0 { result.append((pairs[at].old, pairs[at].new)); at = back[at] }
    return result.reversed()
  }

  /// Words, runs of space and single signs, as ranges of UTF-16 units.
  static func words(_ text: [UInt16]) -> [Range<Int>] {
    func kind(_ unit: UInt16) -> Int {
      if unit == 32 || unit == 9 || unit == 0xa0 { return 1 }
      return unit >= 48 && unit <= 57 || unit >= 65 && unit <= 90 || unit >= 97 && unit <= 122 || unit == 95 || unit >= 0x80 ? 2 : 0
    }
    var result: [Range<Int>] = [], at = 0
    while at < text.count {
      let type = kind(text[at]); var end = at + 1
      if type > 0 { while end < text.count && kind(text[end]) == type { end += 1 } }
      result.append(at..<end); at = end
    }
    return result
  }
  /// The changed parts of two lines and how alike they are, 0 to 1.
  static func changes(_ old: String, _ new: String, spaces: Bool) -> (old: [NSRange], new: [NSRange], alike: Double) {
    let a = Array(old.utf16), b = Array(new.utf16)
    let left = words(a), right = words(b)
    var names: [ArraySlice<UInt16>: Int32] = [:]
    func number(_ part: ArraySlice<UInt16>) -> Int32 {
      if !spaces, let first = part.first, first == 32 || first == 9 { return 0 }
      if let known = names[part] { return known }
      names[part] = Int32(names.count + 1); return Int32(names.count)
    }
    func blank(_ word: Range<Int>, _ text: [UInt16]) -> Bool { text[word.lowerBound] == 32 || text[word.lowerBound] == 9 }
    let found = blocks(left.map { number(a[$0]) }, right.map { number(b[$0]) }, Budget(200_000))
    var one: [NSRange] = [], two: [NSRange] = [], common = 0
    func mark(_ words: [Range<Int>], _ range: Range<Int>, _ text: [UInt16], _ list: inout [NSRange]) {
      guard !range.isEmpty, spaces || !range.allSatisfy({ blank(words[$0], text) }) else { return }
      let start = words[range.lowerBound].lowerBound, part = NSRange(location: start, length: words[range.upperBound - 1].upperBound - start)
      list.append(part)
    }
    for block in found {
      if block.same { for word in block.old where !blank(left[word], a) { common += left[word].count } }
      else { mark(left, block.old, a, &one); mark(right, block.new, b, &two) }
    }
    let size = max(1, max(left.filter { !blank($0, a) }.reduce(0) { $0 + $1.count }, right.filter { !blank($0, b) }.reduce(0) { $0 + $1.count }))
    return (one, two, Double(common) / Double(size))
  }
}

/// One text, cut into lines.
private struct CompareSide: @unchecked Sendable {
  var title = "", text = "", lines: [String] = [], empty = true
  static let maximum = 32 * 1024 * 1024
  init() {}
  init(_ title: String, _ text: String) {
    self.title = title; self.text = text; empty = false
  }
  /// With its lines; slow for megabytes, so not on the main thread.
  func cut() -> CompareSide { var side = self; side.cutLines(); return side }
  private mutating func cutLines() {
    lines = text.isEmpty ? [] : text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { part in
      String(part.last == 13 ? part.dropLast() : part) ?? ""
    }
    if text.utf8.last == 10 { lines.removeLast() }
  }
}

private struct CompareResult: @unchecked Sendable {
  struct Row { var old = -1, new = -1, block = -1, hidden = 0 } // hidden: an unopened stretch of this many lines
  var blocks: [TextDiff.Block] = [], rows: [Row] = [], added = 0, removed = 0, changes: [Int] = [] // the block of each change
  var digits = 2

  static func key(_ line: String, _ whitespace: String) -> String {
    if whitespace == "exact" { return line }
    if whitespace == "ends" { var end = line.utf8.endIndex; let bytes = line.utf8
      while end > bytes.startIndex, [32, 9].contains(bytes[bytes.index(before: end)]) { end = bytes.index(before: end) }
      return String(line[..<end]) }
    return line.utf8.contains(where: { $0 == 32 || $0 == 9 }) ? String(decoding: line.utf8.filter { $0 != 32 && $0 != 9 }, as: UTF8.self) : line
  }
  static func compare(_ old: CompareSide, _ new: CompareSide, _ style: CompareStyle, stop: @escaping () -> Bool) -> CompareResult? {
    var names: [String: Int32] = [:]
    names.reserveCapacity(old.lines.count)
    func numbers(_ lines: [String]) -> [Int32]? {
      var result: [Int32] = []; result.reserveCapacity(lines.count)
      for (index, line) in lines.enumerated() {
        if index & 0xfff == 0 && stop() { return nil }
        let key = key(line, style.whitespace)
        if let known = names[key] { result.append(known) } else { let next = Int32(names.count); names[key] = next; result.append(next) }
      }
      return result
    }
    guard let a = numbers(old.lines), let b = numbers(new.lines) else { return nil }
    var result = CompareResult()
    result.blocks = TextDiff.blocks(a, b, TextDiff.Budget(150_000_000, stop))
    if stop() { return nil }
    for (index, block) in result.blocks.enumerated() where !block.same { result.removed += block.old.count; result.added += block.new.count; result.changes.append(index) }
    result.digits = max(2, String(max(old.lines.count, new.lines.count)).count)
    return result
  }
  /// The rows to draw. Changed lines stand side by side where they are alike.
  mutating func layOut(_ old: CompareSide, _ new: CompareSide, _ style: CompareStyle, _ open: Set<Int>) {
    rows = []
    for (index, block) in blocks.enumerated() {
      if block.same {
        func add(_ range: Range<Int>) { for at in range { rows.append(Row(old: block.old.lowerBound + at, new: block.new.lowerBound + at, block: index)) } }
        let count = block.old.count, head = index == 0 ? 0 : style.context, tail = index == blocks.count - 1 ? 0 : style.context
        if style.context == 0 || blocks.count == 1 || open.contains(index) || count <= head + tail + 1 { add(0..<count); continue }
        add(0..<head)
        rows.append(Row(block: index, hidden: count - head - tail))
        add((count - tail)..<count)
      } else if style.view == "inline" {
        for at in block.old { rows.append(Row(old: at, block: index)) }
        for at in block.new { rows.append(Row(new: at, block: index)) }
      } else { for (left, right) in Self.pairs(block, old, new) { rows.append(Row(old: left, new: right, block: index)) } }
    }
  }
  /// Which changed lines belong together, -1 where one has no partner.
  static func pairs(_ block: TextDiff.Block, _ old: CompareSide, _ new: CompareSide) -> [(Int, Int)] {
    let n = block.old.count, m = block.new.count
    if n == 0 { return block.new.map { (-1, $0) } }
    if m == 0 { return block.old.map { ($0, -1) } }
    if n * m > 400 || n == 1 && m == 1 {
      return (0..<max(n, m)).map { ($0 < n ? block.old.lowerBound + $0 : -1, $0 < m ? block.new.lowerBound + $0 : -1) }
    }
    var best = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1), alike = best
    for i in stride(from: n - 1, through: 0, by: -1) { for j in stride(from: m - 1, through: 0, by: -1) {
      let one = old.lines[block.old.lowerBound + i], two = new.lines[block.new.lowerBound + j]
      alike[i][j] = one.utf8.count > 2000 || two.utf8.count > 2000 ? 0.3 : TextDiff.changes(one, two, spaces: true).alike
      best[i][j] = max(best[i + 1][j], best[i][j + 1], best[i + 1][j + 1] + (alike[i][j] >= 0.3 ? alike[i][j] : 0))
    } }
    var result: [(Int, Int)] = [], i = 0, j = 0, lone: [Int] = [], other: [Int] = []
    func flush() { // those without a partner share rows too
      for at in 0..<max(lone.count, other.count) { result.append((at < lone.count ? lone[at] : -1, at < other.count ? other[at] : -1)) }
      lone = []; other = []
    }
    while i < n || j < m {
      if i < n && j < m && alike[i][j] >= 0.3 && best[i][j] == best[i + 1][j + 1] + alike[i][j] { flush(); result.append((block.old.lowerBound + i, block.new.lowerBound + j)); i += 1; j += 1 }
      else if i < n && (j >= m || best[i][j] == best[i + 1][j]) { lone.append(block.old.lowerBound + i); i += 1 }
      else { other.append(block.new.lowerBound + j); j += 1 }
    }
    flush()
    return result
  }
}

/// A line as it is drawn: tabs filled up, control characters visible, cut where it wraps.
private struct CompareLine {
  var text: NSString, cuts: [Int], map: [Int]? // map: from a position in the line to one in the text
  static func wide(_ scalar: Unicode.Scalar) -> Bool {
    let v = scalar.value
    return v >= 0x1100 && (v <= 0x115f || v >= 0x2e80 && v <= 0xa4cf || v >= 0xac00 && v <= 0xd7a3 || v >= 0xf900 && v <= 0xfaff || v >= 0xfe30 && v <= 0xfe6f || v >= 0xff00 && v <= 0xff60 || v >= 0xffe0 && v <= 0xffe6 || v >= 0x1f300 && v <= 0x1faff || v >= 0x20000 && v <= 0x3fffd)
  }
  static func plain(_ line: String) -> Bool { line.utf8.allSatisfy { $0 >= 32 && $0 < 127 } }
  /// How many rows a line takes.
  static func rows(_ line: String, _ columns: Int) -> Int { plain(line) ? max(1, (line.utf8.count + columns - 1) / columns) : CompareLine(line, columns).cuts.count }
  init(_ line: String, _ columns: Int) {
    if Self.plain(line) {
      text = line as NSString; cuts = text.length == 0 ? [0] : Array(stride(from: 0, to: text.length, by: columns)); map = nil
      return
    }
    var out = "", places: [Int] = [], starts = [0], column = 0, length = 0
    for character in line {
      let first = character.unicodeScalars.first!
      var drawn = String(character), width = Self.wide(first) ? 2 : 1
      if character == "\t" { width = 4 - column % 4; drawn = String(repeating: " ", count: width) }
      else if first.value < 32 { drawn = String(Unicode.Scalar(0x2400 + first.value)!) }
      else if first.value == 127 { drawn = "␡" }
      if column + width > columns && column > 0 { starts.append(length); column = 0 }
      for _ in 0..<character.utf16.count { places.append(length) }
      out += drawn; length += drawn.utf16.count; column += width
    }
    places.append(length)
    text = out as NSString; cuts = starts; map = places
  }
  func drawn(_ range: NSRange) -> NSRange {
    guard let map else { return range }
    let start = map[min(range.location, map.count - 1)]
    return NSRange(location: start, length: map[min(NSMaxRange(range), map.count - 1)] - start)
  }
}

@MainActor final class CompareText: NSView {
  fileprivate var old = CompareSide(), new = CompareSide(), result = CompareResult(), style = CompareStyle(), opened: Set<Int> = []
  private var tops: [CGFloat] = [0], font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), cell = NSSize(width: 7, height: 16), columns = 80
  private var marks: [Int: ([NSRange], [NSRange])] = [:], measured: CGFloat = 0
  /// The chosen lines: a side (0 old, 1 new) and rows.
  private(set) var chosen: (side: Int, rows: ClosedRange<Int>)?, current = -1
  private var anchor = 0
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override func becomeFirstResponder() -> Bool { needsDisplay = true; kiwiCompare.window?.edge.follow(true); return true }
  override func resignFirstResponder() -> Bool { needsDisplay = true; kiwiCompare.window?.edge.follow(false); return true }
  private var focused: Bool { window?.firstResponder === self }
  private var inline: Bool { style.view == "inline" }
  private var gutter: CGFloat { CGFloat(result.digits + 1) * cell.width + 19 }
  private var half: CGFloat { inline ? bounds.width : floor(bounds.width / 2) }

  fileprivate func fill(_ old: CompareSide, _ new: CompareSide, _ result: CompareResult, _ style: CompareStyle) {
    self.old = old; self.new = new; self.result = result; self.style = style; opened = []; chosen = nil; current = -1
    font = .monospacedSystemFont(ofSize: style.size, weight: .regular)
    cell = NSSize(width: ("0" as NSString).size(withAttributes: [.font: font]).width, height: ceil(font.ascender - font.descender + font.leading) + 2)
    marks = [:]; spoken = [:]
    measure(force: true)
  }
  private func rebuild() {
    marks = [:]; spoken = [:]
    result.layOut(old, new, style, opened)
    measure(force: true)
  }
  func measure(force: Bool = false) {
    let width = enclosingScrollView?.contentSize.width ?? bounds.width
    guard force || width != measured else { return }
    measured = width
    setFrameSize(NSSize(width: width, height: frame.height))
    let text = (inline ? width - gutter - CGFloat(result.digits) * cell.width - 8 : half - gutter) - 8
    columns = max(8, Int(text / cell.width))
    tops = [0]; tops.reserveCapacity(result.rows.count + 1)
    var y: CGFloat = 0
    for row in result.rows {
      var lines = 1
      if row.hidden == 0 {
        if row.old >= 0 { lines = CompareLine.rows(old.lines[row.old], columns) }
        if row.new >= 0 && !(inline && row.old >= 0) { lines = max(lines, CompareLine.rows(new.lines[row.new], columns)) }
      }
      y += CGFloat(lines) * cell.height + (row.hidden > 0 ? 8 : 0)
      tops.append(y)
    }
    setFrameSize(NSSize(width: width, height: max(y + 8, enclosingScrollView?.contentSize.height ?? 0)))
    needsDisplay = true
  }
  private func row(at y: CGFloat) -> Int {
    var low = 0, high = max(0, result.rows.count - 1)
    while low < high { let mid = (low + high + 1) / 2; if tops[mid] <= y { low = mid } else { high = mid - 1 } }
    return low
  }
  private func changed(_ index: Int) -> Bool { let block = result.rows[index].block; return block >= 0 && !result.blocks[block].same }

  private func words(_ index: Int) -> ([NSRange], [NSRange]) {
    if let known = marks[index] { return known }
    var found: ([NSRange], [NSRange]) = ([], [])
    let row = result.rows[index]
    if inline, changed(index) { // the partner is in another row
      let block = result.blocks[row.block]
      for (left, right) in CompareResult.pairs(block, old, new) where left >= 0 && right >= 0 {
        let pair = alike(left, right)
        marks[rowOf(block: row.block) + left - block.old.lowerBound] = (pair.0, [])
        marks[rowOf(block: row.block) + block.old.count + right - block.new.lowerBound] = ([], pair.1)
      }
      if marks[index] == nil { marks[index] = found }
      return marks[index]!
    }
    if row.old >= 0 && row.new >= 0 && changed(index) { found = alike(row.old, row.new) }
    marks[index] = found
    return found
  }
  private func alike(_ left: Int, _ right: Int) -> ([NSRange], [NSRange]) {
    let one = old.lines[left], two = new.lines[right]
    guard style.words, one.utf8.count <= 5000, two.utf8.count <= 5000 else { return ([], []) }
    let found = TextDiff.changes(one, two, spaces: style.whitespace == "exact")
    return found.alike >= 0.3 ? (found.old, found.new) : ([], []) // a line that is all marks says nothing
  }
  private func rowOf(block: Int) -> Int {
    var low = 0, high = result.rows.count
    while low < high { let mid = (low + high) / 2; if result.rows[mid].block < block { low = mid + 1 } else { high = mid } }
    return low
  }

  override func draw(_ dirty: NSRect) {
    NSColor.textBackgroundColor.setFill(); dirty.fill()
    guard !result.rows.isEmpty else { return }
    if !inline { NSColor.separatorColor.setFill(); NSRect(x: half, y: dirty.minY, width: 1, height: dirty.height).fill() }
    var index = row(at: dirty.minY)
    while index < result.rows.count && tops[index] < dirty.maxY { draw(row: index); index += 1 }
  }
  private func draw(row index: Int) {
    let row = result.rows[index], top = tops[index], height = tops[index + 1] - top, full = NSRect(x: 0, y: top, width: bounds.width, height: height)
    if row.hidden > 0 {
      NSColor.textBackgroundColor.setFill(); full.fill()
      (chosen?.rows.contains(index) == true ? NSColor.selectedTextBackgroundColor.withAlphaComponent(0.55) : .labelColor.wash(0.05)).setFill(); full.insetBy(dx: 0, dy: 2).fill()
      let words = "⋯ \(row.hidden.formatted()) unchanged lines" as NSString, look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
      let size = words.size(withAttributes: look)
      words.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: top + (height - size.height) / 2), withAttributes: look)
      if focused, chosen?.rows == index...index { kiwiRing(full, 3) }
      return
    }
    let changed = changed(index), marks = changed ? words(index) : ([], [])
    if inline {
      side(row.old >= 0 && changed ? 0 : 1, row.new >= 0 ? row.new : row.old, full, index, changed, row.new >= 0 ? marks.1 : marks.0, other: row.old)
    } else {
      side(0, row.old, NSRect(x: 0, y: top, width: half, height: height), index, changed, marks.0, other: -1)
      side(1, row.new, NSRect(x: half + 1, y: top, width: bounds.width - half - 1, height: height), index, changed, marks.1, other: -1)
    }
    if changed && row.block == current { NSColor.controlAccentColor.setFill(); NSRect(x: 0, y: top, width: 3, height: height).fill() }
    if focused, let chosen, chosen.rows == index...index { kiwiRing(inline ? full : NSRect(x: chosen.side == 0 ? 0 : half + 1, y: top, width: half - 1, height: height), 3) }
  }
  private func side(_ side: Int, _ line: Int, _ area: NSRect, _ index: Int, _ changed: Bool, _ marks: [NSRange], other: Int) {
    let tint = side == 0 ? NSColor.systemRed : NSColor.systemGreen
    if line < 0 { NSColor.labelColor.wash(0.03).setFill(); area.fill(); return }
    if changed { tint.wash(0.13).setFill(); area.fill() }
    if let chosen, chosen.rows.contains(index), inline || chosen.side == side { NSColor.selectedTextBackgroundColor.withAlphaComponent(0.55).setFill(); area.fill() }
    let small = NSFont.monospacedDigitSystemFont(ofSize: max(8, style.size - 2), weight: .regular)
    func number(_ value: Int, _ right: CGFloat) {
      let text = String(value + 1) as NSString, look: [NSAttributedString.Key: Any] = [.font: small, .foregroundColor: NSColor.secondaryLabelColor]
      text.draw(at: NSPoint(x: right - text.size(withAttributes: look).width, y: area.minY + 2), withAttributes: look)
    }
    let digits = CGFloat(result.digits) * cell.width
    var x = area.minX + gutter
    if inline {
      if !changed || side == 0 { number(changed ? line : other, 8 + digits) }
      if !changed || side == 1 { number(line, 16 + 2 * digits) }
      x += digits + 8
    } else { number(line, area.minX + 8 + digits) }
    if changed { ((side == 0 ? "−" : "+") as NSString).draw(at: NSPoint(x: x - cell.width - 4, y: area.minY), withAttributes: [.font: font, .foregroundColor: tint]) }
    let shown = CompareLine((side == 0 ? old : new).lines[line], columns), text = NSMutableAttributedString(string: shown.text as String, attributes: [.font: font, .foregroundColor: NSColor.labelColor, .ligature: 0])
    for mark in marks { text.addAttribute(.backgroundColor, value: tint.withAlphaComponent(0.36), range: shown.drawn(mark)); if KiwiDisplay.shapes || KiwiDisplay.contrast { text.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: shown.drawn(mark)) } }
    for (at, start) in shown.cuts.enumerated() {
      let end = at + 1 < shown.cuts.count ? shown.cuts[at + 1] : shown.text.length
      if tops[index] + CGFloat(at + 1) * cell.height < visibleRect.minY { continue } // one line can be longer than the window
      if tops[index] + CGFloat(at) * cell.height > visibleRect.maxY { break }
      text.attributedSubstring(from: NSRange(location: start, length: end - start)).draw(at: NSPoint(x: x, y: area.minY + CGFloat(at) * cell.height))
    }
  }

  // Choosing lines
  private func place(_ event: NSEvent) -> (Int, Int) {
    let point = convert(event.locationInWindow, from: nil)
    return (point.x < half || inline ? 0 : 1, row(at: max(0, point.y)))
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    guard !result.rows.isEmpty else { return }
    let (side, row) = place(event)
    if result.rows[row].hidden > 0 { open(result.rows[row].block); return }
    if event.modifierFlags.contains(.shift), let chosen, chosen.side == side { self.chosen = (side, min(anchor, row)...max(anchor, row)) }
    else { anchor = row; chosen = (side, row...row) }
    if changed(row) { current = result.rows[row].block; kiwiCompare.window?.count() }
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    guard let chosen else { return }
    autoscroll(with: event)
    let row = place(event).1
    self.chosen = (chosen.side, min(anchor, row)...max(anchor, row)); needsDisplay = true
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let (side, row) = place(event)
    if chosen == nil || !chosen!.rows.contains(row) || chosen!.side != side { mouseDown(with: event) }
    let menu = NSMenu()
    for (title, action) in [("Copy Lines", #selector(copyChosen)), ("Copy Change From Left", #selector(copyOld)), ("Copy Change From Right", #selector(copyNew))] {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self
      menu.addItem(item)
    }
    menu.autoenablesItems = false
    for item in menu.items.dropFirst() { item.isEnabled = current >= 0 }
    return menu
  }
  func choose(_ side: Int, _ first: Int, _ last: Int) { chosen = (side, first...last) }
  func open(_ block: Int) {
    let here = chosen, lines = result.blocks[block].old.count
    opened.insert(block); rebuild()
    chosen = here.map { ($0.side, $0.rows.lowerBound...$0.rows.lowerBound) } // the first of the lines that came out
    if focused { kiwiSay("\(lines) lines unfolded") }
  }
  /// The keyboard goes to another row, or takes in rows up to it.
  private func move(_ step: Int, extending: Bool) {
    guard !result.rows.isEmpty else { return }
    let last = result.rows.count - 1, side = chosen?.side ?? 1, here: Int
    if let chosen { here = extending && chosen.rows.lowerBound < anchor ? chosen.rows.lowerBound : extending ? chosen.rows.upperBound : step < 0 ? chosen.rows.lowerBound : chosen.rows.upperBound }
    else { here = (current >= 0 ? rowOf(block: current) : row(at: visibleRect.minY + 1)) - step }
    let next = min(last, max(0, here + step))
    if !extending || chosen == nil { anchor = next }
    chosen = (side, min(anchor, next)...max(anchor, next))
    if changed(next) { current = result.rows[next].block; kiwiCompare.window?.count() }
    kiwiCompare.window?.edge.follow(false)
    scrollToVisible(NSRect(x: 0, y: tops[next], width: 1, height: tops[next + 1] - tops[next]).insetBy(dx: 0, dy: -cell.height))
    needsDisplay = true
    kiwiMoved(to: spokenRow(next))
  }
  @objc func copyChosen() { if let text = chosenText { kiwiCompare.copy(text) } else if current >= 0 { copyNew() } else { NSSound.beep() } }
  @objc private func copyOld() { kiwiCompare.copy(change(0)) }
  @objc private func copyNew() { kiwiCompare.copy(change(1)) }
  func change(_ side: Int) -> String {
    guard current >= 0 else { return "" }
    let block = result.blocks[current]
    return (side == 0 ? old.lines[block.old] : new.lines[block.new]).joined(separator: "\n")
  }
  /// Folded lines between chosen ones are copied too: they are part of the text.
  var chosenText: String? {
    guard let chosen else { return nil }
    var lines: [String] = []
    for index in chosen.rows {
      let row = result.rows[index]
      if row.hidden > 0 { let block = result.blocks[row.block], skip = row.block == 0 ? 0 : style.context
        if chosen.side == 0 { lines += old.lines[(block.old.lowerBound + skip)..<(block.old.lowerBound + skip + row.hidden)] } else { lines += new.lines[(block.new.lowerBound + skip)..<(block.new.lowerBound + skip + row.hidden)] }
      } else if inline { lines.append(row.new >= 0 ? new.lines[row.new] : old.lines[row.old]) }
      else if chosen.side == 0 ? row.old >= 0 : row.new >= 0 { lines.append(chosen.side == 0 ? old.lines[row.old] : new.lines[row.new]) }
    }
    return lines.joined(separator: "\n")
  }
  override func selectAll(_ sender: Any?) { if !result.rows.isEmpty { chosen = (chosen?.side ?? 1, 0...(result.rows.count - 1)); needsDisplay = true } }

  /// Goes round at the ends.
  func step(_ direction: Int) {
    let changes = result.changes
    guard !changes.isEmpty else { NSSound.beep(); return }
    if let at = changes.firstIndex(of: current) { current = changes[(at + direction + changes.count) % changes.count] }
    else { current = direction > 0 ? changes[0] : changes[changes.count - 1] }
    chosen = nil
    let first = rowOf(block: current), top = tops[first], height = visibleRect.height
    scroll(NSPoint(x: 0, y: max(0, min(top - height / 3, bounds.height - height))))
    needsDisplay = true
  }
  override func keyDown(with event: NSEvent) {
    switch event.charactersIgnoringModifiers {
    case "n", "j", "]": kiwiCompare.window?.next()
    case "p", "k", "[": kiwiCompare.window?.previous()
    case "\u{1b}": window?.performClose(nil)
    case "\r", "\u{3}", " ":
      guard let chosen, chosen.rows.count == 1, result.rows[chosen.rows.lowerBound].hidden > 0 else { return NSSound.beep() }
      open(result.rows[chosen.rows.lowerBound].block)
    default: interpretKeyEvents([event])
    }
  }
  override func doCommand(by selector: Selector) {
    let page = visibleRect.height - cell.height, here = visibleRect.minY
    func go(_ y: CGFloat) { scroll(NSPoint(x: 0, y: max(0, min(y, bounds.height - visibleRect.height)))) }
    switch selector {
    case #selector(moveDown(_:)): move(1, extending: false)
    case #selector(moveUp(_:)): move(-1, extending: false)
    case #selector(moveDownAndModifySelection(_:)): move(1, extending: true)
    case #selector(moveUpAndModifySelection(_:)): move(-1, extending: true)
    case #selector(moveLeft(_:)), #selector(moveRight(_:)):
      guard !inline, let now = chosen else { return }
      chosen = (selector == #selector(moveLeft(_:)) ? 0 : 1, now.rows); spoken = [:]; needsDisplay = true
      kiwiMoved(to: spokenRow(now.rows.upperBound))
    case #selector(insertTab(_:)): window?.selectNextKeyView(nil)
    case #selector(insertBacktab(_:)): window?.selectPreviousKeyView(nil)
    case #selector(scrollPageDown(_:)), #selector(pageDown(_:)): go(here + page)
    case #selector(scrollPageUp(_:)), #selector(pageUp(_:)): go(here - page)
    case #selector(scrollToBeginningOfDocument(_:)), #selector(moveToBeginningOfDocument(_:)): go(0)
    case #selector(scrollToEndOfDocument(_:)), #selector(moveToEndOfDocument(_:)): go(bounds.height)
    default: super.doCommand(by: selector)
    }
  }
  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .list }
  override func accessibilityLabel() -> String? { "Comparison" }
  override func accessibilityHelp() -> String? { "N and P go to the next and the previous change, arrow keys to a line. Return unfolds." }
  /// Every line, or those around what is in view when there are very many.
  override func accessibilityChildren() -> [Any]? {
    guard !result.rows.isEmpty else { return [] }
    let middle = row(at: visibleRect.midY), from = result.rows.count <= 2000 ? 0 : max(0, middle - 500)
    return (from..<min(result.rows.count, from + 2000)).map(spokenRow)
  }
  override func accessibilitySelectedChildren() -> [Any]? { chosen.map { $0.rows.prefix(2000).map(spokenRow) } ?? [] }
  override var accessibilityFocusedUIElement: Any? { chosen.map { spokenRow($0.rows.upperBound) } ?? self }
  private var spoken: [Int: KiwiSpokenRow] = [:]
  private func spokenRow(_ index: Int) -> KiwiSpokenRow {
    if let made = spoken[index] { return made }
    let fold = result.rows[index].hidden > 0
    let made = KiwiSpokenRow(self, fold ? .button : .staticText, say(index), fold ? "Press Return to unfold them" : nil) { [weak self] in
      guard let self, index + 1 < self.tops.count else { return .zero }
      return NSRect(x: 0, y: self.tops[index], width: self.bounds.width, height: self.tops[index + 1] - self.tops[index])
    }
    made.chosen = { [weak self] in self?.chosen?.rows.contains(index) == true }
    if fold { let block = result.rows[index].block; made.press = { [weak self] in self?.open(block) } }
    spoken[index] = made
    return made
  }
  fileprivate func say(_ index: Int) -> String {
    let row = result.rows[index]
    func line(_ side: CompareSide, _ at: Int) -> String { side.lines[at].trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : String(side.lines[at].prefix(1000)) }
    if row.hidden > 0 { return "\(row.hidden) unchanged lines, folded" }
    if !changed(index) { return "Line \(row.new + 1): \(line(new, row.new))" }
    return [row.old >= 0 ? "Removed line \(row.old + 1): \(line(old, row.old))" : nil, row.new >= 0 ? "Added line \(row.new + 1): \(line(new, row.new))" : nil].compactMap { $0 }.joined(separator: ". ")
  }
  /// The change that N or P went to, without reading pages of it.
  fileprivate var changeSaid: String {
    guard current >= 0 else { return "" }
    let first = rowOf(block: current), rows = (first..<min(first + 6, result.rows.count)).filter { result.rows[$0].block == current }
    return rows.map(say).joined(separator: ". ")
  }
  func describe(_ most: Int) -> String {
    result.rows.prefix(most).enumerated().map { index, row in
      if row.hidden > 0 { return "\(row.hidden) unchanged lines" }
      if !changed(index) { return "  " + new.lines[row.new] }
      return [row.old >= 0 ? "- " + old.lines[row.old] : nil, row.new >= 0 ? "+ " + new.lines[row.new] : nil].compactMap { $0 }.joined(separator: "\n")
    }.joined(separator: "\n")
  }
  /// For checks: the marked words of every row.
  func marked() -> String {
    result.rows.indices.filter { result.rows[$0].hidden == 0 && changed($0) }.map { index in
      let row = result.rows[index], found = words(index)
      let one = row.old >= 0 ? found.0.map { (old.lines[row.old] as NSString).substring(with: $0) } : [], two = row.new >= 0 ? found.1.map { (new.lines[row.new] as NSString).substring(with: $0) } : []
      return one.joined(separator: "|") + " > " + two.joined(separator: "|")
    }.joined(separator: "\n")
  }
}

/// The top of one side: where its text is from, and copying it.
private final class CompareHead: NSView {
  let side: Int, source = NSPopUpButton(frame: .zero, pullsDown: true), copy = NSButton()
  init(_ side: Int) {
    self.side = side
    super.init(frame: .zero)
    source.isBordered = false; source.font = .systemFont(ofSize: 12, weight: .medium); source.target = self; source.action = #selector(picked)
    source.setAccessibilityLabel(side == 0 ? "Left text" : "Right text"); (source.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
    copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy"); copy.isBordered = false; copy.contentTintColor = .secondaryLabelColor
    copy.toolTip = side == 0 ? "Copy the left text" : "Copy the right text"; copy.setAccessibilityLabel(copy.toolTip!); copy.target = self; copy.action = #selector(copyAll)
    addSubview(source); addSubview(copy)
    registerForDraggedTypes([.fileURL, .string])
  }
  required init?(coder: NSCoder) { nil }
  func show(_ text: CompareSide) {
    source.removeAllItems()
    source.addItem(withTitle: text.empty ? "Choose a text…" : text.title)
    for (title, symbol) in [("Clipboard", "doc.on.clipboard"), ("File…", "doc"), ("Project Notes", "note.text"), ("Shared Notes", "note.text")] {
      source.addItem(withTitle: title); source.lastItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    copy.isHidden = text.empty
    let side = side == 0 ? "Left text" : "Right text"
    kiwiName(source, text.empty ? side + ", none chosen" : "\(side), \(text.title)", "Opens a menu of texts to compare. A file can be dropped here too") // a pull-down button does not say what it shows
  }
  override func layout() {
    super.layout()
    copy.frame = NSRect(x: bounds.width - 32, y: 3, width: 24, height: 22)
    source.sizeToFit()
    source.frame = NSRect(x: 8, y: 3, width: min(source.frame.width, bounds.width - 48), height: 22)
  }
  @objc private func copyAll() { kiwiCompare.copy(kiwiCompare.sides[side].text) }
  @objc private func picked() {
    switch source.indexOfSelectedItem {
    case 1: kiwiCompare.clipboard(side)
    case 2: kiwiCompare.file(side)
    case 3: kiwiCompare.report("notes \(side)")
    case 4: kiwiCompare.report("shared \(side)")
    default: break
    }
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    if let url = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first { kiwiCompare.read(url, side); return true }
    guard let text = sender.draggingPasteboard.string(forType: .string) else { return false }
    kiwiCompare.set(side, "Dropped text", text)
    return true
  }
}

@MainActor final class CompareWindow: NSView, NSWindowDelegate {
  private let layoutPicker = NSSegmentedControl(labels: ["Side by Side", "Inline"], trackingMode: .selectOne, target: nil, action: nil), spaces = NSPopUpButton(), status = NSTextField(labelWithString: "")
  private let back = NSButton(), forward = NSButton(), swap = NSButton(), spinner = NSProgressIndicator(), notice = NSTextField(labelWithString: ""), scroll = NSScrollView(), rule = NSBox(), line = NSBox()
  private let heads = [CompareHead(0), CompareHead(1)]
  let text = CompareText(), edge = KiwiFocusEdge()
  override var isFlipped: Bool { true }
  static let whitespace = [("exact", "Compare Spaces"), ("ends", "Ignore Spaces at Line Ends"), ("ignore", "Ignore All Spaces")]

  override init(frame: NSRect) {
    super.init(frame: frame)
    layoutPicker.target = self; layoutPicker.action = #selector(layoutPicked); kiwiName(layoutPicker, "Layout")
    spaces.addItems(withTitles: Self.whitespace.map(\.1)); spaces.target = self; spaces.action = #selector(spacesPicked); kiwiName(spaces, "Spaces")
    for (button, symbol, label, action) in [(back, "chevron.up", "Previous Change (⇧⌘G)", #selector(previous)), (forward, "chevron.down", "Next Change (⌘G)", #selector(next)), (swap, "arrow.left.arrow.right", "Swap Sides", #selector(swapSides))] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label); button.toolTip = label; button.setAccessibilityLabel(label)
      button.target = self; button.action = action; button.bezelStyle = .texturedRounded
    }
    swap.isBordered = false; swap.contentTintColor = .secondaryLabelColor
    status.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); status.textColor = .secondaryLabelColor; status.alignment = .right; status.lineBreakMode = .byTruncatingTail
    notice.font = .systemFont(ofSize: 13); notice.textColor = .secondaryLabelColor; notice.alignment = .center; notice.maximumNumberOfLines = 0
    spinner.style = .spinning; spinner.controlSize = .small; spinner.isDisplayedWhenStopped = false
    rule.boxType = .separator; line.boxType = .separator
    scroll.hasVerticalScroller = true; scroll.documentView = text; scroll.drawsBackground = true; scroll.backgroundColor = .textBackgroundColor
    for part in [layoutPicker, spaces, status, back, forward, swap, spinner, scroll, notice, rule, line] + heads + [edge] as [NSView] { addSubview(part) }
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    let width = bounds.width, half = floor(width / 2)
    layoutPicker.sizeToFit(); spaces.sizeToFit()
    layoutPicker.frame.origin = NSPoint(x: 12, y: 9)
    spaces.frame.origin = NSPoint(x: layoutPicker.frame.maxX + 8, y: 8)
    forward.frame = NSRect(x: width - 42, y: 8, width: 30, height: 24); back.frame = NSRect(x: width - 74, y: 8, width: 30, height: 24)
    status.frame = NSRect(x: spaces.frame.maxX + 8, y: 12, width: max(0, back.frame.minX - spaces.frame.maxX - 18), height: 17)
    spinner.frame = NSRect(x: back.frame.minX - 26, y: 12, width: 16, height: 16)
    line.frame = NSRect(x: 0, y: 40, width: width, height: 1); rule.frame = NSRect(x: 0, y: 69, width: width, height: 1)
    heads[0].frame = NSRect(x: 0, y: 41, width: half - 12, height: 28); heads[1].frame = NSRect(x: half + 12, y: 41, width: width - half - 12, height: 28)
    swap.frame = NSRect(x: half - 12, y: 44, width: 24, height: 22)
    scroll.frame = NSRect(x: 0, y: 70, width: width, height: max(0, bounds.height - 70)); edge.frame = scroll.frame
    let high = ceil(notice.sizeThatFits(NSSize(width: width - 80, height: 200)).height)
    notice.frame = NSRect(x: 40, y: 70 + (bounds.height - 70 - high) / 2, width: width - 80, height: high)
    text.measure()
  }
  fileprivate func show(busy: Bool) {
    let sides = kiwiCompare.sides, style = kiwiCompare.style
    for (head, side) in zip(heads, sides) { head.show(side); head.needsLayout = true }
    layoutPicker.selectedSegment = style.view == "inline" ? 1 : 0
    spaces.selectItem(at: Self.whitespace.firstIndex { $0.0 == style.whitespace } ?? 0)
    if busy { spinner.startAnimation(nil); status.stringValue = "" } else { spinner.stopAnimation(nil) }
    let result = text.result, missing = sides.contains { $0.empty }
    notice.stringValue = kiwiCompare.problem ?? (missing ? sides[0].empty == sides[1].empty ? "Choose two texts above, or select something in a terminal and use Compare From Here." : "Choose the \(sides[0].empty ? "first" : "second") text above, or select something in a terminal and use Compare With This." : busy ? "" : result.changes.isEmpty ? (sides[0].text == sides[1].text ? "The two texts are the same." : "Only spaces or line ends differ.") : "")
    text.isHidden = missing || result.changes.isEmpty || kiwiCompare.problem != nil
    back.isEnabled = !text.isHidden; forward.isEnabled = !text.isHidden
    notice.isHidden = notice.stringValue.isEmpty
    if !busy { count(); if window?.isVisible == true { kiwiSaySoon("compare", summary.replacingOccurrences(of: "−", with: "removed ").replacingOccurrences(of: "+", with: "added "), after: 0.3) } }
    needsLayout = true
  }
  func count() {
    let result = text.result
    status.isHidden = text.isHidden
    guard !text.isHidden else { status.stringValue = ""; return }
    let at = result.changes.firstIndex(of: text.current).map { "\($0 + 1) of " } ?? "", changes = result.changes.count
    status.stringValue = "\(at)\(changes.formatted()) \(changes == 1 ? "change" : "changes")  ·  −\(result.removed.formatted())  +\(result.added.formatted())"
  }
  var summary: String { [notice.stringValue, status.stringValue].filter { !$0.isEmpty }.joined(separator: "\n") }
  @objc func next() { guard !text.isHidden else { return }; text.step(1); said() }
  @objc func previous() { guard !text.isHidden else { return }; text.step(-1); said() }
  private func said() { count(); if let at = text.result.changes.firstIndex(of: text.current) { kiwiSay("Change \(at + 1) of \(text.result.changes.count). \(text.changeSaid)", urgent: true) } }
  @objc private func swapSides() { kiwiCompare.sides.swapAt(0, 1); kiwiCompare.problems.swapAt(0, 1); kiwiCompare.compare() }
  @objc private func layoutPicked() { kiwiCompare.style.view = layoutPicker.selectedSegment == 1 ? "inline" : "side"; kiwiCompare.compare() }
  @objc private func spacesPicked() { kiwiCompare.style.whitespace = Self.whitespace[spaces.indexOfSelectedItem].0; kiwiCompare.compare() }
  func edit(_ name: String) -> Bool {
    switch name {
    case "copy": text.copyChosen()
    case "selectAll": text.selectAll(nil)
    case "search-next": next()
    case "search-previous": previous()
    case "close": window?.performClose(nil)
    default: return name == "paste" || name == "search"
    }
    return true
  }
  func windowWillClose(_ notification: Notification) { kiwiCompare.closed() }
}

@MainActor final class KiwiCompareModel {
  fileprivate var sides = [CompareSide(), CompareSide()], style = CompareStyle(), configured: CompareStyle?
  private var holder: NSWindow?, run = 0
  private(set) var window: CompareWindow?, busy = false, held = 0.0 // milliseconds the last result took on the main thread
  var problems: [String?] = [nil, nil] // of each side
  var problem: String? { problems.compactMap { $0 }.first }
  var choices: [String] = [], handedOver: UnsafeMutablePointer<CChar>?, board = NSPasteboard.general
  private let queue = DispatchQueue(label: "kiwi.compare", qos: .userInitiated), latest = Counter()
  /// The newest run, for the older ones to see that nobody waits for them.
  private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var value = 0
    func set(_ next: Int) { lock.lock(); value = next; lock.unlock() }
    func isNot(_ run: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return value != run }
  }

  func report(_ choice: String) { choices.append(choice); glfwPostEmptyEvent() }
  func hand(_ text: String) -> UnsafePointer<CChar>? { free(handedOver); handedOver = strdup(text); return UnsafePointer(handedOver) }
  func copy(_ text: String) { board.clearContents(); board.setString(text, forType: .string) }

  func set(_ side: Int, _ title: String, _ text: String) {
    problems[side] = nil
    if text.utf8.count > CompareSide.maximum { problems[side] = "“\(title)” is too long to compare (over \(CompareSide.maximum >> 20) MB)."; sides[side] = CompareSide(title, ""); refresh(); return }
    sides[side] = CompareSide(title, text)
    compare()
  }
  func clear() { sides = [CompareSide(), CompareSide()]; problems = [nil, nil] }
  func clipboard(_ side: Int) {
    guard let text = board.string(forType: .string), !text.isEmpty else { problems[side] = "There is no text on the clipboard."; refresh(); return }
    set(side, "Clipboard", text)
  }
  func file(_ side: Int) {
    guard let holder else { return }
    let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.message = "Choose a text file to compare."
    panel.beginSheetModal(for: holder) { answer in if answer == .OK, let url = panel.url { self.read(url, side) } }
  }
  func read(_ url: URL, _ side: Int) {
    let name = url.lastPathComponent
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { problems[side] = "“\(name)” is not a file."; refresh(); return }
    guard values.fileSize ?? 0 <= CompareSide.maximum else { problems[side] = "“\(name)” is too long to compare (over \(CompareSide.maximum >> 20) MB)."; refresh(); return }
    guard let data = try? Data(contentsOf: url) else { problems[side] = "“\(name)” cannot be read."; refresh(); return }
    guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { problems[side] = "“\(name)” is not a text file."; refresh(); return }
    set(side, name, text)
  }

  func compare() {
    run += 1; latest.set(run)
    guard !sides[0].empty, !sides[1].empty else { busy = false; refresh(); return }
    let old = sides[0], new = sides[1], style = self.style, run = self.run, latest = self.latest
    busy = true; refresh()
    queue.async {
      let old = old.cut(), new = new.cut()
      guard var result = CompareResult.compare(old, new, style, stop: { latest.isNot(run) }) else { return }
      result.layOut(old, new, style, [])
      let ready = result
      DispatchQueue.main.async { MainActor.assumeIsolated {
        guard run == self.run else { return }
        self.busy = false
        let start = DispatchTime.now().uptimeNanoseconds
        self.make().text.fill(old, new, ready, style)
        self.refresh()
        self.held = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
      } }
    }
  }
  private func make() -> CompareWindow { if let window { return window }; let made = CompareWindow(frame: NSRect(x: 0, y: 0, width: 980, height: 640)); window = made; return made }
  private func refresh() { window?.show(busy: busy) }

  fileprivate func show(_ style: CompareStyle, front: Bool) {
    if style != configured { configured = style; self.style = style } // what was picked in the window lasts until a setting changes
    let view = make()
    if front {
      if holder == nil {
        let made = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        made.title = "Compare"; made.isReleasedWhenClosed = false; made.tabbingMode = .disallowed; made.identifier = .init("KiwiCompare")
        made.contentView = view; made.contentMinSize = NSSize(width: 560, height: 300); made.delegate = view
        made.center(); made.setFrameAutosaveName("KiwiCompare")
        holder = made
      }
      holder?.makeKeyAndOrderFront(nil); holder?.makeFirstResponder(view.text)
    }
    compare()
  }
  /// Megabytes are not kept for a window that is gone.
  func closed() { run += 1; latest.set(run); busy = false; clear(); window?.text.fill(CompareSide(), CompareSide(), CompareResult(), style); report("closed") }
  func owns(_ other: NSWindow?) -> Bool { other != nil && other === holder }
}
@MainActor let kiwiCompare = KiwiCompareModel()
@MainActor func compareWindowEdit(_ window: NSWindow?, _ name: String) -> Bool { kiwiCompare.owns(window) && kiwiCompare.window?.edit(name) == true }

/// Side 0 is the left or earlier text, 1 the right one. No text empties the side.
@MainActor @_cdecl("kiwi_compare_set")
public func kiwi_compare_set(_ side: Int32, _ title: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>?, _ bytes: Int) {
  guard let text else { kiwiCompare.sides[Int(side)] = CompareSide(); kiwiCompare.problems[Int(side)] = nil; return }
  kiwiCompare.set(Int(side), String(cString: title), String(decoding: UnsafeRawBufferPointer(start: text, count: bytes), as: UTF8.self))
}
/// Reads the clipboard: only for something the user chose.
@MainActor @_cdecl("kiwi_compare_clipboard")
public func kiwi_compare_clipboard(_ side: Int32) { kiwiCompare.clipboard(Int(side)) }
@MainActor @_cdecl("kiwi_compare_show")
public func kiwi_compare_show(_ json: UnsafePointer<CChar>, _ front: Int32) -> Int32 {
  guard let style = try? JSONDecoder().decode(CompareStyle.self, from: Data(String(cString: json).utf8)) else { return 0 }
  kiwiCompare.show(style, front: front != 0)
  return 1
}
/// "notes SIDE", "shared SIDE" or "closed", or NULL.
@MainActor @_cdecl("kiwi_compare_take")
public func kiwi_compare_take() -> UnsafePointer<CChar>? { kiwiCompare.choices.isEmpty ? nil : kiwiCompare.hand(kiwiCompare.choices.removeFirst()) }

/// For checks, without a window: "wait" until compared, "describe", "marks", "next", "previous", "open N" a folded stretch,
/// "choose SIDE FIRST LAST" rows, "chosen", "change SIDE", "copy", "file SIDE PATH", "pasteboard NAME", "close", or "picture WIDTH HEIGHT light|dark PATH".
@MainActor @_cdecl("kiwi_compare_test")
public func kiwi_compare_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let it = kiwiCompare, parts = String(cString: request).split(separator: " ", maxSplits: 4).map(String.init), view = it.window
  var answer = ""
  switch parts.first ?? "" {
  case "wait": let end = Date(timeIntervalSinceNow: 60); while it.busy && Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002)) }; answer = it.busy ? "busy" : view?.summary ?? ""
  case "held": answer = String(format: "%.0f", it.held)
  case "describe": answer = (view?.summary ?? "") + "\n" + (view?.text.describe(2000) ?? "")
  case "marks": answer = view?.text.marked() ?? ""
  case "next": view?.next(); answer = view?.summary ?? ""
  case "previous": view?.previous(); answer = view?.summary ?? ""
  case "open": view?.text.open(Int(parts[1])!)
  case "choose": view?.text.choose(Int(parts[1])!, Int(parts[2])!, Int(parts[3])!)
  case "chosen": answer = view?.text.chosenText ?? ""
  case "change": answer = view?.text.change(Int(parts[1])!) ?? ""
  case "copy": _ = view?.edit("copy")
  case "file": it.read(URL(fileURLWithPath: parts.dropFirst(2).joined(separator: " ")), Int(parts[1])!)
  case "pasteboard": it.board = NSPasteboard(name: .init(parts[1]))
  case "board": answer = it.board.string(forType: .string) ?? ""
  case "close": it.closed()
  case "shown": answer = view?.window?.isVisible == true ? "open" : "closed"
  case "picture":
    guard let view else { break }
    view.setFrameSize(NSSize(width: Double(parts[1])!, height: Double(parts[2])!))
    answer = drawOffscreen(view, look: parts[3], to: parts[4]) { view.layoutSubtreeIfNeeded(); view.text.measure(force: true) } ? "drawn" : "failed"
  default: break
  }
  return it.hand(answer)
}
