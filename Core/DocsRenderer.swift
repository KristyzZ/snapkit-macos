import AppKit
import ScreenCaptureKit
import SwiftUI

/// Developer-only: renders the README pictures from synthetic content. Every capture is limited to
/// SnapKit's own windows, and settings and history live in a temporary location.
@MainActor enum DocsRenderer {
  static func run(directory: URL) async {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
      "SnapKitDocs-" + UUID().uuidString, isDirectory: true)
    let suite = "SnapKitDocs." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: temporary)
    }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let settings = SettingsStore(defaults: defaults)
      settings.value.folder = "/Users/Shared/Screenshots"
      let controller = AppController(
        settings: settings, history: HistoryService(directory: temporary))
      NSApp.appearance = NSAppearance(named: .aqua)
      guard let screen = NSScreen.main else { throw SnapError(message: "No display.") }
      // Keep the real pointer from adding hover effects to the pictures.
      CGWarpMouseCursorPosition(CGPoint(x: 2, y: Coordinates.top - 2))
      let stage = CGRect(
        x: screen.frame.midX - 640, y: screen.frame.midY - 400, width: 1280, height: 800)

      let backdrop = panel(screen.frame, level: .floating)
      backdrop.contentView = NSHostingView(rootView: DemoDesktop())
      backdrop.orderFrontRegardless()
      let level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

      // Selection overlay: manual selection, then element detection.
      let chart = CGRect(
        x: stage.minX - screen.frame.minX + 250, y: stage.minY - screen.frame.minY + 235,
        width: 780, height: 360)
      for (name, kind, manual, area) in [
        ("selection", CaptureKind.region, true, chart),
        (
          "smart", CaptureKind.smart, false,
          CGRect(x: chart.minX, y: chart.minY, width: 380, height: 360)
        ),
      ] {
        let overlay = panel(screen.frame, level: level)
        let view = SelectionView(
          frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, kind: kind,
          allowsModeChange: true, captureOnRelease: false
        ) { _ in }
        overlay.contentView = view
        overlay.ignoresMouseEvents = true
        overlay.orderFrontRegardless()
        view.present(area, manual: manual)
        // The toolbar sits near the bottom of the screen; keep it inside the picture.
        view.subviews.first?.setFrameOrigin(
          CGPoint(
            x: view.subviews.first!.frame.minX, y: stage.minY - screen.frame.minY + 40))
        try await shoot([backdrop, overlay], stage, screen, directory, name)
        overlay.orderOut(nil)
      }

      // Magnifier, over a synthetic frozen copy of the backdrop.
      let desktopImage = try image(
        DemoDesktop().frame(width: screen.frame.width, height: screen.frame.height),
        width: screen.frame.width)
      let magnified = panel(screen.frame, level: level)
      let lens = SelectionView(
        frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, kind: .region,
        allowsModeChange: true, captureOnRelease: false
      ) { _ in }
      let snapshot = ScreenSnapshot(image: desktopImage, frame: Coordinates.quartz(screen.frame))
      let still = FrozenBackdrop(snapshot, frame: lens.frame)
      lens.show(snapshot, behind: still, loupe: true)
      let container = NSView(frame: lens.frame)
      container.addSubview(still)
      container.addSubview(lens)
      magnified.contentView = container
      magnified.ignoresMouseEvents = true
      magnified.orderFrontRegardless()
      // The edge of a figure on the first summary card.
      let target = CGPoint(
        x: screen.frame.width / 2 - 361, y: screen.frame.height / 2 + 174)
      lens.present(pointer: target)
      try await shoot(
        [magnified],
        CGRect(
          x: screen.frame.minX + target.x - 170, y: screen.frame.minY + target.y - 240,
          width: 520, height: 330), screen, directory, "magnifier")
      magnified.orderOut(nil)

      // Remaining pictures use a plain backdrop so that nothing competes with the subject.
      // Scrolling capture panel next to the region being captured.
      let page = try image(DemoPage(), width: 560)
      backdrop.contentView = NSHostingView(rootView: DemoDesktop(showsWindow: false))
      var composer = ScrollComposer(
        first: page.cropping(to: CGRect(x: 0, y: 0, width: page.width, height: 900))!)
      for offset in stride(from: 300, through: page.height - 900, by: 300) {
        _ = composer.add(
          page.cropping(to: CGRect(x: 0, y: offset, width: page.width, height: 900))!)
      }
      let progress = ScrollProgress()
      progress.canAutomate = true
      progress.frames = composer.frames
      progress.height = composer.height
      progress.status = "Scroll back to trim, or press Done to finish."
      progress.thumbnail = Images.ns(try composer.image(scaledToWidth: 400))
      let region = CGRect(x: stage.minX + 230, y: stage.minY + 140, width: 560, height: 520)
      let reader = panel(region, level: level)
      reader.contentView = NSHostingView(
        rootView: Image(nsImage: Images.ns(page)).resizable().aspectRatio(contentMode: .fill)
          .frame(width: 560, height: 520, alignment: .top).clipped()
          .overlay(
            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)))
      reader.orderFrontRegardless()
      let hud = controller.scrollPanel(progress, beside: Coordinates.quartz(region))
      hud.level = level
      hud.orderFrontRegardless()
      try await shoot([backdrop, reader, hud], stage, screen, directory, "scrolling")
      reader.orderOut(nil)
      hud.orderOut(nil)

      // Floating preview.
      backdrop.contentView = NSHostingView(rootView: DemoDesktop())
      let shot = try image(DemoChartCard(), width: 780)
      let preview = controller.previewWindow(for: shot)
      preview.contentView = FirstMouseHostingView(
        rootView: FloatingPreview(
          controller: controller, image: shot, dismiss: {}, duration: 600, pinned: true))
      preview.setContentSize(preview.contentView!.fittingSize)
      preview.level = level
      preview.setFrameOrigin(CGPoint(x: stage.midX - 138, y: stage.midY - 100))
      preview.orderFrontRegardless()
      try await shoot(
        [backdrop, preview], preview.frame.insetBy(dx: -90, dy: -50), screen, directory, "preview")
      preview.orderOut(nil)

      // Editor with annotations and a styled background.
      let editor = EditorModel(
        image: try image(DemoChartCard(), width: 780), defaults: defaults)
      let w = Double(editor.original.width)
      let h = Double(editor.original.height)
      editor.add(start: CGPoint(x: w * 0.62, y: h * 0.19), end: CGPoint(x: w * 0.72, y: h * 0.36))
      editor.tool = .rectangle
      editor.color = .blue
      editor.add(start: CGPoint(x: w * 0.74, y: h * 0.30), end: CGPoint(x: w * 0.93, y: h * 0.9))
      editor.tool = .number
      editor.color = .orange
      editor.add(start: CGPoint(x: w * 0.585, y: h * 0.16), end: CGPoint(x: w * 0.585, y: h * 0.16))
      editor.tool = .text
      editor.color = .red
      editor.startText(at: CGPoint(x: w * 0.36, y: h * 0.09))
      editor.type("Best week")
      editor.finishText()
      editor.select(editor.marks.last?.id)
      backdrop.contentView = NSHostingView(rootView: DemoDesktop(showsWindow: false))
      try await snapshotWindow(
        EditorView(controller: controller, model: editor), title: "Screenshot Editor",
        size: CGSize(width: 1160, height: 720), level: level, backdrop: backdrop, screen: screen,
        directory: directory, name: "editor")

      // A styled export, produced by the same renderer as the editor.
      let styled = try ImageProcessor.beauty(
        editor.image,
        style: BeautyStyle(
          enabled: true, padding: 120, radius: 28, shadow: 60, background: "Lavender", frame: true))
      try Images.data(styled).write(
        to: directory.appendingPathComponent("beautify.png"), options: .atomic)

      for (source, view) in [
        ("Safari", AnyView(DemoPage().frame(height: 760, alignment: .top).clipped())),
        ("Numbers", AnyView(DemoChartCard())), ("Notes", AnyView(DemoNote())),
        ("Preview", AnyView(DemoChartCard(tint: .purple))), ("Mail", AnyView(DemoNote(tint: .teal))),
        ("Safari", AnyView(DemoChartCard(tint: .orange))),
      ].reversed() {
        try await controller.history.add(try image(view, width: 620), source: source)
      }
      try await snapshotWindow(
        HistoryView(controller: controller, history: controller.history), title: "Capture History",
        size: CGSize(width: 860, height: 560), level: level, backdrop: backdrop, screen: screen,
        directory: directory, name: "history")
      try await snapshotWindow(
        SettingsView(controller: controller, initialTab: "Capture"), title: "SnapKit Settings",
        size: CGSize(width: 780, height: 600), level: level, backdrop: backdrop, screen: screen,
        directory: directory, name: "settings")
      print("Documentation images written to \(directory.path)")
    } catch {
      FileHandle.standardError.write(Data("Render failed: \(error.localizedDescription)\n".utf8))
      try? error.localizedDescription.write(
        to: directory.appendingPathComponent("error.txt"), atomically: true, encoding: .utf8)
    }
    NSApp.terminate(nil)
  }
  private static func panel(_ frame: CGRect, level: NSWindow.Level) -> NSPanel {
    let panel = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.level = level
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.setFrame(frame, display: false)
    return panel
  }
  static func image<V: View>(_ view: V, width: CGFloat) throws -> CGImage {
    let renderer = ImageRenderer(content: view.frame(width: width).environment(\.colorScheme, .light))
    renderer.scale = 2
    guard let image = renderer.cgImage else { throw SnapError(message: "Cannot render sample.") }
    return image
  }
  private static func snapshotWindow<V: View>(
    _ view: V, title: String, size: CGSize, level: NSWindow.Level, backdrop: NSWindow,
    screen: NSScreen, directory: URL, name: String
  ) async throws {
    let window = NSWindow(
      contentRect: CGRect(origin: .zero, size: size),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: view)
    window.setContentSize(size)
    window.level = level
    window.setFrameOrigin(
      CGPoint(
        x: screen.frame.midX - window.frame.width / 2,
        y: screen.frame.midY - window.frame.height / 2))
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    // The title bar and toolbar can change the frame during the first layout pass.
    try await Task.sleep(for: .milliseconds(900))
    window.setFrameOrigin(
      CGPoint(
        x: screen.frame.midX - window.frame.width / 2,
        y: screen.frame.midY - window.frame.height / 2))
    try await shoot(
      [backdrop, window], window.frame.insetBy(dx: -48, dy: -40), screen, directory, name)
    window.orderOut(nil)
  }
  /// `area` is in AppKit screen coordinates.
  private static func shoot(
    _ windows: [NSWindow], _ area: CGRect, _ screen: NSScreen, _ directory: URL, _ name: String,
    delay: Int = 800
  ) async throws {
    try await Task.sleep(for: .milliseconds(delay))
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let identifiers = Set(windows.map { CGWindowID($0.windowNumber) })
    let included = content.windows.filter { identifiers.contains($0.windowID) }
    let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
    guard included.count == identifiers.count,
      let display = content.displays.first(where: { $0.displayID == displayID })
    else { throw SnapError(message: "Sample windows are not shareable.") }
    let rect = Coordinates.quartz(area.intersection(screen.frame))
    let filter = SCContentFilter(display: display, including: included)
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
    // Cap the pixel width so the repository stays small.
    let scale = min(2, 1920 / rect.width)
    config.width = Int(rect.width * scale)
    config.height = Int(rect.height * scale)
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: config)
    // Scaling can leave a dark sliver in the outermost pixels.
    let trimmed =
      image.cropping(to: CGRect(x: 2, y: 2, width: image.width - 4, height: image.height - 4))
      ?? image
    try Images.data(trimmed).write(
      to: directory.appendingPathComponent(name + ".png"), options: .atomic)
  }
}

// MARK: - Synthetic sample content

struct DemoChartCard: View {
  var tint: Color = .blue
  let values: [CGFloat] = [0.32, 0.45, 0.4, 0.58, 0.52, 0.7, 0.66, 0.82, 0.78, 0.95]
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Weekly reading time").font(.system(size: 22, weight: .bold))
      Text("Sample data for illustration").font(.system(size: 13)).foregroundStyle(.secondary)
      HStack(alignment: .bottom, spacing: 18) {
        ForEach(values.indices, id: \.self) { index in
          VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 6).fill(tint.gradient)
              .frame(height: values[index] * 200)
            Text("W\(index + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
          }
        }
      }.frame(height: 230, alignment: .bottom)
    }
    .padding(28).frame(maxWidth: .infinity, alignment: .leading).background(.white)
    .foregroundStyle(.black)
  }
}
struct DemoNote: View {
  var tint: Color = .yellow
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      RoundedRectangle(cornerRadius: 4).fill(tint).frame(width: 120, height: 8)
      Text("Weekend plans").font(.system(size: 30, weight: .bold))
      ForEach(
        ["Pick up the film prints", "Water the plants", "Try the new trail", "Call the library"],
        id: \.self
      ) { line in
        Label(line, systemImage: "circle").font(.system(size: 20))
      }
    }
    .padding(40).frame(maxWidth: .infinity, minHeight: 400, alignment: .topLeading)
    .background(.white).foregroundStyle(.black)
  }
}
struct DemoPage: View {
  let sections = [
    "Getting started", "Choosing a route", "What to pack", "Along the river", "The old bridge",
    "Coming home",
  ]
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Text("A field guide to slow walks").font(.system(size: 30, weight: .bold))
      ForEach(sections.indices, id: \.self) { index in
        Text("\(index + 1). \(sections[index])").font(.system(size: 20, weight: .semibold))
        RoundedRectangle(cornerRadius: 12)
          .fill(
            LinearGradient(
              colors: [
                Color(hue: Double(index) / 8 + 0.45, saturation: 0.35, brightness: 0.95),
                Color(hue: Double(index) / 8 + 0.55, saturation: 0.55, brightness: 0.75),
              ], startPoint: .topLeading, endPoint: .bottomTrailing)
          )
          .frame(height: CGFloat(110 + (index % 3) * 30))
        VStack(alignment: .leading, spacing: 9) {
          ForEach(0..<4, id: \.self) { line in
            RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.13))
              .frame(width: CGFloat(500 - ((index * 37 + line * 71) % 190)), height: 9)
          }
        }
      }
    }
    .padding(30).frame(maxWidth: .infinity, alignment: .leading).background(.white)
    .foregroundStyle(.black)
  }
}
private struct DemoDesktop: View {
  var showsWindow = true
  var body: some View {
    ZStack {
      LinearGradient(
        colors: [
          Color(red: 0.56, green: 0.72, blue: 0.96), Color(red: 0.79, green: 0.66, blue: 0.94),
          Color(red: 0.98, green: 0.76, blue: 0.72),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12) }
          Spacer()
          Text("Reading Dashboard").font(.system(size: 13, weight: .semibold))
          Spacer()
          Color.clear.frame(width: 52)
        }.padding(.horizontal, 16).frame(height: 40).background(Color(white: 0.95))
        VStack(alignment: .leading, spacing: 20) {
          HStack(spacing: 20) {
            ForEach(
              [("Books", "14"), ("Hours", "62"), ("Streak", "21 days")], id: \.0
            ) { item in
              VStack(alignment: .leading, spacing: 6) {
                Text(item.0).font(.system(size: 13)).foregroundStyle(.secondary)
                Text(item.1).font(.system(size: 28, weight: .bold))
              }
              .padding(18).frame(maxWidth: .infinity, alignment: .leading)
              .background(Color(white: 0.96), in: RoundedRectangle(cornerRadius: 12))
            }
          }
          DemoChartCard()
        }.padding(30).frame(maxHeight: .infinity, alignment: .top).background(.white)
      }
      .frame(width: 840, height: 600).clipShape(RoundedRectangle(cornerRadius: 14))
      .shadow(color: .black.opacity(0.25), radius: 30, y: 16)
      .foregroundStyle(.black)
      .opacity(showsWindow ? 1 : 0)
    }
  }
}
