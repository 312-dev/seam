import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

/// Hands Dart what the Share menu's Seam extension saved (Seam Share/
/// ShareViewController.swift), on the channels of the receive_sharing_intent
/// plugin, which has no macOS side of its own. lib/utils/
/// shared_media_intake.dart then takes a share here as it does on iOS.
///
/// The extension copies each shared item into a folder of its own under the
/// app group's `SharedItems` folder, writes the list there as `Share.json`,
/// and opens the app with a `ShareMedia-<bundle id>:share` link. On that
/// link every list waiting under `SharedItems` is taken once (its
/// `Share.json` is removed; the files stay for the composer to send) and
/// handed over: at once when Dart listens, else kept for its
/// `getInitialMedia` until `reset`.
///
/// Files opened with Seam from Finder's Open With (`CFBundleDocumentTypes`
/// in Info.plist) are handed over the same way, from where they are: the
/// system lets the app read a file it was asked to open.
final class ShareIntake: NSObject, FlutterAppLifecycleDelegate, FlutterStreamHandler {
  private let window: NSWindow
  private let groupId: String?
  private var events: FlutterEventSink?
  /// What came before Dart listened, as the plugin's JSON list.
  private var initial: String?

  private init(window: NSWindow) {
    self.window = window
    groupId = Bundle.main.object(forInfoDictionaryKey: "AppGroupId") as? String
  }

  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow) {
    let intake = ShareIntake(window: window)
    FlutterMethodChannel(
      name: "receive_sharing_intent/messages", binaryMessenger: registrar.messenger
    ).setMethodCallHandler(intake.handle)
    FlutterEventChannel(
      name: "receive_sharing_intent/events-media", binaryMessenger: registrar.messenger
    ).setStreamHandler(intake)
    registrar.addApplicationDelegate(intake)
  }

  private var scheme: String { "ShareMedia-\(Bundle.main.bundleIdentifier ?? "")" }

  func handleOpen(_ urls: [URL]) -> Bool {
    let shared = urls.contains { $0.scheme?.caseInsensitiveCompare(scheme) == .orderedSame }
    let opened = urls.filter { $0.isFileURL }
    guard shared || !opened.isEmpty else { return false }
    // The window may have been closed while the app kept running.
    window.makeKeyAndOrderFront(nil)
    // Off the main thread: opening the group container can wait on the
    // system's "would like to access data from other apps" prompt, which
    // macOS shows when the app's signature has no team ID (a local ad hoc
    // build), and the window would hang until it is answered.
    DispatchQueue.global(qos: .userInitiated).async {
      let files: [Any] =
        (shared ? self.takeShares() : []) + opened.compactMap(Self.describe).map { $0 as Any }
      guard !files.isEmpty,
        let data = try? JSONSerialization.data(withJSONObject: files),
        let json = String(data: data, encoding: .utf8)
      else { return }
      DispatchQueue.main.async { self.deliver(json) }
    }
    return true
  }

  /// A file opened with Seam as the plugin describes a shared one, or nil
  /// for a folder.
  private static func describe(_ url: URL) -> [String: String]? {
    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
    if values?.isDirectory == true { return nil }
    let type = values?.contentType
    let kind: String
    if type?.conforms(to: .image) == true {
      kind = "image"
    } else if type?.conforms(to: .movie) == true {
      kind = "video"
    } else {
      kind = "file"
    }
    var file = ["path": url.path, "type": kind]
    file["mimeType"] = type?.preferredMIMEType
    return file
  }

  private func deliver(_ json: String) {
    if let events = events {
      events(json)
    } else {
      initial = json
    }
  }

  /// Every share the extension left, oldest first, with its list removed so
  /// that it is taken once.
  private func takeShares() -> [Any] {
    guard
      let groupId = groupId,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: groupId)
    else { return [] }
    let root = container.appendingPathComponent("SharedItems", isDirectory: true)
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil)) ?? []
    var files: [Any] = []
    for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let list = folder.appendingPathComponent("Share.json")
      guard let data = try? Data(contentsOf: list) else { continue }
      try? FileManager.default.removeItem(at: list)
      guard let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
        NSLog("Seam: unreadable share list %@", list.path)
        continue
      }
      files += items
    }
    return files
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getInitialMedia":
      result(initial)
    case "reset":
      initial = nil
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    self.events = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    return nil
  }
}
