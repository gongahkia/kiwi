// The quick terminal's window and global key. Lua decides when to show it and what it draws
// (src/kiwi/app/quick_terminal.lua); this file only talks to AppKit and Carbon.
import AppKit
import Carbon.HIToolbox

/// GLFW owns the window, so it is made to allocate this class rather than a second window made. Only
/// a panel that does not activate its app can appear over another app's full-screen Space.
final class KiwiQuickPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  // wgpu refuses to draw while this says hidden, and it lags ordering the window in. Left alone,
  // the first frame would be refused and retried a quarter of a second later.
  override var occlusionState: NSWindow.OcclusionState {
    let reported = super.occlusionState
    return monotonic() < quick.drawableUntil ? reported.union(.visible) : reported
  }
  var isSeen: Bool { super.occlusionState.contains(.visible) }
  override func performClose(_ sender: Any?) { _ = delegate?.windowShouldClose?(self) } // no close button to press
  override func cancelOperation(_ sender: Any?) {} // a panel would close on Escape
}

// Lua waits in GLFW for an event. Changes that AppKit reports without one must wake it.
@_silgen_name("glfwPostEmptyEvent") private func glfwPostEmptyEvent()

@MainActor private final class QuickState {
  var drawableUntil = 0.0
  var shownAt = 0.0, seenAt = 0.0
  var generation = 0
  var hiding = false
  weak var previousWindow: NSWindow?
  var previousApp: NSRunningApplication?
  var observers: [NSObjectProtocol] = []
  var hotKey: EventHotKeyRef?
  var handlerInstalled = false
  var pressedAt = 0.0
  var yieldedAt = -1.0, reclaiming: NSObjectProtocol?
  var watchesQuit = false, quitAsked = false
  var nextIsPanel = false, watchesAllocation = false
}
@MainActor private let quick = QuickState()

private func monotonic() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

@MainActor private func panel(_ pointer: UnsafeMutableRawPointer?) -> KiwiQuickPanel? {
  guard let pointer else { return nil }
  return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? KiwiQuickPanel
}

/// Make the next window GLFW allocates a panel. Changing the class of a finished window instead
/// breaks key-value observing: AppKit files its observers under the class of that moment, does not
/// find them when the window is freed, and raises.
@MainActor @_cdecl("kiwi_quick_expect")
public func kiwi_quick_expect() -> Int32 {
  guard let window: AnyClass = NSClassFromString("GLFWWindow"), let meta: AnyClass = object_getClass(window) else { return 0 }
  if !quick.watchesAllocation {
    let selector = NSSelectorFromString("allocWithZone:")
    guard let inherited = class_getClassMethod(window, selector) else { return 0 }
    typealias Allocate = @convention(c) (AnyClass, Selector, OpaquePointer?) -> UnsafeMutableRawPointer?
    let original = unsafeBitCast(method_getImplementation(inherited), to: Allocate.self)
    let allocate: @convention(block) (AnyClass, OpaquePointer?) -> UnsafeMutableRawPointer? = { kind, zone in
      let panel = MainActor.assumeIsolated { defer { quick.nextIsPanel = false }; return quick.nextIsPanel }
      return original(panel ? KiwiQuickPanel.self : kind, selector, zone)
    }
    guard class_addMethod(meta, selector, imp_implementationWithBlock(allocate), method_getTypeEncoding(inherited)) else { return 0 }
    quick.watchesAllocation = true
  }
  quick.nextIsPanel = true
  return 1
}

/// Set up GLFW's new, still hidden window. Returns 0 if it is not a panel; see kiwi_quick_expect.
@MainActor @_cdecl("kiwi_quick_prepare")
public func kiwi_quick_prepare(_ pointer: UnsafeMutableRawPointer?) -> Int32 {
  quick.nextIsPanel = false
  guard let panel = panel(pointer) else { return 0 }
  let responder = panel.firstResponder
  panel.styleMask = [.borderless, .nonactivatingPanel]
  panel.level = .floating
  panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
  panel.animationBehavior = .none
  panel.tabbingMode = .disallowed
  panel.hidesOnDeactivate = false
  panel.becomesKeyOnlyIfNeeded = false
  panel.canHide = false
  panel.isMovable = false
  panel.isRestorable = false
  panel.isExcludedFromWindowsMenu = true
  panel.hasShadow = true
  if let responder { panel.makeFirstResponder(responder) }
  quick.drawableUntil = 0; quick.shownAt = 0; quick.seenAt = 0
  stopObserving()
  quick.observers = [
    NotificationCenter.default.addObserver(
      forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: nil) { [weak panel] _ in
        MainActor.assumeIsolated {
          guard let panel, quick.shownAt > 0, quick.seenAt == 0, panel.isSeen else { return }
          quick.seenAt = monotonic()
          glfwPostEmptyEvent()
        }
      },
    NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: panel, queue: nil) { _ in glfwPostEmptyEvent() },
  ]
  return 1
}

@MainActor private func stopObserving() {
  for observer in quick.observers { NotificationCenter.default.removeObserver(observer) }
  quick.observers = []
}

/// Forget a window that is about to be destroyed, giving the keyboard back if it is on screen.
@MainActor @_cdecl("kiwi_quick_release")
public func kiwi_quick_release(_ pointer: UnsafeMutableRawPointer?) {
  if let panel = panel(pointer), panel.isVisible { kiwi_quick_hide(pointer, 0, 0, quick.hiding ? 0 : 1) }
  quick.generation += 1
  quick.hiding = false
  stopObserving()
  quick.previousApp = nil
}

/// The usable frame of the screen with the pointer: x, y, width, height in points, y up.
@MainActor @_cdecl("kiwi_quick_screen")
public func kiwi_quick_screen(_ output: UnsafeMutablePointer<Double>) -> Int32 {
  let pointer = NSEvent.mouseLocation
  guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
  else { return 0 }
  let frame = screen.visibleFrame
  output[0] = frame.minX; output[1] = frame.minY; output[2] = frame.width; output[3] = frame.height
  return 1
}

@MainActor @_cdecl("kiwi_quick_place")
public func kiwi_quick_place(_ pointer: UnsafeMutableRawPointer?, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
  guard let panel = panel(pointer) else { return }
  let frame = NSRect(x: x, y: y, width: width, height: height)
  if panel.frame != frame { panel.setFrame(frame, display: false) }
}

/// Let wgpu draw into the window for this long although it is hidden, or not yet reported visible.
@MainActor @_cdecl("kiwi_quick_allow_drawing")
public func kiwi_quick_allow_drawing(_ seconds: Double) {
  quick.drawableUntil = seconds > 0 ? monotonic() + seconds : 0
}

private let slideKey = "kiwi-quick-slide"

/// Slide the content inside the fixed window, or fade it at the center. Core Animation runs this
/// outside Kiwi, so it costs the terminal nothing and cannot spill onto a neighbouring display.
@MainActor private func animate(_ panel: NSPanel, edge: Int32, duration: Double, showing: Bool) {
  guard let layer = panel.contentView?.layer else { return }
  let animation: CABasicAnimation
  if edge == 0 {
    animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = showing ? 0 : 1; animation.toValue = showing ? 1 : 0
  } else {
    let vertical = edge <= 2, size = layer.bounds.size
    let distance = (vertical ? size.height : size.width) * (edge == 1 || edge == 4 ? 1 : -1) // y up
    animation = CABasicAnimation(keyPath: vertical ? "transform.translation.y" : "transform.translation.x")
    animation.fromValue = showing ? distance : 0; animation.toValue = showing ? 0 : distance
  }
  animation.duration = duration
  animation.timingFunction = CAMediaTimingFunction(name: showing ? .easeOut : .easeIn)
  animation.fillMode = .both
  animation.isRemovedOnCompletion = showing
  layer.add(animation, forKey: slideKey)
}

@MainActor private func animates(_ duration: Double) -> Bool {
  duration > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
}

/// Order the window in and give it the keyboard. Edge: 0 center, 1 top, 2 bottom, 3 left, 4 right.
@MainActor @_cdecl("kiwi_quick_show")
public func kiwi_quick_show(_ pointer: UnsafeMutableRawPointer?, _ edge: Int32, _ duration: Double) {
  guard let panel = panel(pointer) else { return }
  quick.generation += 1
  let arriving = !panel.isVisible || quick.hiding
  quick.hiding = false
  if NSApp.isActive {
    if let key = NSApp.keyWindow, key !== panel { quick.previousWindow = key; quick.previousApp = nil }
  } else if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
    quick.previousApp = app; quick.previousWindow = nil
  }
  panel.contentView?.layer?.removeAnimation(forKey: slideKey)
  if arriving {
    quick.shownAt = monotonic(); quick.seenAt = 0
    if animates(duration) { animate(panel, edge: edge, duration: duration, showing: true) }
  }
  panel.orderFrontRegardless()
  panel.makeKey()
  CATransaction.flush()
  // The panel already has the keyboard. Activating afterwards brings Kiwi's menus and secure
  // input without another Kiwi window coming forward first. A hidden app stays hidden.
  if !NSApp.isActive && !NSApp.isHidden { NSApp.activate(ignoringOtherApps: true) }
}

/// Order the window out. With `restore`, whatever had the keyboard before gets it back.
@MainActor @_cdecl("kiwi_quick_hide")
public func kiwi_quick_hide(_ pointer: UnsafeMutableRawPointer?, _ edge: Int32, _ duration: Double, _ restore: Int32) {
  guard let panel = panel(pointer) else { return }
  quick.generation += 1
  quick.shownAt = 0
  let generation = quick.generation
  let window = quick.previousWindow, app = quick.previousApp
  quick.previousWindow = nil; quick.previousApp = nil
  // Before the window goes, or AppKit makes another Kiwi window key.
  if restore != 0, let app, !app.isTerminated {
    quick.yieldedAt = monotonic()
    if #available(macOS 14.0, *) {
      NSApp.yieldActivation(to: app)
      _ = app.activate(from: .current, options: [])
    } else { _ = app.activate(options: []) }
  }
  let finish = { @MainActor in
    guard generation == quick.generation else { return } // shown again meanwhile
    quick.hiding = false
    panel.orderOut(nil)
    panel.contentView?.layer?.removeAnimation(forKey: slideKey)
    guard restore != 0, app == nil, NSApp.isActive else { return }
    if let window, window.isVisible { window.makeKeyAndOrderFront(nil) }
    else if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSApp.hide(nil) }
  }
  guard animates(duration) else { finish(); CATransaction.flush(); return }
  quick.hiding = true
  CATransaction.begin()
  CATransaction.setCompletionBlock { MainActor.assumeIsolated { finish() } }
  animate(panel, edge: edge, duration: duration, showing: false)
  CATransaction.commit()
}

/// Another Kiwi window opens. For a moment after giving the keyboard to another app, Kiwi still counts
/// as active, so the window would not ask for focus and then lose it. Ask once that app has it.
@MainActor @_cdecl("kiwi_quick_reclaim")
public func kiwi_quick_reclaim(_ pointer: UnsafeMutableRawPointer?) {
  guard let pointer, NSApp.isActive, quick.yieldedAt >= 0, monotonic() - quick.yieldedAt < 0.5,
        let window = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? NSWindow else { return }
  quick.yieldedAt = -1
  let stop = { @MainActor in
    if let observer = quick.reclaiming { NotificationCenter.default.removeObserver(observer) }
    quick.reclaiming = nil
  }
  stop()
  quick.reclaiming = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { [weak window] _ in
    MainActor.assumeIsolated {
      stop()
      DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
    }
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { stop() } } // a later switch is the user's
}

/// Bit 1: ordered in, and not on its way out. Bit 2: it, its sheet or its palette has the keyboard.
@MainActor @_cdecl("kiwi_quick_state")
public func kiwi_quick_state(_ pointer: UnsafeMutableRawPointer?) -> Int32 {
  guard let panel = panel(pointer) else { return 0 }
  var state: Int32 = panel.isVisible && !quick.hiding ? 1 : 0
  let key = NSApp.keyWindow
  if panel.isKeyWindow || panel.attachedSheet != nil || NSApp.modalWindow != nil
    || (key != nil && (key?.parent === panel || key?.sheetParent === panel)) { state |= 2 }
  return state
}

/// When the window server first reported the window visible since it was shown, or 0.
@MainActor @_cdecl("kiwi_quick_seen_at")
public func kiwi_quick_seen_at() -> Double { quick.seenAt }

/// Whether the panel has the keyboard, also when macOS left another app active.
@MainActor @_cdecl("kiwi_quick_has_keyboard")
public func kiwi_quick_has_keyboard() -> Int32 { NSApp.keyWindow is KiwiQuickPanel ? 1 : 0 }

/// Seconds since the user last typed or clicked, anywhere.
@_cdecl("kiwi_quick_idle_seconds")
public func kiwi_quick_idle_seconds() -> Double {
  min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown))
}

/// Whether a system shortcut such as Spotlight's already uses this combination.
private func usedBySystem(_ keyCode: UInt32, _ modifiers: UInt32) -> Bool {
  var list: Unmanaged<CFArray>?
  guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
  return keys.contains {
    ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
      && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == keyCode
      && ($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == modifiers
  }
}

/// Listen for a key everywhere; a negative code stops. Modifiers: 1 Shift, 2 Control, 4 Option,
/// 8 Command. Returns 0, 1 when macOS uses the key, or the Carbon error.
@MainActor @_cdecl("kiwi_quick_set_key")
public func kiwi_quick_set_key(_ keyCode: Int32, _ modifiers: UInt32) -> Int32 {
  if let previous = quick.hotKey { UnregisterEventHotKey(previous); quick.hotKey = nil }
  quick.pressedAt = 0
  guard keyCode >= 0 else { return 0 }
  var carbon = 0
  if modifiers & 1 != 0 { carbon |= shiftKey }
  if modifiers & 2 != 0 { carbon |= controlKey }
  if modifiers & 4 != 0 { carbon |= optionKey }
  if modifiers & 8 != 0 { carbon |= cmdKey }
  watchQuit()
  if usedBySystem(UInt32(keyCode), UInt32(carbon)) { return 1 }
  if !quick.handlerInstalled {
    var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
      // Only note the press. Lua takes it as soon as the event wait returns.
      MainActor.assumeIsolated {
        guard NSApp.modalWindow == nil else { return } // a question is open; do not answer a stale press later
        let waited = event.map { max(0, GetCurrentEventTime() - GetEventTime($0)) } ?? 0
        quick.pressedAt = quick.pressedAt == 0 ? monotonic() - waited : 0 // two presses cancel out
        glfwPostEmptyEvent()
      }
      return noErr
    }, 1, &kind, nil, nil)
    guard status == noErr else { return status }
    quick.handlerInstalled = true
  }
  return RegisterEventHotKey(UInt32(keyCode), UInt32(carbon), EventHotKeyID(signature: 0x4B697769, id: 1),
                             GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &quick.hotKey)
}

/// GLFW answers Quit in the Dock by closing every window. With a key Kiwi outlives its windows, so
/// that would only start a fresh quick terminal; let Lua quit as the menu item does.
@MainActor private func watchQuit() {
  guard !quick.watchesQuit, let delegate = NSApp.delegate,
        let method = class_getInstanceMethod(object_getClass(delegate), #selector(NSApplicationDelegate.applicationShouldTerminate(_:)))
  else { return }
  let answer: @convention(block) (AnyObject, AnyObject) -> UInt = { _, _ in
    MainActor.assumeIsolated { quick.quitAsked = true }
    glfwPostEmptyEvent()
    return NSApplication.TerminateReply.terminateCancel.rawValue
  }
  method_setImplementation(method, imp_implementationWithBlock(answer))
  quick.watchesQuit = true
}

/// Whether macOS asked Kiwi to quit since the last call.
@MainActor @_cdecl("kiwi_quick_take_quit")
public func kiwi_quick_take_quit() -> Int32 {
  defer { quick.quitAsked = false }
  return quick.quitAsked ? 1 : 0
}

/// The time of a key press not yet taken, or 0.
@MainActor @_cdecl("kiwi_quick_take_press")
public func kiwi_quick_take_press() -> Double {
  defer { quick.pressedAt = 0 }
  return quick.pressedAt
}
