import AppKit
import ApplicationServices
import Carbon
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

@MainActor final class AppController: NSObject, NSMenuDelegate, NSWindowDelegate, ObservableObject {
  let settings = SettingsStore()
  let history = HistoryService()
  let capture = CaptureService()
  let overlay = SelectionOverlay()
  let shortcuts = ShortcutManager()
  var status: NSStatusItem!
  var windows: [String: NSWindow] = [:]
  var previewPanel: NSPanel?
  @Published var screenCaptureAvailable = CGPreflightScreenCaptureAccess()
  @Published var permissionError = ""
  @Published var notice = ""
  var lastImage: CGImage?
  var busy = false
  var scrollTask: Task<Void, Never>?
  var stopScroll = false
  var lastArea: LastArea? {
    get {
      UserDefaults.standard.data(forKey: "lastArea").flatMap {
        try? JSONDecoder().decode(LastArea.self, from: $0)
      }
    }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "lastArea") }
  }
  func start() {
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(
      systemSymbolName: "viewfinder", accessibilityDescription: Brand.name)
    status.button?.image?.isTemplate = true
    let menu = NSMenu()
    menu.delegate = self
    status.menu = menu
    registerShortcuts()
    history.clean(days: settings.value.retention)
  }
  func menuWillOpen(_ menu: NSMenu) { buildMenu(menu) }
  func item(
    _ title: String, key: String = "", modifiers: UInt32 = ShortcutManager.defaultModifiers,
    action: @escaping () -> Void
  ) -> NSMenuItem {
    let item = ActionMenuItem(title: title, action: action)
    item.keyEquivalent = key.count == 1 ? key : ""
    if !key.isEmpty {
      item.keyEquivalentModifierMask = []
      if modifiers & UInt32(cmdKey) != 0 { item.keyEquivalentModifierMask.insert(.command) }
      if modifiers & UInt32(shiftKey) != 0 { item.keyEquivalentModifierMask.insert(.shift) }
      if modifiers & UInt32(optionKey) != 0 { item.keyEquivalentModifierMask.insert(.option) }
      if modifiers & UInt32(controlKey) != 0 { item.keyEquivalentModifierMask.insert(.control) }
    }
    return item
  }
  func buildMenu(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.addItem(NSMenuItem(title: "Capture destination", action: nil, keyEquivalent: ""))
    for save in [false, true] {
      let row = item(save ? "Clipboard + Save" : "Clipboard Only") {
        self.settings.value.save = save
      }
      row.state = settings.value.save == save ? .on : .off
      menu.addItem(row)
    }
    let folders = NSMenu()
    let parent = NSMenuItem(
      title: "Save to: \(URL(fileURLWithPath:settings.value.folder).lastPathComponent)",
      action: nil, keyEquivalent: "")
    parent.submenu = folders
    menu.addItem(parent)
    let home = FileManager.default.homeDirectoryForCurrentUser
    for path in Array(
      Set(
        ["Desktop", "Downloads", "Pictures"].map { home.appendingPathComponent($0).path }
          + settings.value.recent)
    ).sorted() {
      let row = item(path.replacingOccurrences(of: home.path, with: "~")) {
        self.settings.folder(URL(fileURLWithPath: path))
        self.settings.value.save = true
      }
      row.state = path == settings.value.folder ? .on : .off
      folders.addItem(row)
    }
    folders.addItem(item("Choose Folder…") { self.chooseFolder() })
    menu.addItem(.separator())
    for kind in CaptureKind.allCases {
      menu.addItem(
        item(
          kind.rawValue, key: ShortcutManager.key(settings.value.shortcuts[kind.rawValue] ?? 999),
          modifiers: settings.value.shortcutModifiers[kind.rawValue]
            ?? ShortcutManager.defaultModifiers
        ) { self.run(kind) })
    }
    if busy { menu.addItem(item("Stop Scrolling Capture") { self.stopScroll = true }) }
    let workflows = NSMenu()
    let workflowParent = NSMenuItem(title: "Workflows", action: nil, keyEquivalent: "")
    workflowParent.submenu = workflows
    for workflow in settings.value.workflows {
      workflows.addItem(item(workflow.name) { self.run(workflow.capture, workflow: workflow) })
    }
    menu.addItem(workflowParent)
    menu.addItem(.separator())
    menu.addItem(
      item(
        "Capture History", key: ShortcutManager.key(settings.value.shortcuts["History"] ?? 999),
        modifiers: settings.value.shortcutModifiers["History"] ?? ShortcutManager.defaultModifiers
      ) { self.showHistory() })
    menu.addItem(
      item(
        "Edit Last Screenshot", key: ShortcutManager.key(settings.value.shortcuts["Editor"] ?? 999),
        modifiers: settings.value.shortcutModifiers["Editor"] ?? ShortcutManager.defaultModifiers
      ) { if let image = self.lastImage ?? self.history.items.first?.image { self.edit(image) } })
    menu.addItem(item("Open Image in Editor…") { self.openImage() })
    menu.addItem(item("Settings…") { self.showSettings() })
    menu.addItem(.separator())
    menu.addItem(item("Quit \(Brand.name)") { NSApp.terminate(nil) })
  }
  func keyLabel(_ code: UInt32?) -> String {
    [
      UInt32(18): "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
      29: "0",
    ][code ?? 999] ?? ""
  }
  func registerShortcuts() {
    var bindings: [(String, UInt32, UInt32, () -> Void)] = []
    for kind in CaptureKind.allCases {
      if let key = settings.value.shortcuts[kind.rawValue] {
        bindings.append(
          (
            kind.rawValue, key,
            settings.value.shortcutModifiers[kind.rawValue] ?? ShortcutManager.defaultModifiers,
            { [weak self] in self?.run(kind) }
          ))
      }
    }
    for name in ["History", "Editor", "Toggle Destination"] {
      if let key = settings.value.shortcuts[name] {
        bindings.append(
          (
            name, key, settings.value.shortcutModifiers[name] ?? ShortcutManager.defaultModifiers,
            { [weak self] in
              guard let self else { return }
              if name == "History" {
                self.showHistory()
              } else if name == "Editor",
                let image = self.lastImage ?? self.history.items.first?.image
              {
                self.edit(image)
              } else if name == "Toggle Destination" {
                self.settings.value.save.toggle()
              }
            }
          ))
      }
    }
    for workflow in settings.value.workflows {
      if let key = settings.value.shortcuts[workflow.id.uuidString] {
        bindings.append(
          (
            workflow.name, key,
            settings.value.shortcutModifiers[workflow.id.uuidString]
              ?? ShortcutManager.defaultModifiers,
            { [weak self] in self?.run(workflow.capture, workflow: workflow) }
          ))
      }
    }
    shortcuts.register(bindings)
  }
  func verifyScreenPermission() async -> Bool {
    if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      screenCaptureAvailable = !content.displays.isEmpty
      permissionError =
        screenCaptureAvailable
        ? "ScreenCaptureKit access verified." : "No shareable displays were returned."
    } catch {
      screenCaptureAvailable = false
      permissionError = error.localizedDescription
    }
    return screenCaptureAvailable
  }
  func run(_ kind: CaptureKind, workflow: Workflow? = nil) {
    guard !busy else { return }
    if let error = workflow?.validation {
      alert(error)
      return
    }
    guard screenCaptureAvailable || CGPreflightScreenCaptureAccess() else {
      showSettings(tab: "Permissions")
      return
    }
    notice = ""
    busy = true
    previewPanel?.orderOut(nil)
    let sourceApp = NSWorkspace.shared.frontmostApplication
    let source = sourceApp?.localizedName ?? "Screenshot"
    let info =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let title =
      info.first(where: {
        $0[kCGWindowOwnerPID as String] as? Int32 == sourceApp?.processIdentifier
          && $0[kCGWindowLayer as String] as? Int == 0
      })?[kCGWindowName as String] as? String ?? ""
    Task {
      defer { busy = false }
      do {
        try await Task.sleep(for: .milliseconds(180))
        let rect: CGRect?
        if kind == .repeatArea {
          guard let last = lastArea,
            NSScreen.screens.contains(where: {
              ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32)
                == last.display && Coordinates.quartz($0.frame).contains(last.rect)
            })
          else {
            throw SnapError(
              message: "The previous capture area is unavailable. Select a new region.")
          }
          rect = last.rect
        } else if kind == .fullscreen {
          let screen =
            NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen
            .main!
          rect = Coordinates.quartz(screen.frame)
        } else {
          rect = await overlay.select(kind: kind)
        }
        guard let rect else { return }
        try await Task.sleep(for: .milliseconds(100))
        var image =
          kind == .window ? try await capture.window(rect) : try await capture.capture(rect)
        if kind == .scrolling { image = try await scrolling(rect: rect, first: image) }
        lastArea = LastArea(
          rect: rect,
          display: NSScreen.screens.first(where: { Coordinates.quartz($0.frame).contains(rect) })
            .flatMap { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 }
            ?? CGMainDisplayID())
        let steps = try WorkflowEngine.plan(workflow, preferences: settings.value, capture: kind)
        for step in steps {
          switch step {
          case .beautify:
            image = try await ImageProcessor.beautify(
              image, style: workflow?.beauty ?? BeautyStyle())
          case .history:
            try await history.add(image, source: source)
            history.clean(days: settings.value.retention)
          case .copyImage: Images.copy(image)
          case .copyText:
            let text = try await OCRService.recognize(image)
            guard !text.isEmpty else { throw SnapError(message: "No text was recognized.") }
            Images.text(text)
          case .save:
            try await save(
              image, source: source, title: title, template: workflow?.filenameTemplate,
              folder: workflow.flatMap { $0.folder.isEmpty ? nil : $0.folder })
          case .transfer: if let app = workflow?.app { await transfer(image, to: app) }
          }
        }
        lastImage = image
        if settings.value.preview { showPreview(image) }
      } catch is CancellationError {} catch { alert(error.localizedDescription) }
    }
  }
  func save(
    _ image: CGImage, source: String = "Screenshot", title: String = "", template: String? = nil,
    folder: String? = nil
  ) async throws {
    settings.value.sequence += 1
    let p = settings.value
    let name = Naming.name(
      template: template.flatMap { $0.isEmpty ? nil : $0 } ?? p.template, app: source, title: title,
      date: Date(), sequence: p.sequence, prefix: p.prefix, suffix: p.suffix)
    let dir = URL(fileURLWithPath: folder ?? p.folder)
    guard FileManager.default.fileExists(atPath: dir.path) else {
      throw SnapError(message: "The save folder is unavailable. Choose another folder.")
    }
    let url = Naming.unique(dir, name: name, ext: p.format)
    try await Task.detached(priority: .utility) {
      try Images.data(image, format: p.format).write(to: url, options: .withoutOverwriting)
    }.value
  }
  func saveAs(_ image: CGImage) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Screenshot.png"
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url {
      Task {
        do {
          try await Task.detached(priority: .utility) {
            try Images.data(image).write(to: url, options: .atomic)
          }.value
        } catch { alert(error.localizedDescription) }
      }
    }
  }
  func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url { settings.folder(url) }
  }
  func window<V: View>(_ key: String, title: String, size: NSSize, view: V) {
    if let window = windows[key] {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = title
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.center()
    windows[key] = window
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func windowWillClose(_ notification: Notification) {
    guard let closed = notification.object as? NSWindow else { return }
    if let key = windows.first(where: { $0.value === closed })?.key {
      windows.removeValue(forKey: key)
    }
  }
  func showSettings(tab: String = "General") {
    window(
      "settings", title: "\(Brand.name) Settings", size: NSSize(width: 760, height: 580),
      view: SettingsView(controller: self, initialTab: tab))
  }
  func showHistory() {
    history.clean(days: settings.value.retention)
    window(
      "history", title: "Capture History", size: NSSize(width: 800, height: 600),
      view: HistoryView(controller: self, history: history))
  }
  func edit(_ image: CGImage) {
    let id = UUID().uuidString
    window(
      id, title: "Screenshot Editor", size: NSSize(width: 1100, height: 760),
      view: EditorView(controller: self, model: EditorModel(image: image)))
  }
  func alert(_ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = Brand.name
    alert.informativeText = message
    alert.runModal()
  }
  func openImage() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = false
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url {
      Task {
        let image = await Task.detached(priority: .userInitiated) { Images.load(url) }.value
        if let image { edit(image) } else { alert("Cannot read this image.") }
      }
    }
  }
  func extract(_ image: CGImage) {
    Task {
      do {
        let text = try await OCRService.recognize(image)
        Images.text(text)
        window(
          "ocr-\(UUID())", title: "Recognized Text", size: NSSize(width: 600, height: 400),
          view: RecognizedTextView(text: text))
      } catch { alert(error.localizedDescription) }
    }
  }
  func transfer(_ image: CGImage, to name: String) async {
    Images.copy(image)
    do {
      try await IntegrationManager.open(name)
      notice = "Copied. Paste into \(name) with ⌘V. Nothing sent."
    } catch { alert(error.localizedDescription) }
  }
}
@MainActor final class ActionMenuItem: NSMenuItem {
  let callback: () -> Void
  init(title: String, action: @escaping () -> Void) {
    callback = action
    super.init(title: title, action: #selector(invoke), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError() }
  @objc func invoke() { callback() }
}
struct RecognizedTextView: View {
  let text: String
  var body: some View {
    ScrollView {
      Text(text.isEmpty ? "No text recognized." : text).font(.system(.body, design: .monospaced))
        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
    }
  }
}
