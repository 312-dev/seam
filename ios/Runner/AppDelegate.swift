import UIKit
import Flutter
import Network
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // A notification button that does not open the app (Reply, Mark as
    // read) is handled by a Flutter engine the notifications plugin starts
    // for it, which needs the plugins registered like the main one.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    SendingTask.shared.register()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    ApnsTokenChannel.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    EffectHaptics.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    DataDetectors.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    NetworkMetering.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    ShareTarget.attach(to: engineBridge.applicationRegistrar.messenger())
    SendingTask.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    VoiceTranscriptionChannel.attach(to: engineBridge.applicationRegistrar.messenger())
    MediaPickerChannel.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "EmbeddedPhotoPicker") {
      EmbeddedPhotoPicker.register(with: registrar)
    }

    // From https://pub.dev/packages/flutter_local_notifications#-ios-setup
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    ApnsTokenChannel.shared.didRegister(deviceToken: deviceToken)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    ApnsTokenChannel.shared.didFail(error: error)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }
}

/// Answers `isMetered` on the `chat.fluffy.fluffychat/network` channel that
/// lib/utils/network_metering.dart asks: true on cellular, on a personal
/// hotspot or in Low Data Mode, and when there is no connection.
final class NetworkMetering {
  static let shared = NetworkMetering()

  private let monitor = NWPathMonitor()
  private var path: NWPath?

  func attach(to messenger: FlutterBinaryMessenger) {
    monitor.pathUpdateHandler = { [weak self] path in
      DispatchQueue.main.async { self?.path = path }
    }
    monitor.start(queue: DispatchQueue(label: "dev.threeonetwo.seam.network"))
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/network",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "isMetered" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let path = self?.path else {
        result(true)
        return
      }
      result(path.status != .satisfied || path.isExpensive || path.isConstrained)
    }
  }
}

/// Answers `takeShareTarget` on the `chat.fluffy.fluffychat/share` channel
/// that lib/utils/android_direct_share.dart asks when a share arrives: the
/// Matrix room ID of the conversation picked among the suggestions of the
/// system's share sheet, if one was. The share extension leaves it in the
/// app group's defaults under `ShareTarget` (see
/// Seam Share/ShareViewController.swift), and it is handed out once.
enum ShareTarget {
  private static let key = "ShareTarget"

  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "takeShareTarget" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let defaults = UserDefaults(
        suiteName: "group.\(Bundle.main.bundleIdentifier ?? "")")
      let target = defaults?.string(forKey: key)
      defaults?.removeObject(forKey: key)
      result(target)
    }
  }
}
