import AppKit
import SwiftUI

@MainActor final class EditorModel: ObservableObject {
  let original: CGImage
  @Published var image: CGImage
  @Published var tool: EditTool = .arrow
  @Published var color: AnnotationColor = .red
  @Published var text = "Annotation"
  @Published var strength = 20.0
  @Published var style = BeautyStyle()
  @Published var resizeWidth: Double
  @Published var marks: [Mark] = []
  @Published var redoMarks: [Mark] = []
  @Published var rendering = false
  @Published var error = ""
  private var generation = 0
  init(image: CGImage) {
    original = image
    self.image = image
    resizeWidth = Double(image.width)
  }
  /// Annotations use original pixel coordinates, so styling and resizing come afterwards.
  var annotatable: Bool { !style.enabled && resizeWidth == Double(original.width) }
  func add(start: CGPoint, end: CGPoint) {
    marks.append(
      Mark(
        tool: tool, start: start, end: end, text: text, strength: strength,
        number: marks.filter { $0.tool == .number }.count + 1, color: color))
    redoMarks = []
    update()
  }
  func undo() {
    if let last = marks.popLast() {
      redoMarks.append(last)
      update()
    }
  }
  func redo() {
    if let last = redoMarks.popLast() {
      marks.append(last)
      update()
    }
  }
  func update() {
    generation += 1
    guard !rendering else { return }
    rendering = true
    Task {
      while true {
        let version = generation
        let original = original
        let marks = marks
        let style = style
        let width = Int(resizeWidth)
        do {
          let output = try await Task.detached(priority: .userInitiated) {
            let edited = try ImageProcessor.render(original, marks: marks, width: width)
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
}
extension EditTool {
  var symbol: String {
    switch self {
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
      case .text, .number: break
      }
    }
    .allowsHitTesting(false)
  }
}
struct EditorView: View {
  let controller: AppController
  @ObservedObject var model: EditorModel
  @State var start: CGPoint?
  @State var end: CGPoint?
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
        canvas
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
    .frame(minWidth: 940, minHeight: 560)
    .onChange(of: model.style) { _, _ in model.update() }
    .onChange(of: model.image) { _, _ in copied = false }
  }
  var toolbar: some View {
    HStack(spacing: 6) {
      Button(action: model.undo) { Image(systemName: "arrow.uturn.backward") }
        .help("Undo (⌘Z)").keyboardShortcut("z").disabled(model.marks.isEmpty)
      Button(action: model.redo) { Image(systemName: "arrow.uturn.forward") }
        .help("Redo (⇧⌘Z)").keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(model.redoMarks.isEmpty)
      Spacer(minLength: 8)
      HStack(spacing: 2) {
        ForEach(EditTool.allCases) { tool in
          Button {
            model.tool = tool
          } label: {
            Image(systemName: tool.symbol).font(.system(size: 14))
              .frame(width: 32, height: 28)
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
        controller.extract(model.image)
      } label: {
        Image(systemName: "text.viewfinder")
      }.help("Extract Text")
      Image(systemName: "hand.draw").frame(width: 28).help("Drag the image to another app")
        .onDrag { imageProvider(model.image) }
      Button("Save…") { controller.saveAs(model.image) }.keyboardShortcut("s")
        .disabled(model.rendering)
      Button(copied ? "Copied" : "Copy") {
        Images.copy(model.image)
        copied = true
      }.keyboardShortcut("c").buttonStyle(.borderedProminent).disabled(model.rendering)
    }
    .controlSize(.large).padding(.horizontal, 14).padding(.vertical, 10)
  }
  var canvas: some View {
    GeometryReader { geo in
      let scale = min(
        1,
        min(
          (geo.size.width - 64) / CGFloat(model.image.width),
          (geo.size.height - 64) / CGFloat(model.image.height)))
      let size = CGSize(
        width: max(1, CGFloat(model.image.width) * scale),
        height: max(1, CGFloat(model.image.height) * scale))
      Image(nsImage: Images.ns(model.image)).resizable().interpolation(.high)
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        .overlay {
          if let start, let end, model.annotatable {
            DragPreview(
              tool: model.tool, color: Color(nsColor: model.color.color), start: start, end: end)
          }
        }
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { value in
            start = value.startLocation
            end = value.location
          }.onEnded { value in
            defer {
              start = nil
              end = nil
            }
            guard model.annotatable, !model.rendering, scale > 0 else { return }
            model.add(
              start: CGPoint(x: value.startLocation.x / scale, y: value.startLocation.y / scale),
              end: CGPoint(x: value.location.x / scale, y: value.location.y / scale))
          }
        )
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
    }
    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.primary.opacity(0.07))
  }
  var inspector: some View {
    Form {
      Section(model.tool.rawValue) {
        if !model.annotatable {
          Text("Turn off Beautify and reset the width to keep annotating.")
            .font(.caption).foregroundStyle(.secondary)
        }
        if model.tool.usesColor {
          HStack(spacing: 8) {
            ForEach(AnnotationColor.allCases) { color in
              Button {
                model.color = color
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
        if model.tool == .text { TextField("Text", text: $model.text) }
        if [.blur, .pixelate, .text].contains(model.tool) {
          Slider(value: $model.strength, in: 4...80) {
            Text(model.tool == .text ? "Size" : "Strength")
          }
        }
        if model.tool == .redact {
          Text("Solid redaction replaces pixels in the exported image.").font(.caption)
            .foregroundStyle(.secondary)
        }
        if model.tool == .blur || model.tool == .pixelate {
          Text("Blur and pixelation are not secure removal. Use solid redaction for secrets.")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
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
  func applyResize() {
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
