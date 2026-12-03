// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The macOS Developer ID build's updater: Sparkle, in the app's native
/// code, behind the method channel [channel]. Sparkle owns everything: it
/// shows its own window for a check (including "you're up to date"), runs
/// its own automatic checks and stores their setting, so this only passes
/// calls through. The App Store build registers no handler, and so has no
/// updater.
///
/// The channel, standard codec:
/// - `isAvailable` -> bool: true only in the Developer ID build.
/// - `checkNow` -> null: opens Sparkle's check window.
/// - `getAutomaticChecks` -> bool.
/// - `setAutomaticChecks` (bool) -> null.
class MacosUpdater implements SelfUpdater {
  static const channel = MethodChannel('dev.threeonetwo.seam/self_update');

  @override
  final bool isAvailable;

  MacosUpdater._(this.isAvailable);

  static Future<SelfUpdater> create() async {
    try {
      final available = await channel.invokeMethod<bool>('isAvailable');
      if (available == true) return MacosUpdater._(true);
    } on MissingPluginException {
      // The App Store build: no handler.
    } catch (e, s) {
      Logs().w('Unable to ask Sparkle whether it is available', e, s);
    }
    return const UnavailableUpdater();
  }

  @override
  bool get schedulesOwnChecks => true;

  @override
  bool get installsInPlace => false;

  @override
  Future<bool> getAutomaticChecks() async =>
      await channel.invokeMethod<bool>('getAutomaticChecks') ?? false;

  @override
  Future<void> setAutomaticChecks(bool value) =>
      channel.invokeMethod<void>('setAutomaticChecks', value);

  @override
  Future<UpdateCheckResult> checkNow() async {
    try {
      await channel.invokeMethod<void>('checkNow');
      return const UpdateCheckHandedOff();
    } catch (e) {
      return UpdateCheckFailed(e);
    }
  }

  /// Sparkle installs from its own window, so nothing ever asks this.
  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async =>
      UpdateInstallFailed(UnsupportedError('Sparkle installs updates itself'));

  /// Sparkle relaunches the app itself after installing.
  @override
  Future<void> restart() async {}
}
