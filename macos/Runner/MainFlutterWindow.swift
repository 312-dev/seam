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

    // The message input's spell checking with NSSpellChecker
    // (SpellCheckChannel.swift).
    SpellCheckChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // Video posters and the thumbnails of videos being sent, with
    // AVFoundation (VideoPosterChannel.swift).
    VideoPosterChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // The media viewer's full screen (FullScreenChannel.swift).
    FullScreenChannel.attach(to: flutterViewController.engine.binaryMessenger, window: self)

    // Updates of the build downloaded from the site, with Sparkle
    // (SelfUpdateChannel.swift).
    SelfUpdateChannel.attach(to: flutterViewController.engine.binaryMessenger)

    // No title bar strip: the content fills the window under the window
    // buttons (WindowChromeChannel.swift).
    WindowChromeChannel.attach(to: flutterViewController.engine.binaryMessenger, window: self)

    // Chat windows of their own, drawn by this engine
    // (ChatWindowsChannel.swift).
    ChatWindowsChannel.attach(to: flutterViewController.engine)

    super.awakeFromNib()
  }
}
