import AppKit
import ApplicationServices
import Carbon
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

@MainActor final class AppController: NSObject, NSMenuDelegate, NSWindowDelegate, ObservableObject {
  let settings: SettingsStore
  let history: HistoryService
  let capture = CaptureService()
  let overlay = SelectionOverlay()
  let shortcuts = ShortcutManager()
  var status: NSStatusItem!
  var windows: [String: NSWindow] = [:]
  var previewPanel: NSPanel?
  var toastPanel: NSPanel?
  var recordingPanel: NSPanel?
  var pins: [PinPanel] = []
  var recording: ActiveRecording?
  var trimmers: [String: TrimModel] = [:]
  var colorSampler: NSColorSampler?
  @Published var screenCaptureAvailable = CGPreflightScreenCaptureAccess()
  @Published var permissionError = ""
  @Published var notice = ""
  var lastImage: CGImage?
  var busy = false
  var scrollTask: Task<Void, Never>?
  var stopScroll = false
  init(settings: SettingsStore? = nil, history: HistoryService? = nil) {
    self.settings = settings ?? SettingsStore()
    self.history = history ?? HistoryService()
    super.init()
  }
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
    updateStatusIcon()
    overlay.copiedColor = { [weak self] in self?.copiedColor($0) }
    let menu = NSMenu()
    menu.delegate = self
    status.menu = menu
    registerShortcuts()
    history.clean(days: settings.value.retention)
  }
  /// The menu bar icon shows when a recording is running.
  func updateStatusIcon() {
    status?.button?.image = NSImage(
      systemSymbolName: recording == nil ? "viewfinder" : "record.circle.fill",
      accessibilityDescription: recording == nil ? Brand.name : "\(Brand.name), recording")
    status?.button?.image?.isTemplate = recording == nil
    status?.button?.contentTintColor = recording == nil ? nil : .systemRed
  }
  func menuWillOpen(_ menu: NSMenu) { buildMenu(menu) }
  func item(
    _ title: String, symbol: String? = nil, key: String = "",
    modifiers: UInt32 = ShortcutManager.defaultModifiers, action: @escaping () -> Void
  ) -> NSMenuItem {
    let item = ActionMenuItem(title: title, action: action)
    item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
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
  private func shortcutItem(
    _ title: String, symbol: String, binding: String, action: @escaping () -> Void
  ) -> NSMenuItem {
    item(
      title, symbol: symbol, key: ShortcutManager.key(settings.value.shortcuts[binding] ?? 999),
      modifiers: settings.value.shortcutModifiers[binding] ?? ShortcutManager.defaultModifiers,
      action: action)
  }
  func buildMenu(_ menu: NSMenu) {
    menu.removeAllItems()
    if busy {
      menu.addItem(
        item("Finish Scrolling Capture", symbol: "checkmark.circle") { self.stopScroll = true })
      menu.addItem(.separator())
    }
    if recording != nil {
      menu.addItem(
        item("Stop Recording", symbol: "stop.circle") { Task { await self.stopRecording() } })
      menu.addItem(.separator())
    }
    menu.addItem(.sectionHeader(title: "Capture"))
    for kind in CaptureKind.stills {
      menu.addItem(
        shortcutItem(kind.rawValue, symbol: kind.symbol, binding: kind.rawValue) { self.run(kind) })
    }
    menu.addItem(
      shortcutItem(
        recording == nil ? "Record Screen" : "Stop Recording", symbol: CaptureKind.record.symbol,
        binding: CaptureKind.record.rawValue
      ) { self.run(.record) })
    menu.addItem(item("Pick Color", symbol: "eyedropper") { self.pickColor() })
    let timers = NSMenu()
    let timerParent = NSMenuItem(
      title: settings.value.captureDelay == 0
        ? "Self-Timer" : "Self-Timer: \(settings.value.captureDelay) Seconds", action: nil,
      keyEquivalent: "")
    timerParent.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
    timerParent.submenu = timers
    for delay in Preferences.delays {
      let row = item(delay == 0 ? "Off" : "\(delay) Seconds") {
        self.settings.value.captureDelay = delay
      }
      row.state = settings.value.captureDelay == delay ? .on : .off
      timers.addItem(row)
    }
    menu.addItem(timerParent)
    let workflows = NSMenu()
    let workflowParent = NSMenuItem(title: "Workflows", action: nil, keyEquivalent: "")
    workflowParent.image = NSImage(systemSymbolName: "bolt", accessibilityDescription: nil)
    workflowParent.submenu = workflows
    for workflow in settings.value.workflows {
      workflows.addItem(
        item(workflow.name, symbol: workflow.capture.symbol) {
          self.run(workflow.capture, workflow: workflow)
        })
    }
    menu.addItem(workflowParent)
    menu.addItem(.sectionHeader(title: "After Capture"))
    for save in [false, true] {
      let row = item(
        save ? "Copy and Save" : "Copy to Clipboard",
        symbol: save ? "square.and.arrow.down" : "doc.on.clipboard"
      ) { self.settings.value.save = save }
      row.state = settings.value.save == save ? .on : .off
      menu.addItem(row)
    }
    let folders = NSMenu()
    let parent = NSMenuItem(
      title: "Save to \(URL(fileURLWithPath:settings.value.folder).lastPathComponent)",
      action: nil, keyEquivalent: "")
    parent.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
    parent.submenu = folders
    menu.addItem(parent)
    let home = FileManager.default.homeDirectoryForCurrentUser
    for path in Array(
      Set(
        ["Desktop", "Downloads", "Pictures"].map { home.appendingPathComponent($0).path }
          + settings.value.recent)
    ).sorted() {
      let row = item((path as NSString).abbreviatingWithTildeInPath) {
        self.settings.folder(URL(fileURLWithPath: path))
        self.settings.value.save = true
      }
      row.state = path == settings.value.folder ? .on : .off
      folders.addItem(row)
    }
    folders.addItem(.separator())
    folders.addItem(item("Choose Folder…") { self.chooseFolder() })
    menu.addItem(.separator())
    menu.addItem(
      shortcutItem("Capture History", symbol: "clock", binding: "History") { self.showHistory() })
    menu.addItem(
      shortcutItem("Edit Last Screenshot", symbol: "pencil.tip", binding: "Editor") {
        if let image = self.lastImage ?? self.history.items.first?.image { self.edit(image) }
      })
    menu.addItem(item("Open Image in Editor…", symbol: "photo") { self.openImage() })
    menu.addItem(item("Trim a Video…", symbol: "scissors") { self.openVideo() })
    menu.addItem(
      item("Pin Last Screenshot", symbol: "pin") {
        if let image = self.lastImage ?? self.history.items.first?.image { self.pin(image) }
      })
    if !pins.isEmpty {
      menu.addItem(item("Close Pinned Screenshots", symbol: "pin.slash") { self.closePins() })
    }
    menu.addItem(.separator())
    menu.addItem(item("Settings…", symbol: "gearshape") { self.showSettings() })
    menu.addItem(item("Quit \(Brand.name)", symbol: "power") { NSApp.terminate(nil) })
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
  /// Connected displays with their frames in Quartz global points.
  var displays: [(id: UInt32, frame: CGRect)] {
    NSScreen.screens.map {
      (
        $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0,
        Coordinates.quartz($0.frame)
      )
    }
  }
  /// What Fullscreen Capture covers: every display, or only the one under the pointer.
  func fullscreenArea() -> CGRect {
    if settings.value.fullscreenAllDisplays {
      return displays.reduce(CGRect.null) { $0.union($1.frame) }
    }
    let screen =
      NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main!
    return Coordinates.quartz(screen.frame)
  }
  func run(_ kind: CaptureKind, workflow: Workflow? = nil) {
    if kind == .record && recording != nil {
      // Pressing the recording shortcut again stops it.
      Task { await stopRecording() }
      return
    }
    if busy {
      // Pressing the scrolling shortcut again finishes the capture in progress.
      if kind == .scrolling { stopScroll = true }
      return
    }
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
        var kind = kind
        var delay = settings.value.captureDelay
        var frozen: FrozenDesktop?
        let rect: CGRect?
        if kind == .repeatArea {
          guard let last = lastArea, last.fits(displays) else {
            throw SnapError(
              message: "The previous capture area is unavailable. Select a new region.")
          }
          rect = last.rect
        } else if kind == .fullscreen {
          rect = fullscreenArea()
        } else {
          // Freeze before the overlay takes focus, so open menus are still on screen.
          if settings.value.freezeScreen && kind != .record { frozen = await capture.freeze() }
          let selection = await overlay.select(
            kind: kind, allowsModeChange: workflow == nil,
            captureOnRelease: settings.value.captureOnRelease, frozen: frozen,
            magnifier: settings.value.magnifier, delay: delay)
          rect = selection?.rect
          if let selection {
            kind = selection.kind
            delay = selection.delay
            if settings.value.captureDelay != delay { settings.value.captureDelay = delay }
          }
        }
        guard let rect else { return }
        if delay > 0 {
          // Hand focus back so that menus and hover states can be set up during the countdown.
          sourceApp?.activate()
          try await countdown(delay, over: rect)
        }
        try await Task.sleep(for: .milliseconds(100))
        if kind == .record {
          if recording == nil {
            try await startRecording(rect)
          } else {
            toast("A recording is already running")
          }
          return
        }
        // Without a delay, the picture is the one that was frozen. Windows are captured on their
        // own to keep clean corners, and scrolling needs the live screen.
        let still =
          delay == 0 && kind != .window && kind != .scrolling
          ? frozen?.crop(rect) : nil
        frozen = nil
        var image: CGImage
        if let still {
          image = still
        } else if kind == .window {
          image = try await capture.window(rect)
        } else {
          image = try await capture.capture(rect)
        }
        if kind == .scrolling { image = try await scrolling(rect: rect, first: image) }
        lastArea = LastArea(
          rect: rect,
          display: displays.first(where: { $0.frame.contains(rect) })?.id ?? CGMainDisplayID(),
          layout: displays.map(\.frame))
        let steps = try WorkflowEngine.plan(workflow, preferences: settings.value, capture: kind)
        for step in steps {
          switch step {
          case .beautify:
            image = try await ImageProcessor.beautify(
              image, style: workflow?.beauty ?? BeautyStyle())
          case .history:
            try await history.add(image, source: source)
            history.clean(days: settings.value.retention)
            if settings.value.searchableHistory { history.indexMissing() }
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
    panel.allowedContentTypes = [.png, .jpeg]
    panel.nameFieldStringValue = "Screenshot.\(settings.value.format)"
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url {
      Task {
        do {
          try await Task.detached(priority: .utility) {
            let format = ["jpg", "jpeg"].contains(url.pathExtension.lowercased()) ? "jpg" : "png"
            try Images.data(image, format: format).write(to: url, options: .atomic)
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
      trimmers.removeValue(forKey: key)?.player.pause()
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
