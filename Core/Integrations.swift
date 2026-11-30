import AppKit

protocol AppIntegration {
  var name: String { get }
  var bundleIdentifier: String { get }
}
struct ClipboardAppIntegration: AppIntegration {
  let name: String
  let bundleIdentifier: String
}
@MainActor enum IntegrationManager {
  static let adapters: [ClipboardAppIntegration] = [
    ClipboardAppIntegration(name: "ChatGPT", bundleIdentifier: "com.openai.chat"),
    ClipboardAppIntegration(name: "Discord", bundleIdentifier: "com.hnc.Discord"),
  ]
  static func open(_ name: String) async throws {
    guard let adapter = adapters.first(where: { $0.name == name }),
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: adapter.bundleIdentifier)
    else {
      throw SnapError(message: "\(name) is not installed. The image remains on the clipboard.")
    }
    _ = try await NSWorkspace.shared.openApplication(
      at: url, configuration: NSWorkspace.OpenConfiguration())
  }
}
