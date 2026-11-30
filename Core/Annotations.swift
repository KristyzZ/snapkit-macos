import AppKit

enum MarkHandle: Equatable {
  /// The two ends of a line or arrow.
  case start, end
  /// An edge or corner of a rectangular annotation.
  case box(SelectionGeometry.Handle)
  /// Drags text larger or smaller.
  case textSize
}

/// Typefaces for text annotations. All of them come with macOS.
enum TextStyle: String, CaseIterable, Identifiable {
  case rounded = "Rounded"
  case modern = "Modern"
  case serif = "Serif"
  case handwritten = "Handwritten"
  case mono = "Mono"
  var id: String { rawValue }
  func font(_ size: Double, weight: NSFont.Weight = .semibold) -> NSFont {
    let size = max(Mark.textSizes.lowerBound, size)
    let system = NSFont.systemFont(ofSize: size, weight: weight)
    let design: NSFontDescriptor.SystemDesign
    switch self {
    case .rounded: design = .rounded
    case .modern: return system
    case .serif: design = .serif
    case .mono: design = .monospaced
    case .handwritten: return NSFont(name: "Noteworthy-Bold", size: size) ?? system
    }
    return system.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) }
      ?? system
  }
}

/// Geometry of an annotation in original image pixels (top-left origin).
extension Mark {
  static let textSizes: ClosedRange<Double> = 8...400
  static func defaultTextSize(imageWidth: Int) -> Double {
    min(120, max(18, (Double(imageWidth) / 36).rounded()))
  }
  static func numberRadius(imageWidth: Int) -> CGFloat { max(18, CGFloat(imageWidth) / 70) }
  static func lineWidth(imageWidth: Int) -> CGFloat { max(3, CGFloat(imageWidth) / 350) }
  var textAttributes: [NSAttributedString.Key: Any] {
    [.font: style.font(strength), .foregroundColor: color.color]
  }
  var textBounds: CGRect {
    let size = ((text.isEmpty ? " " : text) as NSString).size(withAttributes: textAttributes)
    return CGRect(origin: start, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
  }
  func bounds(imageWidth: Int) -> CGRect {
    switch tool {
    case .text: return textBounds
    case .number:
      let radius = Mark.numberRadius(imageWidth: imageWidth)
      return CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)
    default: return rect
    }
  }
  /// Outlined shapes only respond near their strokes, so that one can still draw inside them.
  func contains(_ point: CGPoint, tolerance: CGFloat, imageWidth: Int) -> Bool {
    let reach = tolerance + Mark.lineWidth(imageWidth: imageWidth) / 2
    switch tool {
    case .select, .crop: return false
    case .line, .arrow:
      let dx = end.x - start.x
      let dy = end.y - start.y
      let length = dx * dx + dy * dy
      let t =
        length > 0
        ? max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / length)) : 0
      return hypot(point.x - start.x - t * dx, point.y - start.y - t * dy) <= reach
    case .rectangle:
      let inner = rect.insetBy(dx: reach, dy: reach)
      return rect.insetBy(dx: -reach, dy: -reach).contains(point)
        && (inner.isNull || !inner.contains(point))
    default:
      return bounds(imageWidth: imageWidth).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }
  }
  func handles(imageWidth: Int) -> [(handle: MarkHandle, point: CGPoint)] {
    switch tool {
    case .select, .crop, .number: return []
    case .line, .arrow: return [(.start, start), (.end, end)]
    case .text:
      let box = textBounds
      return [(.textSize, CGPoint(x: box.maxX, y: box.maxY))]
    default:
      return SelectionGeometry.Handle.allCases.map { (.box($0), $0.point(in: rect)) }
    }
  }
  func moved(by delta: CGSize) -> Mark {
    var copy = self
    copy.start = CGPoint(x: start.x + delta.width, y: start.y + delta.height)
    copy.end = CGPoint(x: end.x + delta.width, y: end.y + delta.height)
    return copy
  }
  func resized(_ handle: MarkHandle, to point: CGPoint, in image: CGRect) -> Mark {
    var copy = self
    switch handle {
    case .start: copy.start = point
    case .end: copy.end = point
    case .box(let box):
      let result = SelectionGeometry.resize(rect, handle: box, to: point, in: image)
      guard !result.isNull else { return self }
      copy.start = result.origin
      copy.end = CGPoint(x: result.maxX, y: result.maxY)
    case .textSize:
      let box = textBounds
      let factor = max((point.x - start.x) / box.width, (point.y - start.y) / box.height)
      copy.strength = min(
        Mark.textSizes.upperBound,
        max(Mark.textSizes.lowerBound, (strength * Double(factor)).rounded()))
    }
    return copy
  }
}
