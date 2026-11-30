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
  case select = "Select"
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
enum AnnotationColor: String, CaseIterable, Identifiable {
  case red, orange, yellow, green, blue, purple, black, white
  var id: String { rawValue }
  var color: NSColor {
    switch self {
    case .red: .systemRed
    case .orange: .systemOrange
    case .yellow: .systemYellow
    case .green: .systemGreen
    case .blue: .systemBlue
    case .purple: .systemPurple
    case .black: .black
    case .white: .white
    }
  }
}
enum Backdrop {
  static let names = ["Aurora", "Ocean", "Lavender", "Sunset", "Peach", "Forest", "Midnight", "Paper"]
  static func colors(_ name: String) -> [CGColor] {
    func rgb(_ value: UInt32) -> CGColor {
      CGColor(
        srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
        blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    let pair: (UInt32, UInt32) =
      switch name {
      case "Ocean": (0x5AC8FA, 0x0A5BD3)
      case "Lavender": (0xC9B6FF, 0x6F5BD6)
      case "Sunset": (0xFF9F43, 0xF0437A)
      case "Peach": (0xFFE0C7, 0xFF9A8B)
      case "Forest": (0x7ED6A5, 0x146B5A)
      case "Midnight": (0x0F1426, 0x333F66)
      case "Paper": (0xFFFFFF, 0xEBEBEF)
      default: (0x40C8C0, 0x5856D6)
      }
    return [rgb(pair.0), rgb(pair.1)]
  }
}
struct Mark: Identifiable, Equatable {
  var id = UUID()
  var tool: EditTool
  var start: CGPoint
  var end: CGPoint
  var text: String
  var strength: Double
  var number: Int
  var color: AnnotationColor = .red
  var style: TextStyle = .rounded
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
  /// Applies annotations in order. All coordinates refer to the original image; crops come last.
  static func render(_ original: CGImage, marks: [Mark], width: Int? = nil) throws -> CGImage {
    let size = CGRect(x: 0, y: 0, width: original.width, height: original.height)
    let ctx = try context(width: original.width, height: original.height)
    ctx.draw(original, in: size)
    let ciContext = CIContext(options: [.cacheIntermediates: false])
    for mark in marks where mark.tool != .crop && mark.tool != .select {
      let r = mark.rect.integral.intersection(size)
      let bottom = CGRect(
        x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
      if mark.tool == .blur || mark.tool == .pixelate {
        guard !r.isEmpty, let current = ctx.makeImage() else { continue }
        let input = CIImage(cgImage: current).clampedToExtent()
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
        if r.isEmpty { continue }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(bottom)
      } else {
        draw(mark, into: ctx, imageWidth: original.width, imageHeight: original.height)
      }
    }
    guard var image = ctx.makeImage() else { throw SnapError(message: "Rendering failed.") }
    let crop = cropRect(marks, in: size)
    if crop != size, let cropped = image.cropping(to: crop) { image = cropped }
    if let width, width != image.width {
      let height = max(1, Int(Double(image.height) * Double(width) / Double(image.width)))
      let ctx = try context(width: width, height: height)
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      image = ctx.makeImage()!
    }
    return image
  }
  /// The part of the original that remains after every crop.
  static func cropRect(_ marks: [Mark], in bounds: CGRect) -> CGRect {
    marks.filter { $0.tool == .crop }.reduce(bounds) { area, mark in
      let next = mark.rect.integral.intersection(area)
      return next.width > 1 && next.height > 1 ? next : area
    }
  }
  private static func draw(_ mark: Mark, into ctx: CGContext, imageWidth: Int, imageHeight: Int) {
    let r = mark.rect
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.translateBy(x: 0, y: CGFloat(imageHeight))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setStrokeColor(mark.color.color.cgColor)
    ctx.setFillColor(mark.color.color.cgColor)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(Mark.lineWidth(imageWidth: imageWidth))
    ctx.setLineCap(.round)
    switch mark.tool {
    case .rectangle:
      let corner = min(CGFloat(imageWidth) / 160, r.width / 2, r.height / 2)
      ctx.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
      ctx.strokePath()
    case .line, .arrow:
      ctx.move(to: mark.start)
      ctx.addLine(to: mark.end)
      ctx.strokePath()
      if mark.tool == .arrow {
        let a = atan2(mark.end.y - mark.start.y, mark.end.x - mark.start.x)
        let l = max(18, CGFloat(imageWidth) / 50)
        ctx.move(to: CGPoint(x: mark.end.x - l * cos(a - 0.5), y: mark.end.y - l * sin(a - 0.5)))
        ctx.addLine(to: mark.end)
        ctx.addLine(to: CGPoint(x: mark.end.x - l * cos(a + 0.5), y: mark.end.y - l * sin(a + 0.5)))
        ctx.strokePath()
      }
    case .highlight:
      ctx.setFillColor(NSColor.systemYellow.withAlphaComponent(0.4).cgColor)
      ctx.fill(r)
    case .text, .number:
      NSGraphicsContext.saveGraphicsState()
      defer { NSGraphicsContext.restoreGraphicsState() }
      NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
      if mark.tool == .number {
        let radius = Mark.numberRadius(imageWidth: imageWidth)
        ctx.fillEllipse(in: mark.bounds(imageWidth: imageWidth))
        let text = String(mark.number) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
          .font: TextStyle.rounded.font(Double(radius) * 1.1, weight: .bold),
          .foregroundColor: [.white, .yellow].contains(mark.color) ? NSColor.black : .white,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(
          at: CGPoint(x: mark.start.x - size.width / 2, y: mark.start.y - size.height / 2),
          withAttributes: attributes)
      } else {
        (mark.text as NSString).draw(at: mark.start, withAttributes: mark.textAttributes)
      }
    default: break
    }
  }
  static func beautify(_ image: CGImage, style: BeautyStyle) async throws -> CGImage {
    try await Task.detached(priority: .userInitiated) { try beauty(image, style: style) }.value
  }
  static func beauty(_ image: CGImage, style: BeautyStyle) throws -> CGImage {
    let pad = CGFloat(style.padding)
    // The window frame grows with large (Retina) captures so that it stays legible.
    let unit = max(1, min(3, CGFloat(image.width) / 700))
    let bar = style.frame ? 32 * unit : 0
    var w = CGFloat(image.width) + pad * 2
    var h = CGFloat(image.height) + pad * 2 + bar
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
      let colors = Backdrop.colors(style.background)
      if let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
      {
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: w, y: h), options: [])
      }
    }
    let imageY =
      style.position == "Top"
      ? h - pad - CGFloat(image.height) - bar
      : style.position == "Bottom" ? pad : (h - CGFloat(image.height) - bar) / 2
    let rect = CGRect(
      x: (w - CGFloat(image.width)) / 2, y: imageY, width: CGFloat(image.width),
      height: CGFloat(image.height))
    let frame = rect.union(
      style.frame ? CGRect(x: rect.minX, y: rect.maxY, width: rect.width, height: bar) : rect)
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
          in: CGRect(
            x: rect.minX + (14 + CGFloat(i) * 18) * unit, y: rect.maxY + 11 * unit,
            width: 10 * unit, height: 10 * unit))
      }
    }
    guard let output = ctx.makeImage() else { throw SnapError(message: "Beautification failed.") }
    return output
  }
}
