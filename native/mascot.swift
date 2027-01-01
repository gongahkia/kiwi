// A small kiwi that reacts to what runs in the window. Lua says what happened (src/kiwi/app/mascot.lua);
// the drawing, its motion and when it dozes off are decided here, so it never wakes Lua.
//
// Every motion ends by itself. Between two of them nothing is animated and one timer waits, and asleep,
// hidden or behind other windows there is no timer either.
import AppKit

enum MascotPose: String, CaseIterable { case idle, watching, celebrating, sad, waiting, asleep }

private func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
private func drawn(_ build: (CGMutablePath) -> Void) -> CGPath { let path = CGMutablePath(); build(path); return path }
private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil) }

/// The bird, drawn in a square of 100 points, looking left.
@MainActor final class KiwiBird: CALayer {
  private let bird = CALayer(), body = CALayer(), head = CALayer(), shadow = CAShapeLayer()
  private let near = CAShapeLayer(), far = CAShapeLayer(), extras = CALayer()
  private let eye = CAShapeLayer(), glint = CAShapeLayer(), lid = CAShapeLayer(), hat = CALayer(), beak = CAShapeLayer(), jaw = CAShapeLayer()
  private(set) var pose = MascotPose.idle
  private var startled = false

  override init(layer: Any) { super.init(layer: layer) }
  required init?(coder: NSCoder) { fatalError() }
  override init() {
    super.init()
    bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    for (layer, pivot) in [(bird, at(60, 6)), (body, at(60, 22)), (head, at(44, 54)), (hat, at(31, 77))] {
      layer.bounds = bounds; layer.anchorPoint = CGPoint(x: pivot.x / 100, y: pivot.y / 100); layer.position = pivot
    }
    extras.frame = bounds
    for leg in [near, far] { leg.fillColor = nil; leg.lineCap = .round; leg.lineJoin = .round }
    shadow.fillColor = ink(0x000000, 0.18); shadow.path = CGPath(ellipseIn: CGRect(x: 34, y: 1.5, width: 52, height: 6), transform: nil)
    addSublayer(shadow); addSublayer(bird); addSublayer(extras)
    bird.addSublayer(far); bird.addSublayer(near); bird.addSublayer(body)

    let shape = drawn { p in // a pear on its side: high round back, full behind, small at the neck
      p.move(to: at(35, 55))
      p.addCurve(to: at(62, 72), control1: at(41, 66), control2: at(50, 72))
      p.addCurve(to: at(91, 43), control1: at(79, 72), control2: at(91, 60))
      p.addCurve(to: at(64, 18), control1: at(91, 28), control2: at(80, 18))
      p.addCurve(to: at(35, 55), control1: at(44, 18), control2: at(30, 35))
      p.closeSubpath()
    }
    let coat = CAGradientLayer(), clip = CAShapeLayer()
    coat.frame = bounds; coat.colors = [ink(0x9a6a45), ink(0x7d5233), ink(0x5f3d27)]; coat.locations = [0.3, 0.58, 0.84]
    coat.startPoint = CGPoint(x: 0.42, y: 1); coat.endPoint = CGPoint(x: 0.62, y: 0)
    clip.path = shape; coat.mask = clip
    body.addSublayer(coat)
    for (strokes, color) in [(Self.feathers(0), ink(0x4a2e1c, 0.5)), (Self.feathers(1), ink(0xc79a70, 0.55))] {
      let plumes = CAShapeLayer(); plumes.path = strokes; plumes.fillColor = nil; plumes.strokeColor = color; plumes.lineWidth = 1.5; plumes.lineCap = .round
      body.addSublayer(plumes)
    }
    body.addSublayer(head)

    // The beak lies behind the head, so that it grows out of the face.
    beak.fillColor = ink(0xf0d2a8); beak.path = drawn { p in
      p.move(to: at(23, 71)); p.addCurve(to: at(0, 50), control1: at(13, 70), control2: at(4, 62))
      p.addQuadCurve(to: at(1.8, 49.2), control: at(0.4, 48.6)); p.addCurve(to: at(23, 62.5), control1: at(7, 57), control2: at(14, 61)); p.closeSubpath()
    }
    jaw.fillColor = ink(0xcfa878); jaw.path = drawn { p in
      p.move(to: at(23, 65)); p.addCurve(to: at(1.5, 49.3), control1: at(13, 63), control2: at(6, 57))
      p.addCurve(to: at(24, 59.5), control1: at(8, 55), control2: at(15, 58.5)); p.closeSubpath()
    }
    head.addSublayer(jaw); head.addSublayer(beak)
    let skull = CAGradientLayer(), face = CAShapeLayer(); skull.frame = bounds; skull.mask = face
    skull.colors = [ink(0xa0704a), ink(0x93643f), ink(0x815535)]; skull.locations = [0.2, 0.36, 0.53] // as dark as the coat where the two meet
    skull.startPoint = CGPoint(x: 0.3, y: 1); skull.endPoint = CGPoint(x: 0.38, y: 0); face.path = drawn { p in
      p.move(to: at(18.5, 66)); p.addCurve(to: at(32, 79.5), control1: at(18.5, 74), control2: at(24.5, 79.5))
      p.addCurve(to: at(52, 67), control1: at(42, 79.5), control2: at(46, 73))
      p.addCurve(to: at(36, 46), control1: at(54, 56), control2: at(43, 45))
      p.addCurve(to: at(18.5, 66), control1: at(28, 52), control2: at(18.5, 57)); p.closeSubpath()
    }
    head.addSublayer(skull)
    let tufts = CAShapeLayer(); tufts.fillColor = nil; tufts.strokeColor = ink(0x4a2e1c, 0.45); tufts.lineWidth = 1.5; tufts.lineCap = .round
    tufts.path = drawn { p in for (x, y) in [(41.0, 73.0), (45, 66), (37, 59), (44, 59)] as [(CGFloat, CGFloat)] { p.move(to: at(x, y)); p.addQuadCurve(to: at(x + 4, y - 3.4), control: at(x + 2.6, y - 0.6)) } }
    head.addSublayer(tufts)
    let cheek = CAShapeLayer(); cheek.path = CGPath(ellipseIn: CGRect(x: 25.5, y: 58.6, width: 8, height: 4.6), transform: nil); cheek.fillColor = ink(0xe98a6d, 0.5)
    head.addSublayer(cheek)
    eye.fillColor = ink(0x1c1411); glint.fillColor = ink(0xffffff)
    lid.fillColor = nil; lid.strokeColor = ink(0x1c1411); lid.lineWidth = 2.1; lid.lineCap = .round
    head.addSublayer(eye); head.addSublayer(glint); head.addSublayer(lid)
    let dome = CAShapeLayer(), brim = CAShapeLayer(), ridge = CAShapeLayer()
    dome.fillColor = ink(0xffc42e); dome.path = drawn { p in p.move(to: at(18.5, 76)); p.addCurve(to: at(45.5, 76), control1: at(20, 95.5), control2: at(44, 95.5)); p.closeSubpath() }
    ridge.fillColor = ink(0xffdf7e); ridge.path = drawn { p in p.move(to: at(28.5, 77)); p.addCurve(to: at(35.5, 77), control1: at(28, 96), control2: at(36, 96)); p.closeSubpath() }
    brim.fillColor = ink(0xe79f12); brim.path = CGPath(roundedRect: CGRect(x: 13, y: 74, width: 35, height: 4.2), cornerWidth: 2.1, cornerHeight: 2.1, transform: nil)
    hat.addSublayer(dome); hat.addSublayer(ridge); hat.addSublayer(brim); hat.transform = CATransform3DMakeRotation(-0.1, 0, 0, 1)
    head.addSublayer(hat)
    near.strokeColor = ink(0xd9a06b); far.strokeColor = ink(0xa87547)
    near.lineWidth = 4; far.lineWidth = 4
    arrange()
  }
  override func action(forKey event: String) -> (any CAAction)? { nil } // only what is asked for moves

  private static func feathers(_ set: Int) -> CGPath {
    let places: [[(CGFloat, CGFloat)]] = [
      [(58, 65), (70, 64), (80, 56), (50, 57), (63, 56), (74, 49), (84, 45), (55, 47), (66, 42), (78, 37), (47, 38), (58, 32), (70, 29)],
      [(53, 62), (65, 60), (75, 57), (44, 50), (58, 51), (69, 52), (80, 49), (49, 42), (61, 38), (73, 41), (52, 28), (65, 24), (78, 30)],
    ]
    return drawn { p in for (x, y) in places[set] { let fall = (x - 46) * 0.06; p.move(to: at(x, y)); p.addQuadCurve(to: at(x + 5, y - 3.2 - fall), control: at(x + 3.4, y - 0.4 - fall * 0.3)) } }
  }

  private static func leg(_ hip: CGPoint, _ foot: CGPoint, lifted: CGFloat = 0) -> CGPath {
    drawn { p in
      let knee = at((hip.x + foot.x) / 2 + 2.6, (hip.y + foot.y) / 2), ankle = at(foot.x, foot.y + lifted)
      p.move(to: hip); p.addLine(to: knee); p.addLine(to: ankle)
      for toe in [(-10, -1.5), (-4.5, -3.4), (5, -2.6)] as [(CGFloat, CGFloat)] { p.move(to: ankle); p.addLine(to: at(ankle.x + toe.0, ankle.y + toe.1 - lifted * 0.3)) }
    }
  }

  private func look(_ kind: String) {
    let x: CGFloat = 29, y: CGFloat = 68.5
    for part in [eye, glint] { part.position = at(x, y) } // so that a blink closes around the middle of the eye
    eye.isHidden = kind == "shut" || kind == "glad"; glint.isHidden = eye.isHidden; lid.isHidden = kind == "open" || kind == "wide"
    let r: CGFloat = kind == "wide" ? 4.5 : 3.8
    eye.path = circle(0, 0, r); glint.path = circle(-1.3, 1.4, r * 0.36)
    lid.path = drawn { p in
      switch kind {
      case "shut": p.move(to: at(x - 4, y)); p.addQuadCurve(to: at(x + 4, y), control: at(x, y - 4.4))
      case "glad": p.move(to: at(x - 4, y - 1.4)); p.addQuadCurve(to: at(x + 4, y - 1.4), control: at(x, y + 6))
      default: p.move(to: at(x - 4.5, y + 9)); p.addQuadCurve(to: at(x + 6, y + 3.4), control: at(x + 2, y + 8.4)) // a worried brow
      }
    }
  }

  /// Everything a pose holds still. What moves comes on top and ends there again.
  private func arrange() {
    let low = pose == .asleep
    func turn(_ layer: CALayer, _ angle: CGFloat, _ x: CGFloat = 0, _ y: CGFloat = 0, _ sx: CGFloat = 1, _ sy: CGFloat = 1) {
      layer.transform = CATransform3DRotate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), sx, sy, 1), angle, 0, 0, 1)
    }
    near.path = Self.leg(at(61, 25), at(56, 8)); far.path = Self.leg(at(71, 25), at(70, 9.5))
    near.isHidden = low; far.isHidden = low; hat.isHidden = pose != .watching
    turn(bird, 0)
    switch pose {
    case .idle: turn(body, 0); turn(head, 0); look("open")
    case .watching: turn(body, -0.05); turn(head, -0.12, 0, 1); look("open")
    case .waiting: turn(body, -0.1); turn(head, -0.2, 0, 2); look("wide")
    case .celebrating: turn(body, -0.16); turn(head, -0.3, 1, 2); look("glad")
    case .sad: turn(body, 0.09, 0, -1); turn(head, 0.34, 2, -5); look("sad")
    case .asleep: turn(body, 0, 0, -15, 1.05, 0.94); turn(head, 0.42, 8, -9); look("shut")
    }
    if startled { look("glad") }
    shadow.transform = CATransform3DIdentity
    decorate()
  }

  private func decorate() {
    extras.sublayers?.forEach { $0.removeFromSuperlayer() }
    func add(_ path: CGPath, _ fill: CGColor?, _ stroke: CGColor? = nil, _ width: CGFloat = 0) {
      let layer = CAShapeLayer(); layer.path = path; layer.fillColor = fill; layer.strokeColor = stroke; layer.lineWidth = width; layer.lineCap = .round; layer.lineJoin = .round
      extras.addSublayer(layer)
    }
    if startled { return add(Self.heart(at(13, 84), 15), ink(0xff5c7a)) }
    switch pose {
    case .asleep:
      for (x, y, s) in [(10.0, 54.0, 7.0), (19, 67, 9.5), (31, 82, 12.5)] as [(CGFloat, CGFloat, CGFloat)] {
        add(drawn { p in p.move(to: at(x, y + s)); p.addLine(to: at(x + s * 0.85, y + s)); p.addLine(to: at(x, y)); p.addLine(to: at(x + s * 0.85, y)) }, nil, ink(0x8fb4e8), s * 0.2)
      }
    case .sad:
      add(drawn { p in p.move(to: at(23, 46)); p.addCurve(to: at(23, 35.5), control1: at(19.5, 41), control2: at(18, 35.5)); p.addCurve(to: at(23, 46), control1: at(28, 35.5), control2: at(26.5, 41)) }, ink(0x6fb7f2))
    case .waiting:
      add(CGPath(roundedRect: CGRect(x: 63.5, y: 84, width: 4.8, height: 12.5), cornerWidth: 2.3, cornerHeight: 2.3, transform: nil), ink(0xff9f2e)); add(circle(65.9, 78.4, 2.7), ink(0xff9f2e))
    case .celebrating:
      for (index, (x, y)) in ([(7, 89), (20, 94), (60, 92), (76, 84), (90, 91), (94, 70), (5, 73), (46, 95)] as [(CGFloat, CGFloat)]).enumerated() {
        let color = ink([0xff5c7a, 0xffc42e, 0x53c987, 0x5aa9f7][index % 4])
        if index % 3 == 0 { add(circle(x, y, 2.2), color) }
        else { add(drawn { p in p.move(to: at(x - 2, y - 2)); p.addQuadCurve(to: at(x + 2.4, y + 2), control: at(x + 2, y - 2.4)) }, nil, color, 2.6) }
      }
    default: break
    }
  }
  static func heart(_ c: CGPoint, _ s: CGFloat) -> CGPath {
    drawn { p in
      p.move(to: at(c.x, c.y - s * 0.42))
      p.addCurve(to: at(c.x, c.y + s * 0.22), control1: at(c.x - s * 0.85, c.y + s * 0.1), control2: at(c.x - s * 0.34, c.y + s * 0.66))
      p.addCurve(to: at(c.x, c.y - s * 0.42), control1: at(c.x + s * 0.34, c.y + s * 0.66), control2: at(c.x + s * 0.85, c.y + s * 0.1)); p.closeSubpath()
    }
  }

  private func run(_ layer: CALayer, _ key: String, _ values: [CGFloat], _ seconds: Double, additive: Bool = true) {
    let motion = CAKeyframeAnimation(keyPath: key)
    motion.values = values; motion.duration = seconds; motion.isAdditive = additive; motion.calculationMode = .cubic
    layer.add(motion, forKey: key)
  }

  func take(_ next: MascotPose, moving: Bool) {
    guard next != pose || startled else { return }
    let layers = [body, head, hat], before = layers.map { $0.presentation()?.transform ?? $0.transform }
    pose = next; startled = false; arrange()
    guard moving else { return removeMotions() }
    for (layer, from) in zip(layers, before) {
      let spring = CASpringAnimation(keyPath: "transform"); spring.fromValue = from; spring.toValue = layer.transform
      spring.stiffness = 170; spring.damping = 15; spring.duration = min(1.2, spring.settlingDuration); layer.add(spring, forKey: "pose")
    }
    let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.35; extras.add(fade, forKey: "fade")
    switch next {
    case .celebrating: hop(times: 3, height: 15); burst()
    case .sad: if let drop = extras.sublayers?.first { run(drop, "transform.translation.y", [6, 0, -3, 0], 1.1) }
    case .waiting: hop(times: 1, height: 9)
    default: break
    }
  }
  func removeMotions() { for layer in [bird, body, head, hat, shadow, extras, eye, glint, near] as [CALayer] { layer.removeAllAnimations() } }

  private func hop(times: Int, height: CGFloat) {
    var up: [CGFloat] = [0], squash: [CGFloat] = [0]
    for index in 0..<times { let high = height * pow(0.72, CGFloat(index)); up += [0, high * 0.8, high, high * 0.8, 0]; squash += [-0.09, 0.05, 0.02, 0.04, -0.06] }
    up.append(0); squash.append(0)
    let seconds = 0.42 * Double(times)
    run(bird, "transform.translation.y", up, seconds); run(bird, "transform.scale.y", squash, seconds)
    run(shadow, "transform.scale.x", up.map { -$0 * 0.02 }, seconds)
  }
  private func burst() { // the confetti flies out from the bird, then hangs where it is drawn
    for piece in extras.sublayers ?? [] {
      guard let box = (piece as? CAShapeLayer)?.path?.boundingBox else { continue }
      run(piece, "transform.translation.x", [(50 - box.midX) * 0.8, (box.midX - 50) * 0.06, 0], 0.7); run(piece, "transform.translation.y", [(55 - box.midY) * 0.8, 5, 0], 0.7)
    }
  }

  /// One of the small things it does between events. Returns its name, for the tests.
  @discardableResult func fidget(_ index: Int) -> String {
    switch (pose, index % 5) {
    case (.sad, _): run(head, "transform.rotation.z", [0, 0.05, 0.05, 0], 1.6); return "sigh"
    case (.watching, 1), (.waiting, 1): run(near, "transform.translation.y", [0, 2.4, 0, 2.4, 0], 0.5); return "tap"
    case (.idle, 1): run(head, "transform.rotation.z", [0, 0.62, 0.5, 0.66, 0.5, 0.62, 0], 1.3); run(body, "transform.rotation.z", [0, 0.1, 0.1, 0.1, 0], 1.3); return "peck"
    case (.idle, 3), (.watching, 3): run(head, "transform.rotation.z", [0, -0.2, -0.22, -0.2, 0], 1.5); return "look up"
    case (.celebrating, _): hop(times: 1, height: 8); return "hop"
    default:
      for part in [eye, glint] { run(part, "transform.scale.y", [1, 0.08, 1], 0.17, additive: false) }
      return "blink"
    }
  }

  func greet(moving: Bool) {
    startled = true; if pose == .asleep { pose = .idle }
    arrange()
    guard moving else { return }
    hop(times: 2, height: 11); run(head, "transform.rotation.z", [0, -0.2, 0.1, 0], 0.7)
    if let heart = extras.sublayers?.first { run(heart, "transform.translation.y", [-14, 2, 0], 0.6) }
  }
  func calm() { guard startled else { return }; startled = false; arrange() }
}

/// The bird in a window or in the notch panel. It takes no clicks: one on it is noticed and still goes to what is below.
@MainActor final class MascotView: NSView, KiwiRestyled {
  let bird = KiwiBird()
  private(set) var side: CGFloat = 48, resting = MascotPose.idle, moment: MascotPose?
  private var mirrored = false, liveliness = 1, sleepAfter = 300.0, count = 0
  private var momentEnds = 0.0, stirred = 0.0, greeted = 0.0, next: Timer?, watching: NSObjectProtocol?, clicks: Any?
  private var still: Bool { KiwiDisplay.still }
  private static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
  static let moments: [MascotPose: Double] = [.celebrating: 5, .sad: 9, .waiting: 4]
  var ticking: Bool { next != nil }

  init(side: CGFloat) {
    super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
    wantsLayer = true; layer?.addSublayer(bird); stirred = Self.now()
    setAccessibilityElement(false) // what it reacts to is said elsewhere
  }
  required init?(coder: NSCoder) { fatalError() }
  override var isFlipped: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func fit(side: CGFloat, mirrored: Bool, liveliness: Int, sleepAfter: Double) {
    (self.side, self.mirrored, self.liveliness, self.sleepAfter) = (side, mirrored, liveliness, sleepAfter)
    place(); wait()
  }
  private func place() {
    CATransaction.begin(); CATransaction.setDisableActions(true)
    bird.position = CGPoint(x: bounds.midX, y: bounds.midY)
    bird.setAffineTransform(CGAffineTransform(scaleX: side / 100 * (mirrored ? -1 : 1), y: side / 100))
    let scale = (window?.backingScaleFactor ?? 2) * max(1, side / 100)
    func sharpen(_ layer: CALayer) { layer.contentsScale = scale; layer.sublayers?.forEach(sharpen) }
    sharpen(bird)
    CATransaction.commit()
  }
  override func layout() { super.layout(); place() }
  override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); place() }

  /// What it does from now on, and what it does first for a few seconds.
  func tell(_ resting: MascotPose, _ moment: MascotPose?) {
    let now = Self.now()
    self.resting = resting; stirred = now
    if let moment { self.moment = moment; momentEnds = now + (Self.moments[moment] ?? 4) }
    else if resting != .idle { self.moment = nil } // a new command is more interesting than the last result
    update()
  }
  func greet() {
    let now = Self.now()
    guard shown else { return }
    bird.greet(moving: !still); greeted = now; stirred = now; wait()
  }

  private var shown: Bool { !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true }
  func kiwiRestyle() { if still { bird.removeMotions(); bird.calm() }; wait() } // Reduce Motion came on or went off
  private func update() {
    let now = Self.now()
    if moment != nil && now >= momentEnds { moment = nil; stirred = max(stirred, momentEnds) }
    if greeted > 0 { if now < greeted + 1.8 { return wait() }; greeted = 0; bird.calm() }
    let dozing = moment == nil && resting == .idle && sleepAfter > 0 && now >= stirred + sleepAfter
    bird.take(dozing ? .asleep : moment ?? resting, moving: shown && !still); place()
    wait()
  }
  /// One timer, for whatever comes next. None while asleep or out of sight.
  private func wait() {
    next?.invalidate(); next = nil
    guard shown else { return }
    let now = Self.now()
    var due = Double.infinity
    if greeted > 0 { due = greeted + 1.8 }
    else {
      if moment != nil { due = momentEnds } else if resting == .idle && sleepAfter > 0 && bird.pose != .asleep { due = stirred + sleepAfter }
      if bird.pose != .asleep && !still { due = min(due, now + Double.random(in: [5.0...11.0, 2.5...6.0, 1.2...3.0][liveliness])) }
    }
    guard due.isFinite else { return }
    let timer = Timer(timeInterval: max(0.05, due - now), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.came() } }
    timer.tolerance = 0.2
    RunLoop.main.add(timer, forMode: .common); next = timer
  }
  private func came() {
    let now = Self.now(), before = bird.pose
    next = nil
    update()
    if greeted == 0 && bird.pose == before && before != .asleep && !still && shown && (moment == nil || now < momentEnds) {
      count += 1
      bird.fidget([[0], [0, 0, 3, 0, 1, 0, 1], [1, 0, 3, 1]][liveliness][count % [1, 7, 4][liveliness]])
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let watching { NotificationCenter.default.removeObserver(watching); self.watching = nil }
    if let clicks { NSEvent.removeMonitor(clicks); self.clicks = nil }
    guard let window else { next?.invalidate(); next = nil; return }
    watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
    clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
      MainActor.assumeIsolated { if let self, event.window === self.window, self.bounds.contains(self.convert(event.locationInWindow, from: nil)) { self.greet() } }
      return event // never taken from the terminal
    }
    update()
  }
  override func viewDidHide() { super.viewDidHide(); wait() }
  override func viewDidUnhide() { super.viewDidUnhide(); update() }

  /// Steps aside for text, and comes back.
  func appear(_ wanted: Bool) {
    guard wanted != (!isHidden && !leaving) else { return }
    leaving = !wanted
    if wanted { isHidden = false; update() }
    guard !still, window != nil else { isHidden = !wanted; return }
    let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = bird.presentation()?.opacity ?? (wanted ? 0 : 1); fade.toValue = wanted ? 1 : 0; fade.duration = wanted ? 0.3 : 0.12
    bird.opacity = wanted ? 1 : 0; bird.add(fade, forKey: "appear")
    if !wanted { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in if let self, self.leaving { self.isHidden = true } } }
  }
  private var leaving = false
  deinit { MainActor.assumeIsolated { next?.invalidate(); if let watching { NotificationCenter.default.removeObserver(watching) }; if let clicks { NSEvent.removeMonitor(clicks) } } }
}

@MainActor private var mascotKey = 0
@MainActor private final class Perch: NSObject {
  let view = MascotView(side: 48)
  var bar: NSTitlebarAccessoryViewController?
  func leave() {
    if let bar, let at = bar.view.window?.titlebarAccessoryViewControllers.firstIndex(of: bar) { bar.view.window?.removeTitlebarAccessoryViewController(at: at) }
    bar = nil; view.removeFromSuperview()
  }
}
@MainActor private func owner(_ pointer: UnsafeMutableRawPointer?) -> NSWindow? { pointer.map { Unmanaged<NSWindow>.fromOpaque($0).takeUnretainedValue() } }
@MainActor private func perch(_ window: NSWindow) -> Perch? { objc_getAssociatedObject(window, &mascotKey) as? Perch }

/// Where the bird of a window stands: 0 nowhere, 1 over the content, `x` and `y` from its top left corner, 2 in the title bar.
@MainActor @_cdecl("kiwi_mascot_place")
public func kiwi_mascot_place(_ pointer: UnsafeMutableRawPointer?, _ place: Int32, _ x: Double, _ y: Double, _ side: Double, _ mirrored: Int32, _ liveliness: Int32, _ sleepAfter: Double) {
  guard let window = owner(pointer) else { return }
  guard place > 0 else { perch(window)?.leave(); return objc_setAssociatedObject(window, &mascotKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
  let perch = perch(window) ?? Perch(), view = perch.view
  objc_setAssociatedObject(window, &mascotKey, perch, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  if place == 2 {
    let side = min(CGFloat(side), 28)
    if perch.bar == nil {
      perch.leave()
      let bar = NSTitlebarAccessoryViewController(), holder = NSView(frame: NSRect(x: 0, y: 0, width: side + 12, height: 28))
      view.frame = NSRect(x: 2, y: 0, width: side, height: 28); view.autoresizingMask = [.height]
      holder.addSubview(view); bar.view = holder; bar.layoutAttribute = .right
      window.addTitlebarAccessoryViewController(bar); perch.bar = bar
    }
    view.fit(side: side, mirrored: false, liveliness: Int(liveliness), sleepAfter: sleepAfter)
  } else if let content = window.contentView {
    if perch.bar != nil { perch.leave() }
    let side = CGFloat(side), top = content.isFlipped ? CGFloat(y) : content.bounds.height - CGFloat(y) - side
    if view.superview !== content { view.autoresizingMask = []; content.addSubview(view) }
    view.frame = NSRect(x: CGFloat(x), y: top, width: side, height: side)
    view.fit(side: side, mirrored: mirrored != 0, liveliness: Int(liveliness), sleepAfter: sleepAfter)
  }
}
@MainActor @_cdecl("kiwi_mascot_show")
public func kiwi_mascot_show(_ pointer: UnsafeMutableRawPointer?, _ shown: Int32) { owner(pointer).flatMap(perch)?.view.appear(shown != 0) }
@MainActor @_cdecl("kiwi_mascot_tell")
public func kiwi_mascot_tell(_ pointer: UnsafeMutableRawPointer?, _ resting: UnsafePointer<CChar>, _ moment: UnsafePointer<CChar>) {
  owner(pointer).flatMap(perch)?.view.tell(MascotPose(rawValue: String(cString: resting)) ?? .idle, MascotPose(rawValue: String(cString: moment)))
}

/// Beside the notch the bird takes the place of the symbol, if the settings say so.
@MainActor private var inNotch = -1
@MainActor @_cdecl("kiwi_mascot_notch")
public func kiwi_mascot_notch(_ liveliness: Int32) { inNotch = Int(liveliness) }
@MainActor func kiwiNotchMascot(_ kind: String, side: CGFloat) -> NSView? {
  guard inNotch >= 0 else { return nil }
  let view = MascotView(side: side)
  let pose: MascotPose = kind == "running" || kind == "pin_waiting" ? .watching : kind.hasSuffix("failed") ? .sad : kind == "done" || kind == "pin_passed" ? .celebrating : .waiting
  view.fit(side: side, mirrored: false, liveliness: inNotch, sleepAfter: 0); view.tell(pose, nil)
  return view
}

/// The bird going through its day, for the Settings window.
@MainActor private final class MascotSample: NSView {
  let view = MascotView(side: 96), order: [(MascotPose, MascotPose?)] = [(.idle, nil), (.watching, nil), (.idle, .celebrating), (.watching, nil), (.idle, .sad), (.waiting, nil), (.asleep, nil)]
  var step = 0, timer: Timer?
  init(_ size: NSSize) {
    super.init(frame: NSRect(origin: .zero, size: size))
    wantsLayer = true; layer?.cornerRadius = 10; layer?.cornerCurve = .continuous; layer?.backgroundColor = ink(0x20242b)
    view.frame = NSRect(x: (size.width - 96) / 2, y: (size.height - 96) / 2, width: 96, height: 96); view.autoresizingMask = [.minXMargin, .maxXMargin]
    view.fit(side: 96, mirrored: false, liveliness: 2, sleepAfter: 0); addSubview(view)
    setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("A small kiwi bird that reacts to commands")
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidMoveToWindow() { // it moves only while the page is open
    super.viewDidMoveToWindow(); timer?.invalidate(); timer = nil
    guard window != nil else { return }
    timer = Timer(timeInterval: 3.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
      guard let self, self.window?.occlusionState.contains(.visible) == true else { return }
      self.step += 1; let (rest, moment) = self.order[self.step % self.order.count]; self.view.tell(rest, moment)
    } }
    RunLoop.main.add(timer!, forMode: .common)
  }
}
@MainActor func kiwiMascotPreview(_ size: NSSize) -> NSView { MascotSample(size) }

/// For the tests: what the bird of a window does, such as "watching shown ticking 300,40,48".
@MainActor private var described: UnsafeMutablePointer<CChar>?
@MainActor @_cdecl("kiwi_mascot_test")
public func kiwi_mascot_test(_ pointer: UnsafeMutableRawPointer?, _ click: Int32) -> UnsafePointer<CChar>? {
  free(described); described = nil
  guard let perch = owner(pointer).flatMap(perch) else { return nil }
  let view = perch.view
  if click != 0 { view.greet() }
  described = strdup("\(view.bird.pose.rawValue)\(view.isHidden ? " hidden" : " shown")\(view.ticking ? " ticking" : "")\(perch.bar != nil ? " title" : "") \(Int(view.frame.minX)),\(Int(view.frame.minY)),\(Int(view.side))")
  return UnsafePointer(described)
}

/// Pictures of every pose on a dark and a light background, for looking at the drawing without a window.
@MainActor @_cdecl("kiwi_mascot_picture")
public func kiwi_mascot_picture(_ path: UnsafePointer<CChar>, _ side: Double) -> Int32 {
  let kinds = MascotPose.allCases.count + 1, side = CGFloat(side), scale: CGFloat = 2
  guard let context = CGContext(data: nil, width: Int(side * scale) * kinds, height: Int(side * scale) * 2, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
  context.scaleBy(x: scale, y: scale)
  for (row, back) in [0x20242b, 0xeceff4].enumerated() {
    context.setFillColor(ink(back)); context.fill(CGRect(x: 0, y: CGFloat(row) * side, width: side * CGFloat(kinds), height: side))
    for index in 0..<kinds {
      let bird = KiwiBird()
      if index < kinds - 1 { bird.take(MascotPose.allCases[index], moving: false) } else { bird.greet(moving: false) }
      context.saveGState(); context.translateBy(x: CGFloat(index) * side, y: CGFloat(row) * side); context.scaleBy(x: side / 100, y: side / 100)
      bird.render(in: context); context.restoreGState()
    }
  }
  guard let image = context.makeImage() else { return 0 }
  return (try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(cString: path)))) != nil ? 1 : 0
}
