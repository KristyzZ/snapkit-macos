import AVFoundation

/// Saves part of a recording as a new file. The original is never changed.
enum VideoTrimmer {
  /// The part to keep, or nil when nothing would be removed or nothing would remain.
  static func range(start: CMTime, end: CMTime, duration: CMTime) -> CMTimeRange? {
    let from = start.isNumeric ? CMTimeMaximum(start, .zero) : .zero
    let to = end.isNumeric ? CMTimeMinimum(end, duration) : duration
    let tolerance = CMTime(value: 1, timescale: 20)
    guard CMTimeSubtract(to, from) > tolerance else { return nil }
    guard from > tolerance || CMTimeSubtract(duration, to) > tolerance else { return nil }
    return CMTimeRange(start: from, end: to)
  }
  /// Copies the chosen part without encoding it again, so no quality is lost.
  static func trim(_ source: URL, to destination: URL, range: CMTimeRange) async throws {
    guard
      let session = AVAssetExportSession(
        asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough)
    else { throw SnapError(message: "This video cannot be trimmed.") }
    session.timeRange = range
    do {
      try await session.export(to: destination, as: .mp4)
    } catch {
      try? FileManager.default.removeItem(at: destination)
      throw error
    }
  }
}
