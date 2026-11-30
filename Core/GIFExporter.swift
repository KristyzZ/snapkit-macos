import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Converts a recording into a looping GIF on this Mac.
enum GIFExporter {
  static let maximumDuration = 60.0
  /// Frames are held in memory until the file is written, so their number and size are bounded.
  static let maximumFrames = 300
  static let maximumSide = 800
  static func frameRate(duration: Double) -> Double {
    min(10, Double(maximumFrames) / max(0.1, duration))
  }
  static func export(_ video: URL, to destination: URL) async throws {
    let asset = AVURLAsset(url: video)
    let duration = try await asset.load(.duration).seconds
    guard duration > 0 else { throw SnapError(message: "The recording is empty.") }
    guard duration <= maximumDuration else {
      throw SnapError(
        message:
          "GIF export is limited to \(Int(maximumDuration)) seconds. The MP4 keeps the whole recording."
      )
    }
    let rate = frameRate(duration: duration)
    let count = max(1, min(maximumFrames, Int((duration * rate).rounded(.down))))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maximumSide, height: maximumSide)
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / rate, preferredTimescale: 600)
    generator.requestedTimeToleranceAfter = .zero
    guard
      let output = CGImageDestinationCreateWithURL(
        destination as CFURL, UTType.gif.identifier as CFString, count, nil)
    else { throw SnapError(message: "Cannot create the GIF.") }
    CGImageDestinationSetProperties(
      output,
      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let delay = duration / Double(count)
    let frame =
      [
        kCGImagePropertyGIFDictionary: [
          kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
        ]
      ] as CFDictionary
    for index in 0..<count {
      try Task.checkCancellation()
      let time = CMTime(seconds: Double(index) * delay, preferredTimescale: 600)
      let image = try await generator.image(at: time).image
      CGImageDestinationAddImage(output, image, frame)
    }
    guard CGImageDestinationFinalize(output) else {
      throw SnapError(message: "GIF encoding failed.")
    }
  }
}
