import AppKit
import SwiftUI

/// A screenshot kept floating above other windows. It is left out of SnapKit's own captures.
@MainActor final class PinPanel: NSPanel {
  var dismiss: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { dismiss() }
  override func performClose(_ sender: Any?) { dismiss() }
  /// Starts at the picture's on-screen size, limited to half of the visible screen.
  static func size(for image: CGImage, scale: CGFloat, within visible: CGSize) -> CGSize {
    let natural = CGSize(
      width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    let fit = min(
      1, min(visible.width * 0.5 / natural.width, visible.height * 0.6 / natural.height))
    // Very small pictures grow enough to remain easy to grab.
    let grow = max(fit, min(1, 80 / max(natural.width, natural.height)))
    return CGSize(
      width: max(1, (natural.width * grow).rounded()),
      height: max(1, (natural.height * grow).rounded()))
  }
}
private final class DraggableHostingView<Content: View>: NSHostingView<Content> {
  override var mouseDownCanMoveWindow: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
struct PinnedImageView: View {
  let image: CGImage
  let copy: () -> Void
  let save: () -> Void
  let edit: () -> Void
  let fade: (Double) -> Void
  let close: () -> Void
  @State var hovering = false
  var body: some View {
    Image(nsImage: Images.ns(image)).resizable().interpolation(.high)
      .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous)
          .strokeBorder(.white.opacity(0.3), lineWidth: 1))
      .overlay(alignment: .topLeading) {
        if hovering {
          OverlayIconButton(symbol: "xmark", help: "Close", action: close).padding(6)
        }
      }
      .onHover { hovering = $0 }
      .contextMenu {
        Button("Copy", action: copy)
        Button("Save…", action: save)
        Button("Edit", action: edit)
        Menu("Opacity") {
          ForEach([100, 80, 60, 40], id: \.self) { value in
            Button("\(value)%") { fade(Double(value) / 100) }
          }
        }
        Divider()
        Button("Close", action: close)
      }
  }
}
extension AppController {
  @discardableResult func pin(_ image: CGImage) -> PinPanel {
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
    let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let size = PinPanel.size(
      for: image, scale: screen?.backingScaleFactor ?? 2, within: visible.size)
    // Later pins step aside so that earlier ones stay reachable.
    let step = CGFloat(pins.count % 6) * 28
    let panel = PinPanel(
      contentRect: CGRect(
        x: visible.midX - size.width / 2 + step, y: visible.midY - size.height / 2 - step,
        width: size.width, height: size.height),
      styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.isReleasedWhenClosed = false
    panel.contentAspectRatio = size
    panel.minSize = CGSize(width: size.width * min(1, 60 / size.width), height: 20)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.dismiss = { [weak self, weak panel] in
      guard let self, let panel else { return }
      panel.orderOut(nil)
      self.pins.removeAll { $0 === panel }
    }
    let view = PinnedImageView(
      image: image, copy: { Images.copy(image) },
      save: { [weak self] in self?.saveAs(image) },
      edit: { [weak self] in self?.edit(image) },
      fade: { [weak panel] in panel?.alphaValue = $0 },
      close: { [weak panel] in panel?.dismiss() })
    let host = DraggableHostingView(rootView: view)
    host.sizingOptions = []
    panel.contentView = host
    panel.orderFrontRegardless()
    pins.append(panel)
    return panel
  }
  func closePins() { pins.forEach { $0.dismiss() } }
}
