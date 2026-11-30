import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

struct SettingsView: View {
  @ObservedObject var controller: AppController
  @ObservedObject var store: SettingsStore
  @AppStorage("beautyPresets") var beautyPresets = Data()
  @State var tab: String
  @State var permissionRefresh = false
  init(controller: AppController, initialTab: String) {
    self.controller = controller
    store = controller.settings
    _tab = State(initialValue: initialTab)
  }
  let tabs = [
    "General", "Capture", "Shortcuts", "File Naming", "History", "Integrations", "Workflows",
    "Permissions",
  ]
  var body: some View {
    NavigationSplitView {
      List(tabs, id: \.self, selection: $tab) { name in Text(name).tag(name) }
        .navigationSplitViewColumnWidth(155)
    } detail: {
      Form {
        switch tab {
        case "General":
          Section("General") {
            Toggle(
              "Launch at login",
              isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { enabled in
                  do {
                    if enabled {
                      try SMAppService.mainApp.register()
                    } else {
                      try SMAppService.mainApp.unregister()
                    }
                  } catch { controller.alert(error.localizedDescription) }
                }))
            Toggle("Show floating preview", isOn: $store.value.preview)
            Slider(value: $store.value.previewSeconds, in: 2...20, step: 1) {
              Text("Preview: \(Int(store.value.previewSeconds)) seconds")
            }
            Button("Reset Preferences to Defaults") {
              store.value = Preferences()
              controller.registerShortcuts()
            }
            Text("Offline by design. No account, cloud backend, telemetry, or external AI.")
              .foregroundStyle(.secondary)
          }
        case "Capture":
          Section("Destination") {
            Toggle("Copy and save captures", isOn: $store.value.save)
            LabeledContent("Save folder", value: store.value.folder)
            Button("Choose Folder…") { controller.chooseFolder() }
            Picker("Format", selection: $store.value.format) {
              Text("PNG").tag("png")
              Text("JPEG").tag("jpg")
            }
          }
          Section("Scrolling Capture") {
            Stepper(
              "Maximum frames: \(store.value.scrollLimit)", value: $store.value.scrollLimit,
              in: 2...30)
            Toggle("Manual scrolling", isOn: $store.value.manualScroll)
            Text(
              "Select content without fixed headers. Automatic capture requires Accessibility permission. Press Stop in the progress window to finish, or Cancel to discard. Manual mode captures after you scroll and press Add Frame."
            ).font(.caption)
          }
        case "Shortcuts":
          Section("Global Shortcuts") {
            Text(
              "Click a shortcut to record a new combination. Include ⌘, ⌥, or ⌃. Escape cancels; Delete disables. Unavailable combinations are reported below. Native screenshot shortcuts are never changed."
            ).font(.caption)
            ForEach(
              CaptureKind.allCases.map(\.rawValue) + ["History", "Editor", "Toggle Destination"],
              id: \.self
            ) { name in shortcut(name, label: name) }
            Button("Reset Shortcuts") {
              store.value.shortcuts = Preferences().shortcuts
              store.value.shortcutModifiers = [:]
              controller.registerShortcuts()
            }
            if !controller.shortcuts.conflicts.isEmpty {
              Text("Unavailable: " + controller.shortcuts.conflicts.joined(separator: ", "))
                .foregroundStyle(.red)
            }
          }
        case "File Naming":
          Section("Filename Template") {
            TextField("Template", text: $store.value.template)
            TextField("Prefix", text: $store.value.prefix)
            TextField("Suffix", text: $store.value.suffix)
            Text("Variables: {app}, {title}, {date}, {time}, {seq}, {prefix}, {suffix}").font(
              .caption)
            Text(
              "Preview: "
                + Naming.name(
                  template: store.value.template, app: "Safari", title: "Example", date: Date(),
                  sequence: store.value.sequence + 1, prefix: store.value.prefix,
                  suffix: store.value.suffix) + "." + store.value.format
            ).textSelection(.enabled)
            Text(
              "Window titles are included where macOS exposes them. Existing files are never overwritten."
            ).font(.caption).foregroundStyle(.secondary)
          }
        case "History":
          Section("Local History") {
            Toggle("Keep capture history", isOn: $store.value.history)
            Stepper(
              "Retention: \(store.value.retention) days", value: $store.value.retention, in: 1...90)
            Text(controller.history.directory.path).font(.caption).textSelection(.enabled)
            Button("Clean Expired History Now") {
              controller.history.clean(days: store.value.retention)
            }
            Text(
              "Turning history off stops new history writes. Existing items expire through normal cleanup or can be deleted individually. Permanent saved captures are never cleaned."
            ).font(.caption)
          }
        case "Integrations":
          Section("Direct to App") {
            Text(
              "ChatGPT and Discord use the clipboard-and-open fallback. Select the intended conversation and press ⌘V. SnapKit does not automatically send, submit, or replace text."
            )
            Text(
              "Automatic insertion is not enabled because focus and attachment state cannot be reliably verified across app versions."
            ).font(.caption).foregroundStyle(.secondary)
          }
        case "Workflows":
          Section("Workflows") {
            ForEach($store.value.workflows) { $workflow in
              DisclosureGroup(workflow.name) {
                TextField("Name", text: $workflow.name)
                Picker("Capture", selection: $workflow.capture) {
                  ForEach(CaptureKind.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Beautify", isOn: $workflow.beautify)
                if workflow.beautify {
                  Picker("Style", selection: $workflow.beauty.background) {
                    ForEach(["Aurora", "Midnight", "Paper", "Sunset"], id: \.self) { Text($0) }
                  }
                  if let saved = try? JSONDecoder().decode(
                    [String: BeautyStyle].self, from: beautyPresets), !saved.isEmpty
                  {
                    Menu("Apply Saved Presentation Preset") {
                      ForEach(saved.keys.sorted(), id: \.self) { name in
                        Button(name) { if let style = saved[name] { workflow.beauty = style } }
                      }
                    }
                  }
                }
                TextField(
                  "Filename template (blank uses default)", text: $workflow.filenameTemplate)
                Toggle("Extract text instead of image", isOn: $workflow.ocr)
                Toggle("Save image", isOn: $workflow.save)
                if workflow.save {
                  TextField("Folder (blank uses default)", text: $workflow.folder)
                  Button("Choose Workflow Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { workflow.folder = url.path }
                  }
                }
                Picker("Transfer to", selection: $workflow.app) {
                  ForEach(["None", "ChatGPT", "Discord"], id: \.self) { Text($0) }
                }
                shortcut(workflow.id.uuidString, label: "Shortcut")
                if let error = workflow.validation { Text(error).foregroundStyle(.red) }
                Button("Delete Workflow", role: .destructive) {
                  store.value.shortcuts.removeValue(forKey: workflow.id.uuidString)
                  store.value.workflows.removeAll { $0.id == workflow.id }
                  controller.registerShortcuts()
                }
              }
            }
            Button("Add Workflow") { store.value.workflows.append(Workflow()) }
            Text(
              "Order: Capture → Beautify → History → OCR or Copy Image → Save → Open Destination App. App transfer always follows processing."
            ).font(.caption)
          }
        case "Permissions":
          Section("Screen Recording") {
            LabeledContent(
              "Status",
              value: controller.screenCaptureAvailable || CGPreflightScreenCaptureAccess()
                ? "Granted" : "Not granted")
            Text(
              "Required to capture pixels from other apps. SnapKit captures only on request; it does not record continuously."
            )
            Button("Check / Request Screen Recording Access") {
              Task {
                _ = await controller.verifyScreenPermission()
                permissionRefresh.toggle()
              }
            }
            if !controller.permissionError.isEmpty {
              Text(controller.permissionError).font(.caption).textSelection(.enabled)
            }
            Button("Open Screen Recording Settings") { openPrivacy("Privacy_ScreenCapture") }
          }
          Section("Accessibility (optional)") {
            LabeledContent("Status", value: AXIsProcessTrusted() ? "Granted" : "Not granted")
            Text(
              "Enables UI element detection for Smart Capture and automatic scrolling. Manual region capture works without it."
            )
            Button("Open Accessibility Settings") { openPrivacy("Privacy_Accessibility") }
            Button("Refresh Status") { permissionRefresh.toggle() }
          }
        default: EmptyView()
        }
      }.formStyle(.grouped).id(tab + String(permissionRefresh))
    }.frame(minWidth: 720, minHeight: 520)
  }
  func openPrivacy(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
      NSWorkspace.shared.open(url)
    }
  }
  func shortcut(_ name: String, label: String) -> some View {
    LabeledContent(label) {
      ShortcutRecorder(
        code: store.value.shortcuts[name],
        modifiers: store.value.shortcutModifiers[name] ?? ShortcutManager.defaultModifiers
      ) { code, modifiers in
        if let code {
          store.value.shortcuts[name] = code
          store.value.shortcutModifiers[name] = modifiers
        } else {
          store.value.shortcuts.removeValue(forKey: name)
          store.value.shortcutModifiers.removeValue(forKey: name)
        }
        controller.registerShortcuts()
      }.frame(width: 170, height: 26).accessibilityElement(children: .contain)
    }
  }
}
