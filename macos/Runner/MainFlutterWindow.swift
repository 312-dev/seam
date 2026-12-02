import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // What the Share menu's Seam extension hands the app (ShareIntake.swift).
    ShareIntake.register(
      with: flutterViewController.registrar(forPlugin: "ShareIntake"), window: self)

    // Voice message transcripts with the Speech framework, on the device
    // (ios/Runner/VoiceTranscription.swift).
    VoiceTranscriptionChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // Opens the system's Character Viewer, its emoji picker, for the
    // composer's emoji button (see native_emoji_picker_ffi.dart).
    FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/emoji_palette",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      if call.method == "open" {
        NSApp.orderFrontCharacterPalette(nil)
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
