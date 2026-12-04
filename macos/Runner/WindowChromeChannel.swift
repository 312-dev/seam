import Cocoa
import FlutterMacOS

/// The main window without a title bar strip of its own: the app's content
/// fills the window, and the close, minimize and zoom buttons float over its
/// top left corner (lib/utils/mac_window_chrome.dart keeps the app's content
/// clear of them).
///
/// The band the buttons float in still moves the window when dragged, which
/// AppKit does for any title bar. A double-click there reaches the content
/// view instead of the title bar, so this does what the title bar would:
/// the action chosen in System Settings, Desktop & Dock ("Double-click a
/// window's title bar to").
///
/// `titleBarHeight` answers how much of the window's top the title bar's
/// buttons take, in points: the height of the title bar, and 0 in full
/// screen, where it slides away. The runner calls `changed` (that height)
/// on Dart whenever the window has entered or left full screen.
enum WindowChromeChannel {
  static let name = "dev.threeonetwo.seam/window_chrome"
  private static var observers: [NSObjectProtocol] = []
  private static var doubleClickMonitor: Any?

  static func attach(to messenger: FlutterBinaryMessenger, window: NSWindow) {
    window.styleMask.insert(.fullSizeContentView)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden

    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak window] call, result in
      switch call.method {
      case "titleBarHeight":
        result(window.map(titleBarHeight) ?? 0)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    doubleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) {
      [weak window] event in
      if let window = window, event.window === window, event.clickCount == 2,
        !window.styleMask.contains(.fullScreen),
        event.locationInWindow.y > window.contentLayoutRect.maxY,
        clickReachedContent(of: window, at: event.locationInWindow)
      {
        titleBarDoubleClicked(window)
      }
      return event
    }

    let center = NotificationCenter.default
    for notification in [
      NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
    ] {
      observers.append(
        center.addObserver(forName: notification, object: window, queue: .main) {
          [weak window] _ in
          channel.invokeMethod("changed", arguments: window.map(titleBarHeight) ?? 0)
        })
    }
  }

  /// Whether a click at that point of the window lands in its content view
  /// and not in a title bar view that would act on it itself.
  private static func clickReachedContent(of window: NSWindow, at point: NSPoint) -> Bool {
    guard let content = window.contentView, let frame = content.superview,
      let hit = frame.hitTest(point)
    else { return false }
    return hit.isDescendant(of: content)
  }

  private static func titleBarDoubleClicked(_ window: NSWindow) {
    // The setting's values; macOS zooms when it has never been set.
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize": window.performMiniaturize(nil)
    case "None": break
    default: window.performZoom(nil)
    }
  }

  private static func titleBarHeight(of window: NSWindow) -> Double {
    if window.styleMask.contains(.fullScreen) { return 0 }
    // With a full size content view the frame is all content; the layout
    // rect is the part of it the title bar leaves free.
    return Double(window.frame.height - window.contentLayoutRect.height)
  }
}
