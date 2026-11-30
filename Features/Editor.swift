import AppKit
import SwiftUI

extension EditTool {
  var symbol: String {
    switch self {
    case .select: "cursorarrow"
    case .crop: "crop"
    case .arrow: "arrow.up.right"
    case .rectangle: "rectangle"
    case .line: "line.diagonal"
    case .text: "textformat"
    case .highlight: "highlighter"
    case .number: "1.circle"
    case .blur: "drop"
    case .pixelate: "square.grid.3x3"
    case .redact: "rectangle.fill"
    }
  }
  var usesColor: Bool { [.arrow, .rectangle, .line, .text, .number].contains(self) }
}
/// Live outline of the annotation being dragged.
struct DragPreview: View {
  let tool: EditTool
  let color: Color
  let start: CGPoint
  let end: CGPoint
  var rect: CGRect {
    CGRect(
      x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x),
      height: abs(end.y - start.y))
  }
  var body: some View {
    Canvas { context, _ in
      let stroke = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
      var path = Path()
      switch tool {
      case .arrow, .line:
        path.move(to: start)
        path.addLine(to: end)
        if tool == .arrow {
          let angle = atan2(end.y - start.y, end.x - start.x)
          path.move(to: CGPoint(x: end.x - 12 * cos(angle - 0.5), y: end.y - 12 * sin(angle - 0.5)))
          path.addLine(to: end)
          path.addLine(
            to: CGPoint(x: end.x - 12 * cos(angle + 0.5), y: end.y - 12 * sin(angle + 0.5)))
        }
        context.stroke(path, with: .color(color), style: stroke)
      case .rectangle:
        context.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(color), style: stroke)
      case .highlight: context.fill(Path(rect), with: .color(.yellow.opacity(0.4)))
      case .redact: context.fill(Path(rect), with: .color(.black.opacity(0.75)))
      case .crop, .blur, .pixelate:
        context.fill(Path(rect), with: .color(.white.opacity(0.12)))
        context.stroke(Path(rect), with: .color(.black.opacity(0.5)), lineWidth: 2)
        context.stroke(
          Path(rect), with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
      case .select, .text, .number: break
      }
    }
    .allowsHitTesting(false)
  }
}
struct EditorView: View {
  let controller: AppController
  @ObservedObject var model: EditorModel
  @State var copied = false
  @State var presetName = "My Preset"
  @AppStorage("beautyPresets") var presetData = Data()
  var presets: [String: BeautyStyle] {
    (try? JSONDecoder().decode([String: BeautyStyle].self, from: presetData)) ?? [:]
  }
  var body: some View {
    VStack(spacing: 0) {
      toolbar
      Divider()
      HStack(spacing: 0) {
        EditorCanvas(model: model)
        Divider()
        inspector.frame(width: 290)
      }
      Divider()
      HStack {
        Text("\(model.image.width) × \(model.image.height) px").monospacedDigit()
        if !model.error.isEmpty { Text(model.error).foregroundStyle(.red) }
        Spacer()
        Text("Original preserved. Export is flattened.")
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 7)
    }
    .frame(minWidth: 980, minHeight: 560)
    .onChange(of: model.style) { _, style in
      if style.enabled {
        model.finishText()
        model.select(nil)
      }
      model.update()
    }
    .onChange(of: model.image) { _, _ in copied = false }
  }
  /// Shortcuts pause while text is typed, so that ⌘C and ⌘Z edit the words.
  func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command) -> KeyboardShortcut? {
    model.editingID == nil ? KeyboardShortcut(key, modifiers: modifiers) : nil
  }
  func export(_ action: @escaping (CGImage) -> Void) {
    Task { action(await model.flattened()) }
  }
  var toolbar: some View {
    HStack(spacing: 6) {
      Button(action: model.undo) { Image(systemName: "arrow.uturn.backward") }
        .help("Undo (⌘Z)").keyboardShortcut(shortcut("z")).disabled(!model.canUndo)
      Button(action: model.redo) { Image(systemName: "arrow.uturn.forward") }
        .help("Redo (⇧⌘Z)").keyboardShortcut(shortcut("z", [.command, .shift]))
        .disabled(!model.canRedo)
      Spacer(minLength: 8)
      HStack(spacing: 2) {
        ForEach(EditTool.allCases) { tool in
          Button {
            model.finishText()
            if tool != .select { model.select(nil) }
            model.tool = tool
          } label: {
            Image(systemName: tool.symbol).font(.system(size: 14))
              .frame(width: 30, height: 28)
              .background(
                model.tool == tool ? Color.accentColor : .clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
              )
              .foregroundStyle(model.tool == tool ? Color.white : .primary)
              .contentShape(Rectangle())
          }.buttonStyle(.plain).help(tool.rawValue).accessibilityLabel(tool.rawValue)
        }
      }
      .padding(3).background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
      .disabled(!model.annotatable).opacity(model.annotatable ? 1 : 0.4)
      Spacer(minLength: 8)
      if model.rendering { ProgressView().controlSize(.small) }
      Button {
        export { controller.extract($0) }
      } label: {
        Image(systemName: "text.viewfinder")
      }.help("Extract Text")
      Button {
        export { controller.pin($0) }
      } label: {
        Image(systemName: "pin")
      }.help("Pin on top of other windows")
      Image(systemName: "hand.draw").frame(width: 24).help("Drag the image to another app")
        .onDrag { imageProvider(model.image) }
      Button("Save…") { export { controller.saveAs($0) } }.keyboardShortcut(shortcut("s"))
      Button(copied ? "Copied" : "Copy") {
        export {
          Images.copy($0)
          copied = true
        }
      }.keyboardShortcut(shortcut("c")).buttonStyle(.borderedProminent)
    }
    .controlSize(.large).padding(.horizontal, 14).padding(.vertical, 10)
  }
  var inspector: some View {
    Form {
      Section(subject.rawValue) { toolControls }
      Section("Background") {
        Toggle("Beautify", isOn: $model.style.enabled)
        if model.style.enabled { beautifyControls }
      }
      Section("Resize") {
        TextField("Width in pixels", value: $model.resizeWidth, format: .number)
          .onSubmit(applyResize)
        HStack {
          Button("Apply", action: applyResize)
          Button("Reset") {
            model.resizeWidth = Double(model.original.width)
            model.update()
          }
        }
      }
      if model.style.enabled { presetControls }
    }.formStyle(.grouped)
  }
  /// The controls describe the selected annotation, or else the next one to be drawn.
  var subject: EditTool { model.selected?.tool ?? model.tool }
  @ViewBuilder var toolControls: some View {
    if !model.annotatable {
      note("Turn off Beautify and reset the width to keep annotating.")
    }
    if subject.usesColor {
      HStack(spacing: 8) {
        ForEach(AnnotationColor.allCases) { color in
          Button {
            model.setColor(color)
          } label: {
            Circle().fill(Color(nsColor: color.color)).frame(width: 18, height: 18)
              .overlay(Circle().strokeBorder(.primary.opacity(0.2)))
              .padding(3)
              .overlay(
                Circle().strokeBorder(
                  model.color == color ? Color.accentColor : .clear, lineWidth: 2))
          }.buttonStyle(.plain).help(color.rawValue.capitalized)
            .accessibilityLabel(color.rawValue.capitalized)
        }
      }
    }
    if subject == .text { textControls }
    if subject == .blur || subject == .pixelate {
      Slider(
        value: Binding(get: { model.strength }, set: { model.setStrength($0) }), in: 4...80,
        onEditingChanged: sliding
      ) { Text("Strength") }
      note("Blur and pixelation are not secure removal. Use solid redaction for secrets.")
    }
    if subject == .redact { note("Solid redaction replaces pixels in the exported image.") }
    if model.selected != nil {
      Button("Delete Annotation", role: .destructive) { model.deleteSelected() }
      note("Drag to move, or drag a dot to resize. ⌫ deletes.")
    } else if model.tool == .select {
      note("Click an annotation to move, resize or delete it.")
    }
  }
  @ViewBuilder var textControls: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 4) {
        ForEach(TextStyle.allCases) { style in
          Button {
            model.setTextStyle(style)
          } label: {
            Text("Ag").font(Font(style.font(16) as CTFont))
              .frame(maxWidth: .infinity, minHeight: 30)
              .background(
                model.textStyle == style ? Color.accentColor : .primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
              )
              .foregroundStyle(model.textStyle == style ? Color.white : .primary)
              .contentShape(Rectangle())
          }.buttonStyle(.plain).help(style.rawValue).accessibilityLabel("\(style.rawValue) font")
            .accessibilityAddTraits(model.textStyle == style ? .isSelected : [])
        }
      }
      Text(model.textStyle.rawValue).font(.caption).foregroundStyle(.secondary)
    }
    LabeledContent("Size") {
      HStack(spacing: 6) {
        Slider(
          value: Binding(get: { min(200, model.textSize) }, set: { model.setTextSize($0) }),
          in: 8...200, onEditingChanged: sliding
        ).frame(width: 100).labelsHidden().accessibilityLabel("Text size")
        TextField(
          "Size", value: Binding(get: { model.textSize }, set: { model.setTextSize($0) }),
          format: .number
        ).labelsHidden().frame(width: 44).multilineTextAlignment(.trailing)
        Stepper(
          "Size", value: Binding(get: { model.textSize }, set: { model.setTextSize($0) }),
          in: Mark.textSizes, step: 2
        ).labelsHidden()
      }
    }
    // Shown at the same scale as the picture.
    ZStack {
      RoundedRectangle(cornerRadius: 8).fill(Color(white: model.color == .black ? 0.9 : 0.35))
      Text("Aa Text")
        .font(Font(model.textStyle.font(model.textSize * model.displayScale) as CTFont))
        .foregroundStyle(Color(nsColor: model.color.color)).fixedSize()
    }
    .frame(height: min(130, max(44, model.textSize * model.displayScale * 1.5)))
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .accessibilityLabel("Text size preview")
    note("Click the picture to type. Return finishes, ⇧Return adds a line. Click text to edit it.")
  }
  func sliding(_ active: Bool) {
    if active { model.begin() } else if model.editingID == nil { model.commit() }
  }
  func note(_ text: String) -> some View {
    Text(text).font(.caption).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }
  func applyResize() {
    model.finishText()
    model.select(nil)
    model.resizeWidth = min(16000, max(16, model.resizeWidth))
    model.update()
  }
  @ViewBuilder var beautifyControls: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
      ForEach(Backdrop.names, id: \.self) { name in
        Button {
          model.style.background = name
        } label: {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(
              LinearGradient(
                colors: Backdrop.colors(name).map { Color(cgColor: $0) },
                startPoint: .bottomLeading, endPoint: .topTrailing)
            )
            .frame(height: 34)
            .overlay(
              RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(
                model.style.background == name ? Color.accentColor : .primary.opacity(0.12),
                lineWidth: model.style.background == name ? 2.5 : 1))
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
      }
    }
    Picker("Custom", selection: $model.style.background) {
      ForEach(Backdrop.names + ["Solid Color", "Image"], id: \.self) { Text($0) }
    }
    if model.style.background == "Solid Color" {
      TextField("Hex Color", text: $model.style.colorHex)
    }
    if model.style.background == "Image" {
      Button("Choose Background…") {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url { model.style.backgroundPath = url.path }
      }
    }
    slider("Padding", value: $model.style.padding, range: 0...240)
    slider("Corners", value: $model.style.radius, range: 0...80)
    slider("Shadow", value: $model.style.shadow, range: 0...100)
    Picker("Aspect Ratio", selection: $model.style.aspect) {
      ForEach(["Auto", "1:1", "16:9", "4:3", "9:16"], id: \.self) { Text($0) }
    }
    Picker("Position", selection: $model.style.position) {
      ForEach(["Center", "Top", "Bottom"], id: \.self) { Text($0) }
    }
    Toggle("Window Frame", isOn: $model.style.frame)
  }
  func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
    LabeledContent(title) {
      HStack {
        Slider(value: value, in: range).frame(width: 120)
        Text("\(Int(value.wrappedValue))").monospacedDigit().foregroundStyle(.secondary)
          .frame(width: 30, alignment: .trailing)
      }
    }
  }
  var presetControls: some View {
    Section("Presets") {
      HStack {
        TextField("Name", text: $presetName).labelsHidden()
        Button("Save") {
          var saved = presets
          saved[presetName] = model.style
          presetData = (try? JSONEncoder().encode(saved)) ?? Data()
        }
      }
      ForEach(presets.keys.sorted(), id: \.self) { name in
        HStack {
          Button(name) { if let style = presets[name] { model.style = style } }
          Spacer()
          Button {
            var saved = presets
            saved.removeValue(forKey: name)
            presetData = (try? JSONEncoder().encode(saved)) ?? Data()
          } label: {
            Image(systemName: "trash")
          }.buttonStyle(.borderless)
        }
      }
    }
  }
}
func imageProvider(_ image: CGImage) -> NSItemProvider {
  let provider = NSItemProvider()
  provider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) {
    completion in
    do { completion(try Images.data(image), nil) } catch { completion(nil, error) }
    return nil
  }
  return provider
}
