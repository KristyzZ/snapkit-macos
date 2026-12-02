import AVFoundation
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
      migrated.save && migrated.retention == 30 && migrated.workflows.count == 4,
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
    let former = Data(#"{"save":true,"autoScroll":true,"scrollFrames":20}"#.utf8)
    let upgraded = try JSONDecoder().decode(Preferences.self, from: former)
    check(upgraded.save, "removed auto-scroll settings do not disturb the others")
    var started: [CaptureSelection] = []
    let scroller = SelectionView(
      frame: CGRect(x: 0, y: 0, width: 1000, height: 700), screen: NSScreen.screens[0],
      kind: .scrolling, allowsModeChange: true, captureOnRelease: false
    ) { if let value = $0 { started.append(value) } }
    func release(_ from: CGPoint, _ to: CGPoint) {
      scroller.mouseDown(with: mouse(.leftMouseDown, from.x, from.y))
      scroller.mouseDragged(with: mouse(.leftMouseDragged, to.x, to.y))
      scroller.mouseUp(with: mouse(.leftMouseUp, to.x, to.y))
    }
    release(CGPoint(x: 100, y: 100), CGPoint(x: 120, y: 110))
    check(started.isEmpty && scroller.selection == nil, "a tiny slip does not start scrolling")
    release(CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 500))
    check(
      started.count == 1 && started[0].kind == .scrolling
        && started[0].rect.size == CGSize(width: 400, height: 400),
      "releasing the drag starts scrolling capture")
    try await annotationChecks(white)
    try await captureToolChecks(root: root, textFixture: ocrContext.makeImage()!)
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
  @MainActor static func annotationChecks(_ white: CGImage) async throws {
    let page = CGRect(x: 0, y: 0, width: white.width, height: white.height)
    let box = Mark(
      tool: .rectangle, start: CGPoint(x: 20, y: 30), end: CGPoint(x: 120, y: 130), text: "",
      strength: 20, number: 0)
    check(
      box.contains(CGPoint(x: 21, y: 80), tolerance: 4, imageWidth: white.width)
        && !box.contains(CGPoint(x: 70, y: 80), tolerance: 4, imageWidth: white.width),
      "rectangles are picked by their outline, leaving the inside drawable")
    let line = Mark(
      tool: .arrow, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100), text: "",
      strength: 20, number: 0)
    check(
      line.contains(CGPoint(x: 52, y: 48), tolerance: 4, imageWidth: white.width)
        && !line.contains(CGPoint(x: 90, y: 10), tolerance: 4, imageWidth: white.width),
      "lines are picked along their length")
    check(
      box.moved(by: CGSize(width: 5, height: -5)).rect == CGRect(x: 25, y: 25, width: 100, height: 100),
      "moving an annotation keeps its size")
    check(
      box.resized(.box(.topRight), to: CGPoint(x: 150, y: 200), in: page).rect
        == CGRect(x: 20, y: 30, width: 130, height: 170),
      "a handle resizes a rectangle")
    check(
      line.resized(.end, to: CGPoint(x: 40, y: 10), in: page).end == CGPoint(x: 40, y: 10),
      "arrow ends move independently")
    let words = Mark(
      tool: .text, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 10, y: 10), text: "Hello",
      strength: 30, number: 0)
    let corner = CGPoint(
      x: words.start.x + words.textBounds.width * 2, y: words.start.y + words.textBounds.height * 2)
    let bigger = words.resized(.textSize, to: corner, in: page)
    check(
      bigger.strength == 60 && bigger.textBounds.height > words.textBounds.height * 1.7,
      "dragging the text handle changes the font size")

    let model = EditorModel(image: white)
    model.tool = .text
    model.textSize = 28
    model.startText(at: CGPoint(x: 20, y: 40))
    model.type("First")
    model.finishText()
    check(
      model.marks.count == 1 && model.marks[0].text == "First" && model.marks[0].strength == 28,
      "typed text becomes an annotation at the previewed size")
    let id = model.marks[0].id
    model.editText(id)
    model.type("Second")
    model.finishText()
    check(model.marks.count == 1 && model.marks[0].text == "Second", "placed text stays editable")
    model.undo()
    check(model.marks[0].text == "First", "undo restores the previous wording")
    model.redo()
    model.select(id)
    model.setTextSize(52)
    check(model.marks[0].strength == 52, "size controls change the selected text")
    model.startText(at: CGPoint(x: 60, y: 60))
    model.finishText()
    check(model.marks.count == 1, "empty text is discarded")
    model.begin()
    let original = model.marks[0]
    for step in 1...5 { model.replace(original.moved(by: CGSize(width: step * 10, height: 0))) }
    model.commit()
    model.undo()
    check(model.marks[0].start == original.start, "one drag undoes in one step")
    model.tool = .number
    for x in [20, 60, 100] { model.add(start: CGPoint(x: x, y: 150), end: CGPoint(x: x, y: 150)) }
    model.select(model.marks[1].id)
    model.deleteSelected()
    check(
      model.marks.filter { $0.tool == .number }.map(\.number) == [1, 2],
      "deleting a number renumbers the rest")
    model.tool = .rectangle
    check(
      model.add(start: CGPoint(x: 5, y: 5), end: CGPoint(x: 6, y: 6)) == nil,
      "stray clicks do not create invisible shapes")
    model.startText(at: CGPoint(x: 10, y: 100))
    model.type("Pending")
    let flat = await model.flattened()
    let flatPixels = try pixels(flat)
    let whitePixels = try pixels(white)
    check(
      model.editingID == nil && flatPixels != whitePixels,
      "export includes text that was still being typed")

    let suite = "SnapKitFonts." + UUID().uuidString
    let fonts = UserDefaults(suiteName: suite)!
    defer { fonts.removePersistentDomain(forName: suite) }
    check(
      Set(TextStyle.allCases.map { $0.font(24).fontName }).count == TextStyle.allCases.count,
      "every text style has its own installed typeface")
    let styled = EditorModel(image: white, defaults: fonts)
    check(styled.textStyle == .rounded, "text starts in the rounded typeface")
    styled.startText(at: CGPoint(x: 20, y: 40))
    styled.type("Font")
    styled.finishText()
    let rounded = try pixels(await styled.flattened())
    styled.select(styled.marks[0].id)
    styled.setTextStyle(.serif)
    let serif = try pixels(await styled.flattened())
    check(
      styled.marks[0].style == .serif && rounded != serif,
      "changing the typeface restyles selected text")
    styled.undo()
    check(styled.marks[0].style == .rounded, "a typeface change can be undone")
    check(
      EditorModel(image: white, defaults: fonts).textStyle == .serif,
      "the chosen typeface is remembered")

    // Annotations keep their place on the original when the picture is cropped.
    let redact = Mark(
      tool: .redact, start: CGPoint(x: 50, y: 50), end: CGPoint(x: 70, y: 70), text: "",
      strength: 20, number: 0)
    let crop = Mark(
      tool: .crop, start: CGPoint(x: 40, y: 40), end: CGPoint(x: 140, y: 140), text: "",
      strength: 20, number: 0)
    for marks in [[redact, crop], [crop, redact]] {
      let output = try ImageProcessor.render(white, marks: marks)
      let data = try pixels(output)
      let row = data.count / output.height
      check(
        output.width == 100 && data[20 * row + 20 * 4] == 0 && data[5 * row + 5 * 4] == 255,
        "redaction stays aligned with a crop made \(marks[0].tool == .crop ? "before" : "after") it")
    }
  }

  @MainActor static func captureToolChecks(root: URL, textFixture: CGImage) async throws {
    let canvas = try ImageProcessor.context(width: 200, height: 100)
    canvas.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    canvas.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    canvas.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    canvas.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
    let snapshot = ScreenSnapshot(
      image: canvas.makeImage()!, frame: CGRect(x: -100, y: 0, width: 100, height: 50))
    let part = snapshot.crop(CGRect(x: -50, y: 10, width: 25, height: 20))
    check(part?.width == 50 && part?.height == 40, "frozen crop maps points to pixels")
    check(
      snapshot.crop(CGRect(x: -10, y: 0, width: 40, height: 10)) == nil,
      "frozen crop rejects areas beyond its display")
    let red = snapshot.hex(x: 10, y: 10)
    let blue = snapshot.hex(x: 150, y: 10)
    check(
      red?.hasPrefix("#F") == true && blue?.hasSuffix("FF") == true && snapshot.hex(x: 200, y: 0) == nil,
      "pixel colors are reported as hex")
    check(
      NSColor(hex: "#12AB34")?.hexString == "#12AB34" && NSColor(hex: "nope") == nil,
      "hex colors round trip")

    var result: CaptureSelection?
    let view = SelectionView(
      frame: CGRect(x: 0, y: 0, width: 800, height: 600), screen: NSScreen.screens[0],
      kind: .region, allowsModeChange: true, captureOnRelease: false
    ) { result = $0 }
    func key(_ code: UInt16) -> NSEvent {
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false,
        keyCode: code)!
    }
    var oldPrefs = Preferences()
    oldPrefs.workflows = [Workflow(name: "Old", capture: .region), Workflow(name: "Kept", capture: .smart)]
    let encoded = String(decoding: try JSONEncoder().encode(oldPrefs), as: UTF8.self)
      .replacingOccurrences(of: "Region Capture", with: "Repeat Last Area")
    let migratedWorkflows = try JSONDecoder().decode(Preferences.self, from: Data(encoded.utf8))
    check(
      migratedWorkflows.workflows.map(\.capture) == [.region, .smart],
      "workflows saved with the removed Repeat mode keep working as Region")
    var extracted: [CaptureSelection] = []
    let reader = SelectionView(
      frame: CGRect(x: 0, y: 0, width: 1000, height: 700), screen: NSScreen.screens[0],
      kind: .text, allowsModeChange: true, captureOnRelease: false
    ) { if let value = $0 { extracted.append(value) } }
    func sweep(_ from: CGPoint, _ to: CGPoint) {
      reader.mouseDown(with: NSEvent.mouseEvent(
        with: .leftMouseDown, location: from, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
      reader.mouseDragged(with: NSEvent.mouseEvent(
        with: .leftMouseDragged, location: to, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
      reader.mouseUp(with: NSEvent.mouseEvent(
        with: .leftMouseUp, location: to, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
    }
    sweep(CGPoint(x: 100, y: 100), CGPoint(x: 103, y: 104))
    check(extracted.isEmpty, "a tiny drag does not extract text")
    sweep(CGPoint(x: 100, y: 100), CGPoint(x: 400, y: 160))
    check(
      extracted.count == 1 && extracted[0].kind == .text,
      "releasing the drag extracts text without a Capture button")

    let old = Data(#"{"shortcuts":{"Region Capture":19}}"#.utf8)
    let upgraded = try JSONDecoder().decode(Preferences.self, from: old)
    check(
      upgraded.shortcuts["Screen Recording"] == 15 && upgraded.freezeScreen
        && upgraded.searchableHistory,
      "upgrades gain the recording shortcut and new defaults")
    let taken = try JSONDecoder().decode(
      Preferences.self, from: Data(#"{"shortcuts":{"Region Capture":15}}"#.utf8))
    check(
      taken.shortcuts["Screen Recording"] == nil, "an upgrade never takes over a key already in use")
    var cleared = Preferences()
    cleared.shortcuts.removeValue(forKey: "Screen Recording")
    let reloaded = try JSONDecoder().decode(
      Preferences.self, from: JSONEncoder().encode(cleared))
    check(reloaded.shortcuts["Screen Recording"] == nil, "a removed shortcut stays removed")

    let pinned = PinPanel.size(
      for: textFixture, scale: 2, within: CGSize(width: 400, height: 300))
    check(
      pinned.width <= 200 && pinned.height <= 180
        && abs(pinned.width / pinned.height - 4) < 0.1, "pinned pictures fit the screen and keep shape")

    let history = HistoryService(directory: root.appendingPathComponent("Search"))
    try await history.add(textFixture, source: "Notes")
    history.indexMissing()
    await history.indexTask?.value
    let item = history.items[0]
    check(
      history.matches(item, "snapkit") && history.matches(item, "notes")
        && !history.matches(item, "zebra"), "history is searchable by app and recognized text")
    let sidecar = item.id.deletingPathExtension().appendingPathExtension("ocr")
    check(
      HistoryService(directory: history.directory).texts[item.id] != nil,
      "recognized text is kept between launches")
    history.removeTextIndex()
    check(
      !FileManager.default.fileExists(atPath: sidecar.path) && history.items.count == 1,
      "turning search off deletes the text and keeps captures")
    let outside = root.appendingPathComponent("Outside.txt")
    try "private".write(to: outside, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: sidecar, withDestinationURL: outside)
    history.reload()
    check(history.texts[item.id] == nil, "linked text files are never read")
    history.delete(item)
    check(
      !FileManager.default.fileExists(atPath: sidecar.path)
        && FileManager.default.fileExists(atPath: outside.path),
      "deleting a capture removes its text without following links")

    let config = CaptureService.recordingConfiguration(
      source: CGRect(x: 0, y: 0, width: 301, height: 201), scale: 1)
    check(
      config.width == 300 && config.height == 200 && !config.capturesAudio && config.showsCursor,
      "recording uses even dimensions without audio")
    check(
      RecordingSession.codec(width: 1920, height: 1080) == .h264
        && RecordingSession.codec(width: 5120, height: 2880) == .hevc,
      "large recordings use a codec that supports them")
    check(
      GIFExporter.frameRate(duration: 5) == 10 && GIFExporter.frameRate(duration: 60) == 5,
      "long GIFs use fewer frames per second")
    let movie = root.appendingPathComponent("Synthetic.mp4")
    try await video(movie, size: CGSize(width: 1200, height: 600), seconds: [0, 0.5, 1], end: 1.5)
    let gif = root.appendingPathComponent("Synthetic.gif")
    try await GIFExporter.export(movie, to: gif)
    let source = CGImageSourceCreateWithURL(gif as CFURL, nil)!
    let first = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    check(
      CGImageSourceGetCount(source) == 15 && first.width == 800 && first.height == 400,
      "GIF export produces bounded frames")
    try movingContentChecks()
    try repeatingListChecks()
    try smartCaptureChecks()
    try await trimChecks(root: root)
    try desktopChecks()
    let long = root.appendingPathComponent("Long.mp4")
    try await video(long, size: CGSize(width: 64, height: 64), seconds: [0, 60], end: 61)
    do {
      try await GIFExporter.export(long, to: root.appendingPathComponent("Long.gif"))
      check(false, "overlong GIF refused")
    } catch { check(true, "GIF export refuses recordings over a minute") }
  }

  /// A dark video grid, like a streaming site, where some previews keep playing while scrolling.
  @MainActor static func movingContentChecks() throws {
    let width = 1560
    let view = 990
    let pageHeight = 6000
    var seed: UInt64 = 7
    func random(_ limit: Int) -> Int {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Int((seed >> 33) % UInt64(limit))
    }
    func fill(_ context: CGContext, _ rect: CGRect, _ gray: CGFloat, height: Int) {
      context.setFillColor(CGColor(gray: gray, alpha: 1))
      context.fill(
        CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    func art(_ context: CGContext, _ tile: CGRect, height: Int) {
      for _ in 0..<60 {
        let w = 20 + random(120)
        let h = 10 + random(70)
        fill(
          context,
          CGRect(
            x: Int(tile.minX) + random(Int(tile.width) - w),
            y: Int(tile.minY) + random(Int(tile.height) - h), width: w, height: h),
          CGFloat(random(100)) / 100, height: height)
      }
    }
    let page = try ImageProcessor.context(width: width, height: pageHeight)
    fill(page, CGRect(x: 0, y: 0, width: width, height: pageHeight), 0.06, height: pageHeight)
    var tiles: [(rect: CGRect, column: Int, row: Int)] = []
    for row in 0..<13 {
      for column in 0..<3 {
        let tile = CGRect(x: 30 + column * 510, y: 40 + row * 450, width: 480, height: 270)
        tiles.append((tile, column, row))
        art(page, tile, height: pageHeight)
        for line in 0..<3 {
          fill(
            page,
            CGRect(
              x: Int(tile.minX) + 60, y: Int(tile.maxY) + 18 + line * 34,
              width: 150 + random(260), height: 14), 0.8, height: pageHeight)
        }
      }
    }
    let full = page.makeImage()!
    /// The viewport at one scroll position, with the outer columns' previews showing new content.
    func frame(_ offset: Int, animated columns: Set<Int>) throws -> CGImage {
      let context = try ImageProcessor.context(width: width, height: view)
      context.draw(
        full.cropping(to: CGRect(x: 0, y: offset, width: width, height: view))!,
        in: CGRect(x: 0, y: 0, width: width, height: view))
      for tile in tiles where tile.row % 2 == 1 && columns.contains(tile.column) {
        let moved = tile.rect.offsetBy(dx: 0, dy: CGFloat(-offset))
        if moved.maxY > 0 && moved.minY < CGFloat(view) {
          context.saveGState()
          context.clip(
            to: CGRect(
              x: moved.minX, y: CGFloat(view) - moved.maxY, width: moved.width, height: moved.height))
          art(context, moved, height: view)
          context.restoreGState()
        }
      }
      return context.makeImage()!
    }
    for (name, columns) in [("one playing preview", Set([0])), ("two playing previews", Set([0, 2]))] {
      var composer = ScrollComposer(first: try frame(0, animated: columns))
      var lost = 0
      var offset = 0
      for step in [90, 140, 210, 60, 330, 180, 250, 120, 400, 160, 75, 290] {
        offset += step
        let outcome = composer.add(try frame(offset, animated: columns))
        if outcome != .appended(step) {
          lost += 1
        }
      }
      check(lost == 0 && composer.height == view + offset, "scrolling follows a page with \(name)")
      let back = composer.add(try frame(offset - 200, animated: columns))
      check(back == .rewound(200), "scrolling back is followed with \(name)")
    }
    var still = ScrollComposer(first: try frame(0, animated: [0, 2]))
    let replay = try frame(0, animated: [0, 2])
    _ = still.add(replay)
    check(still.height == view, "playing previews alone add nothing")
    let clock = ContinuousClock()
    let first = try frame(400, animated: [0])
    let second = try frame(640, animated: [0])
    var timed = ScrollComposer(first: first)
    let began = clock.now
    for _ in 0..<5 {
      _ = timed.add(second)
      _ = timed.add(first)
    }
    print("BENCHMARK: ten alignments 1560x990 \(began.duration(to: clock.now))")
  }

  /// A list whose rows nearly repeat, with a playing box, tempts stitching across gaps.
  @MainActor static func repeatingListChecks() throws {
    let width = 1000
    let view = 1040
    func frame(_ offset: Int, seed: Int) throws -> CGImage {
      let context = try ImageProcessor.context(width: width, height: view)
      NSGraphicsContext.saveGraphicsState()
      defer { NSGraphicsContext.restoreGraphicsState() }
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      NSColor.white.setFill()
      CGRect(x: 0, y: 0, width: width, height: view).fill()
      for row in 0..<120 {
        let y = view - 120 - row * 88 + offset - 44
        guard y > -88 && y < view else { continue }
        NSColor(calibratedHue: CGFloat(row % 11) / 11, saturation: 0.5, brightness: 0.8, alpha: 1)
          .setFill()
        CGRect(x: 20, y: y, width: 60 + (row * 106) % 380, height: 44).fill()
        ("Synthetic scroll row \(row + 1)" as NSString).draw(
          at: CGPoint(x: 500, y: y + 4),
          withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 30, weight: .medium),
            .foregroundColor: NSColor.black,
          ])
      }
      for box in 0..<12 {
        let top = box * 960 + 300 - offset
        let area = CGRect(x: 720, y: view - 120 - top - 340, width: 280, height: 340)
        NSColor.black.setFill()
        area.intersection(CGRect(x: 0, y: 0, width: width, height: view - 120)).fill()
        for index in 0..<40 {
          NSColor(white: CGFloat((index * 37 + seed * 53) % 80 + 20) / 100, alpha: 1).setFill()
          CGRect(
            x: 720 + CGFloat((index * 71 + seed * 29) % 220),
            y: area.minY + CGFloat((index * 43 + seed * 61) % 320), width: 60, height: 22
          ).intersection(CGRect(x: 0, y: 0, width: width, height: view - 120)).fill()
        }
      }
      NSColor.darkGray.setFill()
      CGRect(x: 0, y: view - 120, width: width, height: 120).fill()
      return context.makeImage()!
    }
    let first = try frame(0, seed: 1)
    var wrong: [Int] = []
    for (seed, jump) in stride(from: 900, through: 3600, by: 44).enumerated() {
      var composer = ScrollComposer(first: first)
      if composer.add(try frame(jump, seed: seed + 2)) != .unreliable { wrong.append(jump) }
    }
    check(wrong.isEmpty, "gaps in a repeating list are never stitched over \(wrong)")
    var idle = ScrollComposer(first: first)
    let outcomes = try (2..<8).map { idle.add(try frame(0, seed: $0)) }
    check(
      outcomes.allSatisfy { $0 == .unchanged } && idle.height == view,
      "a playing box on a still page is not reported as lost")
    var moving = ScrollComposer(first: first)
    var missed: [Int] = []
    var offset = 0
    for (seed, step) in [200, 200, 400, 120, 300, 88, 176, 500, 200, 60].enumerated() {
      offset += step
      if moving.add(try frame(offset, seed: seed + 2)) != .appended(step) { missed.append(step) }
    }
    check(missed.isEmpty, "a repeating list with a playing box is followed exactly \(missed)")
  }

  /// Blocks found in the picture itself, for apps that describe nothing smaller than a window.
  @MainActor static func smartCaptureChecks() throws {
    let width = 1000
    let height = 700
    let context = try ImageProcessor.context(width: width, height: height)
    func fill(_ rect: CGRect, _ gray: CGFloat) {
      context.setFillColor(CGColor(gray: gray, alpha: 1))
      context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    fill(CGRect(x: 0, y: 0, width: width, height: height), 0.15)
    let window = CGRect(x: 100, y: 50, width: 800, height: 600)
    fill(window, 0.97)
    fill(CGRect(x: 100, y: 50, width: 180, height: 600), 0.88)
    for row in 0..<6 {
      fill(CGRect(x: 120, y: 120 + row * 40, width: 110 - (row % 3) * 20, height: 12), 0.35)
    }
    let card = CGRect(x: 340, y: 100, width: 300, height: 200)
    fill(card.insetBy(dx: -1.5, dy: -1.5), 0.6)
    fill(card, 1)
    for line in 0..<5 {
      fill(CGRect(x: 360, y: 130 + line * 30, width: 260 - (line % 2) * 90, height: 12), 0.2)
    }
    let picture = CGRect(x: 340, y: 360, width: 520, height: 240)
    fill(picture, 0.45)
    for index in 0..<30 {
      fill(
        CGRect(x: 350 + (index * 53) % 480, y: 372 + (index * 37) % 200, width: 40, height: 26),
        CGFloat((index * 17) % 90 + 5) / 100)
    }
    let clock = ContinuousClock()
    let began = clock.now
    let regions = VisualRegions(image: context.makeImage()!, size: CGSize(width: width, height: height))
    print("BENCHMARK: visual blocks for 1000x700 points \(began.duration(to: clock.now))")
    let onText = regions.regions(at: CGPoint(x: 400, y: 136), within: window)
    check(
      !onText.isEmpty && onText.allSatisfy { window.contains($0) && $0 != window }
        && onText[0].area < card.area,
      "blocks under the pointer are smaller than the window, smallest first")
    check(
      zip(onText, onText.dropFirst()).allSatisfy { $0.area <= $1.area },
      "blocks are ordered from small to large")
    let onPicture = regions.regions(at: CGPoint(x: 500, y: 480), within: window)
    check(
      onPicture.contains { VisualRegions.overlap($0, picture) > 0.85 },
      "a picture is found as one block")
    let sidebar = regions.regions(at: CGPoint(x: 150, y: 124), within: window)
    check(
      !sidebar.isEmpty && sidebar.allSatisfy { $0.maxX < card.minX },
      "blocks do not run across from the sidebar into the content")

    let lookup = SmartCrop.Lookup(elements: [CGRect(x: 110, y: 60, width: 780, height: 580)], window: window)
    let merged = SmartCrop.merge(lookup, visual: onPicture)
    check(
      merged.first.map { $0.area < window.area * 0.5 } == true && merged.last == window,
      "a large described area is refined by blocks from the picture")
    let described = SmartCrop.Lookup(
      elements: [CGRect(x: 400, y: 100, width: 120, height: 40), CGRect(x: 380, y: 90, width: 400, height: 300)],
      window: window)
    let kept = SmartCrop.merge(described, visual: onPicture)
    check(
      kept.first == described.elements[0] && kept.count == 3,
      "small described elements are used as they are")
    check(SmartCrop.merge(SmartCrop.Lookup(), visual: onPicture).isEmpty, "nothing under the pointer gives no choices")
  }

  static func trimChecks(root: URL) async throws {
    let duration = CMTime(seconds: 4, preferredTimescale: 600)
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
    let middle = VideoTrimmer.range(start: time(1), end: time(3), duration: duration)
    check(middle?.start == time(1) && middle?.duration == time(2), "trim keeps the chosen part")
    check(
      VideoTrimmer.range(start: .invalid, end: .invalid, duration: duration) == nil
        && VideoTrimmer.range(start: time(2), end: time(2), duration: duration) == nil,
      "trimming nothing or everything writes no file")
    check(
      VideoTrimmer.range(start: .invalid, end: time(3), duration: duration)?.start == .zero,
      "either end can be trimmed alone")
    let source = root.appendingPathComponent("Full.mp4")
    try await video(
      source, size: CGSize(width: 320, height: 240), seconds: [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5],
      end: 4)
    let original = try Data(contentsOf: source)
    let output = root.appendingPathComponent("Full-trimmed.mp4")
    try await VideoTrimmer.trim(source, to: output, range: middle!)
    let kept = try await AVURLAsset(url: output).load(.duration).seconds
    check(abs(kept - 2) < 0.1, "trimmed video has the chosen length")
    let unchanged = try Data(contentsOf: source)
    check(unchanged == original, "trimming preserves the original recording")
  }

  @MainActor static func desktopChecks() throws {
    func solid(_ width: Int, _ height: Int, _ red: CGFloat, _ blue: CGFloat) throws -> CGImage {
      let context = try ImageProcessor.context(width: width, height: height)
      context.setFillColor(CGColor(srgbRed: red, green: 0, blue: blue, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      return context.makeImage()!
    }
    // A sharp 200 × 100 display with a smaller, lower one to its right.
    let left = ScreenSnapshot(
      image: try solid(400, 200, 1, 0), frame: CGRect(x: 0, y: 0, width: 200, height: 100))
    let right = ScreenSnapshot(
      image: try solid(100, 60, 0, 1), frame: CGRect(x: 200, y: 40, width: 100, height: 60))
    let desktop = FrozenDesktop(screens: [left, right])
    let whole = desktop.crop(CGRect(x: 0, y: 0, width: 300, height: 100))!
    check(whole.width == 600 && whole.height == 200, "both displays join at the sharper density")
    let data = try pixels(whole)
    let row = data.count / whole.height
    func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(data[(y * row + x * 4)..<(y * row + x * 4 + 4)]) }
    check(
      pixel(100, 100)[0] > 200 && pixel(500, 150)[2] > 200 && pixel(500, 20)[3] == 0,
      "each display lands in place and uncovered space stays clear")
    let straddling = desktop.crop(CGRect(x: 150, y: 50, width: 100, height: 40))!
    check(
      straddling.width == 200 && straddling.height == 80, "an area can straddle two displays")
    check(desktop.crop(CGRect(x: 600, y: 0, width: 10, height: 10)) == nil, "areas off every display are refused")


    // Two real selection views standing in for two side-by-side displays.
    let main = NSScreen.screens[0]
    let first = main.frame
    let second = first.offsetBy(dx: first.width, dy: 0)
    var result: CaptureSelection?
    let pair = [first, second].map { frame in
      SelectionView(
        frame: CGRect(origin: .zero, size: frame.size), screen: main, kind: .region,
        allowsModeChange: true, captureOnRelease: false, displays: [first, second],
        ownFrame: frame
      ) { result = $0 }
    }
    for view in pair {
      view.becameActive = { active in pair.filter { $0 !== active }.forEach { $0.deactivate() } }
      view.changed = { active in pair.filter { $0 !== active }.forEach { $0.mirror(active) } }
    }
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
    let start = first.width - 100
    pair[0].mouseDown(with: mouse(.leftMouseDown, start, 100))
    pair[0].mouseDragged(with: mouse(.leftMouseDragged, first.width + 150, 300))
    pair[0].mouseUp(with: mouse(.leftMouseUp, first.width + 150, 300))
    check(
      pair[0].selection == CGRect(x: start, y: 100, width: 250, height: 200),
      "a drag continues onto the next display")
    check(
      pair[1].selection == CGRect(x: -100, y: 100, width: 250, height: 200),
      "the next display shows its part of the selection")
    // The far edge is now adjusted from the second display.
    pair[1].mouseDown(with: mouse(.leftMouseDown, 150, 300))
    pair[1].mouseDragged(with: mouse(.leftMouseDragged, 200, 350))
    pair[1].mouseUp(with: mouse(.leftMouseUp, 200, 350))
    check(
      pair[0].selection == CGRect(x: start, y: 100, width: 300, height: 250),
      "either display can adjust the shared selection")
    pair[1].keyDown(with: key(36))
    check(result?.rect.width == 300, "confirming returns the whole selection")
    pair[0].keyDown(with: key(0))
    pair[0].keyDown(with: key(36))
    check(
      result?.rect.size == CGSize(width: first.width * 2, height: first.height),
      "A selects every display")
  }

  static func video(_ url: URL, size: CGSize, seconds: [Double], end: Double) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height),
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width),
        kCVPixelBufferHeightKey as String: Int(size.height),
      ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? SnapError(message: "writer") }
    writer.startSession(atSourceTime: .zero)
    for (index, second) in seconds.enumerated() {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var buffer: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
      CVPixelBufferLockBaseAddress(buffer!, [])
      memset(
        CVPixelBufferGetBaseAddress(buffer!), Int32(60 + index * 70),
        CVPixelBufferGetDataSize(buffer!))
      CVPixelBufferUnlockBaseAddress(buffer!, [])
      adaptor.append(buffer!, withPresentationTime: CMTime(seconds: second, preferredTimescale: 600))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: 600))
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? SnapError(message: "writer") }
  }
}
