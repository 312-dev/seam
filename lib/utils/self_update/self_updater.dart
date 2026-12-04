// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/self_update/github_release_updater.dart';
import 'package:fluffychat/utils/self_update/linux_updater.dart';
import 'package:fluffychat/utils/self_update/macos_updater.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:flutter/foundation.dart';

/// How this build was distributed, from `--dart-define=SEAM_DISTRIBUTION=...`.
/// Only the Linux packages set it: `appimage` and `tarball` are the direct
/// downloads that update themselves, `snap` and `flatpak` are updated by
/// their stores. A build without it (a development build, or any platform
/// that tells its flavours apart at run time) counts as a store build on
/// Linux, so a self-updater is never offered by accident.
const String seamDistribution = String.fromEnvironment('SEAM_DISTRIBUTION');

/// Seam updating itself outside an app store: the Updates section of
/// Settings and the check at start talk to this, whatever does the work.
///
/// One backend per build: the AppImage (zsync through AppImageUpdate), the
/// Linux tarball (notify only), the Windows direct download (the installer
/// from GitHub Releases) and the macOS Developer ID build (Sparkle, through
/// [MacosUpdater]). Every store build gets [UnavailableUpdater]: its store
/// updates it, and store policies allow no other way.
abstract class SelfUpdater {
  /// The updater of this build, made once.
  static Future<SelfUpdater> get instance => _instance ??= _forThisBuild();
  static Future<SelfUpdater>? _instance;

  /// Makes [instance] pick again, for tests that change the platform.
  @visibleForTesting
  static void debugReset() => _instance = null;

  /// Makes [instance] [updater], for tests of what the app shows with or
  /// without an updater whatever platform they run on.
  @visibleForTesting
  static set debugInstance(SelfUpdater updater) =>
      _instance = Future.value(updater);

  static Future<SelfUpdater> _forThisBuild() async {
    if (PlatformInfos.isMacOS) return MacosUpdater.create();
    if (PlatformInfos.isWindows && !WindowsPackage.isPackaged) {
      return const WindowsInstallerUpdater();
    }
    if (PlatformInfos.isLinux) {
      // Constants, so the snap and Flatpak builds compile both backends out.
      if (_isAppImage) return AppImageUpdater();
      if (_isTarball) return const LinuxTarballUpdater();
    }
    return const UnavailableUpdater();
  }

  static const bool _isAppImage = seamDistribution == 'appimage';
  static const bool _isTarball = seamDistribution == 'tarball';

  /// Whether this build updates itself. When false, Settings shows no
  /// Updates section and nothing checks.
  bool get isAvailable;

  /// Whether the backend runs its own automatic checks (Sparkle does), so
  /// Seam's daily check at start stays out of its way.
  bool get schedulesOwnChecks;

  /// Whether [install] puts the update in place (the AppImage), rather than
  /// opening a download or another program.
  bool get installsInPlace;

  /// Whether updates are looked for without being asked.
  Future<bool> getAutomaticChecks();

  Future<void> setAutomaticChecks(bool value);

  /// Looks for a newer version now.
  Future<UpdateCheckResult> checkNow();

  /// Gets [update] onto the machine: installs it where the backend can,
  /// otherwise opens its download.
  Future<UpdateInstallResult> install(UpdateAvailable update);

  /// After [install] reported [UpdateInstalled]: starts the new version in
  /// place of this one.
  Future<void> restart();
}

/// What [SelfUpdater.checkNow] found.
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// The running version is the latest.
final class UpToDate extends UpdateCheckResult {
  const UpToDate();
}

/// A different version is published.
final class UpdateAvailable extends UpdateCheckResult {
  /// The published version, without a leading `v`.
  final String version;

  /// The release page, for builds that only notify.
  final Uri releasePage;

  /// The file this build would download, where it downloads one.
  final Uri? downloadUrl;

  const UpdateAvailable({
    required this.version,
    required this.releasePage,
    this.downloadUrl,
  });
}

/// The check did not get an answer (offline, the feed was unreadable).
final class UpdateCheckFailed extends UpdateCheckResult {
  final Object error;

  const UpdateCheckFailed(this.error);
}

/// The backend showed the result in its own window (Sparkle), so Seam shows
/// nothing.
final class UpdateCheckHandedOff extends UpdateCheckResult {
  const UpdateCheckHandedOff();
}

/// What [SelfUpdater.install] did.
sealed class UpdateInstallResult {
  const UpdateInstallResult();
}

/// The new version is in place; it runs from the next start.
final class UpdateInstalled extends UpdateInstallResult {
  const UpdateInstalled();
}

/// The download or release page was opened in the browser.
final class UpdateDownloadOpened extends UpdateInstallResult {
  const UpdateDownloadOpened();
}

/// The update was not installed, and the running version is untouched.
final class UpdateInstallFailed extends UpdateInstallResult {
  final Object error;

  const UpdateInstallFailed(this.error);
}

/// The updater of a store build (and of web, iOS and Android until they get
/// one): it offers nothing.
class UnavailableUpdater implements SelfUpdater {
  const UnavailableUpdater();

  @override
  bool get isAvailable => false;

  @override
  bool get schedulesOwnChecks => false;

  @override
  bool get installsInPlace => false;

  @override
  Future<bool> getAutomaticChecks() async => false;

  @override
  Future<void> setAutomaticChecks(bool value) async {}

  @override
  Future<UpdateCheckResult> checkNow() async => const UpToDate();

  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async =>
      UpdateInstallFailed(UnsupportedError('This build has no self-updater'));

  @override
  Future<void> restart() async {}
}
