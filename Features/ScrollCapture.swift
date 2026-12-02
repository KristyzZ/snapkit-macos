import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor final class ScrollProgress: ObservableObject {
  @Published var frames = 1
  @Published var height = 0
  @Published var status = "Preparing…"
  @Published var warning = false
  @Published var thumbnail: NSImage?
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
  func outlinePanel(around rect: CGRect) -> NSPanel {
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
  /// Follows the user's own scrolling until Done is pressed or the picture reaches its limit.
  func scrolling(rect: CGRect, including windows: [SCWindow]? = nil) async throws -> CGImage {
    let progress = ScrollProgress()
    stopScroll = false
    let panel = scrollPanel(progress, beside: rect)
    let outline = outlinePanel(around: rect)
    let cancellation = CaptureCancellation { [weak progress, weak panel] in
      progress?.cancel = true
      panel?.orderOut(nil)
    }
    cancellation.start()
    defer {
      cancellation.stop()
      panel.orderOut(nil)
      outline.orderOut(nil)
    }
    func checkCancelled() throws {
      if progress.cancel { throw CancellationError() }
      try Task.checkCancellation()
    }
    var finished: Bool { progress.stop || stopScroll }

    // The panel appears at once; capture starts underneath it.
    progress.height = 0
    outline.orderFrontRegardless()
    panel.orderFrontRegardless()
    capture.activateApplication(at: CGPoint(x: rect.midX, y: rect.midY))
    let source = try await capture.scrollSource(rect, including: windows)
    defer { source.stop() }
    for _ in 0..<150 where source.latest == nil {
      try await Task.sleep(for: .milliseconds(20))
      try checkCancelled()
    }
    // A moment for the activated window to redraw. Playing video never settles, so do not wait
    // for the picture to stop changing.
    try await Task.sleep(for: .milliseconds(120))
    try checkCancelled()
    _ = try source.take()
    guard let initial = source.latest else { throw SnapError(message: "No frames were received.") }
    var composer = ScrollComposer(first: initial)
    progress.height = composer.height
    progress.thumbnail = Images.ns(try composer.image(scaledToWidth: 400))

    var refreshed = ContinuousClock.now
    var drawing: Task<Void, Never>?
    defer { drawing?.cancel() }
    /// The thumbnail is drawn in the background so that it never slows alignment.
    func publish() {
      progress.frames = composer.frames
      progress.height = composer.height
      guard drawing == nil, refreshed.duration(to: .now) > .milliseconds(250) else { return }
      refreshed = .now
      let current = composer
      drawing = Task {
        let image = await Task.detached(priority: .utility) {
          try? current.image(scaledToWidth: 400)
        }.value
        if let image, !Task.isCancelled { progress.thumbnail = Images.ns(image) }
        drawing = nil
      }
    }
    func add(_ frame: CGImage) async throws -> ScrollComposer.Outcome {
      var working = composer
      let result = await Task.detached(priority: .userInitiated) {
        let outcome = working.add(frame)
        return (working, outcome)
      }.value
      composer = result.0
      switch result.1 {
      case .appended, .rewound: publish()
      default: break
      }
      return result.1
    }
    /// Jumps to the newest frame when it still overlaps, and otherwise walks through the backlog.
    func follow(_ batch: [CGImage]) async throws -> Bool {
      guard let newest = batch.last else { return true }
      var outcome = try await add(newest)
      if outcome == .unreliable {
        for frame in batch.dropLast() {
          let step = try await add(frame)
          if step != .unreliable { outcome = step }
          if step == .full { break }
        }
        if outcome != .unreliable, try await add(newest) == .unreliable {
          return false
        }
      }
      if outcome == .full { progress.stop = true }
      return outcome != .unreliable
    }

    var lostSince: ContinuousClock.Instant?
    // There is no frame limit: capture ends on Done, or at the maximum image height.
    while !finished {
      try checkCancelled()
      if lostSince == nil {
        progress.warning = false
        progress.status =
          composer.frames == 1
          ? "Scroll as far as you like. Scroll back to trim, then press Done."
          : "Scroll back to trim, or press Done to finish."
      }
      let batch = try source.take()
      if batch.isEmpty {
        // Catch the preview up once scrolling pauses.
        publish()
        try await Task.sleep(for: .milliseconds(12))
        continue
      }
      if try await follow(batch) {
        lostSince = nil
      } else if let since = lostSince {
        if since.duration(to: .now) > .milliseconds(500) {
          progress.warning = true
          progress.status = "Lost track. Scroll back to where capture left off."
        }
      } else {
        lostSince = .now
      }
    }
    // Include whatever was scrolled just before Done was pressed.
    if !progress.cancel { _ = try await follow(try source.take()) }
    try checkCancelled()
    let output = composer
    return try await Task.detached(priority: .userInitiated) { try output.image() }.value
  }
}
