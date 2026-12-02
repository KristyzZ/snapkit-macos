import AppKit
import ScreenCaptureKit

private final class CheckDocument: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.setFill()
    dirtyRect.fill()
    for row in 0..<Int(bounds.height / 44) {
      let y = CGFloat(row) * 44
      NSColor(calibratedHue: CGFloat(row % 11) / 11, saturation: 0.5, brightness: 0.8, alpha: 1)
        .setFill()
      CGRect(x: 20, y: y + 8, width: CGFloat(30 + (row * 53) % 190), height: 22).fill()
      ("Synthetic scroll row \(row + 1)" as NSString).draw(
        at: CGPoint(x: 250, y: y + 10),
        withAttributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .medium),
          .foregroundColor: NSColor.black,
        ])
    }
  }
}

/// Stands in for a playing video inside the page.
private final class PlayingPreview: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.setFill()
    bounds.fill()
    for _ in 0..<40 {
      NSColor(white: .random(in: 0.2...1), alpha: 1).setFill()
      CGRect(
        x: .random(in: 0...(bounds.width - 30)), y: .random(in: 0...(bounds.height - 12)),
        width: 30, height: 12
      ).fill()
    }
  }
}

/// Developer-only: scrolls a synthetic window owned by SnapKit, with a sticky header, and compares
/// the stitched result against the known document. Requires Screen Recording.
@MainActor enum LiveScrollCheck {
  private static func pixels(_ image: CGImage) throws -> (bytes: [UInt8], rowBytes: Int) {
    let context = try ImageProcessor.context(width: image.width, height: image.height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let count = context.bytesPerRow * image.height
    let bytes = Array(
      UnsafeBufferPointer(
        start: context.data!.assumingMemoryBound(to: UInt8.self), count: count))
    return (bytes, context.bytesPerRow)
  }
  static func run(controller: AppController, reportURL: URL) async {
    var report: [String: Any] = [:]
    let folder = reportURL.deletingLastPathComponent()
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 520, height: 520), styleMask: [.titled],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    do {
      let content = NSView(frame: CGRect(x: 0, y: 0, width: 520, height: 520))
      let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 520, height: 460))
      let document = CheckDocument(frame: CGRect(x: 0, y: 0, width: 520, height: 44 * 70))
      let previews = (0..<6).map { index in
        PlayingPreview(
          frame: CGRect(x: 360, y: CGFloat(index) * 480 + 150, width: 150, height: 170))
      }
      previews.forEach(document.addSubview)
      let playing = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
        MainActor.assumeIsolated { previews.forEach { $0.needsDisplay = true } }
      }
      defer { playing.invalidate() }
      scroll.documentView = document
      scroll.hasVerticalScroller = true
      let header = NSTextField(labelWithString: "Sticky header")
      header.font = .systemFont(ofSize: 22, weight: .bold)
      header.frame = CGRect(x: 20, y: 474, width: 400, height: 32)
      content.addSubview(scroll)
      content.addSubview(header)
      window.contentView = content
      window.level = .floating
      window.center()
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      document.scroll(.zero)
      try await Task.sleep(for: .milliseconds(900))
      let shareable = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      guard let target = shareable.windows.first(where: { $0.windowID == window.windowNumber })
      else { throw SnapError(message: "Check window is not shareable.") }
      // An area inset from the window, so that any offset in the capture would show.
      let inset: CGFloat = 10
      let rect = Coordinates.quartz(
        window.convertToScreen(content.frame.insetBy(dx: inset, dy: 0)))
      let started = Date()
      // The check scrolls part of the way, like a person would, and then presses Done.
      // It scrolls quickly down, then partly back up, so that the end gets trimmed.
      let furthest: CGFloat = 2400
      let distance: CGFloat = 1500
      let person = Task {
        // Capture needs a moment to activate the window and start streaming.
        try await Task.sleep(for: .milliseconds(2500))
        for offset in stride(from: CGFloat(100), through: furthest, by: 100) {
          document.scroll(CGPoint(x: 0, y: offset))
          try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(700))
        for offset in stride(from: furthest - 100, through: distance, by: -100) {
          document.scroll(CGPoint(x: 0, y: offset))
          try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(900))
        controller.stopScroll = true
      }
      defer { person.cancel() }
      let appeared = Task { () -> Double? in
        for _ in 0..<200 {
          if NSApp.windows.contains(where: { $0.isVisible && $0 is CapturePanel }) {
            return Date().timeIntervalSince(started)
          }
          try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
      }
      let stitched = try await controller.scrolling(rect: rect, including: [target])
      report["panelSeconds"] = await appeared.value
      report["seconds"] = Date().timeIntervalSince(started)
      try Images.data(stitched).write(
        to: folder.appendingPathComponent("LiveScroll.png"), options: .atomic)
      let scale = Double(stitched.width) / Double(rect.width)
      let expected = Int((520 + Double(distance)) * scale)
      report["width"] = stitched.width
      report["height"] = stitched.height
      report["expectedHeight"] = expected
      report["scrolledPointsPerSecond"] = 4000
      report["trimmedPoints"] = Double(furthest - distance)
      // The first row's bar begins 20 points into the document, 10 points into the selection.
      let data = try pixels(stitched)
      let row = Int((60 + 18) * scale)
      let edge = Int((20 - inset) * CGFloat(scale))
      func isWhite(_ x: Int) -> Bool {
        let i = row * data.rowBytes + x * 4
        return data.bytes[i] > 240 && data.bytes[i + 1] > 240 && data.bytes[i + 2] > 240
      }
      report["edgeAligned"] = isWhite(edge - 3) && !isWhite(edge + 3)
      guard isWhite(edge - 3), !isWhite(edge + 3) else {
        throw SnapError(message: "The captured area is offset from the selection.")
      }
      guard abs(stitched.height - expected) <= 2 else {
        throw SnapError(message: "Stitched height differs from the scrolled height.")
      }
      report["status"] = "passed"
    } catch {
      report["status"] = "failed"
      report["error"] = error.localizedDescription
    }
    window.orderOut(nil)
    if let data = try? JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    {
      try? data.write(to: reportURL, options: .atomic)
    }
    NSApp.terminate(nil)
  }
}
