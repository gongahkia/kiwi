// Draws Kiwi's app icon: a kiwi slice whose core holds a prompt, on the standard Mac icon shape.
// Usage: swift packaging/macos/icon.swift   (writes packaging/macos/Kiwi.icns)
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
  CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

/// Everything is in a 1024-point square, y up. Small sizes drop detail that would only blur.
func draw(_ c: CGContext, pixels: Int) {
  let small = pixels <= 32, tiny = pixels <= 16, center = CGPoint(x: 512, y: 512)
  let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(pixels) / 1024), blur: 24 * CGFloat(pixels) / 1024, color: color(0, 0.35))
  c.addPath(tile); c.setFillColor(color(0x20242C)); c.fillPath()
  c.restoreGState()
  c.saveGState()
  c.addPath(tile); c.clip()
  c.drawLinearGradient(gradient([(0, color(0x3A414D)), (1, color(0x171A20))]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
  func disc(_ radius: CGFloat) -> CGRect { CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2) }
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -14 * CGFloat(pixels) / 1024), blur: 40 * CGFloat(pixels) / 1024, color: color(0, 0.5))
  c.setFillColor(color(0x7A5632)); c.fillEllipse(in: disc(344))
  c.restoreGState()
  c.saveGState()
  c.addEllipse(in: disc(small ? 322 : 326)); c.clip()
  c.drawRadialGradient(gradient([(0, color(0xC9E265)), (0.5, color(0x9CCB3B)), (0.88, color(0x6FAE26)), (1, color(0x8CC23A))]),
                       startCenter: center, startRadius: 0, endCenter: center, endRadius: 326, options: [])
  if !small { // pale rays from the core
    for index in 0..<36 {
      let angle = CGFloat(index) / 36 * 2 * .pi, long = index % 2 == 0
      c.saveGState()
      c.translateBy(x: center.x, y: center.y); c.rotate(by: angle)
      c.move(to: CGPoint(x: 150, y: -11)); c.addLine(to: CGPoint(x: long ? 306 : 268, y: 0)); c.addLine(to: CGPoint(x: 150, y: 11)); c.closePath()
      c.setFillColor(color(0xE4F2A0, long ? 0.5 : 0.3)); c.fillPath()
      c.restoreGState()
    }
  }
  let seeds = tiny ? 0 : small ? 10 : 18
  for index in 0..<seeds {
    let angle = (CGFloat(index) + 0.5) / CGFloat(seeds) * 2 * .pi, distance: CGFloat = small ? 246 : (index % 2 == 0 ? 236 : 262)
    c.saveGState()
    c.translateBy(x: center.x, y: center.y); c.rotate(by: angle)
    let size = small ? CGSize(width: 62, height: 40) : CGSize(width: 46, height: 24)
    c.setFillColor(color(0x1B1E17)); c.fillEllipse(in: CGRect(x: distance - size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    if !small { c.setFillColor(color(0xFFFFFF, 0.28)); c.fillEllipse(in: CGRect(x: distance - 12, y: 2, width: 18, height: 6)) }
    c.restoreGState()
  }
  c.restoreGState()
  c.drawRadialGradient(gradient([(0, color(0xFBFBE6)), (0.86, color(0xF1F5CE)), (1, color(0xF1F5CE, 0))]),
                       startCenter: center, startRadius: 0, endCenter: center, endRadius: tiny ? 250 : small ? 200 : 186, options: [])
  c.setStrokeColor(color(0x20242C)); c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(tiny ? 84 : small ? 58 : 38)
  let reach: CGFloat = tiny ? 118 : 72, left: CGFloat = tiny ? 454 : 440
  c.move(to: CGPoint(x: left, y: 512 + reach)); c.addLine(to: CGPoint(x: left + reach, y: 512)); c.addLine(to: CGPoint(x: left, y: 512 - reach)); c.strokePath()
  if !small { c.move(to: CGPoint(x: 548, y: 440)); c.addLine(to: CGPoint(x: 612, y: 440)); c.strokePath() }
  c.addPath(CGPath(roundedRect: CGRect(x: 102, y: 102, width: 820, height: 820), cornerWidth: 184, cornerHeight: 184, transform: nil))
  c.setStrokeColor(color(0xFFFFFF, 0.12)); c.setLineWidth(4); c.strokePath()
  c.restoreGState()
}

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let set = FileManager.default.temporaryDirectory.appendingPathComponent("Kiwi-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let pixels = points * scale
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(context, pixels: pixels)
    let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
  }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", folder.appendingPathComponent("Kiwi.icns").path]
try tool.run(); tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
