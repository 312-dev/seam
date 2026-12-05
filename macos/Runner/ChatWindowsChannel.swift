import Cocoa
import FlutterMacOS
import ObjectiveC

/// Lets the engine that draws the main window draw chat windows as well
/// (lib/utils/chat_windows/macos_backend.dart), and dresses their title
/// bars.
///
/// Flutter's windowing API opens an `NSWindow` with a view of its own in the
/// running engine, but only once the engine counts views past the implicit
/// one, and the engine's own switch for that (`enableMultiView`) asserts
/// that no view exists yet. The main window's view does, as the implicit
/// view every plugin reads through its registrar, so the switch is set
/// directly: it decides nothing except that the next view gets the next
/// number, starting at 1.
///
/// The channel, standard codec:
/// - `prepare` -> bool: whether chat windows can be opened. False when this
///   Flutter engine has no such switch, and then nothing is changed.
/// - `setTitleBar` ({window: int, dark: bool, color: int}) -> null: gives
///   the window at that address a title bar of that ARGB colour.
/// - `place` ({window: int}) -> null: moves a new window down and right of
///   the chat window placed before it, so that it does not cover it.
/// - `showMainWindow` -> null: brings the main window to the front, out of
///   the Dock if it was minimized.
enum ChatWindowsChannel {
  static let name = "dev.threeonetwo.seam/chat_windows"

  static func attach(to engine: FlutterEngine) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { [weak engine] call, result in
      switch call.method {
      case "prepare":
        result(engine.map(allowMoreViews) ?? false)
      case "setTitleBar":
        if let arguments = call.arguments as? [String: Any],
          let address = arguments["window"] as? Int,
          let dark = arguments["dark"] as? Bool,
          let color = arguments["color"] as? Int
        {
          setTitleBar(address: address, dark: dark, argb: color)
        }
        result(nil)
      case "place":
        if let arguments = call.arguments as? [String: Any],
          let address = arguments["window"] as? Int, let window = window(at: address)
        {
          cascade = window.cascadeTopLeft(from: cascade)
        }
        result(nil)
      case "showMainWindow":
        if let window = NSApp.windows.first(where: { $0 is MainFlutterWindow }) {
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Where the next chat window goes (`cascadeTopLeft(from:)`); zero puts
  /// the first where AppKit opened it.
  private static var cascade = NSPoint.zero

  /// The app's window at that address, so that the address of a window that
  /// has closed is never touched.
  private static func window(at address: Int) -> NSWindow? {
    NSApp.windows.first { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) == address }
  }

  private static func allowMoreViews(_ engine: FlutterEngine) -> Bool {
    guard class_getInstanceVariable(FlutterEngine.self, "_multiViewEnabled") != nil else {
      return false
    }
    engine.setValue(true, forKey: "multiViewEnabled")
    return true
  }

  private static func setTitleBar(address: Int, dark: Bool, argb: Int) {
    guard let window = window(at: address) else { return }
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(
      srgbRed: CGFloat((argb >> 16) & 0xff) / 255,
      green: CGFloat((argb >> 8) & 0xff) / 255,
      blue: CGFloat(argb & 0xff) / 255,
      alpha: 1)
  }
}
