import AppKit

@main struct CoreTests {
  static var count = 0
  static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { fatalError("FAIL: \(name)") }
    count += 1
    print("PASS: \(name)")
  }
  static func pixels(_ image: CGImage) throws -> [UInt8] {
    let ctx = try ImageProcessor.context(width: image.width, height: image.height)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Array(
      UnsafeBufferPointer(
        start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: ctx.bytesPerRow * ctx.height))
  }
  @MainActor static func main() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "SnapKitTests-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var cancellations = 0
    let cancelCapture = CaptureCancellation { cancellations += 1 }
    check(
      !cancelCapture.handle(keyCode: 36) && cancellations == 0,
      "capture cancellation ignores other keys")
    check(
      cancelCapture.handle(keyCode: 53) && cancellations == 1, "Escape invokes capture cancellation"
    )
    check(
      !cancelCapture.handle(keyCode: 53) && cancellations == 1,
      "repeated Escape completes cancellation only once")
    let stoppedCapture = CaptureCancellation { cancellations += 1 }
    stoppedCapture.stop()
    check(
      !stoppedCapture.handle(keyCode: 53) && cancellations == 1,
      "finished captures release Escape handling")
    let name = Naming.name(
      template: "{prefix}{app}_{seq}{suffix}", app: "Safari/Private:Tab", title: "", date: Date(),
      sequence: 4, prefix: "P_", suffix: "_S")
    check(name == "P_Safari_Private_Tab_004_S", "filename tokens and sanitization")
    check(
      Naming.name(
        template: "..", app: "", title: "", date: Date(), sequence: 0, prefix: "", suffix: "")
        == "Screenshot", "empty and hidden filename safety")
    check(
      Naming.name(
        template: String(repeating: "x", count: 500), app: "", title: "", date: Date(), sequence: 0,
        prefix: "", suffix: ""
      ).count == 180, "filename length bound")
    try Data([1]).write(to: root.appendingPathComponent("Test.png"))
    check(
      Naming.unique(root, name: "Test", ext: "png").lastPathComponent == "Test-1.png",
      "duplicate filenames preserve existing file")
    let suite = "SnapKitTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = SettingsStore(defaults: defaults)
    settings.value.save = true
    settings.folder(root)
    let loaded = SettingsStore(defaults: defaults)
    check(loaded.value.save && loaded.value.folder == root.path, "preferences round trip")
    check(
      !Preferences().save && Preferences().history && Preferences().retention == 7,
      "privacy-conscious defaults")
    let rect = CGRect(x: -800, y: 200, width: 400, height: 300)
    check(
      Coordinates.quartz(Coordinates.quartz(rect)) == rect,
      "coordinate conversion involution on negative display origin")
    var workflow = Workflow()
    workflow.ocr = true
    workflow.app = "Discord"
    check(workflow.validation != nil, "workflow rejects text and image transfer")
    workflow.app = "None"
    check(workflow.validation == nil, "text workflow accepted")
    let visual = Workflow(name: "Safe image", beautify: true, app: "ChatGPT")
    let plan = try WorkflowEngine.plan(visual, preferences: Preferences(), capture: .smart)
    check(
      plan == [.beautify, .history, .copyImage, .transfer],
      "workflow executes processing before external transfer")
    let textPlan = try WorkflowEngine.plan(
      Workflow(name: "Text", ocr: true), preferences: Preferences(), capture: .region)
    check(textPlan == [.history, .copyText], "OCR workflow copies text without image transfer")
    let context = try ImageProcessor.context(width: 192, height: 900)
    // Deterministic pseudo-random rows distinguish scroll offsets and repeated-pattern failures.
    for y in 0..<900 {
      for x in 0..<192 {
        let v = CGFloat((y * 73 + x * 31 + (y * y * 17) % 251) % 256) / 255
        context.setFillColor(NSColor(white: v, alpha: 1).cgColor)
        context.fill(CGRect(x: x, y: y, width: 1, height: 1))
      }
    }
    let full = context.makeImage()!
    let a = full.cropping(to: CGRect(x: 0, y: 0, width: 192, height: 500))!
    let b = full.cropping(to: CGRect(x: 0, y: 300, width: 192, height: 500))!
    let overlap = Stitcher.overlap(a, b)
    check(overlap != nil && abs(overlap! - 200) <= 4, "scroll overlap detects 200px shared content")
    let odd = full.cropping(to: CGRect(x: 0, y: 301, width: 192, height: 500))!
    check(Stitcher.overlap(a, odd) == 199, "scroll overlap refines to exact native pixel offset")
    let wideSource = try ImageProcessor.render(full, marks: [], width: 900)
    let wideA = wideSource.cropping(to: CGRect(x: 0, y: 300, width: 900, height: 220))!
    let wideB = wideSource.cropping(to: CGRect(x: 0, y: 430, width: 900, height: 220))!
    check(
      Stitcher.overlap(wideA, wideB) == 90, "wide short selections retain enough matching detail")
    var pair = ScrollComposer(first: a)
    let outcome = pair.add(b)
    check(outcome == .appended(300), "composer appends the scrolled rows")
    let stitched = try pair.image()
    check(
      stitched.width == 192 && stitched.height == 800,
      "stitched dimensions remove duplicated overlap")
    let expected = full.cropping(to: CGRect(x: 0, y: 0, width: 192, height: 800))!
    let stitchedPixels = try pixels(stitched)
    let expectedPixels = try pixels(expected)
    check(stitchedPixels == expectedPixels, "stitching preserves pixel ordering")
    check(Stitcher.same(a, a), "end-of-scroll duplicate frame detection")
    let solid = try ImageProcessor.context(width: 192, height: 500)
    solid.setFillColor(NSColor.white.cgColor)
    solid.fill(CGRect(x: 0, y: 0, width: 192, height: 500))
    let white = solid.makeImage()!
    check(Stitcher.overlap(white, white) == nil, "ambiguous repeated patterns rejected")
    let redaction = Mark(
      tool: .redact, start: CGPoint(x: 30, y: 40), end: CGPoint(x: 90, y: 100), text: "",
      strength: 20, number: 1)
    let redacted = try ImageProcessor.render(white, marks: [redaction])
    let bytes = try pixels(redacted)
    let index = (60 * redacted.width + 50) * 4
    check(
      bytes[index] == 0 && bytes[index + 1] == 0 && bytes[index + 2] == 0
        && bytes[index + 3] == 255, "solid redaction replaces underlying pixels")
    let outside = (10 * redacted.width + 10) * 4
    check(bytes[outside] == 255, "redaction preserves outside region")
    let png = try Images.data(redacted)
    let roundtrip = root.appendingPathComponent("Redacted.png")
    try png.write(to: roundtrip)
    let encodedPixels = try pixels(Images.load(roundtrip)!)
    let redactedPixels = try pixels(redacted)
    check(encodedPixels == redactedPixels, "redaction survives flattened PNG export")
    let crop = Mark(
      tool: .crop, start: CGPoint(x: 10, y: 20), end: CGPoint(x: 110, y: 220), text: "",
      strength: 20, number: 1)
    let cropped = try ImageProcessor.render(white, marks: [crop])
    check(cropped.width == 100 && cropped.height == 200, "crop dimensions")
    let resized = try ImageProcessor.render(cropped, marks: [], width: 200)
    check(resized.width == 200 && resized.height == 400, "resize preserves aspect ratio")
    let styled = try ImageProcessor.beauty(
      cropped,
      style: BeautyStyle(
        enabled: true, padding: 20, radius: 12, shadow: 10, background: "Paper", aspect: "1:1",
        frame: true))
    check(
      styled.width == styled.height && styled.width >= 240,
      "beautification dimensions and aspect ratio")
    let history = HistoryService(directory: root.appendingPathComponent("History"))
    try await history.add(white)
    check(history.items.count == 1, "history stores internal image")
    let saved = root.appendingPathComponent("UserSaved.png")
    try Images.data(white).write(to: saved)
    let internalUserFile = history.directory.appendingPathComponent(UUID().uuidString + ".png")
    try Images.data(white).write(to: internalUserFile)
    history.reload()
    check(history.items.count == 1, "history ignores unowned PNGs even with UUID filenames")
    history.clean(days: 7, now: Date().addingTimeInterval(8 * 86400))
    check(history.items.isEmpty, "history retention removes expired captures")
    check(
      FileManager.default.fileExists(atPath: internalUserFile.path),
      "retention preserves user-saved files inside history directory")
    history.delete(HistoryItem(id: internalUserFile, date: .distantPast))
    check(
      FileManager.default.fileExists(atPath: internalUserFile.path),
      "explicit history deletion requires ownership metadata")
    check(
      FileManager.default.fileExists(atPath: saved.path),
      "history cleanup preserves user saved images")
    history.delete(HistoryItem(id: saved, date: .distantPast))
    check(
      FileManager.default.fileExists(atPath: saved.path),
      "history deletion rejects files outside owned directory")
    // OCR uses only a synthetic fixture, never the user's display or clipboard.
    let ocrContext = try ImageProcessor.context(width: 800, height: 200)
    ocrContext.setFillColor(NSColor.white.cgColor)
    ocrContext.fill(CGRect(x: 0, y: 0, width: 800, height: 200))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ocrContext, flipped: false)
    ("SnapKit local OCR 123" as NSString).draw(
      at: CGPoint(x: 30, y: 80),
      withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let recognized = try await OCRService.recognize(ocrContext.makeImage()!)
    check(
      recognized.contains("SnapKit") && recognized.contains("123"),
      "Vision OCR recognizes local synthetic fixture")
    let fixtureContext = try ImageProcessor.context(width: 1000, height: 6000)
    fixtureContext.setFillColor(NSColor.white.cgColor)
    fixtureContext.fill(CGRect(x: 0, y: 0, width: 1000, height: 6000))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: fixtureContext, flipped: false)
    for row in 0..<60 {
      let y = CGFloat(5900 - row * 95)
      fixtureContext.setFillColor(
        NSColor(calibratedRed: 0.15 + Double(row % 5) * 0.06, green: 0.3, blue: 0.55, alpha: 1)
          .cgColor)
      fixtureContext.fill(CGRect(x: 30, y: y - 10, width: CGFloat(8 + row * 7), height: 60))
      ("SnapKit fixture row \(row+1) — LOCAL TEST 12345" as NSString).draw(
        at: CGPoint(x: 80, y: y),
        withAttributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 27, weight: .medium),
          .foregroundColor: NSColor.black,
        ])
    }
    NSGraphicsContext.restoreGraphicsState()
    let textFixture = fixtureContext.makeImage()!
    let textA = textFixture.cropping(to: CGRect(x: 150, y: 400, width: 700, height: 1100))!
    for offset in [317, 392, 417, 520, 550, 607, 650, 719, 803] {
      let textB = textFixture.cropping(
        to: CGRect(x: 150, y: 400 + offset, width: 700, height: 1100))!
      check(
        Stitcher.overlap(textA, textB) == 1100 - offset,
        "repeated text matches exact displacement of \(offset) pixels")
    }
    // A page with a sticky header and footer must stitch back to exactly the original pixels.
    let page = textFixture.cropping(to: CGRect(x: 0, y: 0, width: 900, height: 4000))!
    func screen(_ offset: Int) throws -> CGImage {
      let frame = try ImageProcessor.context(width: 900, height: 800)
      frame.interpolationQuality = .none
      frame.draw(
        page.cropping(to: CGRect(x: 0, y: offset, width: 900, height: 660))!,
        in: CGRect(x: 0, y: 60, width: 900, height: 660))
      frame.setFillColor(NSColor.darkGray.cgColor)
      frame.fill(CGRect(x: 0, y: 720, width: 900, height: 80))
      frame.fill(CGRect(x: 0, y: 0, width: 900, height: 60))
      frame.setFillColor(NSColor.orange.cgColor)
      frame.fill(CGRect(x: 40, y: 745, width: 300, height: 30))
      frame.fill(CGRect(x: 500, y: 15, width: 200, height: 30))
      return frame.makeImage()!
    }
    var composer = ScrollComposer(first: try screen(0))
    var offset = 0
    for step in [250, 310, 40, 333, 12, 401] {
      offset += step
      let advanced = composer.add(try screen(offset))
      check(
        advanced == .appended(step),
        "sticky page advances exactly \(step) pixels")
    }
    let still = composer.add(try screen(offset))
    check(still == .unchanged, "unmoved frame is not appended")
    check(composer.height == 800 + offset, "sticky bars appear only once")
    let joined = try composer.image()
    let wanted = try ImageProcessor.context(width: 900, height: 800 + offset)
    wanted.interpolationQuality = .none
    let first = try screen(0)
    let final = try screen(offset)
    wanted.draw(
      first.cropping(to: CGRect(x: 0, y: 0, width: 900, height: 80))!,
      in: CGRect(x: 0, y: 720 + offset, width: 900, height: 80))
    wanted.draw(
      page.cropping(to: CGRect(x: 0, y: 0, width: 900, height: 660 + offset))!,
      in: CGRect(x: 0, y: 60, width: 900, height: 660 + offset))
    wanted.draw(
      final.cropping(to: CGRect(x: 0, y: 740, width: 900, height: 60))!,
      in: CGRect(x: 0, y: 0, width: 900, height: 60))
    let joinedPixels = try pixels(joined)
    let wantedPixels = try pixels(wanted.makeImage()!)
    check(joinedPixels == wantedPixels, "sticky page stitches back to the original pixels")
    var reversible = composer
    for target in [offset - 12, offset - 300, offset - 705] {
      let frame = try screen(target)
      _ = reversible.add(frame)
      check(reversible.height == 800 + target, "scrolling back trims to offset \(target)")
    }
    _ = reversible.add(try! screen(offset - 400))
    let resumed = try pixels(try reversible.image())
    var direct = ScrollComposer(first: try screen(0))
    for target in stride(from: 250, to: offset - 400, by: 250) { _ = direct.add(try! screen(target)) }
    _ = direct.add(try! screen(offset - 400))
    let expectedResume = try pixels(try direct.image())
    check(resumed == expectedResume, "scrolling down again after going back stitches cleanly")
    var early = ScrollComposer(first: try screen(400))
    _ = early.add(try screen(600))
    _ = early.add(try screen(400))
    check(early.height == 800, "scrolling back to the start leaves only the first frame")
    let above = early.add(try screen(250))
    check(
      above == .unchanged && early.height == 800, "scrolling above the start keeps the first frame")
    let after = early.add(try screen(520))
    check(after == .appended(120), "capture resumes after scrolling above the start")
    let preview = try composer.image(scaledToWidth: 300)
    check(preview.width == 300, "scroll preview scales to requested width")
    let jumped = composer.add(try screen(2800))
    check(
      jumped == .unreliable && composer.height == 800 + offset,
      "a jump without overlap is refused and keeps captured content")
    // A fixed sidebar inside the selection must not confuse alignment.
    func sidebar(_ offset: Int) throws -> CGImage {
      let frame = try ImageProcessor.context(width: 900, height: 800)
      frame.draw(
        page.cropping(to: CGRect(x: 0, y: offset, width: 900, height: 800))!,
        in: CGRect(x: 0, y: 0, width: 900, height: 800))
      frame.setFillColor(NSColor.white.cgColor)
      frame.fill(CGRect(x: 0, y: 0, width: 260, height: 800))
      frame.setFillColor(NSColor.black.cgColor)
      for row in 0..<9 { frame.fill(CGRect(x: 20, y: 40 + row * 80, width: 120 + row * 9, height: 14)) }
      return frame.makeImage()!
    }
    let sidebarOverlap = Stitcher.overlap(try sidebar(100), try sidebar(437))
    check(
      sidebarOverlap == 800 - 337,
      "static sidebar does not affect alignment")
    // Marks along the bottom edge, like rounded window corners, must not repeat down the image.
    func cornered(_ offset: Int) throws -> CGImage {
      let frame = try ImageProcessor.context(width: 900, height: 800)
      frame.draw(
        page.cropping(to: CGRect(x: 0, y: offset, width: 900, height: 800))!,
        in: CGRect(x: 0, y: 0, width: 900, height: 800))
      frame.setFillColor(NSColor.systemRed.cgColor)
      frame.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
      return frame.makeImage()!
    }
    var edged = ScrollComposer(first: try cornered(0))
    for target in [200, 400, 600] { _ = edged.add(try cornered(target)) }
    let edgedImage = try edged.image()
    let edgedPixels = try pixels(edgedImage)
    let marked = (0..<edgedImage.height).filter { row in
      let i = (row * edgedImage.width + 5) * 4
      return edgedPixels[i] > 200 && edgedPixels[i + 1] < 100
    }
    check(
      edged.height == 1400 && marked.allSatisfy { $0 >= 1370 },
      "bottom corner marks appear only at the end")
    let tall = try ImageProcessor.render(textFixture, marks: [], width: 1200)
    var timed = ScrollComposer(
      first: tall.cropping(to: CGRect(x: 0, y: 0, width: 1200, height: 1600))!)
    let nextFrame = tall.cropping(to: CGRect(x: 0, y: 700, width: 1200, height: 1600))!
    let timer = ContinuousClock()
    let timingStart = timer.now
    let timedOutcome = timed.add(nextFrame)
    print("BENCHMARK: scroll alignment 1200x1600 \(timingStart.duration(to: timer.now))")
    check(timedOutcome == .appended(700), "large frame aligns")
    let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
    let box = CGRect(x: 100, y: 100, width: 200, height: 100)
    check(
      SelectionGeometry.handle(at: CGPoint(x: 102, y: 198), in: box) == .topLeft
        && SelectionGeometry.handle(at: CGPoint(x: 200, y: 100), in: box) == .bottom
        && SelectionGeometry.handle(at: CGPoint(x: 200, y: 150), in: box) == nil,
      "selection handles hit test")
    check(
      SelectionGeometry.move(box, by: CGSize(width: -500, height: 900), in: bounds)
        == CGRect(x: 0, y: 500, width: 200, height: 100),
      "moving a selection keeps its size at screen edges")
    check(
      SelectionGeometry.resize(box, handle: .right, to: CGPoint(x: 40, y: 0), in: bounds)
        == CGRect(x: 40, y: 100, width: 60, height: 100),
      "dragging past the opposite edge flips the selection")
    check(
      SelectionGeometry.rect(
        from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 40), square: true, in: bounds)
        == CGRect(x: 10, y: 10, width: 100, height: 100), "Shift constrains to a square")
    let old = Data(#"{"save":true,"retention":30,"scrollLimit":12}"#.utf8)
    let migrated = try JSONDecoder().decode(Preferences.self, from: old)
    check(
      migrated.save && migrated.retention == 30 && migrated.scrollFrames == 60
        && migrated.workflows.count == 4,
      "older preferences keep stored values and gain new defaults")
    // Drive the real selection view with synthetic events; no window is shown.
    var result: CaptureSelection?
    let view = SelectionView(
      frame: CGRect(x: 0, y: 0, width: 1000, height: 700), screen: NSScreen.screens[0],
      kind: .region, allowsModeChange: true, captureOnRelease: false
    ) { result = $0 }
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
      NSEvent.mouseEvent(
        with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func key(_ code: UInt16) -> NSEvent {
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
        keyCode: code)!
    }
    func drag(_ from: CGPoint, _ to: CGPoint) {
      view.mouseDown(with: mouse(.leftMouseDown, from.x, from.y))
      view.mouseDragged(with: mouse(.leftMouseDragged, to.x, to.y))
      view.mouseUp(with: mouse(.leftMouseUp, to.x, to.y))
    }
    drag(CGPoint(x: 100, y: 200), CGPoint(x: 400, y: 500))
    check(
      view.selection == CGRect(x: 100, y: 200, width: 300, height: 300) && result == nil,
      "dragging draws an adjustable selection")
    drag(CGPoint(x: 400, y: 500), CGPoint(x: 500, y: 550))
    check(
      view.selection == CGRect(x: 100, y: 200, width: 400, height: 350),
      "corner handle resizes the selection")
    drag(CGPoint(x: 250, y: 300), CGPoint(x: 270, y: 280))
    check(
      view.selection == CGRect(x: 120, y: 180, width: 400, height: 350),
      "dragging inside moves the selection")
    view.keyDown(with: key(124))
    check(view.selection?.minX == 121, "arrow keys nudge the selection")
    view.keyDown(with: key(36))
    check(
      result?.kind == .region && result?.rect.size == CGSize(width: 400, height: 350),
      "Return confirms the selection with its mode")
    let automatic = Data(#"{"manualScroll":false}"#.utf8)
    let upgraded = try JSONDecoder().decode(Preferences.self, from: automatic)
    check(!upgraded.autoScroll, "scrolling capture starts manual, including after an upgrade")
    if CommandLine.arguments.contains("--fixture") {
      try Images.data(fixtureContext.makeImage()!).write(
        to: URL(fileURLWithPath: "build/tests/ScrollFixture.png"), options: .atomic)
    }
    let bigContext = try ImageProcessor.context(width: 4000, height: 3000)
    bigContext.setFillColor(NSColor.systemBlue.cgColor)
    bigContext.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
    let big = bigContext.makeImage()!
    let clock = ContinuousClock()
    let began = clock.now
    let bigStyled = try await ImageProcessor.beautify(big, style: BeautyStyle(enabled: true))
    let elapsed = began.duration(to: clock.now)
    check(bigStyled.width == 4128 && bigStyled.height == 3128, "12 megapixel presentation export")
    print("BENCHMARK: 12MP beautification \(elapsed)")
    do {
      _ = try ImageProcessor.context(width: 20000, height: 20000)
      check(false, "oversized image refused")
    } catch { check(true, "100 megapixel safety limit rejects excessive allocation") }
    check(
      Naming.name(
        template: String(repeating: "😀", count: 180), app: "", title: "", date: Date(), sequence: 0,
        prefix: "", suffix: ""
      ).utf8.count <= 180, "Unicode filenames stay within byte limit")
    if CommandLine.arguments.contains("--verify-ui-export") {
      guard let exported = Images.load(URL(fileURLWithPath: "build/tests/UIRedactionTest.png"))
      else { throw SnapError(message: "UI export fixture missing") }
      let data = try pixels(exported)
      let inside = (150 * exported.width + 200) * 4
      let outside = (150 * exported.width + 950) * 4
      check(
        exported.width == 1000 && exported.height == 6000, "UI export preserves full resolution")
      check(
        data[inside] == 0 && data[inside + 1] == 0 && data[inside + 2] == 0
          && data[inside + 3] == 255, "UI-selected redaction flattened into exported pixels")
      check(
        data[outside] == 255 && data[outside + 1] == 255 && data[outside + 2] == 255,
        "UI export preserves unedited background")
    }
    print("\(count) checks passed.")
  }
}
