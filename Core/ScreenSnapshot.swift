import AppKit

/// One display frozen at the moment capture started. It lives in memory only.
struct ScreenSnapshot {
  let image: CGImage
  /// The display in Quartz global points (top-left origin).
  let frame: CGRect
  var scale: CGFloat { CGFloat(image.width) / max(1, frame.width) }
  func crop(_ rect: CGRect) -> CGImage? {
    guard frame.contains(rect) else { return nil }
    return image.cropping(
      to: CGRect(
        x: (rect.minX - frame.minX) * scale, y: (rect.minY - frame.minY) * scale,
        width: rect.width * scale, height: rect.height * scale
      ).integral)
  }
  /// The sRGB hex value of one pixel, given in image pixel coordinates.
  func hex(x: Int, y: Int) -> String? {
    guard x >= 0, y >= 0, x < image.width, y < image.height,
      let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    var bytes = [UInt8](repeating: 0, count: 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return true
    }
    return drawn ? String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2]) : nil
  }
}
/// Everything the selection overlay shows when the screen is frozen.
struct FrozenDesktop {
  var screens: [ScreenSnapshot] = []
  /// The window list at the moment of freezing, so that menus can still be detected.
  var windows: [[String: Any]] = []
  func screen(containing rect: CGRect) -> ScreenSnapshot? {
    screens.first { $0.frame.contains(rect) }
  }
}
