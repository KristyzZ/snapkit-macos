import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

@MainActor final class ScrollProgress: ObservableObject {
  @Published var frames = 1
  @Published var height = 0
  @Published var status = "Preparing…"
  @Published var warning = false
  @Published var automatic = false
  @Published var thumbnail: NSImage?
  var canAutomate = false
  var stop = false
  var cancel = false
}
struct ScrollProgressView: View {
  @ObservedObject var progress: ScrollProgress
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(systemName: CaptureKind.scrolling.symbol).font(.system(size: 15, weight: .semibold))
        Text("Scrolling Capture").font(.system(size: 13, weight: .semibold))
        Spacer()
        Text("\(progress.height) px").font(.system(size: 11, design: .rounded)).monospacedDigit()
          .foregroundStyle(.secondary)
      }
      ZStack(alignment: .bottom) {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.28))
        if let thumbnail = progress.thumbnail {
          // Anchored at the bottom so the newest content stays visible.
          Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
            .frame(width: 200).frame(height: 230, alignment: .bottom).clipped().padding(.vertical, 8)
        }
      }
      .frame(height: 246).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      Label(progress.status, systemImage: progress.warning ? "exclamationmark.triangle.fill" : "info.circle")
        .font(.system(size: 11)).foregroundStyle(progress.warning ? Color.orange : .secondary)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
      if progress.canAutomate {
        HStack {
          Text("Auto-scroll").font(.system(size: 12))
          Spacer()
          Toggle("Auto-scroll", isOn: $progress.automatic).labelsHidden().toggleStyle(.switch)
            .controlSize(.small)
        }
      }
      HStack {
        Button("Cancel") { progress.cancel = true }.buttonStyle(PillButtonStyle())
          .keyboardShortcut(.cancelAction)
        Spacer()
        Button("Done") { progress.stop = true }.buttonStyle(PillButtonStyle(prominent: true))
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(14).frame(width: 248)
    .floatingSurface(radius: 18)
  }
}
/// Outline around the region being captured. It never receives input and is excluded from capture.
@MainActor private final class RegionOutline: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 5, yRadius: 5)
    path.lineWidth = 2
    NSColor.controlAccentColor.setStroke()
    path.stroke()
  }
}

extension AppController {
  func scrollPanel(_ progress: ScrollProgress, beside rect: CGRect) -> NSPanel {
    let host = FirstMouseHostingView(rootView: ScrollProgressView(progress: progress))
    let size = host.fittingSize
    let panel = CapturePanel(
      contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.level = .floating
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = host
    let region = Coordinates.quartz(rect)
    if let screen = NSScreen.screens.first(where: { $0.frame.intersects(region) }) {
      let visible = screen.visibleFrame
      let y = min(max(region.midY - size.height / 2, visible.minY + 12), visible.maxY - size.height - 12)
      var x = region.maxX + 16
      if x + size.width > visible.maxX - 8 { x = region.minX - size.width - 16 }
      if x < visible.minX + 8 { x = visible.maxX - size.width - 16 }
      panel.setFrameOrigin(CGPoint(x: x, y: y))
    }
    return panel
  }
  private func outlinePanel(around rect: CGRect) -> NSPanel {
    let frame = Coordinates.quartz(rect).insetBy(dx: -4, dy: -4)
    let panel = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.level = .floating
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = RegionOutline(frame: CGRect(origin: .zero, size: frame.size))
    return panel
  }
  /// Posts the distance as several small wheel events; some applications clamp large single steps.
  private func postScroll(points: CGFloat, at location: CGPoint) async throws {
    var remaining = Int(points.rounded())
    while remaining != 0 {
      let step = max(-40, min(40, remaining))
      guard
        let event = CGEvent(
          scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-step),
          wheel2: 0, wheel3: 0)
      else { throw SnapError(message: "Cannot create scroll events. Turn off Auto-scroll.") }
      event.location = location
      event.post(tap: .cghidEventTap)
      remaining -= step
      try await Task.sleep(for: .milliseconds(12))
    }
  }

  func scrolling(
    rect: CGRect, first: CGImage, debugDirectory: URL? = nil, manualOverride: Bool? = nil,
    frameLimit: Int? = nil, windowOverride: SCWindow? = nil
  ) async throws -> CGImage {
    let progress = ScrollProgress()
    progress.canAutomate = AXIsProcessTrusted()
    progress.automatic =
      progress.canAutomate && !(manualOverride ?? !settings.value.autoScroll)
    stopScroll = false
    let panel = scrollPanel(progress, beside: rect)
    let outline = outlinePanel(around: rect)
    let cancellation = CaptureCancellation { [weak progress, weak panel] in
      progress?.cancel = true
      panel?.orderOut(nil)
    }
    cancellation.start()
    let originalPointer = CGEvent(source: nil)?.location
    var movedPointer = false
    defer {
      cancellation.stop()
      panel.orderOut(nil)
      outline.orderOut(nil)
      if movedPointer, let originalPointer { CGWarpMouseCursorPosition(originalPointer) }
    }
    func checkCancelled() throws {
      if progress.cancel { throw CancellationError() }
      try Task.checkCancellation()
    }
    var finished: Bool { progress.stop || stopScroll }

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
    /// Waits until two consecutive snapshots agree, bounded so that animation cannot stall capture.
    func settled() async throws -> CGImage {
      var current = try await snapshot()
      var gray = GrayFrame(current)
      for _ in 0..<8 {
        try await Task.sleep(for: .milliseconds(110))
        try checkCancelled()
        let next = try await snapshot()
        let nextGray = GrayFrame(next)
        let stable = Stitcher.same(gray, nextGray)
        current = next
        gray = nextGray
        if stable { break }
      }
      return current
    }
    // Activation changes window appearance, so the first frame is taken after it settles.
    try await Task.sleep(for: .milliseconds(300))
    let initial = sourceWindow == nil ? first : try await settled()
    try checkCancelled()
    var composer = ScrollComposer(first: initial)
    let scale = CGFloat(initial.height) / max(1, rect.height)
    let limit = max(2, min(150, frameLimit ?? settings.value.scrollFrames))
    progress.height = composer.height
    progress.thumbnail = Images.ns(try composer.image(scaledToWidth: 400))
    outline.orderFrontRegardless()
    panel.orderFrontRegardless()

    func record(_ frame: CGImage) throws {
      progress.frames = composer.frames
      progress.height = composer.height
      progress.thumbnail = Images.ns(try composer.image(scaledToWidth: 400))
      if let directory = debugDirectory {
        try Images.data(frame).write(
          to: directory.appendingPathComponent("ScrollFrame-\(composer.frames).png"),
          options: .atomic)
      }
    }
    func add(_ frame: CGImage, expected: Int?) async throws -> ScrollComposer.Outcome {
      var working = composer
      let result = await Task.detached(priority: .userInitiated) {
        let outcome = working.add(frame, expected: expected)
        return (working, outcome)
      }.value
      composer = result.0
      if case .appended = result.1 { try record(frame) }
      return result.1
    }

    let center = CGPoint(x: rect.midX, y: rect.midY)
    var step = rect.height * 0.45
    var still = 0
    var failures = 0
    var warped = false
    var automaticFrames = 1
    // Manual capture has no frame limit: it ends on Done, or at the maximum image height.
    while !finished {
      try checkCancelled()
      if progress.automatic {
        if automaticFrames >= limit { break }
        if !warped {
          CGWarpMouseCursorPosition(center)
          movedPointer = true
          warped = true
          try await Task.sleep(for: .milliseconds(120))
        }
        // Moving the pointer away pauses scrolling, so the buttons stay reachable.
        if let pointer = CGEvent(source: nil)?.location, !rect.insetBy(dx: -2, dy: -2).contains(pointer)
        {
          progress.status = "Paused. Move the pointer back over the area to continue."
          progress.warning = false
          try await Task.sleep(for: .milliseconds(150))
          continue
        }
        progress.status = "Scrolling automatically…"
        try await postScroll(points: step, at: center)
        try await Task.sleep(for: .milliseconds(still > 0 ? 600 : 220))
        let frame = try await settled()
        if finished { break }
        switch try await add(frame, expected: Int(step * scale)) {
        case .appended(let shift):
          automaticFrames += 1
          still = 0
          failures = 0
          // Keep enough overlap even when an application scrolls further than requested.
          if CGFloat(shift) / scale > rect.height * 0.65 { step *= 0.7 }
          progress.warning = false
        case .unchanged:
          still += 1
          if still >= 3 {
            if composer.frames > 1 {
              progress.status = "Reached the end."
              progress.stop = true
            } else {
              // Nothing ever moved: hand control to the user instead of returning one frame.
              progress.automatic = false
              progress.warning = true
              progress.status = "This area ignores auto-scroll. Scroll it yourself, then press Done."
              failures = 1
            }
          }
        case .unreliable:
          failures += 1
          if failures > 3 {
            progress.automatic = false
            progress.warning = true
            progress.status = "Lost track. Scroll back to where capture left off."
          } else {
            // Return to the last good position and retry with a smaller movement.
            try await postScroll(points: -step, at: center)
            try await Task.sleep(for: .milliseconds(250))
            step = max(40, step * 0.6)
          }
        case .full: progress.stop = true
        }
      } else {
        warped = false
        if failures == 0 {
          progress.warning = false
          progress.status =
            composer.frames == 1
            ? "Scroll down as far as you like, then press Done."
            : "Capturing as you scroll. Press Done to finish."
        }
        try await Task.sleep(for: .milliseconds(80))
        let frame = try await snapshot()
        if finished { break }
        switch try await add(frame, expected: nil) {
        case .appended:
          failures = 0
          still = 0
        case .unchanged: break
        case .unreliable:
          failures += 1
          if failures >= 4 {
            progress.warning = true
            progress.status = "Lost track. Scroll back to where capture left off."
          }
        case .full: progress.stop = true
        }
      }
    }
    try checkCancelled()
    let output = composer
    return try await Task.detached(priority: .userInitiated) { try output.image() }.value
  }
}
