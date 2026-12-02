import CoreImage
import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// Streams the scrolling region continuously, so fast scrolling leaves intermediate frames to align
/// against. Frames arrive only when the content changes and stay in memory only briefly.
final class ScrollFrameSource: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private let queue = DispatchQueue(label: "dev.local.snapkit.scroll", qos: .userInteractive)
  private var pending: [CGImage] = []
  private var newest: CGImage?
  private var arrived = ContinuousClock.now
  private var failure: Error?
  private var stream: SCStream?

  func start(filter: SCContentFilter, configuration: SCStreamConfiguration) async throws {
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    configuration.colorSpaceName = CGColorSpace.sRGB
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    configuration.queueDepth = 6
    configuration.showsCursor = false
    let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    try await stream.startCapture()
    self.stream = stream
  }
  func stop() {
    let active = stream
    stream = nil
    Task { try? await active?.stopCapture() }
  }
  /// Removes and returns the frames received since the previous call, oldest first.
  func take() throws -> [CGImage] {
    try lock.withLock {
      if let failure { throw failure }
      defer { pending = [] }
      return pending
    }
  }
  var latest: CGImage? { lock.withLock { newest } }
  /// Time since the content last changed.
  var quiet: Duration { lock.withLock { arrived.duration(to: .now) } }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    lock.withLock { failure = error }
  }
  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard type == .screen,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
      let buffer = CMSampleBufferGetImageBuffer(sample),
      let image = Self.copy(buffer)
    else { return }
    lock.withLock {
      newest = image
      arrived = .now
      pending.append(image)
      // When processing falls behind, thin the backlog evenly instead of losing a stretch of it.
      let limit = max(6, min(24, 160_000_000 / max(1, image.bytesPerRow * image.height)))
      if pending.count > limit {
        pending = pending.enumerated().filter { $0.offset % 2 == 0 || $0.offset == limit }.map(
          \.element)
      }
    }
  }
  /// Copies the pixels so the stream can reuse its buffer immediately.
  private static func copy(_ buffer: CVPixelBuffer) -> CGImage? {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    guard width > 0, height > 0 else { return nil }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let rowBytes = width * 4
    var data = Data(count: rowBytes * height)
    data.withUnsafeMutableBytes { target in
      for row in 0..<height {
        memcpy(target.baseAddress! + row * rowBytes, base + row * stride, rowBytes)
      }
    }
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: rowBytes, space: space,
      bitmapInfo: CGBitmapInfo(
        rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }
}
