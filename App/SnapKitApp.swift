import SwiftUI
import AppKit
import ApplicationServices

@main struct SnapKitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Settings { EmptyView() }.commands {
            CommandGroup(after:.newItem) {Button("Open Image…") {delegate.controller?.openImage()}.keyboardShortcut("o")}
        }
    }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: AppController!
    func applicationDidFinishLaunching(_ notification: Notification) {
        let started = ProcessInfo.processInfo.systemUptime
        NSApp.setActivationPolicy(.accessory); controller = AppController(); controller.start()
        if let flag = CommandLine.arguments.firstIndex(of:"--probe-screen-access"),CommandLine.arguments.count>flag+1 {
            Task {let allowed = await controller.verifyScreenPermission();let report:[String:Any] = ["screenCaptureKitAllowed":allowed,"preflight":CGPreflightScreenCaptureAccess(),"accessibility":AXIsProcessTrusted(),"status":controller.permissionError];if let data = try? JSONSerialization.data(withJSONObject:report,options:.prettyPrinted) {try? data.write(to:URL(fileURLWithPath:CommandLine.arguments[flag+1]))}}
        }
        if CommandLine.arguments.contains("--settings") {controller.showSettings(tab:"Permissions")}
        if let flag = CommandLine.arguments.firstIndex(of:"--smoke-report"),CommandLine.arguments.count>flag+1 {
            let report:[String:Any] = ["readyMilliseconds":(ProcessInfo.processInfo.systemUptime-started)*1000,"activationPolicyAccessory":NSApp.activationPolicy() == .accessory,"statusItemCreated":controller.status != nil,"hotkeyHandlerStatus":controller.shortcuts.installStatus,"shortcutConflicts":controller.shortcuts.conflicts,"screenRecording":CGPreflightScreenCaptureAccess(),"accessibility":AXIsProcessTrusted()]
            if let data = try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:URL(fileURLWithPath:CommandLine.arguments[flag+1]))}
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {if !flag {controller.showSettings()};return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
