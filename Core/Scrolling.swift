import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

enum Stitcher {
  // Compare reduced grayscale strips; reject ambiguous or weak matches instead of inventing continuity.
  static func gray(_ image: CGImage, width: Int = 96) -> (bytes: [UInt8], height: Int) {
    let h = max(1, Int(Double(image.height) * Double(width) / Double(image.width)))
    var bytes = [UInt8](repeating: 0, count: width * h)
    bytes.withUnsafeMutableBytes { buffer in
      if let ctx = CGContext(
        data: buffer.baseAddress, width: width, height: h, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      {
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: h))
      }
    }
    return (bytes, h)
  }
  static func overlap(_ previous: CGImage, _ next: CGImage) -> Int? {
    guard previous.width == next.width, previous.height == next.height else { return nil }
    // Preserve enough vertical detail for wide, short selections as well.
    let w = min(
      previous.width,
      max(96, min(384, Int(ceil(Double(previous.width) * 64 / Double(previous.height))))))
    let a = gray(previous, width: w)
    let b = gray(next, width: w)
    let h = a.height
    guard h > 24 else { return nil }
    // Keep several separated coarse matches. Repeated text can put the correct
    // displacement behind another thumbnail-scale minimum; refine before rejecting it.
    var coarse: [(overlap: Int, error: Double)] = []
    for overlap in max(12, h / 6)...max(12, h - 8) {
      var sum = 0.0
      var count = 0
      for y in stride(from: 0, to: overlap, by: 2) {
        for x in stride(from: 8, to: w - 8, by: 2) {
          sum += Double(abs(Int(a.bytes[(h - overlap + y) * w + x]) - Int(b.bytes[y * w + x])))
          count += 1
        }
      }
      coarse.append((overlap, sum / Double(max(1, count))))
    }
    var peaks: [Int] = []
    for candidate in coarse.sorted(by: { $0.error < $1.error }) where candidate.error < 45 {
      if peaks.allSatisfy({ abs($0 - candidate.overlap) > 2 }) {
        peaks.append(candidate.overlap)
        if peaks.count == 12 { break }
      }
    }
    guard !peaks.isEmpty else { return nil }
    let ratio = Double(previous.height) / Double(h)
    let radius = max(2, Int(ceil(ratio)) * 2)
    let fullA = gray(previous, width: previous.width)
    let fullB = gray(next, width: next.width)
    var candidates = Set<Int>()
    for peak in peaks {
      let center = Int(Double(peak) * ratio)
      let lower = max(8, center - radius)
      let upper = min(previous.height - 2, center + radius)
      if lower <= upper { candidates.formUnion(lower...upper) }
    }
    let rowStep = max(1, previous.height / 220)
    let columnStep = max(1, previous.width / 160)
    var scores: [(overlap: Int, error: Double)] = []
    for overlap in candidates.sorted() {
      var sum = 0.0
      var count = 0
      for y in stride(from: 0, to: overlap, by: rowStep) {
        for x in stride(from: previous.width / 12, to: previous.width * 11 / 12, by: columnStep) {
          sum += Double(
            abs(
              Int(fullA.bytes[(previous.height - overlap + y) * previous.width + x])
                - Int(fullB.bytes[y * next.width + x])))
          count += 1
        }
      }
      scores.append((overlap, sum / Double(max(1, count))))
    }
    guard let best = scores.min(by: { $0.error < $1.error }), best.error < 8 else { return nil }
    // Adjacent pixels belong to one alignment peak, not independent evidence of
    // ambiguity. Compare competing displacements only after native-pixel refinement.
    let separation = max(4, Int(ceil(ratio)))
    let competitor =
      scores.filter { abs($0.overlap - best.overlap) > separation }
      .map(\.error).min() ?? .infinity
    guard competitor - best.error > 0.1 else { return nil }
    return best.overlap
  }
  static func same(_ a: CGImage, _ b: CGImage) -> Bool {
    let x = gray(a)
    let y = gray(b)
    guard x.bytes.count == y.bytes.count else { return false }
    return zip(x.bytes, y.bytes).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) }
      / Double(x.bytes.count) < 1.2
  }
  static func append(_ image: CGImage, _ next: CGImage, overlap: Int) throws -> CGImage {
    let extra = next.height - overlap
    guard extra > 0, overlap >= 0, overlap < next.height, image.width == next.width else {
      throw SnapError(message: "Invalid overlap.")
    }
    let ctx = try ImageProcessor.context(width: image.width, height: image.height + extra)
    ctx.draw(image, in: CGRect(x: 0, y: extra, width: image.width, height: image.height))
    guard let strip = next.cropping(to: CGRect(x: 0, y: overlap, width: next.width, height: extra))
    else { throw SnapError(message: "Cannot crop scroll frame.") }
    ctx.draw(strip, in: CGRect(x: 0, y: 0, width: next.width, height: extra))
    return ctx.makeImage()!
  }
}
@MainActor final class ScrollProgress: ObservableObject {
  @Published var frames = 1
  @Published var status = "Capturing…"
  @Published var recovering = false
  var add = false
  var stop = false
  var cancel = false
}
struct ScrollProgressView: View {
  @ObservedObject var progress: ScrollProgress
  let manual: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Scrolling Capture").font(.headline)
      Text("\(progress.frames) frames • \(progress.status)")
      if manual || progress.recovering {
        Text(
          progress.recovering
            ? "The last frame could not be aligned. Dismiss any dialogs, or scroll back slightly, then retry. Stop & Keep saves the frames already captured."
            : "Scroll the selected content by about half a page, wait for it to settle, then add a frame."
        ).font(.caption)
        Button(progress.recovering ? "Retry Frame" : "Add Frame") { progress.add = true }
      }
      HStack {
        Button("Cancel", role: .destructive) { progress.cancel = true }.keyboardShortcut(
          .cancelAction)
        Spacer()
        Button("Stop & Keep") { progress.stop = true }
      }
    }.padding(20).frame(width: 340)
  }
}
extension AppController {
  func scrolling(
    rect: CGRect, first: CGImage, debugDirectory: URL? = nil, allowRecovery: Bool = true,
    manualOverride: Bool? = nil, frameLimit: Int? = nil, windowOverride: SCWindow? = nil
  ) async throws -> CGImage {
    let progress = ScrollProgress()
    func checkCancelled() throws {
      if progress.cancel { throw CancellationError() }
      try Task.checkCancellation()
    }
    let manual = manualOverride ?? (settings.value.manualScroll || !AXIsProcessTrusted())
    stopScroll = false
    let panel = CapturePanel(
      contentRect: CGRect(x: 0, y: 0, width: 380, height: 170),
      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.title = "Scrolling Capture"
    panel.contentView = NSHostingView(
      rootView: ScrollProgressView(progress: progress, manual: manual))
    let scrollPoint = CGPoint(x: rect.minX + min(40, rect.width / 4), y: rect.midY)
    if let screen = NSScreen.screens.first(where: { Coordinates.quartz($0.frame).intersects(rect) })
    {
      let v = screen.visibleFrame
      let size = panel.frame.size
      let origins = [
        CGPoint(x: v.minX + 16, y: v.minY + 16),
        CGPoint(x: v.maxX - size.width - 16, y: v.minY + 16),
        CGPoint(x: v.minX + 16, y: v.maxY - size.height - 16),
        CGPoint(x: v.maxX - size.width - 16, y: v.maxY - size.height - 16),
      ]
      if let point = origins.filter({
        !Coordinates.quartz(CGRect(origin: $0, size: size)).contains(scrollPoint)
      }).min(by: {
        Coordinates.quartz(CGRect(origin: $0, size: size)).intersection(rect).area
          < Coordinates.quartz(CGRect(origin: $1, size: size)).intersection(rect).area
      }) {
        panel.setFrameOrigin(point)
      }
    }
    let cancellation = CaptureCancellation { [weak progress, weak panel] in
      progress?.cancel = true
      panel?.orderOut(nil)
    }
    cancellation.start()
    defer {
      cancellation.stop()
      panel.orderOut(nil)
    }
    let sourceWindow: SCWindow?
    if let windowOverride {
      sourceWindow = windowOverride
    } else {
      sourceWindow = try await capture.scrollingWindow(for: rect)
    }
    try checkCancelled()
    if let sourceWindow { capture.activateScrollingWindow(sourceWindow) }
    func snapshot() async throws -> CGImage {
      if let sourceWindow { return try await capture.capture(rect, in: sourceWindow) }
      return try await capture.capture(rect)
    }
    let initial = sourceWindow == nil ? first : try await snapshot()
    try checkCancelled()
    panel.orderFrontRegardless()
    if let directory = debugDirectory {
      try await Task.detached(priority: .utility) {
        try Images.data(initial).write(
          to: directory.appendingPathComponent("ScrollFrame-1.png"), options: .atomic)
      }.value
    }
    var stitched = initial
    var previous = initial
    for frame in 2...max(2, min(30, frameLimit ?? settings.value.scrollLimit)) {
      if progress.cancel { throw CancellationError() }
      if progress.stop || stopScroll { break }
      if manual {
        progress.status = "Waiting for manual scroll"
        progress.add = false
        while !progress.add && !progress.stop && !progress.cancel && !stopScroll {
          try await Task.sleep(for: .milliseconds(100))
        }
        if progress.cancel { throw CancellationError() }
        if progress.stop || stopScroll { break }
      } else {
        guard
          let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
            wheel1: -Int32(rect.height * 0.55), wheel2: 0, wheel3: 0)
        else { throw SnapError(message: "Cannot create scroll event. Use manual scrolling mode.") }
        event.location = scrollPoint
        event.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(650))
      }
      try checkCancelled()
      var next = try await snapshot()
      // Wait for two reasonably stable frames, bounded to avoid indefinite capture on animation.
      for _ in 0..<3 {
        try await Task.sleep(for: .milliseconds(200))
        try checkCancelled()
        let check = try await snapshot()
        if Stitcher.same(next, check) {
          next = check
          break
        }
        next = check
      }
      try checkCancelled()
      if let directory = debugDirectory {
        let frameImage = next
        try await Task.detached(priority: .utility) {
          try Images.data(frameImage).write(
            to: directory.appendingPathComponent("ScrollFrame-\(frame).png"), options: .atomic)
        }.value
      }
      if Stitcher.same(previous, next) {
        progress.status = "End reached"
        break
      }
      let a = previous
      var overlap: Int?
      while overlap == nil {
        let candidate = next
        if !Stitcher.same(a, candidate) {
          overlap = await Task.detached(priority: .userInitiated) {
            Stitcher.overlap(a, candidate)
          }.value
        }
        try checkCancelled()
        if overlap != nil { break }
        guard allowRecovery else {
          throw SnapError(
            message:
              "Synthetic scrolling frames could not be aligned; inspect the fixture diagnostic frames."
          )
        }
        progress.recovering = true
        progress.status = "Alignment needs attention • captured frames preserved"
        progress.add = false
        while !progress.add && !progress.stop && !progress.cancel && !stopScroll {
          try await Task.sleep(for: .milliseconds(100))
        }
        if progress.cancel { throw CancellationError() }
        if progress.stop || stopScroll { return stitched }
        try await Task.sleep(for: .milliseconds(250))
        try checkCancelled()
        next = try await snapshot()
        if Stitcher.same(previous, next) {
          progress.status = "No new content yet — scroll slightly, then retry"
        }
      }
      progress.recovering = false
      progress.status = "Capturing…"
      let b = next
      try checkCancelled()
      let output = stitched
      stitched = try await Task.detached(priority: .userInitiated) {
        try Stitcher.append(output, b, overlap: overlap!)
      }.value
      previous = next
      progress.frames = frame
      progress.status = "Capturing…"
      if stitched.height > 30000 { break }
    }
    if progress.cancel { throw CancellationError() }
    return stitched
  }
}
