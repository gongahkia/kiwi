// A file picker on a window, for actions that need one file.
import AppKit

/// The chosen path, for the caller to free, or NULL when there is none.
@MainActor @_cdecl("kiwi_choose_file")
public func kiwi_choose_file(_ pointer: UnsafeMutableRawPointer?, _ prompt: UnsafePointer<CChar>, _ message: UnsafePointer<CChar>, _ directory: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
  guard let pointer else { return nil }
  let window = Unmanaged<NSWindow>.fromOpaque(pointer).takeUnretainedValue()
  guard window.isVisible, window.attachedSheet == nil else { return nil }
  let chooser = NSOpenPanel()
  chooser.canChooseFiles = true; chooser.canChooseDirectories = false; chooser.allowsMultipleSelection = false
  chooser.showsHiddenFiles = false; chooser.resolvesAliases = false // a log's name can be a link that moves
  chooser.prompt = String(cString: prompt); chooser.message = String(cString: message)
  let folder = String(cString: directory)
  if !folder.isEmpty { chooser.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
  NSApp.activate(ignoringOtherApps: true)
  chooser.beginSheetModal(for: window) { NSApp.stopModal(withCode: $0) }
  let answer = NSApp.runModal(for: chooser)
  chooser.orderOut(nil)
  if window.isVisible { window.makeKeyAndOrderFront(nil) }
  return answer == .OK ? chooser.url.flatMap { strdup($0.path) } : nil
}
