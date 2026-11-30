import AppKit
import SwiftUI

enum Brand {
  static let name = "SnapKit"
  static let identifier = "dev.local.snapkit"
}
enum CaptureKind: String, CaseIterable, Codable, Identifiable {
  case smart = "Smart Capture"
  case region = "Region Capture"
  case window = "Window Capture"
  case fullscreen = "Fullscreen Capture"
  case scrolling = "Scrolling Capture"
  case repeatArea = "Repeat Last Area"
  case text = "Extract Text"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .smart: "sparkles.rectangle.stack"
    case .region: "rectangle.dashed"
    case .window: "macwindow"
    case .fullscreen: "display"
    case .scrolling: "arrow.up.and.down.square"
    case .repeatArea: "arrow.clockwise.square"
    case .text: "text.viewfinder"
    }
  }
  var shortName: String {
    switch self {
    case .smart: "Smart"
    case .region: "Region"
    case .window: "Window"
    case .fullscreen: "Screen"
    case .scrolling: "Scroll"
    case .repeatArea: "Repeat"
    case .text: "Text"
    }
  }
  /// Modes that can be chosen from the selection toolbar.
  static let selectable: [CaptureKind] = [.smart, .region, .window, .scrolling, .text]
}
struct Workflow: Codable, Identifiable {
  var id = UUID()
  var name = "New Workflow"
  var capture: CaptureKind = .region
  var filenameTemplate = ""
  var beauty = BeautyStyle()
  var save = false
  var folder = ""
  var ocr = false
  var beautify = false
  var app = "None"
  var validation: String? {
    (ocr || capture == .text) && (beautify || app != "None")
      ? "Text output cannot be combined with image styling or app transfer." : nil
  }
}
struct Preferences: Codable {
  var save = false
  var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
    .path
  var recent: [String] = []
  var template = "{app}_{date}_{time}_{seq}"
  var prefix = ""
  var suffix = ""
  var sequence = 0
  var retention = 7
  var history = true
  var preview = true
  var previewSeconds = 5.0
  var format = "png"
  var scrollFrames = 60
  var captureOnRelease = false
  var manualScroll = false
  var shortcuts: [String: UInt32] = [
    "Smart Capture": 18, "Region Capture": 19, "Window Capture": 20, "Fullscreen Capture": 21,
    "Repeat Last Area": 23, "Extract Text": 22, "History": 26, "Editor": 28,
    "Toggle Destination": 25, "Scrolling Capture": 29,
  ]
  var shortcutModifiers: [String: UInt32] = [:]
  var workflows: [Workflow] = [
    Workflow(name: "Quick Capture", capture: .smart),
    Workflow(name: "Extract Text", capture: .text, ocr: true),
    Workflow(name: "Beautiful Screenshot", capture: .window, beautify: true),
    Workflow(name: "Ask ChatGPT", capture: .smart, app: "ChatGPT"),
  ]
}
extension Preferences {
  /// Missing or unreadable keys keep their defaults, so adding a setting never resets the others.
  init(from decoder: Decoder) throws {
    self.init()
    let box = try decoder.container(keyedBy: CodingKeys.self)
    func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
      if let stored = try? box.decodeIfPresent(T.self, forKey: key) { value = stored }
    }
    read(.save, &save)
    read(.folder, &folder)
    read(.recent, &recent)
    read(.template, &template)
    read(.prefix, &prefix)
    read(.suffix, &suffix)
    read(.sequence, &sequence)
    read(.retention, &retention)
    read(.history, &history)
    read(.preview, &preview)
    read(.previewSeconds, &previewSeconds)
    read(.format, &format)
    read(.scrollFrames, &scrollFrames)
    read(.captureOnRelease, &captureOnRelease)
    read(.manualScroll, &manualScroll)
    read(.shortcuts, &shortcuts)
    read(.shortcutModifiers, &shortcutModifiers)
    read(.workflows, &workflows)
  }
}
@MainActor final class SettingsStore: ObservableObject {
  @Published var value: Preferences { didSet { persist() } }
  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    value =
      defaults.data(forKey: "preferences").flatMap {
        try? JSONDecoder().decode(Preferences.self, from: $0)
      } ?? Preferences()
  }
  func persist() {
    if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "preferences") }
  }
  func folder(_ url: URL) {
    value.folder = url.path
    value.recent = Array(([url.path] + value.recent.filter { $0 != url.path }).prefix(5))
  }
}
enum Naming {
  static func name(
    template: String, app: String, title: String, date: Date, sequence: Int, prefix: String,
    suffix: String
  ) -> String {
    let d = DateFormatter()
    d.locale = Locale(identifier: "en_US_POSIX")
    d.dateFormat = "yyyy-MM-dd"
    let t = DateFormatter()
    t.locale = d.locale
    t.dateFormat = "HHmmss"
    let values = [
      "app": app, "title": title, "date": d.string(from: date), "time": t.string(from: date),
      "seq": String(format: "%03d", sequence), "prefix": prefix, "suffix": suffix,
    ]
    var result = template
    for (key, value) in values { result = result.replacingOccurrences(of: "{\(key)}", with: value) }
    result = result.components(
      separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
    ).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    while result.hasPrefix(".") { result.removeFirst() }
    if result.isEmpty { result = "Screenshot" }
    while result.utf8.count > 180 { result.removeLast() }
    return result
  }
  static func unique(_ folder: URL, name: String, ext: String) -> URL {
    var index = 0
    while true {
      let suffix = index == 0 ? "" : "-\(index)"
      let url = folder.appendingPathComponent(name + suffix).appendingPathExtension(ext)
      if !FileManager.default.fileExists(atPath: url.path) { return url }
      index += 1
    }
  }
}
struct LastArea: Codable {
  var rect: CGRect
  var display: UInt32
}
