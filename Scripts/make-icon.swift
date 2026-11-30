// Regenerates Resources/AppIcon.icns: swift Scripts/make-icon.swift
import AppKit

func render(_ pixels: Int) -> Data {
  let context = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
  let tile = CGPath(
    roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186,
    cornerHeight: 186, transform: nil)
  context.saveGState()
  context.setShadow(
    offset: CGSize(width: 0, height: -12 * CGFloat(pixels) / 1024),
    blur: 28 * CGFloat(pixels) / 1024, color: CGColor(gray: 0, alpha: 0.3))
  context.addPath(tile)
  context.setFillColor(CGColor(gray: 1, alpha: 1))
  context.fillPath()
  context.restoreGState()
  context.addPath(tile)
  context.clip()
  func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
  }
  let gradient = CGGradient(
    colorsSpace: nil,
    colors: [rgb(76, 201, 240), rgb(58, 112, 238), rgb(92, 63, 204)] as CFArray,
    locations: [0, 0.55, 1])!
  context.drawLinearGradient(
    gradient, start: CGPoint(x: 220, y: 924), end: CGPoint(x: 804, y: 100),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  // Viewfinder corners.
  context.setStrokeColor(CGColor(gray: 1, alpha: 1))
  context.setLineWidth(54)
  context.setLineCap(.round)
  context.setLineJoin(.round)
  let low: CGFloat = 290
  let high: CGFloat = 734
  let arm: CGFloat = 128
  let radius: CGFloat = 70
  for (x, y, dx, dy) in [
    (low, low, 1.0, 1.0), (high, low, -1.0, 1.0), (low, high, 1.0, -1.0), (high, high, -1.0, -1.0),
  ] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
    context.move(to: CGPoint(x: x, y: y + dy * arm))
    context.addArc(
      tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + dx * arm, y: y), radius: radius)
    context.addLine(to: CGPoint(x: x + dx * arm, y: y))
    context.strokePath()
  }
  context.setFillColor(CGColor(gray: 1, alpha: 1))
  context.fillEllipse(in: CGRect(x: 432, y: 432, width: 160, height: 160))
  return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  try render(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
  try render(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try render(256).write(to: root.appendingPathComponent("docs/images/icon.png"))
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = [
  "-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path,
]
try tool.run()
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
