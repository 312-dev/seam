import AVFoundation
import Cocoa
import FlutterMacOS

/// Cuts a still from a video file with AVFoundation for `VideoPoster`
/// (lib/utils/video_poster.dart): the poster of a video message that came
/// without a thumbnail, and the thumbnail of a video being sent.
///
/// `frame` takes `path` and `positionMs` and answers a JPEG of the frame
/// there, upright (the track's rotation applied) and at the video's own
/// size. A position past the end reads the last frame. It fails when the
/// file has no video track or no frame can be decoded.
enum VideoPosterChannel {
  static let name = "chat.fluffy.fluffychat/video_poster"
  private static var channel: FlutterMethodChannel?

  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "frame" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
        let path = args["path"] as? String,
        let positionMs = args["positionMs"] as? Int
      else {
        result(
          FlutterError(code: "bad_args", message: "Expected path and positionMs.", details: nil))
        return
      }
      Task.detached(priority: .userInitiated) {
        let answer: Any
        do {
          answer = FlutterStandardTypedData(bytes: try await frame(path: path, positionMs: positionMs))
        } catch {
          answer = FlutterError(
            code: "no_frame", message: error.localizedDescription, details: nil)
        }
        DispatchQueue.main.async { result(answer) }
      }
    }
    self.channel = channel
  }

  enum Failure: LocalizedError {
    case noVideo
    case noImage
    var errorDescription: String? {
      switch self {
      case .noVideo: return "The file has no video track."
      case .noImage: return "The frame could not be encoded."
      }
    }
  }

  static func frame(path: String, positionMs: Int) async throws -> Data {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let tracks = try await asset.loadTracks(withMediaType: .video)
    guard !tracks.isEmpty else { throw Failure.noVideo }
    let duration = try await asset.load(.duration)

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    let tolerance = CMTime(value: 1, timescale: 10)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance

    var time = CMTime(value: CMTimeValue(positionMs), timescale: 1000)
    if duration.isNumeric, time > duration {
      // The last frame: a little before the end, where one can be decoded.
      time = CMTimeMaximum(.zero, CMTimeSubtract(duration, tolerance))
    }
    let image: CGImage = try await withCheckedThrowingContinuation { continuation in
      generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) {
        _, image, _, outcome, error in
        if let image = image, outcome == .succeeded {
          continuation.resume(returning: image)
        } else {
          continuation.resume(throwing: error ?? Failure.noImage)
        }
      }
    }
    guard
      let jpeg = NSBitmapImageRep(cgImage: image).representation(
        using: .jpeg, properties: [.compressionFactor: 0.8])
    else { throw Failure.noImage }
    return jpeg
  }
}
