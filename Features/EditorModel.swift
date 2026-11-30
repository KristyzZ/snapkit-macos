import AppKit

/// Annotation state. Marks stay editable objects until export, which is always flattened.
@MainActor final class EditorModel: ObservableObject {
  let original: CGImage
  @Published var image: CGImage
  @Published var tool: EditTool = .arrow
  @Published var color: AnnotationColor = .red
  @Published var textSize: Double
  /// The typeface for the next text, remembered between editors.
  @Published private(set) var textStyle: TextStyle
  static let textStyleKey = "textStyle"
  private let defaults: UserDefaults
  @Published var strength = 20.0
  @Published var style = BeautyStyle()
  @Published var resizeWidth: Double
  @Published private(set) var marks: [Mark] = []
  @Published private(set) var selectedID: UUID?
  /// The text annotation being typed. It is drawn by the inline editor instead of the renderer.
  @Published private(set) var editingID: UUID?
  @Published private(set) var rendering = false
  @Published var error = ""
  /// On-screen points per image pixel, reported by the canvas so that size previews match it.
  @Published var displayScale: CGFloat = 1
  @Published private var undoStack: [[Mark]] = []
  @Published private var redoStack: [[Mark]] = []
  /// Marks as they were before the change in progress, such as a drag or typing.
  private var pending: [Mark]?
  private var generation = 0

  init(image: CGImage, defaults: UserDefaults = .standard) {
    self.defaults = defaults
    textStyle =
      defaults.string(forKey: Self.textStyleKey).flatMap(TextStyle.init) ?? .rounded
    original = image
    self.image = image
    resizeWidth = Double(image.width)
    textSize = Mark.defaultTextSize(imageWidth: image.width)
  }
  var bounds: CGRect { CGRect(x: 0, y: 0, width: original.width, height: original.height) }
  var crop: CGRect { ImageProcessor.cropRect(marks, in: bounds) }
  /// Annotations are placed on the unstyled picture, so styling and resizing come afterwards.
  var annotatable: Bool { !style.enabled && resizeWidth == Double(original.width) }
  var canUndo: Bool { !undoStack.isEmpty }
  var canRedo: Bool { !redoStack.isEmpty }
  var selected: Mark? { marks.first { $0.id == selectedID } }
  var editing: Mark? { marks.first { $0.id == editingID } }

  // MARK: History

  /// Starts a change that should undo in one step.
  func begin() {
    if pending == nil { pending = marks }
  }
  func commit() {
    guard let before = pending else { return }
    pending = nil
    if before != marks {
      undoStack.append(before)
      redoStack = []
    }
  }
  private func change(_ body: () -> Void) {
    let nested = pending != nil
    begin()
    body()
    if !nested { commit() }
    update()
  }
  func undo() {
    finishText()
    commit()
    guard let previous = undoStack.popLast() else { return }
    redoStack.append(marks)
    marks = previous
    selectedID = nil
    update()
  }
  func redo() {
    finishText()
    guard let next = redoStack.popLast() else { return }
    undoStack.append(marks)
    marks = next
    selectedID = nil
    update()
  }

  // MARK: Annotations

  @discardableResult func add(start: CGPoint, end: CGPoint) -> Mark? {
    finishText()
    guard tool != .select, tool != .text else { return nil }
    // A stray click must not leave an invisible shape behind.
    if tool != .number && hypot(end.x - start.x, end.y - start.y) < 4 { return nil }
    let mark = Mark(
      tool: tool, start: start, end: end, text: "", strength: strength,
      number: marks.filter { $0.tool == .number }.count + 1, color: color)
    change { marks.append(mark) }
    selectedID = tool == .crop ? nil : mark.id
    return mark
  }
  func select(_ id: UUID?) {
    if id != editingID { finishText() }
    selectedID = id
    // The controls show the selected annotation's own settings.
    guard let mark = selected else { return }
    color = mark.color
    if mark.tool == .text {
      textSize = mark.strength
      textStyle = mark.style
    }
    if mark.tool == .blur || mark.tool == .pixelate { strength = mark.strength }
  }
  func replace(_ mark: Mark) {
    guard let index = marks.firstIndex(where: { $0.id == mark.id }), marks[index] != mark else {
      return
    }
    change { marks[index] = mark }
    if mark.id == selectedID && mark.tool == .text { textSize = mark.strength }
  }
  func deleteSelected() {
    guard let id = selectedID else { return }
    editingID = nil
    change {
      marks.removeAll { $0.id == id }
      renumber()
    }
    commit()
    selectedID = nil
  }
  func nudge(_ delta: CGSize) {
    if let mark = selected { replace(mark.moved(by: delta)) }
  }
  private func renumber() {
    var next = 1
    for index in marks.indices where marks[index].tool == .number {
      marks[index].number = next
      next += 1
    }
  }
  func setColor(_ value: AnnotationColor) {
    color = value
    if var mark = selected {
      mark.color = value
      replace(mark)
    }
  }
  func setTextSize(_ value: Double) {
    textSize = min(Mark.textSizes.upperBound, max(Mark.textSizes.lowerBound, value.rounded()))
    if var mark = selected, mark.tool == .text {
      mark.strength = textSize
      replace(mark)
    }
  }
  func setTextStyle(_ value: TextStyle) {
    textStyle = value
    defaults.set(value.rawValue, forKey: Self.textStyleKey)
    if var mark = selected, mark.tool == .text {
      mark.style = value
      replace(mark)
    }
  }
  func setStrength(_ value: Double) {
    strength = value
    if var mark = selected, mark.tool == .blur || mark.tool == .pixelate {
      mark.strength = value
      replace(mark)
    }
  }

  // MARK: Text

  func startText(at point: CGPoint) {
    finishText()
    let mark = Mark(
      tool: .text, start: point, end: point, text: "", strength: textSize, number: 0, color: color,
      style: textStyle)
    begin()
    marks.append(mark)
    selectedID = mark.id
    editingID = mark.id
  }
  func editText(_ id: UUID) {
    guard marks.contains(where: { $0.id == id && $0.tool == .text }) else { return }
    select(id)
    guard editingID != id else { return }
    begin()
    editingID = id
    update()
  }
  func type(_ text: String) {
    guard let index = marks.firstIndex(where: { $0.id == editingID }) else { return }
    marks[index].text = text
  }
  /// Ends typing. Empty text is removed.
  func finishText() {
    guard let id = editingID else { return }
    editingID = nil
    if let index = marks.firstIndex(where: { $0.id == id }),
      marks[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      marks.remove(at: index)
      if selectedID == id { selectedID = nil }
    }
    commit()
    update()
  }

  // MARK: Rendering

  func update() {
    generation += 1
    guard !rendering else { return }
    rendering = true
    Task {
      while true {
        let version = generation
        let original = original
        let marks = marks.filter { $0.id != editingID }
        let style = style
        let width = Int(resizeWidth)
        let resized = resizeWidth != Double(original.width)
        do {
          let output = try await Task.detached(priority: .userInitiated) {
            let edited = try ImageProcessor.render(
              original, marks: marks, width: resized ? width : nil)
            return style.enabled ? try ImageProcessor.beauty(edited, style: style) : edited
          }.value
          if version == generation {
            image = output
            error = ""
            break
          }
        } catch {
          if version == generation {
            self.error = error.localizedDescription
            break
          }
        }
      }
      rendering = false
    }
  }
  /// The finished picture, including text that was still being typed.
  func flattened() async -> CGImage {
    finishText()
    while rendering { try? await Task.sleep(for: .milliseconds(15)) }
    return image
  }
}
