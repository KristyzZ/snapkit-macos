import AppKit
import ApplicationServices
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

struct SnapError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}
enum Images {
  static func ns(_ image: CGImage) -> NSImage {
    NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
  }
  static func data(_ image: CGImage, format: String = "png") throws -> Data {
    let data = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(
        data, (format == "jpg" ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil)
    else { throw SnapError(message: "Cannot encode image.") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
      throw SnapError(message: "Image encoding failed.")
    }
    return data as Data
  }
  static func load(_ url: URL) -> CGImage? {
    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
      CGImageSourceCreateImageAtIndex($0, 0, nil)
    }
  }
  static func copy(_ image: CGImage) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([ns(image)])
  }
  static func text(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}
enum Coordinates {
  static var top: CGFloat { CGDisplayBounds(CGMainDisplayID()).height }
  static func quartz(_ rect: CGRect) -> CGRect {
    CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
  }
}
@MainActor final class CaptureService {
  func window(_ rect: CGRect, identifier: CGWindowID? = nil) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard
      let window = content.windows.first(where: {
        (identifier == nil || $0.windowID == identifier) && abs($0.frame.minX - rect.minX) < 2
          && abs($0.frame.minY - rect.minY) < 2 && abs($0.frame.width - rect.width) < 2
          && abs($0.frame.height - rect.height) < 2
          && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier
      })
    else { return try await capture(rect) }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.width = Int(rect.width * CGFloat(filter.pointPixelScale))
    config.height = Int(rect.height * CGFloat(filter.pointPixelScale))
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
  }
  func capture(_ rect: CGRect) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard
      let display = content.displays.max(by: {
        $0.frame.intersection(rect).area < $1.frame.intersection(rect).area
      }), display.frame.intersects(rect)
    else { throw SnapError(message: "The selected display is no longer connected.") }
    guard display.frame.contains(rect) else {
      throw SnapError(
        message: "Select an area within one display. Cross-display regions are not supported yet.")
    }
    let excluded = content.applications.filter {
      $0.processID == ProcessInfo.processInfo.processIdentifier
    }
    let filter = SCContentFilter(
      display: display, excludingApplications: excluded, exceptingWindows: [])
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    let scale = CGFloat(filter.pointPixelScale)
    config.width = Int(rect.width * scale)
    config.height = Int(rect.height * scale)
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
  }
}
extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }
enum SmartCrop {
  static func candidates(at point: CGPoint, windowsOnly: Bool = false) -> [CGRect] {
    var results: [CGRect] = []
    if !windowsOnly && AXIsProcessTrusted() {
      var element: AXUIElement?
      if AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success
      {
        var current = element
        for _ in 0..<14 {
          guard let node = current else { break }
          var p: CFTypeRef?
          var s: CFTypeRef?
          AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &p)
          AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &s)
          if let p, let s, CFGetTypeID(p) == AXValueGetTypeID(),
            CFGetTypeID(s) == AXValueGetTypeID()
          {
            var origin = CGPoint.zero
            var size = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &origin)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            let rect = CGRect(origin: origin, size: size)
            if rect.width > 8 && rect.height > 8 && !results.contains(rect) { results.append(rect) }
          }
          var parent: CFTypeRef?
          AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parent)
          current = parent.map { $0 as! AXUIElement }
        }
      }
    }
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    for window in windows {
      guard window[kCGWindowOwnerPID as String] as? Int != Int(getpid()),
        window[kCGWindowLayer as String] as? Int == 0,
        let dict = window[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: dict as CFDictionary), rect.contains(point)
      else { continue }
      if !results.contains(rect) { results.append(rect) }
      break
    }
    return results
  }
}
enum OCRService {
  static func recognize(_ image: CGImage) async throws -> String {
    try await Task.detached(priority: .userInitiated) {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = false
      try VNImageRequestHandler(cgImage: image).perform([request])
      let results = (request.results ?? []).sorted { a, b in
        abs(a.boundingBox.midY - b.boundingBox.midY) > 0.015
          ? a.boundingBox.midY > b.boundingBox.midY : a.boundingBox.minX < b.boundingBox.minX
      }
      return results.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }.value
  }
}
struct HistoryItem: Identifiable {
  let id: URL
  let date: Date
  var source: String {
    (try? String(
      contentsOf: id.deletingPathExtension().appendingPathExtension("source"), encoding: .utf8))
      ?? "Screenshot"
  }
  var image: CGImage? { Images.load(id) }
}
@MainActor final class HistoryService: ObservableObject {
  @Published var items: [HistoryItem] = []
  let directory: URL
  init(directory: URL? = nil) {
    self.directory =
      directory
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(Brand.identifier + "/History", isDirectory: true)
    try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    reload()
  }
  private func owns(_ url: URL) -> Bool {
    guard url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL,
      url.pathExtension == "png",
      UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
    else { return false }
    let source = url.deletingPathExtension().appendingPathExtension("source")
    guard
      let imageValues = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
      let sourceValues = try? source.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey,
      ])
    else { return false }
    return imageValues.isRegularFile == true && imageValues.isSymbolicLink != true
      && sourceValues.isRegularFile == true && sourceValues.isSymbolicLink != true
  }
  func reload() {
    items =
      ((try? FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { owns($0) }
      .map {
        HistoryItem(
          id: $0,
          date: (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
      }.sorted { $0.date > $1.date }
  }
  func add(_ image: CGImage, source: String = "Screenshot") async throws {
    let url = directory.appendingPathComponent(UUID().uuidString + ".png")
    do {
      try await Task.detached(priority: .utility) {
        try Images.data(image).write(to: url, options: .atomic)
      }.value
      try source.write(
        to: url.deletingPathExtension().appendingPathExtension("source"), atomically: true,
        encoding: .utf8)
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
    reload()
  }
  func delete(_ item: HistoryItem) {
    guard owns(item.id) else { return }
    try? FileManager.default.removeItem(at: item.id)
    try? FileManager.default.removeItem(
      at: item.id.deletingPathExtension().appendingPathExtension("source"))
    reload()
  }
  func clean(days: Int, now: Date = Date()) {
    for item in items where item.date < now.addingTimeInterval(-Double(max(1, days)) * 86400) {
      delete(item)
    }
  }
}
