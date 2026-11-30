import AppKit
import ApplicationServices
import SwiftUI

@main struct SnapKitApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  var body: some Scene {
    Settings { EmptyView() }.commands {
      CommandMenu("Capture") {
        ForEach(CaptureKind.allCases) { kind in
          Button(kind.rawValue) { delegate.controller?.run(kind) }
        }
      }
      CommandMenu("Library") {
        Button("Capture History") { delegate.controller?.showHistory() }
        Button("Edit Last Screenshot") {
          if let controller = delegate.controller, let image = controller.lastImage {
            controller.edit(image)
          }
        }
      }
      CommandGroup(after: .newItem) {
        Button("Open Image…") { delegate.controller?.openImage() }.keyboardShortcut("o")
      }
    }
  }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  var controller: AppController!
  func applicationDidFinishLaunching(_ notification: Notification) {
    let started = ProcessInfo.processInfo.systemUptime
    NSApp.setActivationPolicy(.accessory)
    if let flag = CommandLine.arguments.firstIndex(of: "--render-docs"),
      CommandLine.arguments.count > flag + 1
    {
      let directory = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
      Task { await DocsRenderer.run(directory: directory) }
      return
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--verify-tools"),
      CommandLine.arguments.count > flag + 1
    {
      let directory = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
      Task { await LiveToolsCheck.run(directory: directory) }
      return
    }
    controller = AppController()
    controller.start()
    if let flag = CommandLine.arguments.firstIndex(of: "--verify-live-scroll"),
      CommandLine.arguments.count > flag + 1
    {
      Task {
        await LiveScrollCheck.run(
          controller: controller, reportURL: URL(fileURLWithPath: CommandLine.arguments[flag + 1]),
          manual: CommandLine.arguments.contains("--manual"))
      }
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--verify-fixture-cancellation"),
      CommandLine.arguments.count > flag + 1
    {
      Task {
        await DevelopmentChecks.captureFixture(
          controller: controller, reportURL: URL(fileURLWithPath: CommandLine.arguments[flag + 1]),
          cancelCheck: true)
      }
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--verify-fixture-scrolling"),
      CommandLine.arguments.count > flag + 1
    {
      Task {
        await DevelopmentChecks.captureFixture(
          controller: controller, reportURL: URL(fileURLWithPath: CommandLine.arguments[flag + 1]),
          scroll: true)
      }
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--verify-fixture-capture"),
      CommandLine.arguments.count > flag + 1
    {
      Task {
        await DevelopmentChecks.captureFixture(
          controller: controller, reportURL: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
      }
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--probe-screen-access"),
      CommandLine.arguments.count > flag + 1
    {
      Task {
        let allowed = await controller.verifyScreenPermission()
        let report: [String: Any] = [
          "screenCaptureKitAllowed": allowed, "preflight": CGPreflightScreenCaptureAccess(),
          "accessibility": AXIsProcessTrusted(), "status": controller.permissionError,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: .prettyPrinted) {
          try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
        }
      }
    }
    if CommandLine.arguments.contains("--settings") { controller.showSettings(tab: "Permissions") }
    if let flag = CommandLine.arguments.firstIndex(of: "--smoke-report"),
      CommandLine.arguments.count > flag + 1
    {
      let report: [String: Any] = [
        "readyMilliseconds": (ProcessInfo.processInfo.systemUptime - started) * 1000,
        "activationPolicyAccessory": NSApp.activationPolicy() == .accessory,
        "statusItemCreated": controller.status != nil,
        "hotkeyHandlerStatus": controller.shortcuts.installStatus,
        "shortcutConflicts": controller.shortcuts.conflicts,
        "screenRecording": CGPreflightScreenCaptureAccess(), "accessibility": AXIsProcessTrusted(),
      ]
      if let data = try? JSONSerialization.data(
        withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      {
        try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
      }
    }
  }
  /// A running recording is finished and saved before quitting.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let controller, controller.recording != nil else { return .terminateNow }
    Task {
      await controller.stopRecording()
      while controller.recording != nil { try? await Task.sleep(for: .milliseconds(100)) }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag { controller?.showSettings() }
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
