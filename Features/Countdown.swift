import AppKit
import SwiftUI

@MainActor final class CountdownModel: ObservableObject {
  @Published var remaining: Int
  var cancelled = false
  init(_ remaining: Int) { self.remaining = remaining }
}
struct CountdownView: View {
  @ObservedObject var model: CountdownModel
  var body: some View {
    VStack(spacing: 6) {
      Text("\(model.remaining)").font(.system(size: 64, weight: .bold, design: .rounded))
        .monospacedDigit().contentTransition(.numericText(countsDown: true))
      Text("esc to cancel").font(.system(size: 11)).foregroundStyle(.secondary)
    }
    .frame(width: 132, height: 132)
    .floatingSurface(radius: 28)
  }
}
struct ToastView: View {
  let text: String
  let swatch: NSColor?
  var body: some View {
    HStack(spacing: 10) {
      if let swatch {
        Circle().fill(Color(nsColor: swatch)).frame(width: 18, height: 18)
          .overlay(Circle().strokeBorder(.white.opacity(0.35)))
      }
      Text(text).font(.system(size: 13, weight: .semibold))
    }
    .padding(.horizontal, 16).frame(height: 40).fixedSize()
    .floatingSurface(radius: 20)
  }
}
extension NSColor {
  convenience init?(hex: String) {
    let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    self.init(
      srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
      blue: CGFloat(value & 255) / 255, alpha: 1)
  }
  var hexString: String? {
    usingColorSpace(.sRGB).map {
      String(
        format: "#%02X%02X%02X", Int(($0.redComponent * 255).rounded()),
        Int(($0.greenComponent * 255).rounded()), Int(($0.blueComponent * 255).rounded()))
    }
  }
}

extension AppController {
  /// A borderless panel for SwiftUI content that never takes focus from the app being captured.
  func hudPanel<V: View>(_ view: V) -> NSPanel {
    let host = FirstMouseHostingView(rootView: view)
    let panel = CapturePanel(
      contentRect: CGRect(origin: .zero, size: host.fittingSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = host
    return panel
  }
  /// Counts down over the chosen area. Throws if Escape is pressed.
  func countdown(_ seconds: Int, over rect: CGRect) async throws {
    guard seconds > 0 else { return }
    let model = CountdownModel(seconds)
    let cancellation = CaptureCancellation { model.cancelled = true }
    cancellation.start()
    let panel = hudPanel(CountdownView(model: model))
    panel.ignoresMouseEvents = true
    var area = Coordinates.quartz(rect)
    // Across several displays, the middle may fall between them; use the one under the pointer.
    if NSScreen.screens.filter({ $0.frame.intersects(area) }).count > 1,
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
    {
      area = screen.frame
    }
    panel.setFrameOrigin(
      CGPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2))
    panel.orderFrontRegardless()
    defer {
      panel.orderOut(nil)
      cancellation.stop()
    }
    for second in stride(from: seconds, through: 1, by: -1) {
      withAnimation { model.remaining = second }
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(100))
        if model.cancelled { throw CancellationError() }
      }
    }
  }
  /// A short confirmation near the bottom of the screen.
  func toast(_ text: String, swatch: NSColor? = nil) {
    toastPanel?.orderOut(nil)
    let panel = hudPanel(ToastView(text: text, swatch: swatch))
    panel.ignoresMouseEvents = true
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
        ?? NSScreen.main
    else { return }
    panel.setFrameOrigin(
      CGPoint(x: screen.visibleFrame.midX - panel.frame.width / 2, y: screen.visibleFrame.minY + 80)
    )
    panel.orderFrontRegardless()
    toastPanel = panel
    Task {
      try? await Task.sleep(for: .milliseconds(1800))
      panel.orderOut(nil)
    }
  }
  func copiedColor(_ hex: String) { toast("Copied \(hex)", swatch: NSColor(hex: hex)) }
  /// The system magnifier picks any pixel on any display without further permissions.
  func pickColor() {
    let sampler = NSColorSampler()
    colorSampler = sampler
    sampler.show { [weak self] color in
      guard let hex = color?.hexString else { return }
      Task { @MainActor in
        Images.text(hex)
        self?.copiedColor(hex)
      }
    }
  }
}
