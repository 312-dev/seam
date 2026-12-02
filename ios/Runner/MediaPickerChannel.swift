import AVFoundation
import Flutter
import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// The gallery picker for lib/utils/early_media_picker.dart on the
/// `chat.fluffy.fluffychat/media_picker` channel, answered the way
/// MediaPickerBridge.kt answers it on Android: `pick` answers with the
/// chosen items the moment PHPickerViewController closes, and each item is
/// then copied into the app's container on request while the composer shows
/// its tile.
///
/// PHPicker runs out of process and hands the app only what the user chose,
/// so it needs no photo library permission and the app never asks for one.
///
/// `pick` takes an `owner` and answers a list of maps with `id`, `uri`
/// (`phpicker:<id>`), `mimeType`, `name` and `size` (always null: PHPicker
/// does not tell it before the file is loaded), in the order the user
/// picked; empty when the user leaves the picker. With no window to present
/// from it answers `no_activity`, which sends Dart to image_picker.
/// `takeLost` answers nothing: nothing recreates the app's page while the
/// picker is open. `copy` takes `id`, has PHPicker write the item to a
/// temporary file (downloading it from iCloud first when needed), copies
/// that into `Library/Caches/picked/<id>/<name>` without its location (see
/// [Representation]) and answers the copy's path; meanwhile it sends
/// `progress` calls (`id`, `copied`, `total`) in thousandths. A copy that
/// fails answers `copy_failed`, a cancelled one `cancelled`. `thumbnail`
/// takes `uri` and `size` and answers `bytes` (JPEG), `width` and `height`,
/// made from the copy once it is there, or null. `cancel` takes `id` and
/// stops that copy, or deletes a finished one. Copies are also deleted at
/// the next start of the app.
final class MediaPickerChannel: NSObject, PHPickerViewControllerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  static let shared = MediaPickerChannel()

  private static let scheme = "phpicker:"

  private var channel: FlutterMethodChannel?
  private var pendingPick: FlutterResult?
  private weak var picker: PHPickerViewController?
  /// Every picked item until Dart cancels or releases it. Main queue only.
  private var items: [String: Item] = [:]
  private let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("picked", isDirectory: true)
  private let work = DispatchQueue(
    label: "dev.threeonetwo.seam.media-picker", qos: .userInitiated, attributes: .concurrent)

  func attach(to messenger: FlutterBinaryMessenger) {
    // Attached once per process, so no copy from an earlier run is referred
    // to by anything.
    let root = self.root
    work.async(flags: .barrier) { try? FileManager.default.removeItem(at: root) }
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/media_picker", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pick":
      pick(result)
    case "takeLost":
      result([])
    case "thumbnail":
      guard let uri = args["uri"] as? String, uri.hasPrefix(Self.scheme) else {
        result(FlutterError(code: "bad_args", message: "uri missing", details: nil))
        return
      }
      let size = args["size"] as? Int ?? 512
      thumbnail(id: String(uri.dropFirst(Self.scheme.count)), size: size, result)
    case "copy":
      guard let id = args["id"] as? String else {
        result(FlutterError(code: "bad_args", message: "id missing", details: nil))
        return
      }
      copy(id: id, result)
    case "cancel":
      if let id = args["id"] as? String { cancel(id: id) }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: Picking

  private func pick(_ result: @escaping FlutterResult) {
    guard let presenter = Self.topViewController() else {
      result(
        FlutterError(code: "no_activity", message: "The gallery cannot open now.", details: nil))
      return
    }
    // An earlier pick nobody waits for any more ends as left.
    finishPick([])
    picker?.dismiss(animated: false)

    var configuration = PHPickerConfiguration()
    configuration.filter = .any(of: [.images, .videos])
    configuration.selectionLimit = 0
    // Numbers each choice, and the results come back in that order.
    configuration.selection = .ordered
    configuration.preferredAssetRepresentationMode = Representation.mode
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = self
    // A swipe down closes the sheet without calling the picker's delegate.
    picker.presentationController?.delegate = self
    pendingPick = result
    self.picker = picker
    presenter.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    var picked: [[String: Any?]] = []
    for result in results {
      let provider = result.itemProvider
      guard let representation = Representation(provider) else {
        NSLog(
          "[MediaPicker] no image or video in a picked item: %@",
          provider.registeredTypeIdentifiers.joined(separator: ", "))
        continue
      }
      let id = UUID().uuidString
      let item = Item(id: id, provider: provider, representation: representation)
      items[id] = item
      picked.append([
        "id": id,
        "uri": Self.scheme + id,
        "mimeType": representation.type.preferredMIMEType,
        "name": item.name,
        "size": nil,
      ])
    }
    finishPick(picked)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finishPick([])
  }

  private func finishPick(_ picked: [[String: Any?]]) {
    let waiting = pendingPick
    pendingPick = nil
    waiting?(picked)
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let window =
      scenes.flatMap(\.windows).first { $0.isKeyWindow }
      ?? scenes.first { $0.activationState == .foregroundActive }?.windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }

  // MARK: Copying

  private func copy(id: String, _ result: @escaping FlutterResult) {
    guard let item = items[id], !item.cancelled else {
      result(FlutterError(code: "cancelled", message: "The copy was cancelled.", details: nil))
      return
    }
    switch item.state {
    case .copied(let url):
      result(url.path)
    case .failed(let reason):
      result(FlutterError(code: "copy_failed", message: reason, details: nil))
    case .idle, .loading:
      item.copyResult = result
      startLoad(item)
    }
  }

  /// Has PHPicker write [item] to a temporary file and copies it into the
  /// container, once.
  private func startLoad(_ item: Item) {
    guard case .idle = item.state else { return }
    item.state = .loading
    let directory = root.appendingPathComponent(item.id, isDirectory: true)
    let target = directory.appendingPathComponent(item.name)
    let representation = item.representation
    let progress = item.provider.loadFileRepresentation(
      forTypeIdentifier: representation.type.identifier
    ) { url, error in
      // The file at url is deleted when this returns, so it is copied here,
      // never read into memory whole (see Representation.copy).
      let outcome = Result<URL, Error> {
        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return try representation.copy(from: url, to: target)
      }
      DispatchQueue.main.async { self.loaded(item, outcome, target: target) }
    }
    item.progress = progress
    item.progressObservation = progress.observe(\.fractionCompleted) { [weak self] progress, _ in
      let share = representation.isVideo ? 0.5 : 1
      DispatchQueue.main.async { self?.report(item, progress.fractionCompleted * share) }
    }
  }

  /// PHPicker's file is in the container at [outcome]: a photo is done, a
  /// video goes on to lose its location.
  private func loaded(_ item: Item, _ outcome: Result<URL, Error>, target: URL) {
    item.progressObservation = nil
    item.progress = nil
    guard !item.cancelled, item.representation.isVideo, case .success(let source) = outcome
    else {
      finish(item, outcome)
      return
    }
    let session = Representation.exportWithoutLocation(from: source, to: target) {
      [weak self] outcome in
      try? FileManager.default.removeItem(at: source)
      DispatchQueue.main.async {
        item.export = nil
        self?.finish(item, outcome)
      }
    }
    item.export = session
    watchExport(item)
  }

  /// Reports a running export's progress until it ends.
  private func watchExport(_ item: Item) {
    guard let session = item.export else { return }
    report(item, 0.5 + Double(session.progress) / 2)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      self?.watchExport(item)
    }
  }

  private func report(_ item: Item, _ fraction: Double) {
    guard case .loading = item.state, !item.cancelled else { return }
    let now = Date()
    guard now.timeIntervalSince(item.lastReport) >= 0.1 else { return }
    item.lastReport = now
    channel?.invokeMethod(
      "progress",
      arguments: [
        "id": item.id,
        "copied": Int((min(max(fraction, 0), 1) * 1000).rounded()),
        "total": 1000,
      ])
  }

  private func finish(_ item: Item, _ outcome: Result<URL, Error>) {
    let reply = item.copyResult
    item.copyResult = nil
    // A copy cancelled while it ran is deleted here; Dart was answered when
    // it cancelled.
    if item.cancelled {
      item.state = .failed("cancelled")
      deleteCopy(of: item.id)
      item.takeThumbnailWaiters().forEach { $0(nil) }
      return
    }
    switch outcome {
    case .success(let url):
      item.state = .copied(url)
      reply?(url.path)
      for waiter in item.takeThumbnailWaiters() { waiter(url) }
    case .failure(let error):
      NSLog("[MediaPicker] unable to copy a picked item: %@", "\(error)")
      deleteCopy(of: item.id)
      let reason = "\((error as NSError).domain) \((error as NSError).code)"
      item.state = .failed(reason)
      reply?(FlutterError(code: "copy_failed", message: reason, details: nil))
      item.takeThumbnailWaiters().forEach { $0(nil) }
    }
  }

  /// Stops [id]'s copy and deletes what it wrote, or deletes the finished
  /// copy. Dart has dropped the tile or sent its message, so the item is
  /// forgotten too.
  private func cancel(id: String) {
    guard let item = items.removeValue(forKey: id) else { return }
    item.cancelled = true
    let reply = item.copyResult
    item.copyResult = nil
    reply?(FlutterError(code: "cancelled", message: "The copy was cancelled.", details: nil))
    if case .loading = item.state {
      // The load or export then ends, and finish deletes what it wrote.
      item.progress?.cancel()
      item.export?.cancelExport()
    } else {
      deleteCopy(of: id)
      item.takeThumbnailWaiters().forEach { $0(nil) }
    }
  }

  private func deleteCopy(of id: String) {
    let directory = root.appendingPathComponent(id, isDirectory: true)
    work.async { try? FileManager.default.removeItem(at: directory) }
  }

  // MARK: Thumbnails

  private func thumbnail(id: String, size: Int, _ result: @escaping FlutterResult) {
    guard let item = items[id], !item.cancelled else {
      result(nil)
      return
    }
    let make: (URL?) -> Void = { [work] url in
      guard let url else {
        result(nil)
        return
      }
      work.async {
        let thumbnail = Self.thumbnail(of: url, video: item.representation.isVideo, size: size)
        DispatchQueue.main.async { result(thumbnail) }
      }
    }
    switch item.state {
    case .copied(let url):
      make(url)
    case .failed:
      result(nil)
    case .idle, .loading:
      item.thumbnailWaiters.append(make)
      startLoad(item)
    }
  }

  /// A JPEG of at most [size] pixels on its long side, from the first frame
  /// of a video or from the image. ImageIO decodes only what that size
  /// needs.
  private static func thumbnail(of url: URL, video: Bool, size: Int) -> [String: Any]? {
    var image: CGImage?
    if video {
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: size, height: size)
      image = try? generator.copyCGImage(at: .zero, actualTime: nil)
    } else if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
      image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    }
    guard let image else { return nil }
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return [
      "bytes": FlutterStandardTypedData(bytes: data as Data),
      "width": image.width,
      "height": image.height,
    ]
  }
}

/// One picked item, from the pick until Dart cancels or releases it.
private final class Item {
  enum State {
    case idle
    case loading
    case copied(URL)
    case failed(String)
  }

  let id: String
  let provider: NSItemProvider
  let representation: Representation
  /// The copy's file name: the name Photos shows, with the extension of the
  /// format that is loaded.
  let name: String
  var state = State.idle
  var cancelled = false
  var progress: Progress?
  var progressObservation: NSKeyValueObservation?
  var export: AVAssetExportSession?
  var lastReport = Date.distantPast
  var copyResult: FlutterResult?
  var thumbnailWaiters: [(URL?) -> Void] = []

  init(id: String, provider: NSItemProvider, representation: Representation) {
    self.id = id
    self.provider = provider
    self.representation = representation
    let base = PickedName.safe(
      provider.suggestedName ?? (representation.isVideo ? "video" : "image"))
    if let ext = representation.type.preferredFilenameExtension,
      !base.lowercased().hasSuffix("." + ext)
    {
      name = base + "." + ext
    } else {
      name = base
    }
  }

  func takeThumbnailWaiters() -> [(URL?) -> Void] {
    let waiters = thumbnailWaiters
    thumbnailWaiters = []
    return waiters
  }
}

/// The format a picked item is copied in, chosen to send what Android's
/// Photo Picker sends for the same pick.
///
/// - Videos come as they were recorded (`.current`: HEVC stays HEVC, a
///   slow-motion video comes as its original file): PHPicker never
///   transcodes first, and the send path compresses a video only when the
///   room needs it.
/// - A JPEG, PNG, GIF or WebP photo comes as it is. Any other photo (HEIC,
///   HEIF, ProRAW and other RAW) comes as the JPEG PHPicker renders of it, as
///   iOS's image_picker path did: the send path sends a photo's bytes as
///   they are, and many Matrix clients and bridged networks cannot show
///   HEIC. A Live Photo comes as its still photo.
/// - Location is removed from photos and videos. Android's Photo Picker
///   hands an app without `ACCESS_MEDIA_LOCATION` (Seam asks for none) files
///   with their location redacted, and nothing on the send path removes it,
///   so iOS removes it here whatever the picker's Location option says.
private struct Representation {
  static let mode = PHPickerConfiguration.AssetRepresentationMode.current

  /// Photo formats sent as they are.
  private static let photoAsIs: [UTType] = [.jpeg, .png, .gif, .webP]

  let type: UTType
  let isVideo: Bool

  init?(_ provider: NSItemProvider) {
    let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
    let livePhoto = types.contains { $0.conforms(to: .livePhoto) }
    if !livePhoto, let movie = types.first(where: { $0.conforms(to: .movie) }) {
      type = movie
      isVideo = true
    } else if let photo = types.first(where: {
      $0.conforms(to: .image) && !$0.conforms(to: .livePhoto)
    }) {
      let asIs = Self.photoAsIs.contains { photo.conforms(to: $0) }
      type = asIs || !types.contains(.jpeg) ? photo : .jpeg
      isVideo = false
    } else {
      return nil
    }
  }

  /// Copies PHPicker's temporary file at [source] into the container and
  /// returns the copy. A photo is written to [target] by ImageIO without its
  /// GPS data and with its image data unchanged; a video is cloned beside
  /// [target] (APFS shares its blocks) for [exportWithoutLocation].
  func copy(from source: URL, to target: URL) throws -> URL {
    let fileManager = FileManager.default
    if isVideo {
      let clone = target.deletingLastPathComponent()
        .appendingPathComponent("source." + (type.preferredFilenameExtension ?? "mov"))
      try fileManager.copyItem(at: source, to: clone)
      return clone
    }
    if let image = CGImageSourceCreateWithURL(source as CFURL, nil),
      let imageType = CGImageSourceGetType(image),
      let metadata = CGImageSourceCopyMetadataAtIndex(image, 0, nil),
      let destination = CGImageDestinationCreateWithURL(target as CFURL, imageType, 1, nil)
    {
      var error: Unmanaged<CFError>?
      // The photo's own metadata (orientation, date, camera) is kept.
      if CGImageDestinationCopyImageSource(
        destination, image,
        [
          kCGImageDestinationMetadata: metadata,
          kCGImageDestinationMergeMetadata: true,
          kCGImageMetadataShouldExcludeGPS: true,
        ] as CFDictionary, &error)
      {
        return target
      }
      NSLog(
        "[MediaPicker] a photo is copied with its location: %@",
        "\(String(describing: error?.takeRetainedValue()))")
      try? fileManager.removeItem(at: target)
    }
    // A photo with no metadata, or one ImageIO cannot rewrite losslessly (a
    // GIF), is copied as it is.
    try fileManager.copyItem(at: source, to: target)
    return target
  }

  /// Writes the video at [source] to [target] without re-encoding it,
  /// leaving out its location and other metadata that identifies the user
  /// (`AVMetadataItemFilter.forSharing()`). AVFoundation reads and writes
  /// the samples in pieces.
  static func exportWithoutLocation(
    from source: URL, to target: URL, done: @escaping (Result<URL, Error>) -> Void
  ) -> AVAssetExportSession? {
    let asset = AVURLAsset(url: source)
    guard
      let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
    else {
      done(.failure(CocoaError(.fileWriteUnknown)))
      return nil
    }
    let fileType = UTType(filenameExtension: target.pathExtension)
      .map { AVFileType($0.identifier) }
    session.outputFileType =
      fileType.flatMap { session.supportedFileTypes.contains($0) ? $0 : nil }
      ?? session.supportedFileTypes.first
    session.outputURL = target
    session.metadataItemFilter = .forSharing()
    session.exportAsynchronously {
      switch session.status {
      case .completed:
        done(.success(target))
      default:
        done(.failure(session.error ?? CocoaError(.userCancelled)))
      }
    }
    return session
  }
}

/// File names made safe for the copy, as PickedCopies.safeName does on
/// Android.
enum PickedName {
  /// [name] without directories or characters a file name cannot hold;
  /// never "." or "..".
  static func safe(_ name: String) -> String {
    var cleaned = String(name.split(separator: "/").last ?? "")
    for character in ["\\", ":", "*", "?", "\"", "<", ">", "|"] {
      cleaned = cleaned.replacingOccurrences(of: character, with: "_")
    }
    cleaned = cleaned.trimmingCharacters(in: .whitespaces)
    return cleaned.isEmpty || cleaned.allSatisfy({ $0 == "." }) ? "file" : cleaned
  }
}
