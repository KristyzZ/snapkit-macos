import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
  case general = "General"
  case capture = "Capture"
  case shortcuts = "Shortcuts"
  case naming = "File Naming"
  case history = "History"
  case workflows = "Workflows"
  case integrations = "Integrations"
  case permissions = "Permissions"
  var id: String { rawValue }
  var symbol: String {
    switch self {
    case .general: "gearshape.fill"
    case .capture: "camera.viewfinder"
    case .shortcuts: "keyboard.fill"
    case .naming: "character.cursor.ibeam"
    case .history: "clock.fill"
    case .workflows: "bolt.fill"
    case .integrations: "paperplane.fill"
    case .permissions: "hand.raised.fill"
    }
  }
  var tint: Color {
    switch self {
    case .general: .gray
    case .capture: .blue
    case .shortcuts: .indigo
    case .naming: .teal
    case .history: .orange
    case .workflows: .purple
    case .integrations: .green
    case .permissions: .pink
    }
  }
}
struct SettingsView: View {
  @ObservedObject var controller: AppController
  @ObservedObject var store: SettingsStore
  @AppStorage("beautyPresets") var beautyPresets = Data()
  @State var pane: SettingsPane
  @State var permissionRefresh = false
  init(controller: AppController, initialTab: String) {
    self.controller = controller
    store = controller.settings
    _pane = State(initialValue: SettingsPane(rawValue: initialTab) ?? .general)
  }
  var body: some View {
    NavigationSplitView {
      List(SettingsPane.allCases, selection: $pane) { item in
        Label {
          Text(item.rawValue)
        } icon: {
          Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white).frame(width: 22, height: 22)
            .background(item.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.vertical, 2).tag(item)
      }
      .navigationSplitViewColumnWidth(190)
      .toolbar(removing: .sidebarToggle)
    } detail: {
      Form { content }.formStyle(.grouped).navigationTitle(pane.rawValue)
        .id(pane.rawValue + String(permissionRefresh))
    }
    .frame(minWidth: 720, minHeight: 520)
  }
  @ViewBuilder var content: some View {
    switch pane {
    case .general: general
    case .capture: captureSettings
    case .shortcuts: shortcutSettings
    case .naming: naming
    case .history: historySettings
    case .workflows: workflows
    case .integrations: integrations
    case .permissions: permissions
    }
  }
  func note(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
  @ViewBuilder var general: some View {
    Section {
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
              permissionRefresh.toggle()
            } catch { controller.alert(error.localizedDescription) }
          }))
    }
    Section("Floating Preview") {
      Toggle("Show a thumbnail after each capture", isOn: $store.value.preview)
      LabeledContent("Dismiss after") {
        HStack {
          Slider(value: $store.value.previewSeconds, in: 2...20, step: 1).frame(width: 180)
          Text("\(Int(store.value.previewSeconds)) s").monospacedDigit().frame(width: 34)
        }
      }.disabled(!store.value.preview)
    }
    Section {
      Button("Reset Preferences to Defaults") {
        store.value = Preferences()
        controller.registerShortcuts()
      }
      note("Offline by design. No account, cloud backend, telemetry, or external AI.")
    }
  }
  @ViewBuilder var captureSettings: some View {
    Section("Selection") {
      Toggle("Capture as soon as the mouse is released", isOn: $store.value.captureOnRelease)
      note("When off, adjust the area with its handles, then press Return.")
      Toggle("Freeze the screen while selecting", isOn: $store.value.freezeScreen)
      Toggle("Show a magnifier next to the pointer", isOn: $store.value.magnifier)
        .disabled(!store.value.freezeScreen)
      note(
        "Freezing holds menus and videos still. The magnifier works on the frozen picture; press C to copy the color under the pointer."
      )
      Picker("Self-timer", selection: $store.value.captureDelay) {
        ForEach(Preferences.delays, id: \.self) { Text($0 == 0 ? "Off" : "\($0) seconds").tag($0) }
      }
    }
    Section("Multiple Displays") {
      Picker("Fullscreen Capture includes", selection: $store.value.fullscreenAllDisplays) {
        Text("All displays").tag(true)
        Text("The display under the pointer").tag(false)
      }
      note("A selection can also be dragged across displays. Press A while selecting for all of them.")
    }
    Section("Destination") {
      Picker("After capturing", selection: $store.value.save) {
        Text("Copy to clipboard").tag(false)
        Text("Copy and save").tag(true)
      }
      LabeledContent("Save folder") {
        HStack {
          Text((store.value.folder as NSString).abbreviatingWithTildeInPath)
            .help(store.value.folder)
            .lineLimit(1).truncationMode(.middle)
          Button("Choose…") { controller.chooseFolder() }
        }
      }
      Picker("Format", selection: $store.value.format) {
        Text("PNG").tag("png")
        Text("JPEG").tag("jpg")
      }.pickerStyle(.segmented)
    }
    Section("Scrolling Capture") {
      Toggle("Start with auto-scroll", isOn: $store.value.autoScroll)
      Stepper(
        "Auto-scroll limit: \(store.value.scrollFrames) frames", value: $store.value.scrollFrames,
        in: 5...150, step: 5)
      note(
        "Scroll as far as you like, then press Done. Auto-scroll can also be switched on during a capture and needs Accessibility access."
      )
    }
  }
  @ViewBuilder var shortcutSettings: some View {
    Section("Capture") {
      ForEach(CaptureKind.allCases) { shortcut($0.rawValue, label: $0.rawValue) }
    }
    Section("Library") {
      ForEach(["History", "Editor", "Toggle Destination"], id: \.self) { shortcut($0, label: $0) }
    }
    Section {
      Button("Reset Shortcuts") {
        store.value.shortcuts = Preferences().shortcuts
        store.value.shortcutModifiers = [:]
        controller.registerShortcuts()
      }
      if !controller.shortcuts.conflicts.isEmpty {
        Text("Unavailable: " + controller.shortcuts.conflicts.joined(separator: ", "))
          .foregroundStyle(.red)
      }
      note(
        "Click a shortcut to record a new one. Include ⌘, ⌥, or ⌃. Escape cancels and Delete disables. macOS screenshot shortcuts are never changed."
      )
    }
  }
  @ViewBuilder var naming: some View {
    Section("Template") {
      TextField("Template", text: $store.value.template)
      TextField("Prefix", text: $store.value.prefix)
      TextField("Suffix", text: $store.value.suffix)
      note("Variables: {app}, {title}, {date}, {time}, {seq}, {prefix}, {suffix}")
    }
    Section("Preview") {
      Text(
        Naming.name(
          template: store.value.template, app: "Safari", title: "Example", date: Date(),
          sequence: store.value.sequence + 1, prefix: store.value.prefix,
          suffix: store.value.suffix) + "." + store.value.format
      ).font(.system(.body, design: .monospaced)).textSelection(.enabled)
      note("Existing files are never overwritten.")
    }
  }
  @ViewBuilder var historySettings: some View {
    Section {
      Toggle("Keep capture history", isOn: $store.value.history)
      Toggle(
        "Search history by text in the picture",
        isOn: Binding(
          get: { store.value.searchableHistory },
          set: { enabled in
            store.value.searchableHistory = enabled
            if enabled {
              controller.history.indexMissing()
            } else {
              controller.history.removeTextIndex()
            }
          }))
      note(
        "Text is recognized on this Mac and stored beside each history capture. It is deleted with the capture, or when this is turned off."
      )
      Stepper(
        "Keep captures for \(store.value.retention) days", value: $store.value.retention, in: 1...90)
    }
    Section {
      Button("Show in Finder") { NSWorkspace.shared.open(controller.history.directory) }
      Button("Clean Expired History Now") { controller.history.clean(days: store.value.retention) }
      note("History stays on this Mac. Saved screenshots are never removed by cleanup.")
    }
  }
  @ViewBuilder var integrations: some View {
    Section("Send to App") {
      note(
        "For ChatGPT and Discord, SnapKit copies the image and opens the app. Choose the conversation and press ⌘V. Nothing is sent or submitted for you."
      )
    }
  }
  @ViewBuilder var workflows: some View {
    Section {
      ForEach($store.value.workflows) { $workflow in
        DisclosureGroup {
          workflowEditor($workflow)
        } label: {
          Label(workflow.name, systemImage: workflow.capture.symbol)
        }
      }
      Button {
        store.value.workflows.append(Workflow())
      } label: {
        Label("Add Workflow", systemImage: "plus")
      }
    } footer: {
      note("Order: capture, style, history, copy, save, then open the destination app.")
    }
  }
  @ViewBuilder func workflowEditor(_ workflow: Binding<Workflow>) -> some View {
    let value = workflow.wrappedValue
    TextField("Name", text: workflow.name)
    Picker("Capture", selection: workflow.capture) {
      ForEach(CaptureKind.stills) { Text($0.rawValue).tag($0) }
    }
    Toggle("Beautify", isOn: workflow.beautify)
    if value.beautify {
      Picker("Background", selection: workflow.beauty.background) {
        ForEach(Backdrop.names, id: \.self) { Text($0) }
      }
      if let saved = try? JSONDecoder().decode([String: BeautyStyle].self, from: beautyPresets),
        !saved.isEmpty
      {
        Menu("Apply Saved Preset") {
          ForEach(saved.keys.sorted(), id: \.self) { name in
            Button(name) { if let style = saved[name] { workflow.wrappedValue.beauty = style } }
          }
        }
      }
    }
    TextField("Filename template (blank uses default)", text: workflow.filenameTemplate)
    Toggle("Extract text instead of image", isOn: workflow.ocr)
    Toggle("Save image", isOn: workflow.save)
    if value.save {
      TextField("Folder (blank uses default)", text: workflow.folder)
      Button("Choose Workflow Folder…") {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { workflow.wrappedValue.folder = url.path }
      }
    }
    Picker("Open afterwards", selection: workflow.app) {
      ForEach(["None", "ChatGPT", "Discord"], id: \.self) { Text($0) }
    }
    shortcut(value.id.uuidString, label: "Shortcut")
    if let error = value.validation { Text(error).foregroundStyle(.red) }
    Button("Delete Workflow", role: .destructive) {
      store.value.shortcuts.removeValue(forKey: value.id.uuidString)
      store.value.workflows.removeAll { $0.id == value.id }
      controller.registerShortcuts()
    }
  }
  @ViewBuilder var permissions: some View {
    let screen = controller.screenCaptureAvailable || CGPreflightScreenCaptureAccess()
    Section {
      status("Screen Recording", granted: screen)
      note("Required to capture the screen. SnapKit captures only when you ask.")
      HStack {
        Button("Check Access") {
          Task {
            _ = await controller.verifyScreenPermission()
            permissionRefresh.toggle()
          }
        }
        Button("Open System Settings") { openPrivacy("Privacy_ScreenCapture") }
      }
      if !controller.permissionError.isEmpty {
        note(controller.permissionError).textSelection(.enabled)
      }
    }
    Section {
      status("Accessibility", granted: AXIsProcessTrusted(), optional: true)
      note("Enables element detection in Smart Capture and automatic scrolling.")
      HStack {
        Button("Refresh") { permissionRefresh.toggle() }
        Button("Open System Settings") { openPrivacy("Privacy_Accessibility") }
      }
    }
  }
  func status(_ title: String, granted: Bool, optional: Bool = false) -> some View {
    LabeledContent {
      Label(
        granted ? "Granted" : optional ? "Optional" : "Not granted",
        systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
      ).foregroundStyle(granted ? Color.green : .orange)
    } label: {
      Text(title).font(.headline)
    }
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
      }.frame(width: 150, height: 26).accessibilityElement(children: .contain)
    }
  }
}
