import CoreGraphics

/// Finds blocks of content in a picture of the screen, for apps that do not describe their own
/// interface. Edges are thickened by growing amounts, so letters join into words, lines and
/// paragraphs, and then into cards and columns. Each amount gives one candidate under the pointer.
final class VisualRegions: @unchecked Sendable {
  /// Thickening amounts in points, from fine to coarse.
  static let radii = [2, 6, 14, 30]
  let width: Int
  let height: Int
  private struct Level {
    var labels: [Int32]
    var boxes: [Int32: CGRect]
  }
  private var levels: [Level] = []

  /// `size` is the picture's size in points; the analysis uses one pixel per point.
  init(image: CGImage, size: CGSize) {
    width = max(1, Int(size.width.rounded()))
    height = max(1, Int(size.height.rounded()))
    let edges = Self.edges(of: image, width: width, height: height)
    levels = Self.radii.map { Self.label(edges, width: width, height: height, radius: $0) }
  }

  private static func edges(of image: CGImage, width: Int, height: Int) -> [Bool] {
    var gray = [UInt8](repeating: 0, count: width * height)
    gray.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      else { return }
      context.interpolationQuality = .medium
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var edge = [Bool](repeating: false, count: width * height)
    guard width > 2, height > 2 else { return edge }
    for y in 1..<(height - 1) {
      for x in 1..<(width - 1) {
        let i = y * width + x
        let dx = abs(Int(gray[i + 1]) - Int(gray[i - 1]))
        let dy = abs(Int(gray[i + width]) - Int(gray[i - width]))
        edge[i] = max(dx, dy) > 14
      }
    }
    return edge
  }

  /// Thickens the edges by `radius`, joins touching pieces and records each piece's true extent.
  private static func label(_ edges: [Bool], width w: Int, height h: Int, radius r: Int) -> Level {
    // A pixel is covered when an edge lies within `r` of it, horizontally and then vertically.
    var across = [Bool](repeating: false, count: w * h)
    for y in 0..<h {
      var total = 0
      var counts = [Int32](repeating: 0, count: w + 1)
      for x in 0..<w {
        counts[x + 1] = counts[x] + (edges[y * w + x] ? 1 : 0)
      }
      for x in 0..<w {
        total = Int(counts[min(w, x + r + 1)] - counts[max(0, x - r)])
        across[y * w + x] = total > 0
      }
    }
    var covered = [Bool](repeating: false, count: w * h)
    for x in 0..<w {
      var counts = [Int32](repeating: 0, count: h + 1)
      for y in 0..<h { counts[y + 1] = counts[y] + (across[y * w + x] ? 1 : 0) }
      for y in 0..<h {
        covered[y * w + x] = counts[min(h, y + r + 1)] - counts[max(0, y - r)] > 0
      }
    }
    var parent = [Int32](repeating: -1, count: w * h)
    func find(_ index: Int32) -> Int32 {
      var root = index
      while parent[Int(root)] != root { root = parent[Int(root)] }
      var walker = index
      while parent[Int(walker)] != root {
        let next = parent[Int(walker)]
        parent[Int(walker)] = root
        walker = next
      }
      return root
    }
    for y in 0..<h {
      for x in 0..<w where covered[y * w + x] {
        let i = y * w + x
        parent[i] = Int32(i)
        if x > 0, covered[i - 1] {
          let a = find(Int32(i))
          let b = find(Int32(i - 1))
          if a != b { parent[Int(a)] = b }
        }
        if y > 0, covered[i - w] {
          let a = find(Int32(i))
          let b = find(Int32(i - w))
          if a != b { parent[Int(a)] = b }
        }
      }
    }
    var labels = [Int32](repeating: -1, count: w * h)
    var boxes: [Int32: CGRect] = [:]
    for i in 0..<(w * h) where covered[i] {
      let root = find(Int32(i))
      labels[i] = root
      if edges[i] {
        let point = CGRect(x: i % w, y: i / w, width: 1, height: 1)
        boxes[root] = boxes[root].map { $0.union(point) } ?? point
      }
    }
    return Level(labels: labels, boxes: boxes)
  }

  /// Candidate blocks around a point (in points from the picture's top-left), smallest first.
  func regions(at point: CGPoint, within bounds: CGRect) -> [CGRect] {
    let x = Int(point.x)
    let y = Int(point.y)
    guard x >= 0, y >= 0, x < width, y < height else { return [] }
    var found: [CGRect] = []
    for level in levels {
      let label = level.labels[y * width + x]
      guard label >= 0, let raw = level.boxes[label] else { continue }
      let box = raw.insetBy(dx: -1, dy: -1).intersection(bounds)
      guard !box.isNull, box.width >= 20, box.height >= 14,
        box.width * box.height <= bounds.width * bounds.height * 0.9
      else { continue }
      // Skip a block that is nearly the one already found at a finer scale.
      if found.contains(where: { Self.overlap($0, box) > 0.9 }) { continue }
      found.append(box)
    }
    return found.sorted { $0.width * $0.height < $1.width * $1.height }
  }
  static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
    let shared = a.intersection(b)
    guard !shared.isNull else { return 0 }
    let both = shared.width * shared.height
    return Double(both / (a.width * a.height + b.width * b.height - both))
  }
}
