import CoreGraphics
import Dispatch

/// Grayscale copy used for alignment. Rows keep native resolution so offsets are exact to the pixel;
/// columns are reduced to keep the search fast.
struct GrayFrame {
  let width: Int
  let height: Int
  let bytes: [UInt8]
  init(_ image: CGImage, maximumWidth: Int = 320) {
    let w = max(1, min(image.width, maximumWidth))
    let h = image.height
    var data = [UInt8](repeating: 0, count: w * h)
    data.withUnsafeMutableBytes { buffer in
      if let context = CGContext(
        data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      {
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      }
    }
    width = w
    height = h
    bytes = data
  }
}

struct ScrollMatch: Equatable {
  /// Pixels the content moved upwards between the two frames.
  let shift: Int
  /// Rows at the top and bottom that did not change, such as sticky bars.
  let header: Int
  let footer: Int
  /// Mean pixel difference at this offset; lower is a closer match.
  var error = 0.0
}

enum ScrollComparison: Equatable {
  case unchanged
  case moved(ScrollMatch)
  case unreliable
}

enum Stitcher {
  private static let tolerance = 10

  /// Finds how far the content scrolled. Weak or ambiguous matches are reported as unreliable
  /// instead of inventing continuity; `expected` only breaks ties between equally good offsets.
  static func compare(_ a: GrayFrame, _ b: GrayFrame, expected: Int? = nil) -> ScrollComparison {
    guard a.width == b.width, a.height == b.height, a.height > 24, a.width >= 8 else {
      return .unreliable
    }
    let w = a.width
    let h = a.height
    // The right edge holds the scroll bar, which moves independently of the content.
    let usable = max(8, w - max(1, w / 32))
    return a.bytes.withUnsafeBufferPointer { first in
      b.bytes.withUnsafeBufferPointer { second in
        func rowIsStatic(_ y: Int) -> Bool {
          var changed = 0
          for x in 0..<usable
          where abs(Int(first[y * w + x]) - Int(second[y * w + x])) > tolerance {
            changed += 1
          }
          return changed * 200 <= usable
        }
        var header = 0
        while header < h && rowIsStatic(header) { header += 1 }
        if header == h { return .unchanged }
        var footer = 0
        while footer < h - header && rowIsStatic(h - 1 - footer) { footer += 1 }
        header = min(header, h / 3)
        footer = min(footer, h / 3)
        let body = header..<(h - footer)

        // Ignore columns that never change, such as fixed sidebars and blank margins.
        var columns: [Int] = []
        for x in 0..<usable {
          var y = body.lowerBound
          while y < body.upperBound {
            if abs(Int(first[y * w + x]) - Int(second[y * w + x])) > tolerance {
              columns.append(x)
              break
            }
            y += 1
          }
        }
        guard columns.count >= 4 else { return .unchanged }

        // Summarise each row into a few buckets for the coarse search.
        let buckets = min(24, columns.count)
        func summarise(_ pixels: UnsafeBufferPointer<UInt8>) -> (values: [Int16], texture: [Bool]) {
          var values = [Int16](repeating: 0, count: h * buckets)
          var texture = [Bool](repeating: false, count: h)
          for y in body {
            var low = 255
            var high = 0
            for bucket in 0..<buckets {
              let start = bucket * columns.count / buckets
              let end = (bucket + 1) * columns.count / buckets
              var sum = 0
              for index in start..<end {
                let value = Int(pixels[y * w + columns[index]])
                sum += value
                low = min(low, value)
                high = max(high, value)
              }
              values[y * buckets + bucket] = Int16(sum / max(1, end - start))
            }
            texture[y] = high - low > 18
          }
          return (values, texture)
        }
        let one = summarise(first)
        let two = summarise(second)
        let length = body.count
        let minimumOverlap = max(16, length / 8)
        guard length > minimumOverlap else { return .unreliable }

        // Blank rows match any offset, so only rows with visible detail are scored.
        // Tall frames are sampled on every other row; each offset is still tried.
        let stride = length > 400 ? 2 : 1
        var coarse: [(shift: Int, error: Double)] = []
        for shift in 1...(length - minimumOverlap) {
          var total = 0
          var rows = 0
          var y = body.lowerBound
          while y < body.upperBound - shift {
            if one.texture[y + shift] || two.texture[y] {
              var error = 0
              for bucket in 0..<buckets {
                error += abs(
                  Int(one.values[(y + shift) * buckets + bucket])
                    - Int(two.values[y * buckets + bucket]))
              }
              // Truncation limits the influence of animations inside the selection.
              total += min(error / buckets, 48)
              rows += 1
            }
            y += stride
          }
          if rows >= 6 { coarse.append((shift, Double(total) / Double(rows))) }
        }
        var peaks: [Int] = []
        for candidate in coarse.sorted(by: { $0.error < $1.error }) where candidate.error < 30 {
          if peaks.allSatisfy({ abs($0 - candidate.shift) > 2 }) {
            peaks.append(candidate.shift)
            if peaks.count == 24 { break }
          }
        }

        // Verify the strongest offsets against individual pixels.
        let step = max(1, columns.count / 96)
        func verify(_ shift: Int) -> (shift: Int, agreement: Double, error: Double)? {
          var rows = 0
          var agreeing = 0
          var total = 0.0
          for y in body.lowerBound..<(body.upperBound - shift)
          where one.texture[y + shift] || two.texture[y] {
            var sum = 0
            var count = 0
            var index = 0
            while index < columns.count {
              let x = columns[index]
              sum += abs(Int(first[(y + shift) * w + x]) - Int(second[y * w + x]))
              count += 1
              index += step
            }
            let mean = Double(sum) / Double(count)
            if mean < 6 { agreeing += 1 }
            total += min(mean, 48)
            rows += 1
          }
          guard rows >= 6 else { return nil }
          return (shift, Double(agreeing) / Double(rows), total / Double(rows))
        }
        var seen = Set<Int>()
        var verified: [(shift: Int, agreement: Double, error: Double)] = []
        for peak in peaks {
          for shift in max(1, peak - 2)...min(length - minimumOverlap, peak + 2)
          where seen.insert(shift).inserted {
            if let result = verify(shift), result.agreement >= 0.75, result.error < 9 {
              verified.append(result)
            }
          }
        }
        guard let best = verified.min(by: { $0.error < $1.error }) else { return .unreliable }
        let rivals = verified.filter {
          abs($0.shift - best.shift) > 3 && $0.error - best.error < 0.35
            && best.agreement - $0.agreement < 0.02
        }
        var chosen = best
        if !rivals.isEmpty {
          guard let expected else { return .unreliable }
          let options = ([best] + rivals).sorted {
            abs($0.shift - expected) < abs($1.shift - expected)
          }
          guard abs(options[0].shift - expected) <= max(6, expected / 5) else { return .unreliable }
          chosen = options[0]
        }
        return .moved(
          ScrollMatch(shift: chosen.shift, header: header, footer: footer, error: chosen.error))
      }
    }
  }
  static func overlap(_ previous: CGImage, _ next: CGImage) -> Int? {
    guard previous.width == next.width, previous.height == next.height,
      case .moved(let match) = compare(GrayFrame(previous), GrayFrame(next))
    else { return nil }
    return previous.height - match.shift
  }
  /// True when two snapshots show no visible difference, even for small movements on sparse pages.
  static func same(_ a: GrayFrame, _ b: GrayFrame) -> Bool {
    guard a.bytes.count == b.bytes.count else { return false }
    var changed = 0
    for index in a.bytes.indices where abs(Int(a.bytes[index]) - Int(b.bytes[index])) > tolerance {
      changed += 1
    }
    return changed * 2000 <= a.bytes.count
  }
  static func same(_ a: CGImage, _ b: CGImage) -> Bool { same(GrayFrame(a), GrayFrame(b)) }
}

/// Accumulates scrolling frames into one tall image. A sticky header stays only at the top and a
/// sticky footer only at the bottom.
struct ScrollComposer {
  static let maximumHeight = 30000
  private var segments: [CGImage]
  private var last: CGImage
  private var lastGray: GrayFrame
  private var footer: Int?
  private(set) var frames = 1
  private(set) var height: Int
  private(set) var lastShift: Int?
  let width: Int

  enum Outcome: Equatable {
    case appended(Int)
    /// The user scrolled back, and this many rows were removed from the end.
    case rewound(Int)
    case unchanged
    case unreliable
    case full
  }

  init(first: CGImage) {
    segments = [first]
    last = first
    lastGray = GrayFrame(first)
    width = first.width
    height = first.height
  }
  mutating func add(_ next: CGImage, expected: Int? = nil) -> Outcome {
    guard next.width == width, next.height == last.height else { return .unreliable }
    let gray = GrayFrame(next)
    // Both directions are tested at once, and the closer match decides which way the page moved.
    let previous = lastGray
    var results = [ScrollComparison](repeating: .unreliable, count: 2)
    results.withUnsafeMutableBufferPointer { buffer in
      let output = buffer
      DispatchQueue.concurrentPerform(iterations: 2) { direction in
        output[direction] =
          direction == 0
          ? Stitcher.compare(previous, gray, expected: expected)
          : Stitcher.compare(gray, previous)
      }
    }
    switch (results[0], results[1]) {
    case (.unchanged, _): return .unchanged
    case (.moved(let down), .moved(let up)):
      if abs(down.error - up.error) < 0.35 { return .unreliable }
      return down.error < up.error
        ? append(next, gray: gray, match: down) : rewind(next, gray: gray, match: up)
    case (.moved(let down), _): return append(next, gray: gray, match: down)
    case (_, .moved(let up)): return rewind(next, gray: gray, match: up)
    default: return Stitcher.same(previous, gray) ? .unchanged : .unreliable
    }
  }
  private mutating func rewind(_ next: CGImage, gray: GrayFrame, match: ScrollMatch) -> Outcome {
    // Scrolling above the starting point leaves the capture and its anchor as they were.
    guard height - match.shift >= next.height else { return .unchanged }
    var remaining = match.shift
    while remaining > 0, let tail = segments.last {
      if tail.height <= remaining {
        segments.removeLast()
        remaining -= tail.height
      } else {
        guard
          let kept = tail.cropping(
            to: CGRect(x: 0, y: 0, width: width, height: tail.height - remaining))
        else { return .unreliable }
        segments[segments.count - 1] = kept
        remaining = 0
      }
    }
    last = next
    lastGray = gray
    height -= match.shift
    lastShift = nil
    return .rewound(match.shift)
  }
  private mutating func append(_ next: CGImage, gray: GrayFrame, match: ScrollMatch) -> Outcome {
    let frameHeight = next.height
    // New rows are taken from above a bottom margin, so rounded window corners and edge shading
    // appear only at the end of the finished image.
    let margin = min(48, frameHeight / 10)
    let fixed = footer ?? min(max(match.footer, margin), frameHeight - match.shift - 1)
    let top = frameHeight - fixed - match.shift
    guard top >= 0 else { return .unreliable }
    guard height + match.shift <= Self.maximumHeight,
      Double(width) * Double(height + match.shift) <= 100_000_000
    else { return .full }
    guard
      let strip = next.cropping(to: CGRect(x: 0, y: top, width: width, height: match.shift))?
        .detached()
    else { return .unreliable }
    if footer == nil {
      footer = fixed
      if let head = segments[0].cropping(
        to: CGRect(x: 0, y: 0, width: width, height: frameHeight - fixed))
      {
        segments[0] = head
      }
    }
    segments.append(strip)
    last = next
    lastGray = gray
    height += match.shift
    lastShift = match.shift
    frames += 1
    return .appended(match.shift)
  }
  private var pieces: [CGImage] {
    guard let footer, footer > 0,
      let tail = last.cropping(
        to: CGRect(x: 0, y: last.height - footer, width: width, height: footer))
    else { return segments }
    return segments + [tail]
  }
  /// Renders the accumulated frames, optionally scaled down for a live preview.
  func image(scaledToWidth target: Int? = nil) throws -> CGImage {
    let scale = target.map { min(1, Double($0) / Double(width)) } ?? 1
    let outputWidth = max(1, Int((Double(width) * scale).rounded()))
    let outputHeight = max(1, Int((Double(height) * scale).rounded()))
    let context = try ImageProcessor.context(width: outputWidth, height: outputHeight)
    context.interpolationQuality = scale < 1 ? .medium : .none
    var y = 0
    for piece in pieces {
      // Whole-pixel edges avoid faint seams in scaled previews.
      let upper = (Double(outputHeight) - Double(y) * scale).rounded()
      let lower = (Double(outputHeight) - Double(y + piece.height) * scale).rounded()
      context.draw(
        piece, in: CGRect(x: 0, y: lower, width: Double(outputWidth), height: upper - lower))
      y += piece.height
    }
    guard let output = context.makeImage() else {
      throw SnapError(message: "Cannot assemble the scrolling capture.")
    }
    return output
  }
}
extension CGImage {
  /// Copies a crop so it does not keep the whole source frame in memory.
  func detached() -> CGImage? {
    guard let context = try? ImageProcessor.context(width: width, height: height) else { return nil }
    context.interpolationQuality = .none
    context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()
  }
}
