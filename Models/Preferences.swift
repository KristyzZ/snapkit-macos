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
  var scrollLimit = 12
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
