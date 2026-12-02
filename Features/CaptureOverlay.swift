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
  /// Receives the hex value copied with the C key.
  var copiedColor: (String) -> Void = { _ in }
  func select(
    kind: CaptureKind, allowsModeChange: Bool, captureOnRelease: Bool,
    frozen: FrozenDesktop? = nil, magnifier: Bool = true
  ) async -> CaptureSelection? {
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
          self?.views.filter { $0 !== active }.forEach { $0.deactivate() }
        }
        // Every display shows its part of a selection that reaches across them.
        view.changed = { [weak self] active in
          self?.views.filter { $0 !== active }.forEach { $0.mirror(active) }
        }
        view.copyColor = { [weak self] hex in
          Images.text(hex)
          self?.finish(nil)
          self?.copiedColor(hex)
        }
        let container = NSView(frame: view.frame)
        if let frozen {
          view.frozenWindows = frozen.windows
          let id =
            screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
          let area = id.map { CGDisplayBounds($0) } ?? Coordinates.quartz(screen.frame)
          if let snapshot = frozen.screen(containing: area) {
            view.show(snapshot, behind: FrozenBackdrop(snapshot, frame: view.frame), loupe: magnifier)
          }
        }
        if let backdrop = view.backdrop { container.addSubview(backdrop) }
        container.addSubview(view)
        panel.contentView = container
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
  @Published var canPickColor = false
  @Published var canSelectAll = false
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
  var detects: Bool { model.kind.detects }
  var action: String {
    switch model.kind {
    case .record: "Start Recording"
    default: "Capture"
    }
  }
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
        if let hint = model.kind.dragHint {
          // These modes begin as soon as the area has been drawn.
          Text(hint).font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 28)
        } else {
          Button(action: model.capture) {
            Text(action)
          }
          .buttonStyle(PillButtonStyle(prominent: true)).disabled(!model.hasSelection)
        }
      }
      .padding(.horizontal, 10).padding(.vertical, 8)
      .floatingSurface(radius: 18)
      HStack(spacing: 14) {
        if detects {
          Keycap(key: "↩", label: "Capture")
          Keycap(key: "⇥", label: "Expand")
          Keycap(key: "Space", label: "Detect again")
        } else if model.kind.dragHint != nil {
          Keycap(key: "Space", label: "Move while drawing")
        } else {
          Keycap(key: "↩", label: "Capture")
          Keycap(key: "⇧", label: "Square")
          Keycap(key: "←→", label: "Nudge")
        }
        if model.canSelectAll { Keycap(key: "A", label: "All screens") }
        if model.canPickColor { Keycap(key: "C", label: "Copy color") }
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
  /// This view's display, and the rectangle around all displays, in AppKit global points.
  private let screenFrame: CGRect
  private let desktop: CGRect
  var changed: (SelectionView) -> Void = { _ in }
  private var mirroring = false
  /// Where an edge is being placed from another display, for the magnifier.
  private var remotePointer: CGPoint?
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
  private var detects: Bool { kind.detects }
  private var snapshot: ScreenSnapshot?
  private var visualRegions: VisualRegions?
  private var detecting = false
  private var detectAgain: CGPoint?
  private var loupeEnabled = false
  private(set) var backdrop: NSView?
  var frozenWindows: [[String: Any]]?
  var copyColor: (String) -> Void = { _ in }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  init(
    frame: CGRect, screen: NSScreen, kind: CaptureKind, allowsModeChange: Bool,
    captureOnRelease: Bool, displays: [CGRect]? = nil, ownFrame: CGRect? = nil,
    done: @escaping (CaptureSelection?) -> Void
  ) {
    let displays = displays ?? NSScreen.screens.map(\.frame)
    // Tests may place the view on a made-up display.
    screenFrame = ownFrame ?? screen.frame
    desktop = displays.reduce(screenFrame) { $0.union($1) }
    self.kind = kind
    self.captureOnRelease = captureOnRelease
    self.done = done
    model = SelectionToolbarModel(kind: kind, allowsModeChange: allowsModeChange)
    super.init(frame: frame)
    updateOptions()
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

  func show(_ snapshot: ScreenSnapshot, behind backdrop: NSView, loupe: Bool) {
    self.snapshot = snapshot
    self.backdrop = backdrop
    loupeEnabled = loupe
    updateBackdrop()
    // Analysing the picture takes a moment, so it happens in the background.
    Task { [weak self] in
      let regions = await Task.detached(priority: .userInitiated) {
        VisualRegions(image: snapshot.image, size: snapshot.frame.size)
      }.value
      self?.visualRegions = regions
    }
  }
  /// Recording shows the live screen; every other mode shows the frozen picture.
  private func updateBackdrop() {
    backdrop?.isHidden = kind == .record
    model.canPickColor = snapshot != nil && kind != .record
  }
  private func updateOptions() {
    updateBackdrop()
    model.canSelectAll = area != bounds
  }
  /// Where a selection may reach. Recording and scrolling follow a single display.
  private var area: CGRect {
    kind == .record || kind == .scrolling
      ? bounds : desktop.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
  }

  private func local(_ quartz: CGRect) -> CGRect {
    Coordinates.quartz(quartz).offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
  }
  private func global(_ local: CGRect) -> CGRect {
    Coordinates.quartz(local.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY))
  }
  func activate(at global: CGPoint) {
    // A drag that started on another display keeps control until the button is released.
    guard !frozen, NSEvent.pressedMouseButtons & 1 == 0 else { return }
    pointer = CGPoint(x: global.x - screenFrame.minX, y: global.y - screenFrame.minY)
    toolbar.isHidden = false
    remotePointer = nil
    if !locked { detect(at: global) }
    becameActive(self)
    refresh()
  }
  func deactivate() {
    toolbar.isHidden = true
    drag = nil
    pointer = nil
    candidates = []
    needsDisplay = true
  }
  /// Shows the part of another display's selection that falls on this one.
  func mirror(_ source: SelectionView) {
    mirroring = true
    defer { mirroring = false }
    kind = source.kind
    model.kind = source.kind
    updateOptions()
    locked = source.locked
    switch source.drag {
    case .create, .resize:
      remotePointer = source.pointer.map {
        CGPoint(
          x: $0.x + source.screenFrame.minX - screenFrame.minX,
          y: $0.y + source.screenFrame.minY - screenFrame.minY)
      }
    default: remotePointer = nil
    }
    selection = source.selection.map { local(source.global($0)) }
  }
  private func change(to kind: CaptureKind) {
    self.kind = kind
    model.kind = kind
    updateOptions()
    // These modes start from a freshly drawn area, so an earlier selection is cleared.
    if detects || !locked || kind.dragHint != nil {
      locked = false
      candidates = []
      selection = nil
    } else if let current = selection {
      let clipped = current.intersection(area)
      if clipped.isNull || clipped.isEmpty {
        locked = false
        selection = nil
      } else {
        selection = clipped
      }
    }
    window?.makeFirstResponder(self)
    refresh()
  }
  /// Looks for what is under the pointer without making the screen wait on the other app.
  private func detect(at global: CGPoint) {
    guard detects, !frozen else { return }
    // A lookup in progress is repeated for the newest position when it finishes.
    if detecting {
      detectAgain = global
      return
    }
    detecting = true
    let quartz = CGPoint(x: global.x, y: Coordinates.top - global.y)
    let only = kind == .window || kind == .record
    let windows = kind == .record ? nil : frozenWindows
    let asked = kind
    Task { [weak self] in
      let lookup = await Task.detached(priority: .userInitiated) {
        SmartCrop.lookup(at: quartz, windowsOnly: only, in: windows)
      }.value
      guard let self else { return }
      self.detecting = false
      if let next = self.detectAgain {
        self.detectAgain = nil
        self.detect(at: next)
        return
      }
      guard self.kind == asked, !self.locked, !self.toolbar.isHidden else { return }
      self.show(lookup, at: quartz)
    }
  }
  private func show(_ lookup: SmartCrop.Lookup, at quartz: CGPoint) {
    // Blocks found in the frozen picture fill in where the app describes only large areas.
    var visual: [CGRect] = []
    if kind == .smart, let regions = visualRegions, let window = lookup.window {
      let origin = Coordinates.quartz(screenFrame).origin
      let inside = CGPoint(x: quartz.x - origin.x, y: quartz.y - origin.y)
      let bounds = window.offsetBy(dx: -origin.x, dy: -origin.y)
      visual = regions.regions(at: inside, within: bounds).map {
        $0.offsetBy(dx: origin.x, dy: origin.y)
      }
    }
    let found = SmartCrop.merge(lookup, visual: visual)
      .map { local($0).intersection(area) }.filter { !$0.isNull && !$0.isEmpty }
    // The whole screen is always one Tab away when recording.
    var choices = found
    if kind == .record && !choices.contains(bounds) { choices.append(bounds) }
    if choices != candidates {
      candidates = choices
      index = 0
    }
    selection = candidates.indices.contains(index) ? candidates[index] : nil
  }
  private func refresh() {
    let usable = selection.map { $0.width > 2 && $0.height > 2 } ?? false
    if model.hasSelection != usable { model.hasSelection = usable }
    layoutToolbar()
    needsDisplay = true
    if !mirroring && !toolbar.isHidden { changed(self) }
  }
  /// Takes over from whichever display was active.
  private func claim() {
    if toolbar.isHidden {
      toolbar.isHidden = false
      remotePointer = nil
      becameActive(self)
    }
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
    guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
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
    claim()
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
      selection = SelectionGeometry.rect(from: start, to: point, square: false, in: area)
    case .create(var start):
      if spaceHeld, let anchor = spaceAnchor {
        // Holding Space slides the rectangle being drawn, as in the system screenshot tool.
        start.x += point.x - anchor.x
        start.y += point.y - anchor.y
        drag = .create(start)
      }
      spaceAnchor = point
      selection = SelectionGeometry.rect(
        from: start, to: point, square: event.modifierFlags.contains(.shift), in: area)
    case .move(let start, let original):
      selection = SelectionGeometry.move(
        original, by: CGSize(width: point.x - start.x, height: point.y - start.y), in: area)
    case .resize(let handle, let original):
      selection = SelectionGeometry.resize(original, handle: handle, to: point, in: area)
    case nil: break
    }
    needsDisplay = true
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
      // A slip of the mouse must not start scrolling or reading text from a tiny area.
      let minimum: CGFloat = kind == .scrolling ? 40 : kind == .text ? 8 : 2
      if let selection, selection.width > minimum, selection.height > minimum {
        if kind.dragHint != nil || (captureOnRelease && kind != .record) { confirm() }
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
    case 8:
      if model.canPickColor, let hex = pixel(at: pointer)?.hex { copyColor(hex) }
    case 0:
      guard area != bounds else { return }
      claim()
      locked = true
      selection = area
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
        in: area)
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

  /// Used by the documentation renderer to show the magnifier at a fixed point.
  func present(pointer point: CGPoint) {
    frozen = true
    toolbar.isHidden = false
    locked = false
    selection = nil
    pointer = point
    needsDisplay = true
  }

  // MARK: Drawing

  override func draw(_ dirtyRect: NSRect) {
    let active = !toolbar.isHidden
    guard let rect = selection, rect.width > 0, rect.height > 0 else {
      NSColor.black.withAlphaComponent(0.34).setFill()
      bounds.fill()
      if active && !detects, let pointer {
        drawCrosshair(at: pointer)
        drawLoupe(at: pointer)
      }
      return
    }
    let detected = !locked
    let radius: CGFloat = detected ? 10 : 0
    let hole = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    // Dim everything around the selection, leaving the inside untouched.
    let shade = NSBezierPath(rect: bounds)
    shade.append(hole)
    shade.windingRule = .evenOdd
    NSColor.black.withAlphaComponent(0.34).setFill()
    shade.fill()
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
    if !active, let remotePointer, bounds.contains(remotePointer) { drawLoupe(at: remotePointer) }
    // Magnify while an edge is being placed.
    if active, let pointer {
      switch drag {
      case .create, .resize: drawLoupe(at: pointer)
      default: break
      }
    }
  }
  /// The frozen pixel under the pointer, in image coordinates.
  private func pixel(at point: CGPoint?) -> (x: Int, y: Int, hex: String)? {
    guard let snapshot, let pointer = point, bounds.contains(pointer) else { return nil }
    let x = min(snapshot.image.width - 1, max(0, Int(pointer.x * snapshot.scale)))
    let y = min(
      snapshot.image.height - 1, max(0, Int((bounds.height - pointer.y) * snapshot.scale)))
    return snapshot.hex(x: x, y: y).map { (x, y, $0) }
  }
  private var showsLoupe: Bool { loupeEnabled && snapshot != nil && kind != .record }
  /// A magnified view of the pixels around the pointer, with the centre pixel's colour.
  private func drawLoupe(at point: CGPoint) {
    guard showsLoupe, !toolbar.frame.contains(point), let snapshot, let pixel = pixel(at: point),
      let context = NSGraphicsContext.current?.cgContext
    else { return }
    let cells = 15
    let cell: CGFloat = 8
    let side = CGFloat(cells) * cell
    var origin = CGPoint(x: point.x + 22, y: point.y - side - 52)
    if origin.x + side > bounds.width - 8 { origin.x = point.x - side - 22 }
    if origin.y < 40 { origin.y = point.y + 34 }
    let frame = CGRect(origin: origin, size: CGSize(width: side, height: side))
    let circle = NSBezierPath(ovalIn: frame)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
    shadow.shadowBlurRadius = 12
    shadow.shadowOffset = CGSize(width: 0, height: -3)
    shadow.set()
    NSColor.black.setFill()
    circle.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    circle.addClip()
    let wanted = CGRect(
      x: pixel.x - cells / 2, y: pixel.y - cells / 2, width: cells, height: cells)
    let available = wanted.intersection(
      CGRect(x: 0, y: 0, width: snapshot.image.width, height: snapshot.image.height))
    if let part = snapshot.image.cropping(to: available) {
      context.interpolationQuality = .none
      context.draw(
        part,
        in: CGRect(
          x: frame.minX + (available.minX - wanted.minX) * cell,
          y: frame.maxY - (available.maxY - wanted.minY) * cell,
          width: available.width * cell, height: available.height * cell))
    }
    let center = CGRect(
      x: frame.minX + CGFloat(cells / 2) * cell, y: frame.minY + CGFloat(cells / 2) * cell,
      width: cell, height: cell)
    for (color, inset) in [(NSColor.black.withAlphaComponent(0.6), -1.5), (.white, -0.5)] {
      let box = NSBezierPath(rect: center.insetBy(dx: inset, dy: inset))
      box.lineWidth = 1
      color.setStroke()
      box.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    let ring = NSBezierPath(ovalIn: frame.insetBy(dx: 0.75, dy: 0.75))
    ring.lineWidth = 1.5
    NSColor.white.setStroke()
    ring.stroke()
    let label = "\(pixel.hex)   \(Int(point.x))  \(Int(bounds.height - point.y))"
    drawPill(
      label, near: CGPoint(x: frame.midX - pillSize(label).width / 2, y: frame.minY - 30))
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
    if !showsLoupe {
      drawPill(
        "\(Int(point.x))  \(Int(bounds.height - point.y))",
        near: CGPoint(x: point.x + 14, y: point.y - 34))
    }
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
/// The frozen picture sits in its own layer, so that moving the pointer never redraws it.
final class FrozenBackdrop: NSView {
  init(_ snapshot: ScreenSnapshot, frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.contents = snapshot.image
    layer?.contentsGravity = .resize
  }
  required init?(coder: NSCoder) { fatalError() }
}
extension CaptureKind {
  /// Modes that highlight what is under the pointer.
  var detects: Bool { self == .smart || self == .window || self == .record }
}
extension CaptureKind {
  /// Modes that act the moment a drag is released, so no Capture button is shown.
  var dragHint: String? {
    switch self {
    case .scrolling: "Drag to start"
    case .text: "Drag to extract"
    default: nil
    }
  }
}
