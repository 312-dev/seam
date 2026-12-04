import Flutter
import PhotosUI
import UIKit

/// The photo picker inside the attachment panel, for
/// lib/utils/embedded_photo_picker.dart: PHPickerViewController shown
/// inline as a platform view ([viewType]), its selection continuous, so each
/// item the user picks or unpicks is reported at once while the panel stays
/// open. PHPicker runs out of process and hands the app only what the user
/// picks; reading asset identifiers from it needs no photo library
/// permission, and the app asks for none. Picked items are copied and
/// thumbnailed by [MediaPickerChannel], as a gallery pick is.
///
/// The [viewType] channel answers `isSupported`: iOS 17 or newer, the first
/// with inline, continuous selection and deselecting from the app. Each
/// view talks on `<viewType>/<view id>`; see the Dart side for its calls.
/// An item's `key` is its asset identifier.
enum EmbeddedPhotoPicker {
  static let viewType = "chat.fluffy.fluffychat/embedded_photo_picker"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: viewType, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isSupported":
        if #available(iOS 17.0, *) {
          result(true)
        } else {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    if #available(iOS 17.0, *) {
      registrar.register(Factory(messenger: registrar.messenger()), withId: viewType)
    }
  }
}

@available(iOS 17.0, *)
private final class Factory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?)
    -> FlutterPlatformView
  {
    PickerView(
      frame: frame,
      channel: FlutterMethodChannel(
        name: "\(EmbeddedPhotoPicker.viewType)/\(viewId)", binaryMessenger: messenger),
      params: args as? [String: Any] ?? [:])
  }
}

@available(iOS 17.0, *)
private final class PickerView: NSObject, FlutterPlatformView, PHPickerViewControllerDelegate {
  private let container: UIView
  private let picker: PHPickerViewController
  private let channel: FlutterMethodChannel
  /// The asset identifiers picked now, as last reported to Dart.
  private var picked: [String]

  init(frame: CGRect, channel: FlutterMethodChannel, params: [String: Any]) {
    self.channel = channel
    let preselected = params["preselected"] as? [String] ?? []
    picked = preselected

    // With the photo library given, results carry asset identifiers and the
    // picker can show earlier picks as picked; this reads no library data,
    // so it asks for no permission.
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.filter = .any(of: [.images, .videos])
    configuration.selectionLimit = 0
    configuration.selection = .continuousAndOrdered
    configuration.preselectedAssetIdentifiers = preselected
    configuration.preferredAssetRepresentationMode = MediaPickerChannel.representationMode
    configuration.mode = .default
    configuration.edgesWithoutContentMargins = .all
    // The panel has its own actions and the composer shows what is picked.
    configuration.disabledCapabilities = [.selectionActions, .stagingArea]
    picker = PHPickerViewController(configuration: configuration)
    if let dark = params["dark"] as? Bool {
      picker.overrideUserInterfaceStyle = dark ? .dark : .light
    }
    if let accent = params["accent"] as? Int {
      picker.view.tintColor = UIColor(argb: accent)
    }

    container = UIView(frame: frame)
    super.init()
    picker.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    attachPicker()
  }

  deinit {
    channel.setMethodCallHandler(nil)
    picker.willMove(toParent: nil)
    picker.view.removeFromSuperview()
    picker.removeFromParent()
  }

  func view() -> UIView { container }

  /// Puts the picker in [container] as a child of the window's top view
  /// controller, which PHPicker needs to show inline.
  private func attachPicker() {
    let parent = Self.topViewController()
    if let parent { parent.addChild(picker) }
    picker.view.frame = container.bounds
    picker.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    container.addSubview(picker.view)
    if let parent { picker.didMove(toParent: parent) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "deselect":
      let keys = call.arguments as? [String] ?? []
      picked.removeAll { keys.contains($0) }
      picker.deselectAssets(withIdentifiers: keys)
      result(nil)
    case "setExpanded":
      // The picker follows its view's size; nothing to tell it.
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// With continuous selection this is called on every change, with
  /// everything picked now: what is new is granted, what is gone revoked.
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    let now = results.compactMap(\.assetIdentifier)
    let gone = picked.filter { !now.contains($0) }
    var granted: [[String: Any?]] = []
    for result in results {
      guard let key = result.assetIdentifier, !picked.contains(key),
        var item = MediaPickerChannel.shared.register(result)
      else { continue }
      item["key"] = key
      granted.append(item)
    }
    picked = now
    if !gone.isEmpty { channel.invokeMethod("revoked", arguments: gone) }
    if !granted.isEmpty { channel.invokeMethod("granted", arguments: granted) }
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
}

extension UIColor {
  /// A colour from Flutter's 0xAARRGGBB.
  fileprivate convenience init(argb: Int) {
    self.init(
      red: CGFloat((argb >> 16) & 0xFF) / 255,
      green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255)
  }
}
