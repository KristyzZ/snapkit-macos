import AppKit
import ScreenCaptureKit

/// Explicit developer check restricted to our synthetic Preview fixture. Never captures arbitrary windows.
@MainActor enum DevelopmentChecks {
  static func captureFixture(
    controller: AppController, reportURL: URL, scroll: Bool = false, cancelCheck: Bool = false
  ) async {
    var report: [String: Any] = [:]
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
      report["screenRecording"] = CGPreflightScreenCaptureAccess()
      report["accessibility"] = AXIsProcessTrusted()
      report["previewWindowCount"] =
        content.windows.filter { $0.owningApplication?.bundleIdentifier == "com.apple.Preview" }
        .count
      guard
        let window = content.windows.first(where: {
          ($0.title == "ScrollFixture.png" || $0.title == "ScrollFixture")
            && $0.owningApplication?.bundleIdentifier == "com.apple.Preview"
        })
      else {
        throw SnapError(
          message: "Open the generated ScrollFixture.png in Preview before running this check.")
      }
      if scroll || cancelCheck {
        guard cancelCheck || AXIsProcessTrusted() else {
          throw SnapError(message: "Accessibility permission required for the live scroll check.")
        }
        let rect = CGRect(
          x: window.frame.minX + 24, y: window.frame.minY + 70, width: window.frame.width - 48,
          height: window.frame.height - 94)
        NSRunningApplication(processIdentifier: window.owningApplication!.processID)?.activate(
          options: [])
        try await Task.sleep(for: .milliseconds(250))
        let first = try await controller.capture.capture(rect, in: window)
        if cancelCheck {
          do {
            _ = try await controller.scrolling(
              rect: rect, first: first, manualOverride: true, frameLimit: 3, windowOverride: window)
            throw SnapError(message: "Capture finished without the expected Escape cancellation.")
          } catch is CancellationError {
            report["status"] = "passed"
            report["cancelled"] = true
            if let data = try? JSONSerialization.data(
              withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            {
              try? data.write(to: reportURL, options: .atomic)
            }
            return
          }
        }
        let stitched = try await controller.scrolling(
          rect: rect, first: first, debugDirectory: reportURL.deletingLastPathComponent(),
          allowRecovery: false, manualOverride: false, frameLimit: 3, windowOverride: window)
        report["firstFrameHeight"] = first.height
        report["stitchedHeight"] = stitched.height
        report["width"] = stitched.width
        guard stitched.height > first.height else {
          throw SnapError(
            message: "No scrolling movement was observed. Ensure Preview is at Actual Size.")
        }
        let output = reportURL.deletingLastPathComponent().appendingPathComponent(
          "LiveScrollingCapture.png")
        try await Task.detached(priority: .utility) {
          try Images.data(stitched).write(to: output, options: .atomic)
        }.value
        report["status"] = "passed"
        if let data = try? JSONSerialization.data(
          withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        {
          try? data.write(to: reportURL, options: .atomic)
        }
        return
      }
      let clock = ContinuousClock()
      let started = clock.now
      let image = try await controller.capture.window(window.frame, identifier: window.windowID)
      let duration = started.duration(to: clock.now).components
      report["windowCaptureSeconds"] =
        Double(duration.attoseconds) / 1e18 + Double(duration.seconds)
      report["width"] = image.width
      report["height"] = image.height
      report["screenRecording"] = CGPreflightScreenCaptureAccess()
      report["accessibility"] = AXIsProcessTrusted()
      let folder = reportURL.deletingLastPathComponent()
      let output = folder.appendingPathComponent("LiveWindowCapture.png")
      try await Task.detached(priority: .utility) {
        try Images.data(image).write(to: output, options: .atomic)
      }.value
      guard let decoded = Images.load(output), decoded.width == image.width,
        decoded.height == image.height
      else { throw SnapError(message: "Saved image failed validation.") }
      Images.copy(image)
      report["imageClipboardAvailable"] = NSPasteboard.general.canReadObject(
        forClasses: [NSImage.self], options: nil)
      try await controller.history.add(image, source: "Preview (synthetic test)")
      report["historyItemAvailable"] = controller.history.items.first?.image != nil
      controller.lastImage = image
      if let screen = content.displays.first(where: { $0.frame.contains(window.frame) }) {
        controller.lastArea = LastArea(rect: window.frame, display: screen.displayID)
      }
      report["status"] = "passed"
    } catch {
      report["status"] = "failed"
      report["error"] = error.localizedDescription
    }
    if let data = try? JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    {
      try? data.write(to: reportURL, options: .atomic)
    }
  }
}
