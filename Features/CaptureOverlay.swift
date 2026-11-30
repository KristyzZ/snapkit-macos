import AppKit
import SwiftUI

struct CaptureSelection {
  let rect: CGRect
  let kind: CaptureKind
}

/// Pure selection math in view coordinates (origin bottom-left).
enum SelectionGeometry {
  enum Handle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    func point(in rect: CGRect) -> CGPoint {
      CGPoint(
        x: movesLeft ? rect.minX : movesRight ? rect.maxX : rect.midX,
        y: movesBottom ? rect.minY : movesTop ? rect.maxY : rect.midY)
    }
  }
  static func handle(at point: CGPoint, in rect: CGRect, tolerance: CGFloat = 10) -> Handle? {
    // Corners come first so that they win on small selections.
    let order: [Handle] = [
      .topLeft, .topRight, .bottomRight, .bottomLeft, .top, .right, .bottom, .left,
    ]
    return order.first {
      let p = $0.point(in: rect)
      return abs(point.x - p.x) <= tolerance && abs(point.y - p.y) <= tolerance
    }
  }
  static func rect(from a: CGPoint, to b: CGPoint, square: Bool, in bounds: CGRect) -> CGRect {
    var end = b
    if square {
      let side = max(abs(b.x - a.x), abs(b.y - a.y))
      end = CGPoint(x: a.x + (b.x < a.x ? -side : side), y: a.y + (b.y < a.y ? -side : side))
    }
    return CGRect(
      x: min(a.x, end.x), y: min(a.y, end.y), width: abs(a.x - end.x), height: abs(a.y - end.y)
    ).intersection(bounds).integral
  }
  /// Dragging a handle past the opposite edge flips the selection instead of collapsing it.
  static func resize(_ rect: CGRect, handle: Handle, to point: CGPoint, in bounds: CGRect) -> CGRect
  {
    var left = rect.minX
    var right = rect.maxX
    var bottom = rect.minY
    var top = rect.maxY
    if handle.movesLeft { left = point.x }
    if handle.movesRight { right = point.x }
    if handle.movesBottom { bottom = point.y }
    if handle.movesTop { top = point.y }
    return CGRect(
      x: min(left, right), y: min(bottom, top), width: max(1, abs(right - left)),
      height: max(1, abs(top - bottom))
    ).intersection(bounds).integral
  }
  /// Moving keeps the size and stops at the screen edge.
  static func move(_ rect: CGRect, by delta: CGSize, in bounds: CGRect) -> CGRect {
    CGRect(
      x: min(max(rect.minX + delta.width, bounds.minX), bounds.maxX - rect.width),
      y: min(max(rect.minY + delta.height, bounds.minY), bounds.maxY - rect.height),
      width: rect.width, height: rect.height
    ).integral
  }
}

@MainActor final class CapturePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}
@MainActor final class SelectionOverlay {
  private var panels: [NSPanel] = []
  private var views: [SelectionView] = []
  private var cancellation: CaptureCancellation?
  private var continuation: CheckedContinuation<CaptureSelection?, Never>?
  func select(kind: CaptureKind, allowsModeChange: Bool, captureOnRelease: Bool) async
    -> CaptureSelection?
  {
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
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = SelectionView(
          frame: CGRect(origin: .zero, size: screen.frame.size), screen: screen, kind: kind,
          allowsModeChange: allowsModeChange && CaptureKind.selectable.contains(kind),
          captureOnRelease: captureOnRelease
        ) { [weak self] result in self?.finish(result) }
        view.becameActive = { [weak self] active in
          self?.views.filter { $0 !== active }.forEach { $0.deactivate(kind: active.kind) }
        }
        panel.contentView = view
        panels.append(panel)
        views.append(view)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if screen.frame.contains(NSEvent.mouseLocation) {
          panel.makeKey()
          panel.makeFirstResponder(view)
          view.activate(at: NSEvent.mouseLocation)
        }
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.16
          panel.animator().alphaValue = 1
        }
      }
    }
  }
  func finish(_ result: CaptureSelection?) {
    guard let continuation else { return }
    self.continuation = nil
    cancellation?.stop()
    cancellation = nil
    panels.forEach { $0.orderOut(nil) }
    panels.removeAll()
    views.removeAll()
    NSCursor.arrow.set()
    continuation.resume(returning: result)
  }
}

@MainActor final class SelectionToolbarModel: ObservableObject {
  @Published var kind: CaptureKind
  @Published var hasSelection = false
  let allowsModeChange: Bool
  var choose: (CaptureKind) -> Void = { _ in }
  var capture: () -> Void = {}
  var cancel: () -> Void = {}
  init(kind: CaptureKind, allowsModeChange: Bool) {
    self.kind = kind
    self.allowsModeChange = allowsModeChange
  }
}
struct SelectionToolbar: View {
  @ObservedObject var model: SelectionToolbarModel
  var detects: Bool { model.kind == .smart || model.kind == .window }
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        Button(action: model.cancel) {
          Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
            .frame(width: 28, height: 28).background(.primary.opacity(0.12), in: Circle())
            .contentShape(Circle())
        }.buttonStyle(.plain).help("Cancel (Esc)").accessibilityLabel("Cancel")
        Divider().frame(height: 26).padding(.horizontal, 4)
        if model.allowsModeChange {
          ForEach(CaptureKind.selectable) { kind in
            Button {
              model.choose(kind)
            } label: {
              VStack(spacing: 3) {
                Image(systemName: kind.symbol).font(.system(size: 16)).frame(height: 18)
                Text(kind.shortName).font(.system(size: 10, weight: .medium))
              }
              .frame(width: 54, height: 42)
              .background(
                .primary.opacity(model.kind == kind ? 0.18 : 0),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
              )
              .contentShape(Rectangle())
            }.buttonStyle(.plain).help(kind.rawValue)
              .accessibilityAddTraits(model.kind == kind ? .isSelected : [])
          }
        } else {
          Label(model.kind.rawValue, systemImage: model.kind.symbol)
            .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 8)
        }
        Divider().frame(height: 26).padding(.horizontal, 4)
        Button(action: model.capture) {
          Text(model.kind == .scrolling ? "Start Scrolling" : "Capture")
        }
        .buttonStyle(PillButtonStyle(prominent: true)).disabled(!model.hasSelection)
      }
      .padding(.horizontal, 10).padding(.vertical, 8)
      .floatingSurface(radius: 18)
      HStack(spacing: 14) {
        Keycap(key: "↩", label: "Capture")
        if detects {
          Keycap(key: "⇥", label: "Expand")
          Keycap(key: "Space", label: "Detect again")
        } else {
          Keycap(key: "⇧", label: "Square")
          Keycap(key: "←→", label: "Nudge")
        }
        Keycap(key: "esc", label: "Cancel")
      }
      .padding(.horizontal, 12).padding(.vertical, 6)
      .floatingSurface(radius: 11)
    }
    .fixedSize()
    .padding(8)
  }
}
/// Buttons in a panel that is not yet key should respond to the first click.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

@MainActor final class SelectionView: NSView {
  private enum Drag {
    case pending(CGPoint)
    case create(CGPoint)
    case move(CGPoint, CGRect)
    case resize(SelectionGeometry.Handle, CGRect)
  }
  let screen: NSScreen
  private(set) var kind: CaptureKind
  private let captureOnRelease: Bool
  private let done: (CaptureSelection?) -> Void
  var becameActive: (SelectionView) -> Void = { _ in }
  /// True once the user owns the rectangle; detection stops replacing it.
  private(set) var locked = false
  var selection: CGRect? { didSet { refresh() } }
  private var drag: Drag?
  private var candidates: [CGRect] = []
  private var index = 0
  private var pointer: CGPoint?
  private var spaceAnchor: CGPoint?
  private var spaceHeld = false
  /// Set for documentation renders so that the real pointer cannot replace the sample selection.
  private var frozen = false
  private let model: SelectionToolbarModel
  private var toolbar: NSView!
  private var detects: Bool { kind == .smart || kind == .window }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  init(
    frame: CGRect, screen: NSScreen, kind: CaptureKind, allowsModeChange: Bool,
    captureOnRelease: Bool, done: @escaping (CaptureSelection?) -> Void
  ) {
    self.screen = screen
    self.kind = kind
    self.captureOnRelease = captureOnRelease
    self.done = done
    model = SelectionToolbarModel(kind: kind, allowsModeChange: allowsModeChange)
    super.init(frame: frame)
    model.choose = { [weak self] in self?.change(to: $0) }
    model.capture = { [weak self] in self?.confirm() }
    model.cancel = { [weak self] in self?.done(nil) }
    toolbar = FirstMouseHostingView(rootView: SelectionToolbar(model: model))
    toolbar.isHidden = true
    addSubview(toolbar)
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
  }
  required init?(coder: NSCoder) { fatalError() }

  private func local(_ quartz: CGRect) -> CGRect {
    Coordinates.quartz(quartz).offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
  }
  private func global(_ local: CGRect) -> CGRect {
    Coordinates.quartz(local.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
  }
  func activate(at global: CGPoint) {
    guard !frozen else { return }
    pointer = CGPoint(x: global.x - screen.frame.minX, y: global.y - screen.frame.minY)
    toolbar.isHidden = false
    if !locked { detect(at: global) }
    becameActive(self)
    refresh()
  }
  func deactivate(kind: CaptureKind) {
    self.kind = kind
    model.kind = kind
    locked = false
    drag = nil
    pointer = nil
    candidates = []
    selection = nil
    toolbar.isHidden = true
  }
  private func change(to kind: CaptureKind) {
    self.kind = kind
    model.kind = kind
    if detects || !locked {
      locked = false
      candidates = []
      selection = nil
    }
    window?.makeFirstResponder(self)
    refresh()
  }
  private func detect(at global: CGPoint) {
    guard detects, !frozen else { return }
    let found = SmartCrop.candidates(
      at: CGPoint(x: global.x, y: Coordinates.top - global.y), windowsOnly: kind == .window
    ).map { local($0).intersection(bounds) }.filter { !$0.isNull && !$0.isEmpty }
    if found != candidates {
      candidates = found
      index = 0
    }
    selection = candidates.indices.contains(index) ? candidates[index] : nil
  }
  private func refresh() {
    let usable = selection.map { $0.width > 2 && $0.height > 2 } ?? false
    if model.hasSelection != usable { model.hasSelection = usable }
    layoutToolbar()
    needsDisplay = true
  }
  private func layoutToolbar() {
    guard let toolbar else { return }
    let size = toolbar.fittingSize
    var frame = CGRect(
      x: (bounds.width - size.width) / 2, y: 72, width: size.width, height: size.height)
    // Step out of the way when the selection reaches the bottom of the screen.
    if locked, let selection, selection.intersects(frame) {
      frame.origin.y = bounds.height - size.height - 56
    }
    toolbar.frame = frame
    if case .create = drag {
      toolbar.alphaValue = 0
    } else if case .resize = drag {
      toolbar.alphaValue = 0
    } else if case .move = drag {
      toolbar.alphaValue = 0
    } else {
      toolbar.alphaValue = 1
    }
  }
  private func focusSelection() {
    if window?.isKeyWindow != true { window?.makeKey() }
    if window?.firstResponder !== self { window?.makeFirstResponder(self) }
  }
  private func cursor(at point: CGPoint) -> NSCursor {
    if !toolbar.isHidden && toolbar.frame.contains(point) { return .arrow }
    guard locked, let selection else { return detects ? .pointingHand : .crosshair }
    if let handle = SelectionGeometry.handle(at: point, in: selection) {
      let position: NSCursor.FrameResizePosition =
        switch handle {
        case .topLeft: .topLeft
        case .top: .top
        case .topRight: .topRight
        case .right: .right
        case .bottomRight: .bottomRight
        case .bottom: .bottom
        case .bottomLeft: .bottomLeft
        case .left: .left
        }
      return .frameResize(position: position, directions: .all)
    }
    return selection.contains(point) ? .openHand : .crosshair
  }

  override func cancelOperation(_ sender: Any?) { done(nil) }
  override func mouseEntered(with event: NSEvent) {
    focusSelection()
    activate(at: NSEvent.mouseLocation)
  }
  override func mouseMoved(with event: NSEvent) {
    guard !frozen else { return }
    focusSelection()
    let point = convert(event.locationInWindow, from: nil)
    if pointer == nil || toolbar.isHidden { activate(at: NSEvent.mouseLocation) }
    pointer = point
    if drag == nil && !locked && !toolbar.frame.contains(point) { detect(at: NSEvent.mouseLocation) }
    cursor(at: point).set()
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) {
    focusSelection()
    let point = convert(event.locationInWindow, from: nil)
    pointer = point
    // Clicks on the toolbar background must not start or accept a selection.
    if !toolbar.isHidden && toolbar.frame.contains(point) { return }
    if locked, let selection,
      let handle = SelectionGeometry.handle(at: point, in: selection)
    {
      drag = .resize(handle, selection)
    } else if locked, let selection, selection.contains(point) {
      drag = .move(point, selection)
      NSCursor.closedHand.set()
    } else {
      drag = .pending(point)
    }
  }
  override func mouseDragged(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    pointer = point
    switch drag {
    case .pending(let start):
      guard hypot(point.x - start.x, point.y - start.y) >= 3 else { return }
      locked = true
      drag = .create(start)
      selection = SelectionGeometry.rect(from: start, to: point, square: false, in: bounds)
    case .create(var start):
      if spaceHeld, let anchor = spaceAnchor {
        // Holding Space slides the rectangle being drawn, as in the system screenshot tool.
        start.x += point.x - anchor.x
        start.y += point.y - anchor.y
        drag = .create(start)
      }
      spaceAnchor = point
      selection = SelectionGeometry.rect(
        from: start, to: point, square: event.modifierFlags.contains(.shift), in: bounds)
    case .move(let start, let original):
      selection = SelectionGeometry.move(
        original, by: CGSize(width: point.x - start.x, height: point.y - start.y), in: bounds)
    case .resize(let handle, let original):
      selection = SelectionGeometry.resize(original, handle: handle, to: point, in: bounds)
    case nil: break
    }
  }
  override func mouseUp(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let finished = drag
    drag = nil
    spaceAnchor = nil
    switch finished {
    case .pending:
      // A plain click accepts the highlighted element; in manual modes it clears nothing.
      if !locked && selection?.contains(point) == true { confirm() }
    case .create:
      if let selection, selection.width > 2, selection.height > 2 {
        if captureOnRelease && kind != .scrolling { confirm() }
      } else {
        locked = false
        selection = nil
      }
    case .move(let start, _):
      if hypot(point.x - start.x, point.y - start.y) < 3 { confirm() }
    default: break
    }
    refresh()
    cursor(at: point).set()
  }
  override func keyUp(with event: NSEvent) {
    if event.keyCode == 49 {
      spaceHeld = false
      spaceAnchor = nil
    }
  }
  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 53: cancelOperation(nil)
    case 36, 76: confirm()
    case 48:
      if !candidates.isEmpty && !locked {
        index = (index + 1) % candidates.count
        selection = candidates[index]
      }
    case 49:
      if case .create = drag {
        spaceHeld = true
      } else {
        locked = false
        candidates = []
        selection = nil
        detect(at: NSEvent.mouseLocation)
      }
    case 123, 124, 125, 126:
      guard let current = selection else { return }
      locked = true
      let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
      selection = SelectionGeometry.move(
        current,
        by: CGSize(
          width: event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0,
          height: event.keyCode == 125 ? -step : event.keyCode == 126 ? step : 0),
        in: bounds)
    default: break
    }
  }
  func confirm() {
    if let selection, selection.width > 2, selection.height > 2 {
      done(CaptureSelection(rect: global(selection), kind: kind))
    }
  }
  /// Used by the documentation renderer to show a settled selection.
  func present(_ rect: CGRect, manual: Bool) {
    frozen = true
    toolbar.isHidden = false
    pointer = nil
    locked = manual
    selection = rect
  }

  // MARK: Drawing

  override func draw(_ dirtyRect: NSRect) {
    let active = !toolbar.isHidden
    NSColor.black.withAlphaComponent(0.34).setFill()
    bounds.fill()
    guard let rect = selection, rect.width > 0, rect.height > 0 else {
      if active && !detects, let pointer { drawCrosshair(at: pointer) }
      return
    }
    let detected = !locked
    let radius: CGFloat = detected ? 10 : 0
    let hole = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current?.compositingOperation = .clear
    hole.fill()
    NSGraphicsContext.restoreGraphicsState()
    if detected {
      // Nearly transparent fill keeps the highlighted area clickable.
      NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
      hole.fill()
      let border = NSBezierPath(
        roundedRect: rect.insetBy(dx: 1.25, dy: 1.25), xRadius: radius - 1, yRadius: radius - 1)
      border.lineWidth = 2.5
      NSColor.controlAccentColor.setStroke()
      border.stroke()
    } else {
      // A clear window ignores clicks on fully transparent pixels.
      NSColor.white.withAlphaComponent(0.004).setFill()
      hole.fill()
      if drag != nil { drawThirds(in: rect) }
      let outer = NSBezierPath(rect: rect.insetBy(dx: -1, dy: -1))
      outer.lineWidth = 1
      NSColor.black.withAlphaComponent(0.35).setStroke()
      outer.stroke()
      let inner = NSBezierPath(rect: rect.insetBy(dx: -0.25, dy: -0.25))
      inner.lineWidth = 1
      NSColor.white.setStroke()
      inner.stroke()
      if case .create = drag {} else { drawHandles(on: rect) }
    }
    if active { drawBadge(for: rect) }
  }
  private func drawThirds(in rect: CGRect) {
    let path = NSBezierPath()
    for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
      path.move(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY))
      path.line(to: CGPoint(x: rect.minX + rect.width * fraction, y: rect.maxY))
      path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * fraction))
      path.line(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * fraction))
    }
    path.lineWidth = 0.5
    NSColor.white.withAlphaComponent(0.45).setStroke()
    path.stroke()
  }
  private func drawHandles(on rect: CGRect) {
    let compact = rect.width < 48 || rect.height < 48
    for handle in SelectionGeometry.Handle.allCases {
      let corner =
        (handle.movesLeft || handle.movesRight) && (handle.movesTop || handle.movesBottom)
      if compact && !corner { continue }
      let p = handle.point(in: rect)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
      shadow.shadowBlurRadius = 4
      shadow.shadowOffset = CGSize(width: 0, height: -1)
      shadow.set()
      NSColor.white.setFill()
      NSBezierPath(ovalIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)).fill()
      NSGraphicsContext.restoreGraphicsState()
    }
  }
  private func drawCrosshair(at point: CGPoint) {
    guard !toolbar.frame.contains(point) else { return }
    for (color, offset) in [(NSColor.black.withAlphaComponent(0.35), 1.0), (.white, 0.0)] {
      let path = NSBezierPath()
      path.move(to: CGPoint(x: 0, y: point.y - offset))
      path.line(to: CGPoint(x: bounds.maxX, y: point.y - offset))
      path.move(to: CGPoint(x: point.x + offset, y: 0))
      path.line(to: CGPoint(x: point.x + offset, y: bounds.maxY))
      path.lineWidth = 0.5
      color.setStroke()
      path.stroke()
    }
    drawPill(
      "\(Int(point.x))  \(Int(bounds.height - point.y))",
      near: CGPoint(x: point.x + 14, y: point.y - 34))
  }
  private func drawBadge(for rect: CGRect) {
    let text = "\(Int(rect.width)) × \(Int(rect.height))"
    let size = pillSize(text)
    var y = rect.minY - size.height - 10
    if y < 8 { y = rect.maxY + 10 }
    if y + size.height > bounds.height - 8 { y = rect.minY + 10 }
    drawPill(text, near: CGPoint(x: rect.midX - size.width / 2, y: y))
  }
  private var pillAttributes: [NSAttributedString.Key: Any] {
    [
      .foregroundColor: NSColor.white,
      .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
    ]
  }
  private func pillSize(_ text: String) -> CGSize {
    CGSize(width: ceil(text.size(withAttributes: pillAttributes).width) + 20, height: 24)
  }
  private func drawPill(_ text: String, near origin: CGPoint) {
    let size = pillSize(text)
    let frame = CGRect(
      x: min(max(8, origin.x), bounds.width - size.width - 8),
      y: min(max(8, origin.y), bounds.height - size.height - 8), width: size.width,
      height: size.height)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 8
    shadow.shadowOffset = CGSize(width: 0, height: -2)
    shadow.set()
    NSColor(white: 0.11, alpha: 0.88).setFill()
    NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12).fill()
    NSGraphicsContext.restoreGraphicsState()
    let measured = text.size(withAttributes: pillAttributes)
    text.draw(
      at: CGPoint(x: frame.minX + 10, y: frame.midY - measured.height / 2),
      withAttributes: pillAttributes)
  }
}
