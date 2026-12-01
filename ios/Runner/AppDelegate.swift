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
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    ApnsTokenChannel.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    EffectHaptics.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    DataDetectors.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    NetworkMetering.shared.attach(to: engineBridge.applicationRegistrar.messenger())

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
