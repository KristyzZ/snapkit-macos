import AppKit
import SwiftUI

@MainActor final class EditorModel: ObservableObject {
  let original: CGImage
  @Published var image: CGImage
  @Published var tool: EditTool = .arrow
  @Published var text = "Annotation"
  @Published var strength = 20.0
  @Published var style = BeautyStyle()
  @Published var resizeWidth: Double
  @Published var marks: [Mark] = []
  var redoMarks: [Mark] = []
  @Published var rendering = false
  @Published var error = ""
  private var generation = 0
  init(image: CGImage) {
    original = image
    self.image = image
    resizeWidth = Double(image.width)
  }
  func add(start: CGPoint, end: CGPoint) {
    marks.append(
      Mark(
        tool: tool, start: start, end: end, text: text, strength: strength,
        number: marks.filter { $0.tool == .number }.count + 1))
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
struct EditorView: View {
  let controller: AppController
  @ObservedObject var model: EditorModel
  @State var start: CGPoint?
  @State var end: CGPoint?
  @State var presetName = "My Preset"
  @AppStorage("beautyPresets") var presetData = Data()
  var presets: [String: BeautyStyle] {
    (try? JSONDecoder().decode([String: BeautyStyle].self, from: presetData)) ?? [:]
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button {
          model.undo()
        } label: {
          Image(systemName: "arrow.uturn.backward")
        }.help("Undo").keyboardShortcut("z").disabled(model.marks.isEmpty)
        Button {
          model.redo()
        } label: {
          Image(systemName: "arrow.uturn.forward")
        }.help("Redo").keyboardShortcut("z", modifiers: [.command, .shift])
        Divider().frame(height: 20)
        Picker("Tool", selection: $model.tool) {
          ForEach(EditTool.allCases) { Text($0.rawValue).tag($0) }
        }.frame(width: 170).disabled(
          model.style.enabled || model.resizeWidth != Double(model.original.width))
        Spacer()
        if model.rendering { ProgressView().controlSize(.small) }
        Button("Extract Text") { controller.extract(model.image) }
        Button("Copy") { Images.copy(model.image) }.keyboardShortcut("c").disabled(model.rendering)
        Button("Save…") { controller.saveAs(model.image) }.keyboardShortcut("s").disabled(
          model.rendering)
      }.padding(12)
      Divider()
      HSplitView {
        GeometryReader { geo in
          let scale = min(
            (geo.size.width - 40) / CGFloat(model.image.width),
            (geo.size.height - 40) / CGFloat(model.image.height))
          let size = CGSize(
            width: CGFloat(model.image.width) * scale, height: CGFloat(model.image.height) * scale)
          VStack {
            Spacer()
            HStack {
              Spacer()
              Image(nsImage: Images.ns(model.image)).resizable().interpolation(.high).frame(
                width: max(1, size.width), height: max(1, size.height)
              )
              .overlay {
                if let start, let end {
                  Rectangle().stroke(.red, style: StrokeStyle(lineWidth: 1, dash: [4])).frame(
                    width: abs(end.x - start.x), height: abs(end.y - start.y)
                  ).position(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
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
                  guard !model.style.enabled, model.resizeWidth == Double(model.original.width),
                    !model.rendering
                  else { return }
                  model.add(
                    start: CGPoint(
                      x: value.startLocation.x / scale, y: value.startLocation.y / scale),
                    end: CGPoint(x: value.location.x / scale, y: value.location.y / scale))
                }
              )
              .onDrag { imageProvider(model.image) }
              Spacer()
            }
            Spacer()
          }
        }.frame(minWidth: 450).background(.quaternary.opacity(0.3))
        ScrollView {
          Form {
            Section("Tool") {
              Text(model.tool.rawValue).font(.headline)
              if model.tool == .text { TextField("Text", text: $model.text) }
              if [.blur, .pixelate, .text].contains(model.tool) {
                Slider(value: $model.strength, in: 4...80) { Text("Strength / Size") }
              }
              if model.tool == .redact {
                Text("Solid redaction replaces pixels in the exported image.").font(.caption)
              }
              if model.tool == .blur || model.tool == .pixelate {
                Text(
                  "Blur and pixelation do not guarantee secure removal. Use solid redaction for secrets."
                ).font(.caption)
              }
              Text("Drag on the image to apply. Undo, then redraw to adjust a region.").font(
                .caption
              ).foregroundStyle(.secondary)
            }
            Section("Resize") {
              TextField("Width in pixels", value: $model.resizeWidth, format: .number).onSubmit {
                model.resizeWidth = min(16000, max(16, model.resizeWidth))
                model.update()
              }
              Button("Apply Resize") {
                model.resizeWidth = min(16000, max(16, model.resizeWidth))
                model.update()
              }
              Text("Apply annotations before resizing or styling.").font(.caption).foregroundStyle(
                .secondary)
            }
            Section("Presentation") {
              Toggle("Beautify", isOn: $model.style.enabled)
              Picker("Background", selection: $model.style.background) {
                ForEach(
                  ["Aurora", "Midnight", "Paper", "Sunset", "Solid Color", "Image"], id: \.self
                ) { Text($0) }
              }
              if model.style.background == "Solid Color" {
                TextField("Hex Color", text: $model.style.colorHex)
              }
              if model.style.background == "Image" {
                Button("Choose Background…") {
                  let panel = NSOpenPanel()
                  panel.allowedContentTypes = [.image]
                  if panel.runModal() == .OK, let url = panel.url {
                    model.style.backgroundPath = url.path
                  }
                }
              }
              LabeledContent("Padding", value: "\(Int(model.style.padding)) px")
              Slider(value: $model.style.padding, in: 0...240)
              LabeledContent("Corners", value: "\(Int(model.style.radius)) px")
              Slider(value: $model.style.radius, in: 0...80)
              LabeledContent("Shadow", value: "\(Int(model.style.shadow)) px")
              Slider(value: $model.style.shadow, in: 0...100)
              Picker("Aspect Ratio", selection: $model.style.aspect) {
                ForEach(["Auto", "1:1", "16:9", "4:3", "9:16"], id: \.self) { Text($0) }
              }
              Picker("Position", selection: $model.style.position) {
                ForEach(["Center", "Top", "Bottom"], id: \.self) { Text($0) }
              }
              Toggle("Window Frame", isOn: $model.style.frame)
              TextField("Preset name", text: $presetName)
              Button("Save Preset") {
                var saved = presets
                saved[presetName] = model.style
                presetData = (try? JSONEncoder().encode(saved)) ?? Data()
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
                  }
                }
              }
            }
          }.formStyle(.grouped)
        }.frame(minWidth: 270, idealWidth: 290, maxWidth: 330)
      }
      if !model.error.isEmpty { Text(model.error).foregroundStyle(.red).padding(8) }
      HStack {
        Text("\(model.image.width) × \(model.image.height) px")
        Spacer()
        Text("Original preserved • Export is flattened")
      }.font(.caption).foregroundStyle(.secondary).padding(8)
    }.onChange(of: model.style) { _, _ in model.update() }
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
