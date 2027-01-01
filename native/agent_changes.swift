// Which files changed in a Git repository since a moment, for src/kiwi/app/agent_changes.lua.
// A snapshot is a Git tree of the working folder, built with a copy of the index and an object
// store of its own in the user's temporary folder, so the repository itself is never written to.
// Work runs on one background queue; results wait here until Lua takes them.
import Foundation

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

private struct Outcome: Encodable {
  var id: Int32, root: String? = nil, tree: String? = nil, diff: String? = nil, truncated: Bool? = nil, error: String? = nil
}

private enum Failure: Error { case message(String) }

private final class Changes: @unchecked Sendable {
  let queue = DispatchQueue(label: "kiwi.agent-changes", qos: .utility)
  private let lock = NSLock()
  private var results: [String] = [], running: Process?, stopping = false
  var handedOver: UnsafeMutablePointer<CChar>?
  static let seconds = 20.0, diffBytes = 2 * 1024 * 1024
  let store = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kiwi-changes-\(getpid())", isDirectory: true)

  // Never /usr/bin/git: without the developer tools it opens an installer.
  lazy var git: String? = ["/opt/homebrew/bin/git", "/usr/local/bin/git", "/Library/Developer/CommandLineTools/usr/bin/git",
    "/Applications/Xcode.app/Contents/Developer/usr/bin/git"].first { FileManager.default.isExecutableFile(atPath: $0) }

  lazy var prepared: Bool = {
    let files = FileManager.default, parent = store.deletingLastPathComponent()
    for name in (try? files.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix("kiwi-changes-") {
      if let owner = Int32(name.dropFirst(13)), owner == getpid() || kill(owner, 0) != 0 && errno == ESRCH {
        try? files.removeItem(at: parent.appendingPathComponent(name)) // left by a Kiwi that crashed
      }
    }
    return (try? files.createDirectory(at: store.appendingPathComponent("objects"), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])) != nil
  }()

  func run(_ directory: String, _ arguments: [String], _ extra: [String: String] = [:], limit: Int = 1 << 20) throws -> (Data, Bool) {
    guard let git else { throw Failure.message("Git is not installed") }
    let process = Process(), output = Pipe()
    process.executableURL = URL(fileURLWithPath: git)
    // The repository's own settings must not start programs here.
    process.arguments = ["-C", directory, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.quotePath=true",
      "-c", "diff.noprefix=false", "-c", "diff.mnemonicPrefix=false", "-c", "advice.addEmbeddedRepo=false", "-c", "core.safecrlf=false"] + arguments
    var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
    environment["GIT_OPTIONAL_LOCKS"] = "0"
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["LC_ALL"] = "C"
    process.environment = environment.merging(extra) { $1 }
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.standardOutput = output
    lock.lock()
    if stopping { lock.unlock(); throw Failure.message("Kiwi is quitting") }
    do { try process.run() } catch { lock.unlock(); throw Failure.message("Git could not be started") }
    running = process
    lock.unlock()
    var late = false
    let deadline = DispatchWorkItem { late = true; process.terminate() }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Changes.seconds, execute: deadline)
    var data = Data(), cut = false
    while true {
      let part = output.fileHandleForReading.availableData
      if part.isEmpty { break }
      if data.count + part.count > limit { data.append(part.prefix(limit - data.count)); cut = true; process.terminate(); break }
      data.append(part)
    }
    process.waitUntilExit()
    deadline.cancel()
    lock.lock(); running = nil; lock.unlock()
    if late { throw Failure.message("Git took longer than \(Int(Changes.seconds)) seconds") }
    if !cut && process.terminationStatus != 0 { throw Failure.message("Git could not read this folder") }
    return (data, cut)
  }

  func text(_ directory: String, _ arguments: [String], _ extra: [String: String] = [:]) throws -> String {
    String(decoding: try run(directory, arguments, extra).0, as: UTF8.self)
  }

  /// The repository's root and a tree of everything in it that Git does not ignore.
  func snapshot(_ directory: String) throws -> (root: String, tree: String, environment: [String: String]) {
    guard prepared else { throw Failure.message("the temporary folder cannot be written") }
    guard let found = try? text(directory, ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-path", "index", "--git-path", "objects"]) else {
      throw Failure.message(git == nil ? "Git is not installed" : "This folder is not in a Git repository")
    }
    let lines = found.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard lines.count >= 3, lines[0].hasPrefix("/") else { throw Failure.message("This folder is not in a Git repository") }
    let root = lines[0]
    // Reading a whole home folder would take minutes and ask for access to photos and the like.
    if root == "/" || URL(fileURLWithPath: root).standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL {
      throw Failure.message("Your whole home folder is one repository, which is too much to compare")
    }
    let index = store.appendingPathComponent("index"), files = FileManager.default
    try? files.removeItem(at: index)
    // copyItem keeps the time of the original, which Git needs to notice edits in that same second.
    if files.fileExists(atPath: lines[1]) { do { try files.copyItem(atPath: lines[1], toPath: index.path) } catch { throw Failure.message("the index cannot be read") } }
    let environment = ["GIT_INDEX_FILE": index.path, "GIT_OBJECT_DIRECTORY": store.appendingPathComponent("objects").path,
      "GIT_ALTERNATE_OBJECT_DIRECTORIES": "\"" + lines[2].replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""]
    _ = try run(root, ["add", "-A", "--ignore-errors", "."], environment)
    let tree = try text(root, ["write-tree"], environment).trimmingCharacters(in: .whitespacesAndNewlines)
    guard tree.count >= 40 else { throw Failure.message("Git could not read this folder") }
    return (root, tree, environment)
  }

  func start(_ id: Int32, _ directory: String, _ base: String?) {
    queue.async { [self] in
      var outcome = Outcome(id: id)
      do {
        let now = try snapshot(directory)
        outcome.root = now.root
        outcome.tree = now.tree
        if let base {
          let (data, cut) = try run(now.root, ["diff-tree", "-r", "-M", "--raw", "--numstat", "-p", "--no-color", "--no-ext-diff", "--no-textconv",
            "--full-index", base, now.tree], now.environment, limit: Changes.diffBytes)
          outcome.diff = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\0", with: "\u{FFFD}")
          outcome.truncated = cut
        }
      } catch Failure.message(let message) { outcome.error = message } catch { outcome.error = "the changes cannot be read" }
      guard let data = try? JSONEncoder().encode(outcome) else { return }
      lock.lock(); results.append(String(decoding: data, as: UTF8.self)); lock.unlock()
      glfwPostEmptyEvent()
    }
  }

  func take() -> UnsafePointer<CChar>? {
    lock.lock(); defer { lock.unlock() }
    guard !results.isEmpty else { return nil }
    free(handedOver)
    handedOver = strdup(results.removeFirst())
    return UnsafePointer(handedOver)
  }

  func finish() {
    lock.lock(); stopping = true; running?.terminate(); lock.unlock()
    queue.sync {}
    try? FileManager.default.removeItem(at: store)
  }
}
private let changes = Changes()
nonisolated(unsafe) private var changesUsed = false

/// Look at the repository around `directory`, and compare it with the tree `base` unless that is NULL.
@_cdecl("kiwi_changes_start")
public func kiwi_changes_start(_ id: Int32, _ directory: UnsafePointer<CChar>, _ base: UnsafePointer<CChar>?) {
  changesUsed = true
  changes.start(id, String(cString: directory), base.map { String(cString: $0) })
}

/// The next result as JSON, or NULL.
@_cdecl("kiwi_changes_take")
public func kiwi_changes_take() -> UnsafePointer<CChar>? { changesUsed ? changes.take() : nil }

/// Stop, and delete the snapshots.
@_cdecl("kiwi_changes_finish")
public func kiwi_changes_finish() { if changesUsed { changes.finish() } }

nonisolated(unsafe) private var awake: NSObjectProtocol?
/// Keep the Mac from sleeping by itself. The display may still turn off.
@_cdecl("kiwi_keep_awake")
public func kiwi_keep_awake(_ on: Int32) {
  if on != 0, awake == nil {
    awake = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "A program in Kiwi is working")
  } else if on == 0, let activity = awake {
    ProcessInfo.processInfo.endActivity(activity)
    awake = nil
  }
}
