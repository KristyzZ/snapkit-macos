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
  /// Captures every display at once, leaving out SnapKit's own windows.
  func freeze() async -> FrozenDesktop {
    var desktop = FrozenDesktop(windows: SmartCrop.windowList())
    guard
      let content = try? await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
    else { return desktop }
    for display in content.displays {
      // A partly frozen desktop would produce partly missing pictures, so freeze all or nothing.
      guard let image = try? await capture(display.frame) else {
        desktop.screens = []
        break
      }
      desktop.screens.append(ScreenSnapshot(image: image, frame: display.frame))
    }
    return desktop
  }
  /// The filter and settings for recording a region of one display at up to 30 frames a second.
  func recording(_ rect: CGRect) async throws -> (SCContentFilter, SCStreamConfiguration) {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard let display = content.displays.first(where: { $0.frame.contains(rect) }) else {
      throw SnapError(message: "Select a recording area within one display.")
    }
    let own = content.applications.filter {
      $0.processID == ProcessInfo.processInfo.processIdentifier
    }
    let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
    return (
      filter,
      Self.recordingConfiguration(
        source: rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY),
        scale: CGFloat(filter.pointPixelScale))
    )
  }
  static func recordingConfiguration(source: CGRect, scale: CGFloat) -> SCStreamConfiguration {
    let config = SCStreamConfiguration()
    config.sourceRect = source
    // Video encoders require even dimensions.
    config.width = max(2, Int(source.width * scale) / 2 * 2)
    config.height = max(2, Int(source.height * scale) / 2 * 2)
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.queueDepth = 6
    config.showsCursor = true
    config.showMouseClicks = true
    config.capturesAudio = false
    return config
  }
  /// A running stream of exactly the selected area, using the same geometry as a region capture.
  /// `windows` lets developer checks show only SnapKit's own sample windows.
  func scrollSource(_ rect: CGRect, including windows: [SCWindow]? = nil) async throws
    -> ScrollFrameSource
  {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard let display = content.displays.first(where: { $0.frame.contains(rect) }) else {
      throw SnapError(message: "Select a scrolling area within one display.")
    }
    let filter: SCContentFilter
    if let windows {
      filter = SCContentFilter(display: display, including: windows)
    } else {
      let own = content.applications.filter {
        $0.processID == ProcessInfo.processInfo.processIdentifier
      }
      filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
    }
    let scale = CGFloat(filter.pointPixelScale)
    let config = SCStreamConfiguration()
    config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    config.width = Int(rect.width * scale)
    config.height = Int(rect.height * scale)
    let source = ScrollFrameSource()
    try await source.start(filter: filter, configuration: config)
    return source
  }
  /// Brings the application under the selected area forward, so that it is ready to scroll.
  func activateApplication(at point: CGPoint) {
    for info in SmartCrop.windowList() {
      guard info[kCGWindowLayer as String] as? Int == 0,
        let pid = info[kCGWindowOwnerPID as String] as? Int, pid != Int(getpid()),
        let bounds = info[kCGWindowBounds as String] as? [String: Any],
        let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.contains(point)
      else { continue }
      NSRunningApplication(processIdentifier: pid_t(pid))?.activate()
      return
    }
  }

  /// Captures an area of the desktop, which may lie across several displays.
  func capture(_ rect: CGRect) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let displays = content.displays.filter {
      let overlap = $0.frame.intersection(rect)
      return !overlap.isNull && !overlap.isEmpty
    }
    guard !displays.isEmpty else {
      throw SnapError(message: "The selected display is no longer connected.")
    }
    let excluded = content.applications.filter {
      $0.processID == ProcessInfo.processInfo.processIdentifier
    }
    var parts: [ScreenSnapshot] = []
    for display in displays {
      let area = display.frame.intersection(rect)
      let filter = SCContentFilter(
        display: display, excludingApplications: excluded, exceptingWindows: [])
      let config = SCStreamConfiguration()
      config.showsCursor = false
      config.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
      let scale = CGFloat(filter.pointPixelScale)
      config.width = Int(area.width * scale)
      config.height = Int(area.height * scale)
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      if area == rect { return image }
      parts.append(ScreenSnapshot(image: image, frame: area))
    }
    guard let joined = DesktopImage.compose(rect, from: parts) else {
      throw SnapError(message: "Cannot join the selected displays into one picture.")
    }
    return joined
  }
}
extension CGRect { var area: CGFloat { isNull ? 0 : width * height } }
enum SmartCrop {
  /// What lies under a point, in Quartz points: the interface elements the app describes, from
  /// the innermost outwards, and the window they sit in.
  struct Lookup {
    var elements: [CGRect] = []
    var window: CGRect?
  }
  static func windowList() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
  }
  private static let lock = NSLock()
  nonisolated(unsafe) private static var prepared = Set<pid_t>()
  /// Apps built on Chromium or Electron describe their contents only after being asked to. This
  /// is the same request assistive tools make; it lasts until that app is quit.
  private static func prepare(_ app: AXUIElement, pid: pid_t) {
    lock.lock()
    let isNew = prepared.insert(pid).inserted
    lock.unlock()
    if isNew {
      AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
  }
  /// Passing the window list from the moment of freezing also finds menus that have since closed.
  /// This may wait on the other app, so call it away from the main thread.
  static func lookup(
    at point: CGPoint, windowsOnly: Bool = false, in frozen: [[String: Any]]? = nil,
    includingOwnWindows: Bool = false
  ) -> Lookup {
    let windows = frozen ?? windowList()
    // Normal windows, plus open pop-up menus when the screen is frozen.
    let levels: Set<Int> =
      frozen == nil ? [0] : [0, Int(CGWindowLevelForKey(.popUpMenuWindow))]
    var target: (pid: pid_t, frame: CGRect)?
    for window in windows {
      guard let pid = window[kCGWindowOwnerPID as String] as? Int,
        includingOwnWindows || pid != Int(getpid()),
        levels.contains(window[kCGWindowLayer as String] as? Int ?? -1),
        let dict = window[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: dict as CFDictionary), rect.contains(point)
      else { continue }
      target = (pid_t(pid), rect)
      break
    }
    guard let target else { return Lookup() }
    var result = Lookup(elements: [], window: target.frame)
    guard !windowsOnly && AXIsProcessTrusted() else { return result }
    let app = AXUIElementCreateApplication(target.pid)
    AXUIElementSetMessagingTimeout(app, 0.3)
    prepare(app, pid: target.pid)
    var element: AXUIElement?
    guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &element) == .success
    else { return result }
    var current = element
    for _ in 0..<14 {
      guard let node = current else { break }
      var p: CFTypeRef?
      var s: CFTypeRef?
      AXUIElementCopyAttributeValue(node, kAXPositionAttribute as CFString, &p)
      AXUIElementCopyAttributeValue(node, kAXSizeAttribute as CFString, &s)
      if let p, let s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() {
        var origin = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        let rect = CGRect(origin: origin, size: size).intersection(target.frame)
        if rect.width > 24 && rect.height > 16 && !result.elements.contains(rect) {
          result.elements.append(rect)
        }
      }
      var parent: CFTypeRef?
      AXUIElementCopyAttributeValue(node, kAXParentAttribute as CFString, &parent)
      current = parent.map { $0 as! AXUIElement }
    }
    return result
  }
  /// Orders the choices from the smallest part to the whole window. Interface elements are used
  /// when one of them is a small part of the window. Otherwise the app has not described anything
  /// finer than a large area, and blocks found in the picture itself take over.
  static func merge(_ lookup: Lookup, visual: [CGRect]) -> [CGRect] {
    guard let window = lookup.window else { return [] }
    let elements = lookup.elements.filter { $0 != window }
    var choices: [CGRect]
    if let first = elements.first, first.area <= window.area * 0.35 {
      choices = elements
    } else {
      let ceiling = elements.first?.area ?? window.area * 0.9
      choices = (visual.filter { $0.area < ceiling * 0.98 } + elements).sorted {
        $0.area < $1.area
      }
    }
    var unique: [CGRect] = []
    for choice in choices where !unique.contains(where: { VisualRegions.overlap($0, choice) > 0.92 }) {
      unique.append(choice)
    }
    unique.append(window)
    return unique
  }
  /// Candidates under a Quartz point, innermost first.
  static func candidates(
    at point: CGPoint, windowsOnly: Bool = false, in frozen: [[String: Any]]? = nil
  ) -> [CGRect] {
    merge(lookup(at: point, windowsOnly: windowsOnly, in: frozen), visual: [])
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
  /// Text recognized inside each capture, kept beside it for searching.
  @Published private(set) var texts: [URL: String] = [:]
  @Published private(set) var indexing = false
  private(set) var indexTask: Task<Void, Never>?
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
    texts = Dictionary(
      uniqueKeysWithValues: items.compactMap { item in
        storedText(item.id).map { (item.id, $0) }
      })
  }
  private func textURL(_ image: URL) -> URL {
    image.deletingPathExtension().appendingPathExtension("ocr")
  }
  private func storedText(_ image: URL) -> String? {
    let url = textURL(image)
    guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
      values.isRegularFile == true, values.isSymbolicLink != true
    else { return nil }
    return try? String(contentsOf: url, encoding: .utf8)
  }
  func matches(_ item: HistoryItem, _ search: String) -> Bool {
    search.isEmpty || item.source.localizedCaseInsensitiveContains(search)
      || texts[item.id]?.localizedCaseInsensitiveContains(search) == true
  }
  /// Recognizes text in captures that have none yet, one at a time and entirely on this Mac.
  func indexMissing() {
    guard indexTask == nil else { return }
    indexing = true
    indexTask = Task {
      while !Task.isCancelled, let item = items.first(where: { texts[$0.id] == nil }) {
        let url = item.id
        let text = await Task.detached(priority: .utility) { () -> String in
          guard let image = Images.load(url) else { return "" }
          return (try? await OCRService.recognize(image)) ?? ""
        }.value
        // The capture may have been removed while it was being read.
        guard !Task.isCancelled else { break }
        guard owns(url) else {
          if items.contains(where: { $0.id == url }) { reload() }
          continue
        }
        try? text.write(to: textURL(url), atomically: true, encoding: .utf8)
        texts[url] = text
      }
      indexing = false
      indexTask = nil
    }
  }
  func removeTextIndex() {
    indexTask?.cancel()
    for item in items where owns(item.id) {
      try? FileManager.default.removeItem(at: textURL(item.id))
    }
    texts = [:]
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
    try? FileManager.default.removeItem(at: textURL(item.id))
    reload()
  }
  func clean(days: Int, now: Date = Date()) {
    for item in items where item.date < now.addingTimeInterval(-Double(max(1, days)) * 86400) {
      delete(item)
    }
  }
}
