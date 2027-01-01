// Find in the page, with the look and the keys of Kiwi's own find bar.
//
// The search runs in a script world of Kiwi's own, so the page cannot change it. It marks matches with the browser's
// highlights and leaves the page's elements alone. It does not look into frames or shadow trees.
import AppKit
import WebKit

@MainActor let browserWorld = WKContentWorld.world(name: "kiwi")

// Gets `query` and `step`: 0 for a new query, 1 and -1 for the next and the previous match. An empty query ends it.
private let findScript = """
const box = window.kiwiFind || (window.kiwiFind = { start: -1, range: null });
if (document.contentType === 'application/pdf') return { pdf: true };
if (!window.CSS || !CSS.highlights || !document.body) return { at: 0, count: 0, more: false };
const clear = () => { CSS.highlights.delete('kiwi-find'); CSS.highlights.delete('kiwi-find-now') };
if (query === '') {
  clear();
  if (box.range && box.range.startContainer.isConnected) { const s = getSelection(); s.removeAllRanges(); s.addRange(box.range) }
  box.start = -1; box.range = null;
  return { at: 0, count: 0, more: false };
}
const nodes = [], starts = [], blocks = new Map();
let text = '', last = null, apart = false;
const block = node => {
  let found = blocks.get(node);
  if (found === undefined) { found = /^(inline|contents|ruby)/.test(getComputedStyle(node).display) && node.parentElement ? block(node.parentElement) : node; blocks.set(node, found) }
  return found };
const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, { acceptNode: node => {
  if (node.nodeType === 3) return NodeFilter.FILTER_ACCEPT;
  if (/^(script|style|noscript|template|textarea|select)$/i.test(node.tagName)) return NodeFilter.FILTER_REJECT;
  if (/^br$/i.test(node.tagName)) apart = true;
  return node.checkVisibility({ visibilityProperty: true }) || getComputedStyle(node).display === 'contents' ? NodeFilter.FILTER_SKIP : NodeFilter.FILTER_REJECT } });
while (walk.nextNode()) {
  const node = walk.currentNode, own = block(node.parentElement);
  if (own !== last || apart) { if (text) text += '\\u0000'; last = own; apart = false } // a match does not run on into the next paragraph
  nodes.push(node); starts.push(text.length); text += node.data;
}
const words = query.split(/\\s+/).map(part => part.replace(/[.*+?^${}()|[\\]\\\\\\/]/g, '\\\\$&'));
const pattern = new RegExp(words.join('\\\\s+'), 'giu'), found = [];
let match, more = false;
while ((match = pattern.exec(text))) {
  if (!match[0].length) { pattern.lastIndex++; continue }
  if (found.length === 1000) { more = true; break }
  found.push([match.index, match.index + match[0].length]);
}
clear();
if (!found.length) { box.range = null; return { at: 0, count: 0, more: false } }
const place = (index, end) => {
  let low = 0, high = nodes.length - 1;
  while (low < high) { const middle = (low + high + 1) >> 1; if (starts[middle] < index + (end ? 0 : 1)) low = middle; else high = middle - 1 }
  return [nodes[low], index - starts[low]] };
const ranges = found.map(([from, to]) => { const range = new Range(); range.setStart(...place(from, false)); range.setEnd(...place(to, true)); return range });
let at;
if (box.start >= 0) {
  const near = found.findIndex(entry => entry[0] >= box.start), same = near < 0 ? found.length : near;
  at = step === 0 ? same % found.length : step > 0 ? (near >= 0 && found[near][0] === box.start ? near + 1 : same) % found.length : (same - 1 + found.length) % found.length;
} else { at = Math.max(0, ranges.findIndex(range => range.getBoundingClientRect().bottom >= 0)) } // from what is on screen
box.start = found[at][0]; box.range = ranges[at];
if (!window.kiwiSheet) {
  window.kiwiSheet = new CSSStyleSheet();
  window.kiwiSheet.replaceSync('::highlight(kiwi-find){background-color:#ffe066;color:#000}::highlight(kiwi-find-now){background-color:#ff9f1a;color:#000}');
}
if (!document.adoptedStyleSheets.includes(window.kiwiSheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, window.kiwiSheet];
const now = new Highlight(ranges[at]); now.priority = 1;
CSS.highlights.set('kiwi-find', new Highlight(...ranges)); CSS.highlights.set('kiwi-find-now', now);
const seen = () => { const r = ranges[at].getBoundingClientRect(); return r.top >= 50 && r.bottom <= innerHeight && r.left >= 0 && r.right <= innerWidth };
if (!seen()) ranges[at].startContainer.parentElement.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
if (!seen()) { const r = ranges[at].getBoundingClientRect(); scrollBy({ top: r.top - innerHeight / 2, left: r.left < 0 || r.right > innerWidth ? r.left - innerWidth / 2 : 0, behavior: 'instant' }) }
return { at: at + 1, count: found.length, more };
"""

@MainActor final class BrowserFind: NSVisualEffectView, NSSearchFieldDelegate {
  let entry = NSSearchField(), status = NSTextField(labelWithString: "")
  private let previous = NSButton(), next = NSButton(), done = NSButton()
  private weak var panel: BrowserPanel?
  private var turn = 0
  override var isFlipped: Bool { true }

  init(_ panel: BrowserPanel) {
    self.panel = panel
    super.init(frame: .zero)
    material = .headerView; blendingMode = .withinWindow; state = .active
    wantsLayer = true; layer?.cornerRadius = 7; layer?.cornerCurve = .continuous; layer?.masksToBounds = true
    entry.delegate = self; entry.sendsSearchStringImmediately = true; entry.placeholderString = "Find in page"; entry.setAccessibilityLabel("Find in page")
    status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); status.textColor = .secondaryLabelColor; status.lineBreakMode = .byTruncatingTail
    for (button, symbol, label, action) in [(previous, "chevron.up", "Previous match", #selector(goBack)), (next, "chevron.down", "Next match", #selector(goOn)), (done, nil, "Done", #selector(finish))] as [(NSButton, String?, String, Selector)] {
      button.bezelStyle = .texturedRounded; button.controlSize = .regular; button.title = label; button.toolTip = label; button.setAccessibilityLabel(label); button.target = self; button.action = action
      if let symbol { button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 12, weight: .medium)); button.imagePosition = .imageOnly }
    }
    done.toolTip = "Close Find"; done.setAccessibilityLabel("Close Find")
    for part in [entry, previous, next, status, done] as [NSView] { addSubview(part) }
    setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Find in Page")
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    let width = bounds.width, count: CGFloat = width < 330 ? 62 : 84
    done.frame = NSRect(x: width - 8 - 54, y: 6, width: 54, height: 24)
    status.frame = NSRect(x: done.frame.minX - 4 - count, y: 10, width: count, height: 16)
    next.frame = NSRect(x: status.frame.minX - 4 - 28, y: 6, width: 28, height: 24)
    previous.frame = NSRect(x: next.frame.minX - 4 - 28, y: 6, width: 28, height: 24)
    entry.frame = NSRect(x: 8, y: 6, width: max(40, previous.frame.minX - 12), height: 24)
  }
  func take() { window?.makeFirstResponder(entry); entry.selectText(nil) }
  func controlTextDidChange(_ note: Notification) { look(0) }
  @objc func goOn() { look(1) }
  @objc func goBack() { look(-1) }
  @objc func finish() { panel?.endFind() }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    if selector == #selector(NSResponder.insertNewline(_:)) { look(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1); return true }
    if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) { look(-1); return true }
    guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
    finish(); return true
  }
  /// An empty query takes the marks away.
  func look(_ step: Int) {
    turn += 1
    let mine = turn, query = entry.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let web = panel?.web else { return }
    web.callAsyncJavaScript(findScript, arguments: ["query": String(query.prefix(500)), "step": step], in: nil, in: browserWorld) { [weak self] result in MainActor.assumeIsolated {
      guard let self, self.turn == mine, self.superview != nil else { return }
      let facts = (try? result.get()) as? [String: Any] ?? [:]
      if facts["pdf"] as? Bool == true { self.lookInPDF(web, query, step); return }
      self.show(query, facts["at"] as? Int ?? 0, facts["count"] as? Int ?? 0, facts["more"] as? Bool ?? false)
    } }
  }
  private func show(_ query: String, _ at: Int, _ count: Int, _ more: Bool) {
    status.stringValue = query.isEmpty ? "" : count == 0 ? "No matches" : "\(at)/\(count)\(more ? "+" : "")"
    previous.isEnabled = count > 0; next.isEnabled = count > 0
    if !query.isEmpty { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: count == 0 ? "No matches" : "Match \(at) of \(count)"]) }
  }
  /// WebKit searches a PDF itself, and does not say how many there are.
  private func lookInPDF(_ web: WKWebView, _ query: String, _ step: Int) {
    guard !query.isEmpty else { show("", 0, 0, false); return }
    let how = WKFindConfiguration(); how.backwards = step < 0; how.wraps = true
    web.find(query, configuration: how) { [weak self] result in MainActor.assumeIsolated {
      self?.status.stringValue = result.matchFound ? "Found" : "No matches"
      self?.previous.isEnabled = result.matchFound; self?.next.isEnabled = result.matchFound
    } }
  }
}

extension BrowserPanel {
  func beginFind() {
    guard web != nil, !showing else { return }
    if find == nil { let made = BrowserFind(self); find = made; addSubview(made, positioned: .above, relativeTo: notice); needsLayout = true; layoutSubtreeIfNeeded() }
    find?.take()
    if find?.entry.stringValue.isEmpty == false { find?.look(0) }
  }
  func endFind() {
    guard let old = find else { return }
    lastSearch = old.entry.stringValue
    old.entry.stringValue = ""; old.look(0) // leaves the match selected
    find = nil; old.removeFromSuperview()
    if holdsFocus || window?.firstResponder === window { focus() }
  }
  /// Find Next and Find Previous also work with the bar closed, with the words searched for last.
  func findAgain(_ step: Int) {
    if find == nil { guard !lastSearch.isEmpty else { beginFind(); return }; beginFind(); find?.entry.stringValue = lastSearch; find?.look(0); return }
    find?.look(step)
  }
  func layoutFind() {
    let width = min(420, page.frame.width - 16)
    find?.frame = NSRect(x: page.frame.maxX - width - 8, y: page.frame.minY + 8, width: max(0, width), height: 36)
  }
}
