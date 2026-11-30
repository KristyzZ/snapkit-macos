import AppKit
import SwiftUI

/// The picture with its editable annotations: draw, select, move, resize and type.
struct EditorCanvas: View {
  @ObservedObject var model: EditorModel
  private enum Drag {
    case draw
    case move(Mark)
    case resize(MarkHandle, Mark)
    /// A press that only finished typing or cleared the selection.
    case dismiss
    case text
  }
  @State private var drag: Drag?
  @State private var start: CGPoint?
  @State private var end: CGPoint?
  @State private var hover: CGPoint?

  var body: some View {
    GeometryReader { geo in
      // The crop is applied by the renderer, so on screen the crop's origin is the picture's corner.
      let area = model.annotatable ? model.crop.size : CGSize(
        width: model.image.width, height: model.image.height)
      let scale = max(
        0.01,
        min(1, min((geo.size.width - 64) / area.width, (geo.size.height - 64) / area.height)))
      let size = CGSize(width: area.width * scale, height: area.height * scale)
      Image(nsImage: Images.ns(model.image)).resizable().interpolation(.high)
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        .overlay(alignment: .topLeading) {
          if model.annotatable { annotations(scale: scale, size: size) }
        }
        .contentShape(Rectangle())
        .gesture(gesture(scale: scale))
        .onContinuousHover { phase in
          switch phase {
          case .active(let point):
            hover = point
            cursor(at: imagePoint(point, scale), scale: scale).set()
          case .ended:
            hover = nil
            NSCursor.arrow.set()
          }
        }
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
        .onAppear { model.displayScale = scale }
        .onChange(of: scale) { _, value in model.displayScale = value }
    }
    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.primary.opacity(0.07))
    .background(
      EditorKeys { key, shift in handle(key, shift: shift) })
  }

  private func imagePoint(_ view: CGPoint, _ scale: CGFloat) -> CGPoint {
    CGPoint(x: view.x / scale + model.crop.minX, y: view.y / scale + model.crop.minY)
  }
  private func viewPoint(_ image: CGPoint, _ scale: CGFloat) -> CGPoint {
    CGPoint(x: (image.x - model.crop.minX) * scale, y: (image.y - model.crop.minY) * scale)
  }
  private func hit(_ point: CGPoint, scale: CGFloat) -> Mark? {
    guard model.tool != .crop else { return nil }
    return model.marks.last {
      $0.contains(point, tolerance: 6 / scale, imageWidth: model.original.width)
    }
  }
  private func handleHit(_ point: CGPoint, scale: CGFloat) -> (MarkHandle, Mark)? {
    guard model.tool != .crop, let mark = model.selected, model.editingID != mark.id else {
      return nil
    }
    let found = mark.handles(imageWidth: model.original.width).first {
      hypot($0.point.x - point.x, $0.point.y - point.y) <= 9 / scale
    }
    return found.map { ($0.handle, mark) }
  }
  /// Where new text starts so that its first line is centred on the pointer.
  private func textOrigin(_ point: CGPoint) -> CGPoint {
    let line = ("Text" as NSString).size(
      withAttributes: [.font: model.textStyle.font(model.textSize)]
    ).height
    return CGPoint(x: point.x, y: point.y - line / 2)
  }
  private func cursor(at point: CGPoint, scale: CGFloat) -> NSCursor {
    guard model.annotatable else { return .arrow }
    if handleHit(point, scale: scale) != nil { return .crosshair }
    if let mark = hit(point, scale: scale) {
      return mark.id == model.editingID ? .iBeam : .openHand
    }
    switch model.tool {
    case .select: return .arrow
    case .text: return .iBeam
    default: return .crosshair
    }
  }
  private func gesture(scale: CGFloat) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        guard model.annotatable else { return }
        let point = imagePoint(value.location, scale)
        if drag == nil { drag = press(imagePoint(value.startLocation, scale), scale: scale) }
        start = value.startLocation
        end = value.location
        let moved = hypot(value.translation.width, value.translation.height) >= 3
        switch drag {
        case .move(let original) where moved:
          model.begin()
          model.replace(
            original.moved(
              by: CGSize(
                width: value.translation.width / scale, height: value.translation.height / scale)))
        case .resize(let handle, let original):
          model.begin()
          model.replace(original.resized(handle, to: point, in: model.bounds))
        default: break
        }
      }
      .onEnded { value in
        defer {
          drag = nil
          start = nil
          end = nil
        }
        guard model.annotatable else { return }
        let point = imagePoint(value.location, scale)
        let moved = hypot(value.translation.width, value.translation.height) >= 3
        switch drag {
        case .draw:
          model.add(start: imagePoint(value.startLocation, scale), end: point)
        case .text:
          model.startText(at: textOrigin(point))
        case .move(let original):
          model.commit()
          // Clicking text with the text tool, or double-clicking it, edits the words.
          if !moved && original.tool == .text
            && (model.tool == .text || (NSApp.currentEvent?.clickCount ?? 1) >= 2)
          {
            model.editText(original.id)
          }
        case .resize: model.commit()
        default: break
        }
      }
  }
  private func press(_ point: CGPoint, scale: CGFloat) -> Drag {
    if let editing = model.editingID {
      if hit(point, scale: scale)?.id == editing { return .dismiss }
      model.finishText()
      if hit(point, scale: scale) == nil { return .dismiss }
    }
    if let (handle, mark) = handleHit(point, scale: scale) { return .resize(handle, mark) }
    if let mark = hit(point, scale: scale) {
      model.select(mark.id)
      return .move(mark)
    }
    model.select(nil)
    switch model.tool {
    case .select: return .dismiss
    case .text: return .text
    default: return .draw
    }
  }
  private func handle(_ key: UInt16, shift: Bool) -> Bool {
    guard model.annotatable, let mark = model.selected else { return false }
    let step: CGFloat = shift ? 10 : 1
    switch key {
    case 51, 117: model.deleteSelected()
    case 53: model.select(nil)
    case 36, 76:
      guard mark.tool == .text else { return false }
      model.editText(mark.id)
    case 123: model.nudge(CGSize(width: -step, height: 0))
    case 124: model.nudge(CGSize(width: step, height: 0))
    case 125: model.nudge(CGSize(width: 0, height: step))
    case 126: model.nudge(CGSize(width: 0, height: -step))
    default: return false
    }
    return true
  }

  @ViewBuilder private func annotations(scale: CGFloat, size: CGSize) -> some View {
    ZStack(alignment: .topLeading) {
      if case .draw = drag, let start, let end {
        DragPreview(
          tool: model.tool, color: Color(nsColor: model.color.color), start: start, end: end)
      }
      // A ghost shows how large the next text or number will be before it is placed.
      if drag == nil, let hover, model.editingID == nil,
        model.selectedID == nil || model.tool == .text,
        hit(imagePoint(hover, scale), scale: scale) == nil
      {
        ghost(at: hover, scale: scale)
      }
      if let mark = model.selected, mark.id != model.editingID {
        SelectionOutline(mark: mark, imageWidth: model.original.width) { viewPoint($0, scale) }
      }
      if let mark = model.editing {
        let box = mark.textBounds
        let origin = viewPoint(mark.start, scale)
        let size = CGSize(
          width: max(box.width * scale, mark.strength * scale) + 24,
          height: box.height * scale + 2)
        InlineTextEditor(
          text: mark.text, font: mark.style.font(mark.strength * scale), color: mark.color.color,
          changed: model.type, finished: model.finishText
        )
        .id(mark.id)
        .frame(width: size.width, height: size.height)
        .overlay(
          RoundedRectangle(cornerRadius: 3)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .padding(-4).allowsHitTesting(false)
        )
        .offset(x: origin.x, y: origin.y)
      }
    }
    .frame(width: size.width, height: size.height, alignment: .topLeading)
  }
  @ViewBuilder private func ghost(at point: CGPoint, scale: CGFloat) -> some View {
    if model.tool == .text {
      let origin = viewPoint(textOrigin(imagePoint(point, scale)), scale)
      Text("Text")
        .font(Font(model.textStyle.font(model.textSize * scale) as CTFont))
        .foregroundStyle(Color(nsColor: model.color.color).opacity(0.55))
        .fixedSize().offset(x: origin.x, y: origin.y).allowsHitTesting(false)
    } else if model.tool == .number {
      let radius = Mark.numberRadius(imageWidth: model.original.width) * scale
      Circle().fill(Color(nsColor: model.color.color).opacity(0.45))
        .frame(width: radius * 2, height: radius * 2)
        .offset(x: point.x - radius, y: point.y - radius).allowsHitTesting(false)
    }
  }
}

private struct SelectionOutline: View {
  let mark: Mark
  let imageWidth: Int
  let convert: (CGPoint) -> CGPoint
  var body: some View {
    Canvas { context, _ in
      if mark.tool != .line && mark.tool != .arrow {
        let bounds = mark.bounds(imageWidth: imageWidth)
        let a = convert(bounds.origin)
        let b = convert(CGPoint(x: bounds.maxX, y: bounds.maxY))
        let box = Path(
          roundedRect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            .insetBy(dx: -3, dy: -3), cornerRadius: 3)
        context.stroke(box, with: .color(.white), lineWidth: 2.5)
        context.stroke(
          box, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
      }
      for handle in mark.handles(imageWidth: imageWidth) {
        let p = convert(handle.point)
        let dot = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
        context.fill(dot, with: .color(.white))
        context.stroke(dot, with: .color(.accentColor), lineWidth: 2)
      }
    }
    .allowsHitTesting(false)
  }
}

/// A transparent text view laid over the picture, so text is typed where it will appear.
struct InlineTextEditor: NSViewRepresentable {
  let text: String
  let font: NSFont
  let color: NSColor
  let changed: (String) -> Void
  let finished: () -> Void
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSTextView {
    let view = FocusingTextView(frame: .zero)
    view.delegate = context.coordinator
    view.drawsBackground = false
    view.isRichText = false
    view.allowsUndo = true
    view.isContinuousSpellCheckingEnabled = false
    view.textContainerInset = .zero
    view.textContainer?.lineFragmentPadding = 0
    // Lines break only where the user breaks them, exactly as the exported text does.
    view.textContainer?.widthTracksTextView = false
    view.textContainer?.containerSize = NSSize(width: 1_000_000, height: 1_000_000)
    view.string = text
    view.setAccessibilityLabel("Annotation text")
    return view
  }
  func updateNSView(_ view: NSTextView, context: Context) {
    context.coordinator.parent = self
    if view.string != text { view.string = text }
    view.font = font
    view.textColor = color
    view.insertionPointColor = color
    view.typingAttributes = [.font: font, .foregroundColor: color]
  }
  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: InlineTextEditor
    init(_ parent: InlineTextEditor) { self.parent = parent }
    func textDidChange(_ notification: Notification) {
      if let view = notification.object as? NSTextView { parent.changed(view.string) }
    }
    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
      if selector == #selector(NSResponder.insertNewline(_:)) {
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
          view.insertNewlineIgnoringFieldEditor(nil)
        } else {
          parent.finished()
        }
        return true
      }
      if selector == #selector(NSResponder.cancelOperation(_:)) {
        parent.finished()
        return true
      }
      return false
    }
  }
}
private final class FocusingTextView: NSTextView {
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.window else { return }
      window.makeFirstResponder(self)
      self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
    }
  }
}

/// Delete, arrows and Escape act on the selected annotation unless a text field is being used.
struct EditorKeys: NSViewRepresentable {
  let handle: (UInt16, Bool) -> Bool
  func makeNSView(context: Context) -> KeyView { KeyView() }
  func updateNSView(_ view: KeyView, context: Context) { view.handle = handle }
  static func dismantleNSView(_ view: KeyView, coordinator: ()) { view.stop() }
  final class KeyView: NSView {
    var handle: (UInt16, Bool) -> Bool = { _, _ in false }
    private var monitor: Any?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        let code = event.keyCode
        let flags = event.modifierFlags
        let number = event.windowNumber
        let used = MainActor.assumeIsolated { () -> Bool in
          guard let self, let window = self.window, number == window.windowNumber,
            !(window.firstResponder is NSText),
            flags.intersection([.command, .option, .control]).isEmpty
          else { return false }
          return self.handle(code, flags.contains(.shift))
        }
        return used ? nil : event
      }
    }
    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}
