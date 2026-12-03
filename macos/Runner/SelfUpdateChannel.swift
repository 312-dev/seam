// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Cocoa
import FlutterMacOS

#if SEAM_DIRECT_DOWNLOAD
  import Sparkle
#endif

/// The updater of the build downloaded from the site as a disk image:
/// Sparkle, behind the channel `lib/utils/self_update/macos_updater.dart`
/// calls.
///
/// Only a build made with `SEAM_DIRECT_DOWNLOAD=1`
/// (`scripts/package-macos-dmg.sh`) links Sparkle and answers the channel.
/// The Mac App Store and TestFlight build has no handler, which the Dart
/// side reads as no updater; the store updates that build.
///
/// That build also gets "Check for Updates…" in the Seam menu, where Mac
/// apps keep it.
///
/// Sparkle shows its own windows for a check, a download and the relaunch,
/// runs its own scheduled checks and keeps their switch in the app's
/// defaults, so the channel only passes calls through:
/// - `isAvailable` -> true.
/// - `checkNow` -> null, after opening Sparkle's check window.
/// - `getAutomaticChecks` -> Bool.
/// - `setAutomaticChecks` (Bool) -> null.
enum SelfUpdateChannel {
  static let name = "dev.threeonetwo.seam/self_update"

  #if SEAM_DIRECT_DOWNLOAD
    private static var controller: SPUStandardUpdaterController?

    static func attach(to messenger: FlutterBinaryMessenger) {
      // Starting the updater also starts Sparkle's scheduled checks.
      let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
      self.controller = controller
      // The main menu comes from the same nib as the window that calls this,
      // so it is only there once the nib has finished loading.
      DispatchQueue.main.async { addMenuItem(for: controller) }
      let updater = controller.updater
      let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "isAvailable":
          result(true)
        case "checkNow":
          controller.checkForUpdates(nil)
          result(nil)
        case "getAutomaticChecks":
          result(updater.automaticallyChecksForUpdates)
        case "setAutomaticChecks":
          guard let value = call.arguments as? Bool else {
            result(FlutterError(code: "bad_args", message: "Expected a Bool.", details: nil))
            return
          }
          updater.automaticallyChecksForUpdates = value
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    /// Puts "Check for Updates…" under "About Seam" in the app menu. Sparkle
    /// enables the item only while a check can start.
    private static func addMenuItem(for controller: SPUStandardUpdaterController) {
      guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
      let item = NSMenuItem(
        title: "Check for Updates…",
        action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
        keyEquivalent: "")
      item.target = controller
      appMenu.insertItem(item, at: min(1, appMenu.items.count))
    }
  #else
    static func attach(to messenger: FlutterBinaryMessenger) {}
  #endif
}
