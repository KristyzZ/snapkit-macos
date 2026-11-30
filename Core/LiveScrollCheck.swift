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

/// Developer-only: scrolls a synthetic window owned by SnapKit, with a sticky header, and compares
/// the stitched result against the known document. Requires Screen Recording and Accessibility.
@MainActor enum LiveScrollCheck {
  static func run(controller: AppController, reportURL: URL, manual: Bool = false) async {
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
      let rect = Coordinates.quartz(window.convertToScreen(content.frame))
      let first = try await controller.capture.capture(rect, in: target)
      let started = Date()
      // The manual check scrolls part of the way, like a person would, and then presses Done.
      // It scrolls quickly down, then partly back up, so that the end gets trimmed.
      let furthest: CGFloat = 2400
      let distance: CGFloat = 1500
      let person = Task {
        guard manual else { return }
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
      // A tiny frame limit shows that it applies only to automatic scrolling.
      let stitched = try await controller.scrolling(
        rect: rect, first: first, manualOverride: manual, frameLimit: manual ? 3 : 40,
        windowOverride: target)
      report["seconds"] = Date().timeIntervalSince(started)
      try Images.data(stitched).write(
        to: folder.appendingPathComponent("LiveScroll.png"), options: .atomic)
      let scale = Double(first.width) / 520
      let expected = Int(
        (manual ? 520 + Double(distance) : 60 + Double(document.frame.height)) * scale)
      report["mode"] = manual ? "manual" : "automatic"
      report["width"] = stitched.width
      report["height"] = stitched.height
      report["expectedHeight"] = expected
      if manual {
        report["scrolledPointsPerSecond"] = 4000
        report["trimmedPoints"] = Double(furthest - distance)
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
