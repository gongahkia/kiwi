import AppKit

@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

// Apple events from AppleScript, Shortcuts and other apps. Each is suspended and kept as JSON until the main loop
// takes it, so that no Lua runs inside AppKit, and answered later. What an event means is decided in
// kiwi.app.apple_script. Text, numbers and lists are JSON's own; everything else is an object with one of the keys
// code, object, range, compare, logic, record, file, place or unknown.
private func code(_ value: UInt32) -> String {
  String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }, encoding: .macOSRoman) ?? "????"
}

private func code(_ text: String) -> UInt32? {
  guard let bytes = text.data(using: .macOSRoman), bytes.count == 4 else { return nil }
  return bytes.reduce(0) { $0 << 8 | UInt32($1) }
}

@MainActor private final class AppleScript: NSObject {
  struct Refused: Error { let reason: String }
  let maximumWaiting = 32, maximumText = 64 * 1024, maximumItems = 4096, maximumDepth = 24
  var handled: [(UInt32, UInt32)] = []
  var suspended: [Int: NSAppleEventManager.SuspensionID] = [:]
  var queue: [String] = []
  var last = 0, items = 0
  var handedOver: UnsafeMutablePointer<CChar>?

  func listen(_ events: String) {
    let manager = NSAppleEventManager.shared()
    for (kind, event) in handled { manager.removeEventHandler(forEventClass: kind, andEventID: event) }
    handled = []
    for name in events.split(separator: "\n") where name.count == 8 {
      guard let kind = code(String(name.prefix(4))), let event = code(String(name.suffix(4))) else { continue }
      manager.setEventHandler(self, andSelector: #selector(receive(_:reply:)), forEventClass: kind, andEventID: event)
      handled.append((kind, event))
    }
    if handled.isEmpty { for id in Array(suspended.keys) { fail(id, "Kiwi stopped answering scripts: it quit, or AppleScript was turned off in its settings.") }; queue = [] }
  }

  @objc func receive(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
    func refuse(_ reason: String) {
      reply.setParam(NSAppleEventDescriptor(int32: -10000), forKeyword: keyErrorNumber)
      reply.setParam(NSAppleEventDescriptor(string: reason), forKeyword: keyErrorString)
    }
    guard suspended.count < maximumWaiting else { return refuse("Too many scripts are waiting for Kiwi.") }
    do {
      items = 0
      var parameters: [String: Any] = [:]
      if event.numberOfItems > 0 {
        for index in 1...event.numberOfItems {
          let keyword = event.keywordForDescriptor(at: index)
          if let value = event.paramDescriptor(forKeyword: keyword) { parameters[code(keyword)] = try plain(value, 0) }
        }
      }
      last += 1
      var message: [String: Any] = ["id": last, "event": code(event.eventClass) + code(event.eventID), "parameters": parameters]
      if let subject = event.attributeDescriptor(forKeyword: 0x7375_626A) { message["subject"] = try plain(subject, 0) } // 'subj', what a tell block names
      let data = try JSONSerialization.data(withJSONObject: message)
      guard let id = NSAppleEventManager.shared().suspendCurrentAppleEvent() else { return refuse("Kiwi cannot answer this event.") }
      suspended[last] = id
      queue.append(String(decoding: data, as: UTF8.self))
      glfwPostEmptyEvent()
    } catch { refuse((error as? Refused)?.reason ?? "Kiwi cannot read this event.") }
  }

  func plain(_ value: NSAppleEventDescriptor, _ depth: Int) throws -> Any {
    items += 1
    guard depth <= maximumDepth, items <= maximumItems else { throw Refused(reason: "This is too large or too deep for Kiwi.") }
    func part(_ keyword: String) throws -> Any {
      guard let found = value.forKeyword(code(keyword)!) else { return NSNull() }
      return try plain(found, depth + 1)
    }
    switch code(value.descriptorType) {
    case "null", "msng": return NSNull()
    case "true": return true
    case "fals": return false
    case "bool": return value.booleanValue
    case "shor", "long": return Int(value.int32Value)
    case "comp", "magn", "doub", "sing", "exte", "ldbl", "ucom":
      let number = value.doubleValue
      guard number.isFinite else { throw Refused(reason: "This number is out of range.") }
      if number == number.rounded(), abs(number) < 1e15 { return Int(number) }
      return number
    case "TEXT", "utxt", "utf8", "ut16", "cstr", "styl", "STXT":
      let text = value.stringValue ?? ""
      guard text.utf8.count <= maximumText else { throw Refused(reason: "This text is over 64 KiB.") }
      return text
    case "enum", "type", "prop", "keyw": return ["code": code(value.enumCodeValue != 0 ? value.enumCodeValue : value.typeCodeValue)]
    case "list":
      var list: [Any] = []
      if value.numberOfItems > 0 { for index in 1...value.numberOfItems { list.append(try value.atIndex(index).map { try plain($0, depth + 1) } ?? NSNull()) } }
      return list
    case "obj ": return ["object": ["want": try part("want"), "form": try part("form"), "seld": try part("seld"), "from": try part("from")]]
    case "rang": return ["range": ["first": try part("star"), "last": try part("stop")]]
    case "cmpd": return ["compare": ["operator": try part("relo"), "left": try part("obj1"), "right": try part("obj2")]]
    case "logi": return ["logic": ["operator": try part("logc"), "terms": try part("term")]]
    case "exmn", "ccnt": return ["place": code(value.descriptorType)]
    case "abso", "indx":
      let data = value.data
      if data.count == 4 { return ["place": code(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })] }
      return Int(value.int32Value)
    case "reco":
      var record: [String: Any] = [:]
      if value.numberOfItems > 0 {
        for index in 1...value.numberOfItems {
          let keyword = value.keywordForDescriptor(at: index)
          guard let found = value.forKeyword(keyword) else { continue }
          guard code(keyword) == "usrf" else { record[code(keyword)] = try plain(found, depth + 1); continue }
          var own: [String: Any] = [:] // names the script made up: a list of name, value, name, value
          for pair in stride(from: 1, to: found.numberOfItems, by: 2) {
            if let name = found.atIndex(pair)?.stringValue, let item = found.atIndex(pair + 1) { own[name] = try plain(item, depth + 1) }
          }
          record["usrf"] = own
        }
      }
      return ["record": record]
    case "alis", "furl", "bmrk", "fsrf":
      guard let path = value.fileURLValue?.path else { throw Refused(reason: "This file does not exist.") }
      return ["file": path]
    default: return ["unknown": code(value.descriptorType)]
    }
  }

  func descriptor(_ value: Any) -> NSAppleEventDescriptor {
    switch value {
    case let number as NSNumber:
      if CFGetTypeID(number) == CFBooleanGetTypeID() { return NSAppleEventDescriptor(boolean: number.boolValue) }
      if !CFNumberIsFloatType(number), let small = Int32(exactly: number.int64Value) { return NSAppleEventDescriptor(int32: small) }
      return NSAppleEventDescriptor(double: number.doubleValue)
    case let text as String: return NSAppleEventDescriptor(string: text)
    case let list as [Any]:
      let made = NSAppleEventDescriptor.list()
      for item in list { made.insert(descriptor(item), at: 0) }
      return made
    case let tagged as [String: Any]:
      if let name = tagged["code"] as? String, let value = code(name) { return NSAppleEventDescriptor(enumCode: value) }
      if let name = tagged["type"] as? String, let value = code(name) { return NSAppleEventDescriptor(typeCode: value) }
      if let object = tagged["object"] as? [String: Any], let want = (object["want"] as? String).flatMap({ code($0) }), let form = (object["form"] as? String).flatMap({ code($0) }) {
        let made = NSAppleEventDescriptor.record()
        made.setDescriptor(NSAppleEventDescriptor(typeCode: want), forKeyword: code("want")!)
        made.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: code("form")!)
        made.setDescriptor(descriptor(object["seld"] ?? NSNull()), forKeyword: code("seld")!)
        made.setDescriptor(object["from"].map { descriptor($0) } ?? NSAppleEventDescriptor.null(), forKeyword: code("from")!)
        return made.coerce(toDescriptorType: code("obj ")!) ?? made
      }
      if let record = tagged["record"] as? [String: Any] {
        let made = NSAppleEventDescriptor.record(), own = NSAppleEventDescriptor.list()
        for (key, item) in record.sorted(by: { $0.key < $1.key }) {
          if key.hasPrefix("="), let keyword = code(String(key.dropFirst())) { made.setDescriptor(descriptor(item), forKeyword: keyword) } else {
            own.insert(NSAppleEventDescriptor(string: key), at: 0)
            own.insert(descriptor(item), at: 0)
          }
        }
        if own.numberOfItems > 0 { made.setDescriptor(own, forKeyword: code("usrf")!) }
        return made
      }
      return NSAppleEventDescriptor(typeCode: code("msng")!)
    default: return NSAppleEventDescriptor(typeCode: code("msng")!) // missing value
    }
  }

  func answer(_ id: Int, _ fill: (NSAppleEventDescriptor) -> Void) {
    guard let suspension = suspended.removeValue(forKey: id) else { return }
    let manager = NSAppleEventManager.shared()
    fill(manager.replyAppleEvent(forSuspensionID: suspension))
    manager.resume(withSuspensionID: suspension)
  }

  func fail(_ id: Int, _ reason: String, _ number: Int = -10000) {
    answer(id) {
      $0.setParam(NSAppleEventDescriptor(int32: Int32(clamping: number)), forKeyword: keyErrorNumber)
      $0.setParam(NSAppleEventDescriptor(string: reason), forKeyword: keyErrorString)
    }
  }
}

@MainActor private let script = AppleScript()

@_cdecl("kiwi_apple_script_listen") @MainActor public func kiwi_apple_script_listen(_ events: UnsafePointer<CChar>) { script.listen(String(cString: events)) }

// The next event as JSON, or NULL. Good until the next call.
@_cdecl("kiwi_apple_script_take") @MainActor public func kiwi_apple_script_take() -> UnsafePointer<CChar>? {
  free(script.handedOver)
  script.handedOver = script.queue.isEmpty ? nil : strdup(script.queue.removeFirst())
  return UnsafePointer(script.handedOver)
}

// {"id":1,"value":...} or {"id":1,"error":"...","number":-1728}.
@_cdecl("kiwi_apple_script_reply") @MainActor public func kiwi_apple_script_reply(_ json: UnsafePointer<CChar>) {
  guard let message = (try? JSONSerialization.jsonObject(with: Data(String(cString: json).utf8))) as? [String: Any], let id = message["id"] as? Int else { return }
  if let reason = message["error"] as? String { return script.fail(id, reason, message["number"] as? Int ?? -10000) }
  script.answer(id) { if let value = message["value"] { $0.setParam(script.descriptor(value), forKeyword: keyDirectObject) } }
}

// For tests: runs AppleScript text on a thread of its own, as another process would, and lets this one handle its
// events. Returns NULL until it is done, then its result as the script editor writes it, or "error NUMBER: TEXT".
private final class Trial: @unchecked Sendable { var done: String? }
@MainActor private var trial: Trial?
@_cdecl("kiwi_apple_script_test") @MainActor public func kiwi_apple_script_test(_ source: UnsafePointer<CChar>?) -> UnsafePointer<CChar>? {
  if let source {
    let text = String(cString: source), started = Trial()
    trial = started
    Thread.detachNewThread {
      var problem: NSDictionary?
      let result = NSAppleScript(source: text)?.executeAndReturnError(&problem)
      let said = problem.map { "error \($0[NSAppleScript.errorNumber] ?? 0): \($0[NSAppleScript.errorMessage] ?? "")" } ?? result.map { $0.stringValue ?? "\($0)" } ?? "nothing"
      DispatchQueue.main.async { started.done = said.isEmpty ? " " : said }
    }
  }
  while let event = NSApplication.shared.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.002), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
  guard let done = trial?.done else { return nil }
  trial = nil
  free(script.handedOver)
  script.handedOver = strdup(done)
  return UnsafePointer(script.handedOver)
}
