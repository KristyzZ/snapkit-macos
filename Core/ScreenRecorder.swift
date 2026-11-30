import AVFoundation
import ScreenCaptureKit

/// One screen recording, written straight to an MP4 file by ScreenCaptureKit. No audio is recorded.
final class RecordingSession: NSObject, SCRecordingOutputDelegate, SCStreamDelegate,
  @unchecked Sendable
{
  let url: URL
  private var stream: SCStream?
  private var output: SCRecordingOutput?
  private let lock = NSLock()
  private var finished: Result<Void, Error>?
  /// Called if the system ends the recording, for example from the menu bar's sharing control.
  var interrupted: (@Sendable () -> Void)?
  init(url: URL) { self.url = url }

  /// H.264 plays everywhere but stops at 4096 pixels, so larger areas use HEVC.
  static func codec(width: Int, height: Int) -> AVVideoCodecType {
    max(width, height) > 4096 ? .hevc : .h264
  }
  func start(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws {
    let recording = SCRecordingOutputConfiguration()
    recording.outputURL = url
    recording.outputFileType = .mp4
    recording.videoCodecType = Self.codec(
      width: configuration.width, height: configuration.height)
    let output = SCRecordingOutput(configuration: recording, delegate: self)
    let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    try stream.addRecordingOutput(output)
    self.stream = stream
    self.output = output
    try await stream.startCapture()
  }
  /// Stops and waits until the file is complete.
  func stop() async throws {
    // Stopping fails harmlessly when the system has already ended the stream.
    try? await stream?.stopCapture()
    stream = nil
    for _ in 0..<200 {
      if let result = outcome() {
        try result.get()
        break
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard outcome() != nil, size > 0 else {
      throw SnapError(message: "The recording could not be saved.")
    }
  }
  private func outcome() -> Result<Void, Error>? {
    lock.lock()
    defer { lock.unlock() }
    return finished
  }
  private func finish(_ result: Result<Void, Error>) {
    lock.lock()
    defer { lock.unlock() }
    if finished == nil { finished = result }
  }
  func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
    finish(.success(()))
  }
  func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
    finish(.failure(error))
    interrupted?()
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) { interrupted?() }
}
