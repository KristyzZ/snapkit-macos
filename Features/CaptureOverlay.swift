import AppKit

@MainActor final class CapturePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
@MainActor final class SelectionOverlay {
  private var panels: [NSPanel] = []
  private var cancellation: CaptureCancellation?
  private var continuation: CheckedContinuation<CGRect?, Never>?
  func select(kind: CaptureKind) async -> CGRect? {
    await withCheckedContinuation { continuation in
      self.continuation = continuation
      let cancellation = CaptureCancellation { [weak self] in self?.finish(nil) }
      self.cancellation = cancellation
      cancellation.start()
      NSApp.activate(ignoringOtherApps: true)
      for screen in NSScreen.screens {
        let panel = CapturePanel(
          contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.acceptsMouseMovedEvents = true
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = SelectionView(
          frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, kind: kind
        ) { [weak self] rect in self?.finish(rect) }
        panel.contentView = view
        panels.append(panel)
        panel.orderFrontRegardless()
        if screen.frame.contains(NSEvent.mouseLocation) {
          panel.makeKey()
          panel.makeFirstResponder(view)
        }
      }
    }
  }
  func finish(_ rect: CGRect?) {
    guard let continuation else { return }
    self.continuation = nil
    cancellation?.stop()
    cancellation = nil
    panels.forEach { $0.orderOut(nil) }
    panels.removeAll()
    continuation.resume(returning: rect)
  }
}
@MainActor final class SelectionView: NSView {
  let screen: NSScreen
  let kind: CaptureKind
  let done: (CGRect?) -> Void
  var locked = false
  var selection: CGRect?
  var start: CGPoint?
  var moving: CGRect?
  var resizing = false
  var candidates: [CGRect] = []
  var index = 0
  override var acceptsFirstResponder: Bool { true }
  init(frame: CGRect, screen: NSScreen, kind: CaptureKind, done: @escaping (CGRect?) -> Void) {
    self.screen = screen
    self.kind = kind
    self.done = done
    super.init(frame: frame)
    update(at: NSEvent.mouseLocation)
    addTrackingArea(
      NSTrackingArea(
        rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self))
  }
  required init?(coder: NSCoder) { fatalError() }
  func local(_ quartz: CGRect) -> CGRect {
    Coordinates.quartz(quartz).offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
  }
  func global(_ local: CGRect) -> CGRect {
    Coordinates.quartz(local.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
  }
  func update(at point: CGPoint) {
    guard kind == .smart || kind == .window else { return }
    candidates = SmartCrop.candidates(
      at: CGPoint(x: point.x, y: Coordinates.top - point.y), windowsOnly: kind == .window)
    index = 0
    selection = candidates.first.map(local)
    needsDisplay = true
  }
  private func focusSelection() {
    if window?.isKeyWindow != true { window?.makeKey() }
    if window?.firstResponder !== self { window?.makeFirstResponder(self) }
  }
  override func cancelOperation(_ sender: Any?) { done(nil) }
  override func mouseMoved(with event: NSEvent) {
    focusSelection()
    if start == nil && !locked { update(at: NSEvent.mouseLocation) }
  }
  override func mouseDown(with event: NSEvent) {
    focusSelection()
    let point = convert(event.locationInWindow, from: nil)
    start = point
    resizing = selection.map { abs(point.x - $0.maxX) < 14 && abs(point.y - $0.minY) < 14 } ?? false
    moving = !resizing && selection?.contains(point) == true ? selection : nil
    if moving == nil && !resizing { selection = CGRect(origin: point, size: .zero) }
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start else { return }
    let p = convert(event.locationInWindow, from: nil)
    if let moving {
      selection = moving.offsetBy(dx: p.x - start.x, dy: p.y - start.y).intersection(bounds)
    } else if resizing, let old = selection {
      selection = CGRect(
        x: old.minX, y: min(p.y, old.maxY - 2), width: max(2, p.x - old.minX),
        height: max(2, old.maxY - p.y)
      ).intersection(bounds)
    } else {
      selection = CGRect(
        x: min(start.x, p.x), y: min(start.y, p.y), width: abs(start.x - p.x),
        height: abs(start.y - p.y)
      ).intersection(bounds)
    }
    locked = true
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    let clicked = start.map { hypot(p.x - $0.x, p.y - $0.y) < 3 } ?? false
    start = nil
    if clicked && moving != nil { confirm() }
    moving = nil
  }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 53: cancelOperation(nil)
    case 36, 76: confirm()
    case 48:
      if !candidates.isEmpty {
        index = (index + 1) % candidates.count
        selection = local(candidates[index])
        needsDisplay = true
      }
    case 49:
      locked = false
      update(at: NSEvent.mouseLocation)
    case 123, 124, 125, 126:
      locked = true
      let delta: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
      selection = selection?.offsetBy(
        dx: event.keyCode == 123 ? -delta : event.keyCode == 124 ? delta : 0,
        dy: event.keyCode == 125 ? -delta : event.keyCode == 126 ? delta : 0
      ).intersection(bounds)
      needsDisplay = true
    default: break
    }
  }
  func confirm() {
    if let selection, selection.width > 2, selection.height > 2 { done(global(selection)) }
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.black.withAlphaComponent(0.32).setFill()
    bounds.fill()
    if let rect = selection {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current?.compositingOperation = .clear
      rect.fill()
      NSGraphicsContext.restoreGraphicsState()
      NSColor.white.setStroke()
      let path = NSBezierPath(rect: rect)
      path.lineWidth = 1.5
      path.stroke()
      NSColor.controlAccentColor.setFill()
      for p in [
        CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
        CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
      ] {
        NSBezierPath(
          roundedRect: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8), xRadius: 2, yRadius: 2
        ).fill()
      }
      let size = "\(Int(rect.width)) × \(Int(rect.height)) pt"
      size.draw(
        at: CGPoint(x: rect.minX + 8, y: rect.maxY + 8),
        withAttributes: [
          .foregroundColor: NSColor.white,
          .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
        ])
    }
    let hint =
      "Drag to select • Drag inside to move • Bottom-right handle to resize • Enter to capture • Tab for parent • Esc to cancel"
    hint.draw(
      at: CGPoint(x: 24, y: 24),
      withAttributes: [
        .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 12, weight: .medium),
      ])
  }
}
