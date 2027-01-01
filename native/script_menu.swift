import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

// The menus that the user's Lua script adds to the main menu. A choice is kept for the main loop to
// take, so that no script runs while a menu is open.
private struct Entry: Decodable {
  var title: String?, action: String?, enabled: Bool?, checked: Bool?, key: String?, modifiers: Int?, items: [Entry]?
}

@MainActor private final class ScriptMenu: NSObject, NSMenuItemValidation {
  var added: [(menu: NSMenu, item: NSMenuItem)] = []
  var chosen: [String] = []
  var handedOver: UnsafeMutablePointer<CChar>?

  func item(_ entry: Entry) -> NSMenuItem {
    guard let title = entry.title else { return .separator() }
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.representedObject = entry.action
    item.state = entry.checked == true ? .on : .off
    if let items = entry.items {
      item.submenu = NSMenu(title: title)
      for child in items { item.submenu?.addItem(self.item(child)) }
    } else {
      item.target = self
      item.action = #selector(choose(_:))
      item.tag = entry.enabled == false ? 1 : 0
      if let key = entry.key, key.count == 1 {
        item.keyEquivalent = key
        let bits = entry.modifiers ?? 0
        var mask: NSEvent.ModifierFlags = []
        if bits & 1 != 0 { mask.insert(.shift) }
        if bits & 2 != 0 { mask.insert(.control) }
        if bits & 4 != 0 { mask.insert(.option) }
        if bits & 8 != 0 { mask.insert(.command) }
        item.keyEquivalentModifierMask = mask
      }
    }
    return item
  }

  // A title that Kiwi's menu bar has already gets the items in a section of its own; a new one goes before Window.
  func show(_ entries: [Entry]) {
    for (menu, item) in added where item.menu === menu { menu.removeItem(item) }
    added = []
    guard let bar = NSApp.mainMenu else { return }
    func add(_ item: NSMenuItem, _ menu: NSMenu, _ index: Int) { menu.insertItem(item, at: index); added.append((menu, item)) }
    for entry in entries {
      guard let title = entry.title, let items = entry.items else { continue }
      if let existing = bar.items.first(where: { $0.submenu?.title == title })?.submenu {
        var index = existing.items.lastIndex { $0.action == #selector(NSApplication.arrangeInFront(_:)) } ?? existing.numberOfItems // above the list of windows
        if index > 0, !existing.items[index - 1].isSeparatorItem { add(.separator(), existing, index); index += 1 }
        for child in items { add(self.item(child), existing, index); index += 1 }
        if index < existing.numberOfItems { add(.separator(), existing, index) }
      } else {
        let holder = self.item(entry), window = bar.items.firstIndex { $0.submenu != nil && $0.submenu === NSApp.windowsMenu }
        add(holder, bar, window ?? bar.numberOfItems)
      }
    }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool { item.tag == 0 }

  @objc func choose(_ sender: NSMenuItem) {
    guard let action = sender.representedObject as? String, chosen.count < 16 else { return }
    chosen.append(action)
    glfwPostEmptyEvent()
  }

  func hand(_ text: String) -> UnsafePointer<CChar>? {
    free(handedOver)
    handedOver = strdup(text)
    return UnsafePointer(handedOver)
  }
}
@MainActor private let scriptMenu = ScriptMenu()

/// Show these menus, a JSON array, in place of the ones shown before.
@MainActor @_cdecl("kiwi_script_menu_set")
public func kiwi_script_menu_set(_ json: UnsafePointer<CChar>) -> Int32 {
  guard let entries = try? JSONDecoder().decode([Entry].self, from: Data(String(cString: json).utf8)) else { return 0 }
  scriptMenu.show(entries)
  return 1
}

/// The action of the next item that was chosen, or NULL. Valid until the next call.
@MainActor @_cdecl("kiwi_script_menu_take")
public func kiwi_script_menu_take() -> UnsafePointer<CChar>? {
  scriptMenu.chosen.isEmpty ? nil : scriptMenu.hand(scriptMenu.chosen.removeFirst())
}

/// For the checks. "describe" lists the menu bar, "choose TITLE" picks
/// an item. "stand-in" makes a small menu bar where a test has none.
@MainActor @_cdecl("kiwi_script_menu_test")
public func kiwi_script_menu_test(_ request: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
  let text = String(cString: request)
  if text == "stand-in" {
    NSApplication.shared.finishLaunching() // as GLFW does before Kiwi goes on
    guard NSApplication.shared.mainMenu == nil else { return nil }
    let bar = NSMenu()
    for title in ["Kiwi", "File", "Window"] {
      let holder = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu(title: title)
      holder.submenu = menu
      bar.addItem(holder)
      menu.addItem(withTitle: "Own " + title, action: title == "Window" ? #selector(NSApplication.arrangeInFront(_:)) : nil, keyEquivalent: "")
      if title == "Window" { NSApp.windowsMenu = menu }
    }
    NSApp.mainMenu = bar
  }
  guard let bar = NSApp?.mainMenu else { return nil }
  func lines(_ menu: NSMenu, _ depth: String) -> [String] {
    menu.update()
    return menu.items.flatMap { item -> [String] in
      if item.isSeparatorItem { return [depth + "-"] }
      let mask = item.keyEquivalentModifierMask
      var line = depth + (item.state == .on ? "✓" : "") + item.title
      if !item.keyEquivalent.isEmpty {
        line += " [" + (mask.contains(.control) ? "^" : "") + (mask.contains(.option) ? "~" : "") + (mask.contains(.shift) ? "$" : "") + (mask.contains(.command) ? "@" : "")
        line += item.keyEquivalent + "]"
      }
      if !item.isEnabled { line += " (off)" }
      return [line] + (item.submenu.map { lines($0, depth + "  ") } ?? [])
    }
  }
  if text.hasPrefix("choose ") {
    func find(_ menu: NSMenu) -> NSMenuItem? {
      menu.update()
      for item in menu.items { if item.title == text.dropFirst(7), item.action != nil { return item }; if let found = item.submenu.flatMap(find) { return found } }
      return nil
    }
    guard let item = find(bar), item.isEnabled, let menu = item.menu else { return nil }
    menu.performActionForItem(at: menu.index(of: item))
  }
  return scriptMenu.hand(lines(bar, "").joined(separator: "\n"))
}
