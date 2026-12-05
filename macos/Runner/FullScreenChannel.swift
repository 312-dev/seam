import Cocoa
import FlutterMacOS

/// The main window's native full screen for lib/utils/mac_full_screen.dart,
/// which the media viewer turns on and off.
///
/// `set` (a bool) enters or leaves full screen with `toggleFullScreen`, the
/// same path as the green window button and Control-Command-F, so the window
/// moves to a Space of its own and the menu bar and title bar slide in when
/// the pointer reaches the top. `isOn` answers whether the window is in full
/// screen. The runner calls `changed` (a bool) on Dart whenever the window
/// has entered or left full screen, by any route.
enum FullScreenChannel {
  static let name = "chat.fluffy.fluffychat/full_screen"
  private static var channel: FlutterMethodChannel?
  private static var observers: [NSObjectProtocol] = []

  static func attach(to messenger: FlutterBinaryMessenger, window: NSWindow) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak window] call, result in
      guard let window = window else {
        result(false)
        return
      }
      let isOn = window.styleMask.contains(.fullScreen)
      switch call.method {
      case "isOn":
        result(isOn)
      case "set":
        guard let on = call.arguments as? Bool else {
          result(FlutterError(code: "bad_args", message: "Expected a bool.", details: nil))
          return
        }
        if on != isOn {
          NSLog("Seam full screen: %@ requested", on ? "enter" : "leave")
          window.toggleFullScreen(nil)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel

    let center = NotificationCenter.default
    for (notification, on) in [
      (NSWindow.didEnterFullScreenNotification, true),
      (NSWindow.didExitFullScreenNotification, false),
    ] {
      observers.append(
        center.addObserver(forName: notification, object: window, queue: .main) { _ in
          NSLog("Seam full screen: %@", on ? "entered" : "left")
          channel.invokeMethod("changed", arguments: on)
        })
    }
  }
}
