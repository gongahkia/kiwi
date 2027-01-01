// The sheet that asks about a risky paste: why, the text itself with the risky parts marked, and the
// other ways to paste it. src/kiwi/app/paste_protection.lua decides all of what it says.
import AppKit

private struct Review: Decodable {
  struct Reason: Decodable { var title: String, detail: String? }
  struct Run: Decodable { var t: String, r: Bool?, q: Bool? } // text, risky, or quiet: what Kiwi adds
  struct Choice: Decodable { var title: String, note: String?, preview: [Run] }
  var title: String, reasons: [Reason], choices: [Choice], chosen: Int
}

@MainActor private final class PasteReview: NSObject {
  let review: Review, panel: NSPanel, popup = NSPopUpButton(), note = NSTextField(wrappingLabelWithString: ""), text = NSTextView()
  let width: CGFloat = 540

  init(_ review: Review) {
    self.review = review
    panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    super.init()
    let inner = width - 40
    let title = NSTextField(labelWithString: review.title); title.font = .systemFont(ofSize: 15, weight: .semibold)
    let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Caution")!.withSymbolConfiguration(.init(pointSize: 20, weight: .medium))!)
    icon.contentTintColor = .systemOrange
    let head = NSStackView(views: [icon, title]); head.spacing = 10

    let reasons = NSStackView(); reasons.orientation = .vertical; reasons.alignment = .leading; reasons.spacing = 6
    for reason in review.reasons {
      let words = NSMutableAttributedString(string: reason.title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor])
      if let detail = reason.detail { words.append(NSAttributedString(string: "\n" + detail, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])) }
      let label = NSTextField(wrappingLabelWithString: ""); label.attributedStringValue = words; label.isSelectable = false
      label.preferredMaxLayoutWidth = inner; label.widthAnchor.constraint(equalToConstant: inner).isActive = true
      reasons.addArrangedSubview(label)
    }

    text.isEditable = false; text.isSelectable = true; text.drawsBackground = false; text.textContainerInset = NSSize(width: 6, height: 7)
    text.isVerticallyResizable = true; text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
    text.setAccessibilityLabel("Text to paste")
    let most = review.choices.map { $0.preview.reduce(1) { $0 + $1.t.filter { $0 == "\n" }.count + $1.t.count / 74 } }.max() ?? 1 // the same height for every choice
    let box = min(168, max(64, CGFloat(most) * 15 + 18))
    let scroll = NSScrollView(); scroll.documentView = text; scroll.hasVerticalScroller = true; scroll.borderType = .noBorder; scroll.drawsBackground = false
    let frame = NSBox(); frame.boxType = .custom; frame.titlePosition = .noTitle; frame.contentViewMargins = .zero; frame.contentView = scroll
    frame.cornerRadius = 6; frame.borderColor = kiwiHairline; frame.fillColor = .textBackgroundColor; kiwiDecoration(frame)
    frame.widthAnchor.constraint(equalToConstant: inner).isActive = true; frame.heightAnchor.constraint(equalToConstant: box).isActive = true
    text.frame = NSRect(x: 0, y: 0, width: inner, height: box)

    popup.addItems(withTitles: review.choices.map(\.title)); popup.selectItem(at: min(max(review.chosen - 1, 0), review.choices.count - 1))
    popup.target = self; popup.action = #selector(choose); kiwiName(popup, "How to paste")
    let lead = NSTextField(labelWithString: "Paste:"); kiwiDecoration(lead) // the pop-up button's name says it
    let how = NSStackView(views: [lead, popup]); how.spacing = 8
    note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor; note.isSelectable = false
    note.preferredMaxLayoutWidth = inner; note.widthAnchor.constraint(equalToConstant: inner).isActive = true
    let notes = review.choices.map { choice -> CGFloat in note.stringValue = choice.note ?? ""; return choice.note == nil ? 0 : ceil(note.sizeThatFits(NSSize(width: inner, height: 1000)).height) }
    note.heightAnchor.constraint(equalToConstant: notes.max() ?? 0).isActive = true // room for the longest, so nothing jumps
    how.isHidden = review.choices.count < 2; note.isHidden = how.isHidden || notes.max() == 0

    let cancel = NSButton(title: "Cancel", target: self, action: #selector(stop(_:))); cancel.keyEquivalent = "\u{1b}"
    let paste = NSButton(title: "Paste", target: self, action: #selector(stop(_:))); paste.tag = 1; paste.hasDestructiveAction = true // and so without Return
    for button in [cancel, paste] { button.bezelStyle = .rounded; button.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true }
    let space = NSView(); space.setContentHuggingPriority(.init(1), for: .horizontal)
    let buttons = NSStackView(views: [space, cancel, paste]); buttons.spacing = 10
    buttons.widthAnchor.constraint(equalToConstant: inner).isActive = true

    let all = NSStackView(views: [head, reasons, frame, how, note, buttons])
    all.orientation = .vertical; all.alignment = .leading; all.spacing = 12; all.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
    all.setCustomSpacing(6, after: how)
    let content = NSView(); content.addSubview(all); all.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([all.leadingAnchor.constraint(equalTo: content.leadingAnchor), all.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      all.topAnchor.constraint(equalTo: content.topAnchor), all.bottomAnchor.constraint(equalTo: content.bottomAnchor)])
    panel.contentView = content; panel.initialFirstResponder = cancel
    panel.setAccessibilityLabel(review.title)
    choose()
    content.layoutSubtreeIfNeeded(); panel.setContentSize(NSSize(width: width, height: all.fittingSize.height))
  }

  @objc func choose() {
    let choice = review.choices[max(popup.indexOfSelectedItem, 0)], shown = NSMutableAttributedString()
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    for run in choice.preview {
      var look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: run.q == true ? NSColor.tertiaryLabelColor : NSColor.labelColor]
      if run.r == true {
        look[.backgroundColor] = NSColor.systemOrange.withAlphaComponent(0.28); look[.font] = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        look[.underlineStyle] = NSUnderlineStyle.single.rawValue; look[.underlineColor] = NSColor.systemOrange // not by color alone
      }
      shown.append(NSAttributedString(string: run.t, attributes: look))
    }
    text.textStorage?.setAttributedString(shown); text.scroll(.zero)
    note.stringValue = choice.note ?? ""; note.cell?.setAccessibilityElement(choice.note != nil)
    popup.setAccessibilityHelp(choice.note); popup.cell?.setAccessibilityHelp(choice.note)
    if panel.isVisible { kiwiSaySoon("paste", choice.note ?? "", after: 0.3) }
  }

  var answer = 0
  @objc func stop(_ sender: NSButton) { answer = sender.tag == 1 ? max(popup.indexOfSelectedItem, 0) + 1 : 0; NSApp.stopModal() }

  static var armed: (choice: String, delay: Double)?, seen = ""
  /// What the sheet says, line by line: title, reasons, the chosen way and its preview, then the other ways.
  func describe() -> String {
    ([review.title] + review.reasons.map(\.title) + ["chosen: " + (popup.titleOfSelectedItem ?? ""), "preview: " + text.string.replacingOccurrences(of: "\n", with: "\\n")]
      + popup.itemTitles.map { "way: " + $0 }).joined(separator: "\n")
  }
  private func answerForTest(_ test: (choice: String, delay: Double)) {
    let timer = Timer(timeInterval: test.delay, repeats: false) { [self] _ in MainActor.assumeIsolated {
      if test.choice != "cancel", !test.choice.isEmpty { popup.selectItem(withTitle: test.choice); choose() }
      Self.seen = describe()
      func button(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.action == #selector(stop(_:)) && ($0.tag == 1) == (test.choice != "cancel") ? $0 : nil } ?? view.subviews.lazy.compactMap(button).first }
      panel.contentView.flatMap(button)?.performClick(nil)
    } }
    RunLoop.current.add(timer, forMode: .modalPanel)
  }

  func ask(_ window: NSWindow) -> Int {
    if let test = Self.armed { Self.armed = nil; answerForTest(test) }
    NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    window.beginSheet(panel)
    NSApp.runModal(for: panel)
    window.endSheet(panel); panel.orderOut(nil)
    if window.isVisible { window.makeKeyAndOrderFront(nil) }
    return answer
  }
}

/// The number of the choice to paste, 0 for none, or -1 when no sheet can be shown.
@MainActor @_cdecl("kiwi_paste_review")
public func kiwi_paste_review(_ pointer: UnsafeMutableRawPointer?, _ json: UnsafePointer<CChar>) -> Int32 {
  guard let pointer, let review = try? JSONDecoder().decode(Review.self, from: Data(String(cString: json).utf8)), !review.choices.isEmpty else { return -1 }
  let window = Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue()
  guard window.isVisible, window.attachedSheet == nil else { return -1 }
  return Int32(PasteReview(review).ask(window))
}

/// "answer SECONDS WAY" answers the next sheet, with the way it has already for an empty one, or cancel. "seen" is what the last one said.
@MainActor @_cdecl("kiwi_paste_review_test")
public func kiwi_paste_review_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let parts = String(cString: request).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
  if parts[0] == "answer", parts.count == 3, let delay = Double(parts[1]) { PasteReview.armed = (parts[2], delay); PasteReview.seen = "" }
  handedOver.map { free($0) }; handedOver = strdup(PasteReview.seen)
  return UnsafePointer(handedOver)
}
@MainActor private var handedOver: UnsafeMutablePointer<CChar>?

/// Draws the sheet for the tests, without showing it, as it looks with choice `chosen`.
@MainActor @_cdecl("kiwi_paste_review_picture")
public func kiwi_paste_review_picture(_ json: UnsafePointer<CChar>, _ look: UnsafePointer<CChar>, _ path: UnsafePointer<CChar>) -> Int32 {
  guard let review = try? JSONDecoder().decode(Review.self, from: Data(String(cString: json).utf8)), !review.choices.isEmpty else { return 0 }
  let it = PasteReview(review)
  guard let content = it.panel.contentView else { return 0 }
  return drawOffscreen(content, look: String(cString: look), to: String(cString: path)) ? 1 : 0
}
