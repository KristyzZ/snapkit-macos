import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor final class ActiveRecording {
  let session: RecordingSession
  let rect: CGRect
  let started = Date()
  var panels: [NSPanel] = []
  var stopping = false
  init(session: RecordingSession, rect: CGRect) {
    self.session = session
    self.rect = rect
  }
}
struct RecordingBar: View {
  let started: Date
  let stop: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Circle().fill(.red).frame(width: 10, height: 10)
      TimelineView(.periodic(from: started, by: 1)) { context in
        Text(Self.time(context.date.timeIntervalSince(started)))
          .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
      }
      Button("Stop", action: stop).buttonStyle(PillButtonStyle(prominent: true))
    }
    .padding(.leading, 16).padding(.trailing, 8).frame(height: 44).fixedSize()
    .floatingSurface(radius: 22)
  }
  static func time(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    return String(format: "%d:%02d", total / 60, total % 60)
  }
}
@MainActor final class RecordingResultModel: ObservableObject {
  let video: URL
  @Published var thumbnail: NSImage?
  @Published var detail = ""
  @Published var gif: URL?
  @Published var exporting = false
  @Published var error = ""
  var task: Task<Void, Never>?
  init(video: URL) { self.video = video }
  func load() async {
    let asset = AVURLAsset(url: video)
    let seconds = (try? await asset.load(.duration).seconds) ?? 0
    let bytes = (try? video.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    detail =
      "\(RecordingBar.time(seconds.rounded())) · "
      + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 640, height: 640)
    if let image = try? await generator.image(at: .zero).image { thumbnail = Images.ns(image) }
  }
  func exportGIF() {
    guard !exporting else { return }
    exporting = true
    error = ""
    let video = video
    let destination = Naming.unique(
      video.deletingLastPathComponent(), name: video.deletingPathExtension().lastPathComponent,
      ext: "gif")
    task = Task {
      do {
        try await Task.detached(priority: .userInitiated) {
          try await GIFExporter.export(video, to: destination)
        }.value
        gif = destination
      } catch { self.error = error.localizedDescription }
      exporting = false
    }
  }
}
struct RecordingResultView: View {
  @ObservedObject var model: RecordingResultModel
  let trim: () -> Void
  let close: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Recording saved").font(.system(size: 13, weight: .semibold))
        Spacer()
        OverlayIconButton(symbol: "xmark", help: "Dismiss", action: close)
      }
      ZStack {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.3))
        if let thumbnail = model.thumbnail {
          Image(nsImage: thumbnail).resizable().scaledToFit()
        }
        OverlayIconButton(symbol: "play.fill", help: "Play") { NSWorkspace.shared.open(model.video) }
      }
      .frame(width: 300, height: 160).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      .onDrag { NSItemProvider(contentsOf: model.video) ?? NSItemProvider() }
      Text(model.video.lastPathComponent).font(.system(size: 11)).lineLimit(1)
        .truncationMode(.middle).frame(width: 300, alignment: .leading)
      HStack {
        Text(model.detail).font(.system(size: 11)).foregroundStyle(.secondary)
        Spacer()
        Button(action: trim) { Label("Trim", systemImage: "timeline.selection") }
          .buttonStyle(PillButtonStyle()).disabled(model.exporting)
      }.frame(width: 300)
      if !model.error.isEmpty {
        Text(model.error).font(.system(size: 11)).foregroundStyle(.orange)
          .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 8) {
        if model.exporting {
          ProgressView().controlSize(.small)
          Text("Making GIF…").font(.system(size: 11))
        } else if let gif = model.gif {
          Button("Show GIF") { NSWorkspace.shared.activateFileViewerSelecting([gif]) }
            .buttonStyle(PillButtonStyle(prominent: true))
        } else {
          Button("Export GIF") { model.exportGIF() }.buttonStyle(PillButtonStyle(prominent: true))
        }
        Spacer()
        Button("Copy") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.writeObjects([(model.gif ?? model.video) as NSURL])
        }.buttonStyle(PillButtonStyle())
        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([model.video]) }
          .buttonStyle(PillButtonStyle())
      }.frame(width: 300)
    }
    .padding(14)
    .floatingSurface(radius: 18)
    .task { await model.load() }
  }
}

extension AppController {
  /// `source` lets developer checks record one of SnapKit's own windows instead of the screen.
  func startRecording(
    _ rect: CGRect, source: (SCContentFilter, SCStreamConfiguration)? = nil
  ) async throws {
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(
      "SnapKit-" + UUID().uuidString + ".mp4")
    let session = RecordingSession(url: temporary)
    let (filter, configuration): (SCContentFilter, SCStreamConfiguration)
    if let source {
      (filter, configuration) = source
    } else {
      (filter, configuration) = try await capture.recording(rect)
    }
    let active = ActiveRecording(session: session, rect: rect)
    session.interrupted = { [weak self, weak active] in
      Task { @MainActor in
        if let self, let active, self.recording === active { await self.stopRecording() }
      }
    }
    // Panels belong to this app, so the recording leaves them out.
    let bar = hudPanel(
      RecordingBar(started: active.started) { [weak self] in
        Task { await self?.stopRecording() }
      })
    bar.isMovableByWindowBackground = true
    let region = Coordinates.quartz(rect)
    if let screen = NSScreen.screens.first(where: { $0.frame.intersects(region) }) {
      let visible = screen.visibleFrame
      var y = region.minY - bar.frame.height - 14
      if y < visible.minY + 8 { y = region.maxY + 14 }
      if y + bar.frame.height > visible.maxY - 8 { y = visible.minY + 24 }
      let x = min(
        max(region.midX - bar.frame.width / 2, visible.minX + 8),
        visible.maxX - bar.frame.width - 8)
      bar.setFrameOrigin(CGPoint(x: x, y: y))
    }
    try await session.start(filter: filter, configuration: configuration)
    active.panels = [outlinePanel(around: rect), bar]
    recording = active
    active.panels.forEach { $0.orderFrontRegardless() }
    updateStatusIcon()
  }
  /// Finishes the file, moves it into the save folder and offers GIF export.
  func stopRecording() async {
    guard let active = recording, !active.stopping else { return }
    active.stopping = true
    active.panels.forEach { $0.orderOut(nil) }
    defer {
      recording = nil
      updateStatusIcon()
    }
    do {
      try await active.session.stop()
      showRecordingResult(try store(recording: active.session.url))
    } catch {
      alert(error.localizedDescription)
    }
  }
  private func store(recording url: URL) throws -> URL {
    settings.value.sequence += 1
    let p = settings.value
    let name = Naming.name(
      template: p.template, app: "Recording", title: "", date: Date(), sequence: p.sequence,
      prefix: p.prefix, suffix: p.suffix)
    var folder = URL(fileURLWithPath: p.folder)
    if !FileManager.default.fileExists(atPath: folder.path) {
      folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
    }
    let destination = Naming.unique(folder, name: name, ext: "mp4")
    do {
      try FileManager.default.moveItem(at: url, to: destination)
    } catch {
      throw SnapError(
        message: "The recording could not be moved. It is still at \(url.path).")
    }
    return destination
  }
  func showRecordingResult(_ url: URL) {
    recordingPanel?.orderOut(nil)
    let model = RecordingResultModel(video: url)
    let panel = hudPanel(
      RecordingResultView(
        model: model, trim: { [weak self] in self?.trim(model.video) },
        close: { [weak self] in
          model.task?.cancel()
          self?.recordingPanel?.orderOut(nil)
          self?.recordingPanel = nil
        }))
    panel.isMovableByWindowBackground = true
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
      ?? NSScreen.main
    {
      // The content grows slightly once details load, so leave room above the corner.
      panel.setFrameOrigin(
        CGPoint(
          x: screen.visibleFrame.maxX - panel.frame.width - 16, y: screen.visibleFrame.minY + 16))
    }
    panel.orderFrontRegardless()
    recordingPanel = panel
  }
}
