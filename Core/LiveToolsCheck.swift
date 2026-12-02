import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Developer-only: drives the editor, selection overlay, pin and recorder with synthetic events and
/// synthetic content. Only SnapKit's own windows are saved or recorded, nothing touches the
/// clipboard, and settings and history live in a temporary location. It moves the pointer.
@MainActor enum LiveToolsCheck {
  static var results: [String: Any] = [:]
  static var failures: [String] = []
  static func expect(_ condition: Bool, _ name: String) {
    results[name] = condition
    if !condition { failures.append(name) }
  }
  static func pause(_ milliseconds: Int = 350) async {
    try? await Task.sleep(for: .milliseconds(milliseconds))
  }
  static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, in window: NSWindow, clicks: Int = 1)
  {
    if let event = NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)
    {
      NSApp.postEvent(event, atStart: false)
    }
  }
  static func click(_ point: CGPoint, in window: NSWindow) async {
    mouse(.leftMouseDown, point, in: window)
    await pause(60)
    mouse(.leftMouseUp, point, in: window)
    await pause()
  }
  static func drag(_ from: CGPoint, _ to: CGPoint, in window: NSWindow) async {
    mouse(.leftMouseDown, from, in: window)
    await pause(60)
    for step in 1...8 {
      let t = CGFloat(step) / 8
      mouse(
        .leftMouseDragged,
        CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), in: window)
      await pause(30)
    }
    mouse(.leftMouseUp, to, in: window)
    await pause()
  }
  static func key(
    _ code: UInt16, _ characters: String, in window: NSWindow, flags: NSEvent.ModifierFlags = []
  ) async {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      if let event = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters,
        isARepeat: false, keyCode: code)
      {
        NSApp.postEvent(event, atStart: false)
      }
    }
    await pause(120)
  }
  /// Moves the real pointer, which hover effects need.
  static func move(to screen: CGPoint, in window: NSWindow) async {
    CGWarpMouseCursorPosition(CGPoint(x: screen.x, y: Coordinates.top - screen.y))
    let local = window.convertPoint(fromScreen: screen)
    for offset in [CGFloat(3), 0] {
      CGEvent(
        mouseEventSource: nil, mouseType: .mouseMoved,
        mouseCursorPosition: CGPoint(x: screen.x + offset, y: Coordinates.top - screen.y),
        mouseButton: .left)?.post(tap: .cghidEventTap)
      mouse(.mouseMoved, CGPoint(x: local.x + offset, y: local.y), in: window)
      await pause(150)
    }
  }
  static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let match = view as? T { return match }
    for child in view.subviews { if let match = find(type, in: child) { return match } }
    return nil
  }
  static func shareable(_ window: NSWindow) async throws -> SCWindow {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    guard let found = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
      throw SnapError(message: "Check window is not shareable.")
    }
    return found
  }
  static func snapshot(_ window: NSWindow, _ directory: URL, _ name: String) async {
    do {
      let filter = SCContentFilter(desktopIndependentWindow: try await shareable(window))
      let config = SCStreamConfiguration()
      config.showsCursor = false
      config.width = Int(window.frame.width)
      config.height = Int(window.frame.height)
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      try Images.data(image).write(to: directory.appendingPathComponent(name + ".png"))
    } catch { failures.append("snapshot \(name): \(error.localizedDescription)") }
  }

  static func run(directory: URL) async {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
      "SnapKitCheck-" + UUID().uuidString, isDirectory: true)
    let suite = "SnapKitCheck." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let pointer = NSEvent.mouseLocation
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
      let settings = SettingsStore(defaults: defaults)
      settings.value.folder = temporary.path
      let controller = AppController(
        settings: settings,
        history: HistoryService(directory: temporary.appendingPathComponent("History")))
      NSApp.appearance = NSAppearance(named: .aqua)
      let sample = try DocsRenderer.image(DemoChartCard(), width: 780)
      try await editor(controller, sample, directory)
      try await selection(controller, directory)
      try await interfaceElements(directory)
      try await displays(controller)
      try await extras(controller, sample, directory)
      try await recording(controller, directory)
    } catch { failures.append(error.localizedDescription) }
    CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: Coordinates.top - pointer.y))
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: temporary)
    results["failures"] = failures
    if let data = try? JSONSerialization.data(
      withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
    {
      try? data.write(to: directory.appendingPathComponent("report.json"))
    }
    NSApp.terminate(nil)
  }

  private static func editor(_ controller: AppController, _ sample: CGImage, _ directory: URL)
    async throws
  {
    // An empty store keeps the user's typeface choice out of the check.
    let model = EditorModel(
      image: sample, defaults: UserDefaults(suiteName: "SnapKitCheck.fonts") ?? .standard)
    let specimens = TextStyle.allCases.enumerated().map { index, style in
      Mark(
        tool: .text, start: CGPoint(x: 120 + (index % 2) * 700, y: 170 + (index / 2) * 150),
        end: .zero, text: "\(style.rawValue) text 123", strength: 72, number: 0, style: style)
    }
    try Images.data(ImageProcessor.render(sample, marks: specimens)).write(
      to: directory.appendingPathComponent("fonts.png"))
    model.tool = .text
    model.textSize = 72
    controller.window(
      "check-editor", title: "Screenshot Editor", size: NSSize(width: 1100, height: 760),
      view: EditorView(controller: controller, model: model))
    guard let window = controller.windows["check-editor"], let content = window.contentView else {
      throw SnapError(message: "No editor window.")
    }
    await pause(1200)
    guard let keys = find(EditorKeys.KeyView.self, in: content) else {
      throw SnapError(message: "No editor canvas.")
    }
    let canvas = keys.convert(keys.bounds, to: nil)
    let scale = model.displayScale
    /// Window coordinates of an original image pixel.
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      let width = model.crop.width * scale
      let height = model.crop.height * scale
      return CGPoint(
        x: canvas.midX - width / 2 + (x - model.crop.minX) * scale,
        y: canvas.midY + height / 2 - (y - model.crop.minY) * scale)
    }
    let spot = at(620, 110)
    await move(to: window.convertPoint(toScreen: spot), in: window)
    await snapshot(window, directory, "editor-1-size-ghost")
    await click(spot, in: window)
    expect(model.editingID != nil, "click starts typing")
    for (code, letter) in [(4, "H"), (14, "e"), (37, "l"), (37, "l"), (31, "o")] {
      await key(UInt16(code), letter, in: window)
    }
    expect(model.editing?.text == "Hello", "typed text appears")
    await snapshot(window, directory, "editor-2-typing")
    await key(36, "\r", in: window)
    await pause(600)
    expect(model.editingID == nil && model.marks.last?.text == "Hello", "Return places text")
    expect(abs((model.marks.last?.textBounds.midY ?? 0) - 110) < 12, "text lands where clicked")
    await snapshot(window, directory, "editor-3-placed")
    let inside = at(660, 110)
    await click(inside, in: window)
    expect(model.editingID != nil, "clicking placed text edits it")
    await key(18, "1", in: window)
    await key(36, "\r", in: window)
    expect(model.marks.count == 1 && model.marks[0].text == "Hello1", "edited text is kept")
    model.tool = .arrow
    await pause()
    let before = model.marks.first?.start ?? .zero
    await drag(at(660, 110), at(760, 190), in: window)
    let after = model.marks.first?.start ?? .zero
    expect(
      model.marks.count == 1 && abs(after.x - before.x - 100) < 4 && abs(after.y - before.y - 80) < 4,
      "dragging moves an annotation")
    let size = model.marks.first?.strength ?? 0
    if let box = model.selected?.textBounds {
      await drag(
        at(box.maxX, box.maxY),
        at(box.minX + box.width * 1.5, box.minY + box.height * 1.5), in: window)
    }
    expect((model.marks.first?.strength ?? 0) > size * 1.3, "dragging the dot resizes text")
    model.tool = .rectangle
    model.select(nil)
    await pause()
    await drag(at(150, 200), at(450, 400), in: window)
    expect(model.marks.count == 2, "dragging draws a shape")
    await drag(at(450, 400), at(520, 460), in: window)
    expect(
      abs((model.selected?.rect.maxX ?? 0) - 520) < 4 && model.marks.count == 2,
      "dragging a corner resizes a shape")
    await pause(500)
    await snapshot(window, directory, "editor-4-selected")
    await key(51, "\u{7f}", in: window)
    expect(model.marks.count == 1, "Delete removes the selection")
    await key(6, "z", in: window, flags: .command)
    await pause()
    expect(model.marks.count == 2, "Command-Z restores it")
    window.close()
  }

  private static func selection(_ controller: AppController, _ directory: URL) async throws {
    guard let screen = NSScreen.main else { throw SnapError(message: "No display.") }
    // A synthetic stand-in for the frozen screen.
    let picture = try DocsRenderer.image(
      DemoPage().frame(height: screen.frame.height, alignment: .top).clipped(),
      width: screen.frame.width)
    var desktop = FrozenDesktop()
    for other in NSScreen.screens {
      desktop.screens.append(
        ScreenSnapshot(image: picture, frame: Coordinates.quartz(other.frame)))
    }
    let started = ProcessInfo.processInfo.systemUptime
    let real = await controller.capture.freeze()
    results["freezeMilliseconds"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
    expect(real.screens.count == NSScreen.screens.count, "every display freezes")
    CGWarpMouseCursorPosition(
      CGPoint(x: screen.frame.midX, y: Coordinates.top - screen.frame.midY))
    let task = Task {
      await controller.overlay.select(
        kind: .region, allowsModeChange: true, captureOnRelease: false, frozen: desktop)
    }
    await pause(900)
    guard
      let window = NSApp.windows.first(where: {
        $0.isVisible && $0 is CapturePanel && $0.frame == screen.frame
      }), let content = window.contentView, let view = find(SelectionView.self, in: content)
    else { throw SnapError(message: "No selection overlay.") }
    window.makeKey()
    window.makeFirstResponder(view)
    let from = CGPoint(x: 300, y: 500)
    await move(to: window.convertPoint(toScreen: from), in: window)
    await snapshot(window, directory, "selection-loupe")
    await drag(from, CGPoint(x: 700, y: 250), in: window)
    await snapshot(window, directory, "selection-adjust")
    await key(36, "\r", in: window)
    let chosen = await task.value
    expect(
      chosen?.rect.size == CGSize(width: 400, height: 250), "frozen selection returns its area")
    if let chosen {
      let crop = desktop.screen(containing: chosen.rect)?.crop(chosen.rect)
      expect(crop != nil, "the frozen picture supplies the capture")
    }
  }

  /// Asks Accessibility about a SnapKit window with ordinary controls, from a background thread
  /// as Smart Capture does, and expects the control rather than the whole window.
  private static func interfaceElements(_ directory: URL) async throws {
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 700, height: 460),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: CGRect(x: 0, y: 0, width: 700, height: 460))
    let button = NSButton(title: "Sample button", target: nil, action: nil)
    button.frame = CGRect(x: 250, y: 200, width: 180, height: 40)
    let field = NSTextField(string: "Sample text field")
    field.frame = CGRect(x: 60, y: 90, width: 280, height: 30)
    content.addSubview(button)
    content.addSubview(field)
    window.contentView = content
    window.center()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    await pause(900)
    defer { window.orderOut(nil) }
    guard AXIsProcessTrusted() else {
      results["accessibilityGranted"] = false
      return
    }
    let inScreen = window.convertToScreen(button.convert(button.bounds, to: nil))
    let target = Coordinates.quartz(inScreen)
    let started = ProcessInfo.processInfo.systemUptime
    let found = await Task.detached {
      SmartCrop.lookup(at: CGPoint(x: target.midX, y: target.midY), includingOwnWindows: true)
    }.value
    results["accessibilityLookupMilliseconds"] = (ProcessInfo.processInfo.systemUptime - started) * 1000
    let frame = Coordinates.quartz(window.frame)
    expect(
      found.window.map { abs($0.width - frame.width) < 2 } == true, "the window is found under the pointer")
    expect(
      found.elements.first.map { abs($0.width - target.width) < 6 && abs($0.height - target.height) < 6 }
        == true,
      "a described control is found instead of the whole window")
    await snapshot(window, directory, "interface-elements")
  }

  private static func extras(_ controller: AppController, _ sample: CGImage, _ directory: URL)
    async throws
  {
    let pin = controller.pin(sample)
    await pause(800)
    expect(pin.isVisible && pin.level == .floating, "pinned picture floats")
    await snapshot(pin, directory, "pin")
    controller.closePins()
    expect(!pin.isVisible && controller.pins.isEmpty, "pinned picture closes")
  }

  private static func recording(_ controller: AppController, _ directory: URL) async throws {
    guard let screen = NSScreen.main else { return }
    let frame = CGRect(
      x: screen.frame.midX - 320, y: screen.frame.midY - 200, width: 640, height: 400)
    let window = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    window.level = .floating
    window.contentView = NSHostingView(rootView: MovingSample())
    window.orderFrontRegardless()
    await pause(800)
    let filter = SCContentFilter(desktopIndependentWindow: try await shareable(window))
    let config = CaptureService.recordingConfiguration(
      source: CGRect(origin: .zero, size: frame.size), scale: CGFloat(filter.pointPixelScale))
    config.ignoreShadowsSingleWindow = true
    try await controller.startRecording(Coordinates.quartz(frame), source: (filter, config))
    expect(controller.recording != nil, "recording starts")
    await pause(1500)
    if let bar = controller.recording?.panels.last {
      await snapshot(bar, directory, "recording-bar")
    }
    await pause(1500)
    await controller.stopRecording()
    window.orderOut(nil)
    let files = try FileManager.default.contentsOfDirectory(
      at: URL(fileURLWithPath: controller.settings.value.folder), includingPropertiesForKeys: nil)
    guard let movie = files.first(where: { $0.pathExtension == "mp4" }) else {
      throw SnapError(message: "No recording was saved.")
    }
    let duration = try await AVURLAsset(url: movie).load(.duration).seconds
    results["recordingSeconds"] = duration
    expect(duration > 2 && duration < 6, "recording is saved with its length")
    let gif = movie.deletingPathExtension().appendingPathExtension("gif")
    try await GIFExporter.export(movie, to: gif)
    let source = CGImageSourceCreateWithURL(gif as CFURL, nil)
    let frames = source.map { CGImageSourceGetCount($0) } ?? 0
    results["gifFrames"] = frames
    expect(frames > 15, "recording exports to GIF")
    if let source, let frame = CGImageSourceCreateImageAtIndex(source, frames / 2, nil) {
      try Images.data(frame).write(to: directory.appendingPathComponent("recording-frame.png"))
    }
    await pause(900)
    if let panel = controller.recordingPanel {
      await snapshot(panel, directory, "recording-result")
      panel.orderOut(nil)
    }
    try await trimming(controller, movie, directory)
  }

  private static func trimming(_ controller: AppController, _ movie: URL, _ directory: URL)
    async throws
  {
    guard let model = controller.trim(movie),
      let window = controller.windows["trim-" + movie.path]
    else { throw SnapError(message: "No trim window.") }
    await pause(2000)
    expect(model.trimming, "the trim bar opens with the video")
    await snapshot(window, directory, "trim")
    // Choose a part as the handles would, then confirm with the keyboard.
    model.player.currentItem?.reversePlaybackEndTime = CMTime(seconds: 0.5, preferredTimescale: 600)
    model.player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: 2, preferredTimescale: 600)
    await key(36, "\r", in: window)
    await pause(1500)
    let trimmed = movie.deletingLastPathComponent().appendingPathComponent(
      movie.deletingPathExtension().lastPathComponent + "-trimmed.mp4")
    results["trimConfirmedByKeyboard"] = FileManager.default.fileExists(atPath: trimmed.path)
    if !FileManager.default.fileExists(atPath: trimmed.path) {
      model.player.currentItem?.reversePlaybackEndTime = CMTime(
        seconds: 0.5, preferredTimescale: 600)
      model.player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: 2, preferredTimescale: 600)
      await model.save()
      await pause(800)
    }
    let length = try await AVURLAsset(url: trimmed).load(.duration).seconds
    results["trimmedSeconds"] = length
    expect(abs(length - 1.5) < 0.15, "a recording is trimmed to the chosen part")
    expect(FileManager.default.fileExists(atPath: movie.path), "the original recording remains")
    await pause(700)
    if let panel = controller.recordingPanel {
      await snapshot(panel, directory, "trim-result")
      panel.orderOut(nil)
    }
    controller.windows["trim-" + movie.path]?.close()
  }

  /// Reads the display without saving anything, to check sizes of joined captures.
  private static func displays(_ controller: AppController) async throws {
    results["displayCount"] = NSScreen.screens.count
    let area = controller.fullscreenArea()
    let whole = try await controller.capture.capture(area)
    let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 1
    expect(
      abs(CGFloat(whole.width) - area.width * scale) < 2
        && abs(CGFloat(whole.height) - area.height * scale) < 2,
      "fullscreen covers every display")
    // Reaching past a display's edge takes the same joining path as spanning two displays.
    let past = try await controller.capture.capture(
      CGRect(x: area.maxX - 100, y: area.minY, width: 200, height: 100))
    expect(abs(CGFloat(past.width) - 200 * scale) < 2, "areas across an edge keep their size")
  }
}
private struct MovingSample: View {
  var body: some View {
    TimelineView(.animation) { context in
      let t = context.date.timeIntervalSinceReferenceDate
      ZStack {
        Color.white
        Circle().fill(.blue.gradient).frame(width: 90)
          .offset(x: cos(t * 2) * 200, y: sin(t * 2) * 100)
        Text("Synthetic recording sample").font(.title.bold()).foregroundStyle(.black)
      }
    }
  }
}
