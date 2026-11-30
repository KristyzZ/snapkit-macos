import AVFoundation
import AVKit
import AppKit
import SwiftUI

/// Trimming with the system's own video trim bar.
@MainActor final class TrimModel: ObservableObject {
  let video: URL
  let player: AVPlayer
  @Published var trimming = false
  @Published var saving = false
  @Published var message = ""
  weak var view: AVPlayerView?
  /// Receives the new file once it has been written.
  var saved: (URL) -> Void = { _ in }
  init(video: URL) {
    self.video = video
    player = AVPlayer(url: video)
  }
  /// Shows the trim handles as soon as the player has loaded the video.
  func begin() async {
    guard !trimming, !saving else { return }
    for _ in 0..<100 {
      if view?.canBeginTrimming == true { break }
      try? await Task.sleep(for: .milliseconds(50))
    }
    guard let view, view.canBeginTrimming else {
      message = "This video cannot be trimmed."
      return
    }
    player.pause()
    message = "Drag the yellow handles, then press Trim."
    trimming = true
    let result = await view.beginTrimming()
    trimming = false
    if result == .okButton {
      await save()
    } else {
      message = ""
      resetRange()
    }
  }
  private func resetRange() {
    player.currentItem?.reversePlaybackEndTime = .invalid
    player.currentItem?.forwardPlaybackEndTime = .invalid
  }
  /// Writes the range chosen in the player to a new file beside the original.
  func save() async {
    guard let item = player.currentItem, !saving else { return }
    saving = true
    defer { saving = false }
    do {
      let duration = try await item.asset.load(.duration)
      guard
        let range = VideoTrimmer.range(
          start: item.reversePlaybackEndTime, end: item.forwardPlaybackEndTime, duration: duration)
      else {
        message = "Nothing was removed."
        resetRange()
        return
      }
      let destination = Naming.unique(
        video.deletingLastPathComponent(),
        name: video.deletingPathExtension().lastPathComponent + "-trimmed", ext: "mp4")
      message = "Saving…"
      try await VideoTrimmer.trim(video, to: destination, range: range)
      resetRange()
      message = "Saved \(destination.lastPathComponent)"
      saved(destination)
    } catch { message = error.localizedDescription }
  }
}
private struct TrimPlayer: NSViewRepresentable {
  let model: TrimModel
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.player = model.player
    view.controlsStyle = .inline
    model.view = view
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause() }
}
struct TrimView: View {
  @ObservedObject var model: TrimModel
  var body: some View {
    VStack(spacing: 0) {
      TrimPlayer(model: model).frame(minWidth: 520, minHeight: 300)
      Divider()
      HStack(spacing: 10) {
        if model.saving { ProgressView().controlSize(.small) }
        Text(model.message).font(.callout).foregroundStyle(.secondary).lineLimit(1)
          .truncationMode(.middle)
        Spacer()
        Button("Trim…") { Task { await model.begin() } }
          .disabled(model.trimming || model.saving)
      }.padding(.horizontal, 14).padding(.vertical, 10)
      Text("Trimming saves a new file. The original recording is kept.")
        .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
    }
    .task { await model.begin() }
  }
}

extension AppController {
  @discardableResult func trim(_ video: URL) -> TrimModel? {
    let key = "trim-" + video.path
    if let open = trimmers[key], windows[key] != nil {
      windows[key]?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return open
    }
    let model = TrimModel(video: video)
    model.saved = { [weak self] url in
      self?.windows[key]?.close()
      self?.showRecordingResult(url)
    }
    trimmers[key] = model
    window(
      key, title: "Trim \(video.lastPathComponent)", size: NSSize(width: 760, height: 520),
      view: TrimView(model: model))
    return model
  }
  func openVideo() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie]
    panel.allowsMultipleSelection = false
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url { trim(url) }
  }
}
