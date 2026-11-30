import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

struct BeautyStyle: Codable, Equatable {
  var enabled = false
  var padding = 64.0
  var radius = 18.0
  var shadow = 24.0
  var background = "Aurora"
  var aspect = "Auto"
  var frame = false
  var position = "Center"
  var backgroundPath = ""
  var colorHex = "#242938"
}
enum EditTool: String, CaseIterable, Identifiable {
  case crop = "Crop"
  case arrow = "Arrow"
  case rectangle = "Rectangle"
  case line = "Line"
  case text = "Text"
  case highlight = "Highlight"
  case number = "Number"
  case blur = "Blur"
  case pixelate = "Pixelate"
  case redact = "Redact"
  var id: String { rawValue }
}
struct Mark: Identifiable {
  var id = UUID()
  var tool: EditTool
  var start: CGPoint
  var end: CGPoint
  var text: String
  var strength: Double
  var number: Int
  var rect: CGRect {
    CGRect(
      x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x),
      height: abs(start.y - end.y))
  }
}
enum ImageProcessor {
  static func context(width: Int, height: Int) throws -> CGContext {
    guard width > 0, height > 0, Double(width) * Double(height) <= 100_000_000,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw SnapError(message: "Image exceeds the 100 megapixel processing limit.") }
    return context
  }
  static func render(_ original: CGImage, marks: [Mark], width: Int? = nil) throws -> CGImage {
    var image = original
    let ciContext = CIContext(options: [.cacheIntermediates: false])
    for mark in marks {
      let r = mark.rect.integral.intersection(
        CGRect(x: 0, y: 0, width: image.width, height: image.height))
      if mark.tool == .crop {
        if r.width > 1, r.height > 1, let crop = image.cropping(to: r) { image = crop }
        continue
      }
      let ctx = try context(width: image.width, height: image.height)
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      let bottom = CGRect(
        x: r.minX, y: CGFloat(image.height) - r.maxY, width: r.width, height: r.height)
      if mark.tool == .blur || mark.tool == .pixelate {
        let input = CIImage(cgImage: image).clampedToExtent()
        let result: CIImage?
        if mark.tool == .blur {
          let f = CIFilter.gaussianBlur()
          f.inputImage = input
          f.radius = Float(mark.strength)
          result = f.outputImage
        } else {
          let f = CIFilter.pixellate()
          f.inputImage = input
          f.scale = Float(mark.strength)
          result = f.outputImage
        }
        if let result, let filtered = ciContext.createCGImage(result, from: bottom) {
          ctx.saveGState()
          ctx.clip(to: bottom)
          ctx.draw(filtered, in: bottom)
          ctx.restoreGState()
        }
      } else if mark.tool == .redact {
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bottom)
      } else {
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(image.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setStrokeColor(NSColor.systemRed.cgColor)
        ctx.setFillColor(NSColor.systemRed.cgColor)
        ctx.setLineWidth(max(3, CGFloat(image.width) / 350))
        ctx.setLineCap(.round)
        switch mark.tool {
        case .rectangle: ctx.stroke(r)
        case .line, .arrow:
          ctx.move(to: mark.start)
          ctx.addLine(to: mark.end)
          ctx.strokePath()
          if mark.tool == .arrow {
            let a = atan2(mark.end.y - mark.start.y, mark.end.x - mark.start.x)
            let l = max(18, CGFloat(image.width) / 50)
            for angle in [a - 0.5, a + 0.5] {
              ctx.move(to: mark.end)
              ctx.addLine(
                to: CGPoint(x: mark.end.x - l * cos(angle), y: mark.end.y - l * sin(angle)))
              ctx.strokePath()
            }
          }
        case .highlight:
          ctx.setFillColor(NSColor.systemYellow.withAlphaComponent(0.4).cgColor)
          ctx.fill(r)
        case .text, .number:
          if mark.tool == .number {
            ctx.fillEllipse(
              in: CGRect(x: mark.start.x - 18, y: mark.start.y - 18, width: 36, height: 36))
          }
          NSGraphicsContext.saveGraphicsState()
          NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
          let text = mark.tool == .number ? String(mark.number) : mark.text
          (text as NSString).draw(
            at: mark.tool == .number
              ? CGPoint(x: mark.start.x - 8, y: mark.start.y - 12) : mark.start,
            withAttributes: [
              .font: NSFont.systemFont(
                ofSize: mark.tool == .number ? 20 : max(18, mark.strength), weight: .semibold),
              .foregroundColor: mark.tool == .number ? NSColor.white : NSColor.systemRed,
            ])
          NSGraphicsContext.restoreGraphicsState()
        default: break
        }
        ctx.restoreGState()
      }
      guard let result = ctx.makeImage() else { throw SnapError(message: "Rendering failed.") }
      image = result
    }
    if let width, width != image.width {
      let height = max(1, Int(Double(image.height) * Double(width) / Double(image.width)))
      let ctx = try context(width: width, height: height)
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      image = ctx.makeImage()!
    }
    return image
  }
  static func beautify(_ image: CGImage, style: BeautyStyle) async throws -> CGImage {
    try await Task.detached(priority: .userInitiated) { try beauty(image, style: style) }.value
  }
  static func beauty(_ image: CGImage, style: BeautyStyle) throws -> CGImage {
    let pad = CGFloat(style.padding)
    var w = CGFloat(image.width) + pad * 2
    var h = CGFloat(image.height) + pad * 2 + (style.frame ? 32 : 0)
    let ratio: CGFloat? = ["1:1": 1, "16:9": 16.0 / 9, "4:3": 4.0 / 3, "9:16": 9.0 / 16][
      style.aspect]
    if let ratio { if w / h < ratio { w = h * ratio } else { h = w / ratio } }
    let ctx = try context(width: Int(ceil(w)), height: Int(ceil(h)))
    let bounds = CGRect(x: 0, y: 0, width: w, height: h)
    if style.background == "Image",
      let background = Images.load(URL(fileURLWithPath: style.backgroundPath))
    {
      let scale = max(w / CGFloat(background.width), h / CGFloat(background.height))
      let size = CGSize(
        width: CGFloat(background.width) * scale, height: CGFloat(background.height) * scale)
      ctx.draw(
        background,
        in: CGRect(
          x: (w - size.width) / 2, y: (h - size.height) / 2, width: size.width, height: size.height)
      )
    } else if style.background == "Solid Color" {
      let hex = style.colorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
      let value = UInt32(hex, radix: 16) ?? 0x242938
      ctx.setFillColor(
        CGColor(
          red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
          blue: CGFloat(value & 255) / 255, alpha: 1))
      ctx.fill(bounds)
    } else {
      let colors: [CGColor] =
        style.background == "Midnight"
        ? [
          NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.15, alpha: 1).cgColor,
          NSColor(calibratedRed: 0.2, green: 0.25, blue: 0.4, alpha: 1).cgColor,
        ]
        : style.background == "Paper"
          ? [NSColor.white.cgColor, NSColor(white: 0.92, alpha: 1).cgColor]
          : style.background == "Sunset"
            ? [NSColor.systemOrange.cgColor, NSColor.systemPink.cgColor]
            : [NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor]
      if let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
      {
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
      }
    }
    let imageY =
      style.position == "Top"
      ? h - pad - CGFloat(image.height) - (style.frame ? 32 : 0)
      : style.position == "Bottom" ? pad : (h - CGFloat(image.height)) / 2 - (style.frame ? 16 : 0)
    let rect = CGRect(
      x: (w - CGFloat(image.width)) / 2, y: imageY, width: CGFloat(image.width),
      height: CGFloat(image.height))
    let frame = rect.union(
      style.frame ? CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: 32) : rect)
    let path = CGPath(
      roundedRect: frame, cornerWidth: style.radius, cornerHeight: style.radius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(
      offset: CGSize(width: 0, height: -8), blur: style.shadow,
      color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(path)
    ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.draw(image, in: rect)
    ctx.restoreGState()
    if style.frame {
      for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(
          in: CGRect(x: rect.minX + 14 + CGFloat(i) * 18, y: rect.maxY + 11, width: 10, height: 10))
      }
    }
    guard let output = ctx.makeImage() else { throw SnapError(message: "Beautification failed.") }
    _ = bounds
    return output
  }
}
