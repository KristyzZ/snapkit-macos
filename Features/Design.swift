import AppKit
import SwiftUI

/// Behind-window vibrancy for floating capture chrome.
struct VisualEffect: NSViewRepresentable {
  var material: NSVisualEffectView.Material = .hudWindow
  var blending: NSVisualEffectView.BlendingMode = .behindWindow
  var radius: CGFloat = 0
  var dark = false
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.state = .active
    return view
  }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {
    view.appearance = dark ? NSAppearance(named: .vibrantDark) : nil
    view.material = material
    view.blendingMode = blending
    // A mask image rounds the vibrancy itself; clipping the hosting layer does not.
    view.maskImage = radius > 0 ? Self.mask(radius) : nil
  }
  static func mask(_ radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }
}
extension View {
  /// The translucent rounded surface shared by the capture toolbar, preview and scrolling panel.
  func floatingSurface(radius: CGFloat = 16) -> some View {
    background(.black.opacity(0.38), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
      .background(VisualEffect(radius: radius, dark: true))
      .overlay(
        RoundedRectangle(cornerRadius: radius, style: .continuous)
          .strokeBorder(.white.opacity(0.14), lineWidth: 1)
      )
      .environment(\.colorScheme, .dark)
  }
}
struct Keycap: View {
  let key: String
  let label: String
  var body: some View {
    HStack(spacing: 5) {
      Text(key)
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .padding(.horizontal, 5)
        .frame(minWidth: 18, minHeight: 17)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
    }
    .fixedSize()
  }
}
struct PillButtonStyle: ButtonStyle {
  var prominent = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .lineLimit(1)
      .padding(.horizontal, 14)
      .frame(height: 28)
      .background(
        prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.12)),
        in: Capsule()
      )
      .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
      .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
      .contentShape(Capsule())
  }
}
/// A circular icon button used on top of thumbnails.
struct OverlayIconButton: View {
  let symbol: String
  let help: String
  let action: () -> Void
  @State private var hovering = false
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(hovering ? .black : .white)
        .frame(width: 28, height: 28)
        .background(hovering ? Color.white : Color.black.opacity(0.55), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .help(help)
    .accessibilityLabel(help)
  }
}
