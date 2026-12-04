// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher_string.dart';

/// The feed of the direct downloads: GitHub's "latest release" of Seam's
/// repository. `--dart-define=SEAM_UPDATE_FEED_URL=...` points a test build
/// at a copy served locally (docs/linux.md, "Testing updates").
const String _feedOverride = String.fromEnvironment('SEAM_UPDATE_FEED_URL');

String get updateFeedUrl =>
    _feedOverride.isNotEmpty ? _feedOverride : AppConfig.latestReleaseApiUrl;

/// A release as GitHub's API describes it.
class GitHubRelease {
  /// The tag without a leading `v`.
  final String version;
  final Uri page;

  /// Asset file names to their download URLs.
  final Map<String, Uri> assets;

  const GitHubRelease(this.version, this.page, this.assets);

  factory GitHubRelease.fromJson(Map<String, Object?> json) => GitHubRelease(
    (json['tag_name'] as String).replaceFirst(RegExp('^v'), ''),
    Uri.parse(json['html_url'] as String),
    {
      for (final asset in (json['assets'] as List).cast<Map<String, Object?>>())
        asset['name'] as String: Uri.parse(
          asset['browser_download_url'] as String,
        ),
    },
  );
}

/// A direct download that finds its updates in GitHub Releases: a release
/// counts when it carries this build's [assetName], and is offered when its
/// version differs from the running one. Seam's own setting
/// [AppSettings.checkForUpdates] turns the automatic check off.
abstract class GitHubReleaseUpdater implements SelfUpdater {
  const GitHubReleaseUpdater();

  /// Whether [name] is this build's file in a release.
  bool isOwnAsset(String name);

  @override
  bool get isAvailable => true;

  @override
  bool get schedulesOwnChecks => false;

  @override
  bool get installsInPlace => false;

  @override
  Future<bool> getAutomaticChecks() async => AppSettings.checkForUpdates.value;

  @override
  Future<void> setAutomaticChecks(bool value) =>
      AppSettings.checkForUpdates.setItem(value);

  /// Only the AppImage installs in place; the others never report
  /// [UpdateInstalled], so there is nothing to restart into.
  @override
  Future<void> restart() async {}

  @override
  Future<UpdateCheckResult> checkNow() async {
    final GitHubRelease release;
    try {
      final response = await http.get(
        Uri.parse(updateFeedUrl),
        headers: {'Accept': 'application/vnd.github+json'},
      );
      if (response.statusCode != 200) {
        return UpdateCheckFailed('HTTP ${response.statusCode}');
      }
      release = GitHubRelease.fromJson(
        jsonDecode(response.body) as Map<String, Object?>,
      );
    } catch (e) {
      return UpdateCheckFailed(e);
    }
    final asset = release.assets.entries
        .where((asset) => isOwnAsset(asset.key))
        .firstOrNull;
    if (asset == null) {
      return UpdateCheckFailed('The latest release has no file for this build');
    }
    if (release.version == await PlatformInfos.getVersion()) {
      return const UpToDate();
    }
    return UpdateAvailable(
      version: release.version,
      releasePage: release.page,
      downloadUrl: asset.value,
    );
  }
}

/// The Windows direct download: the installer from the latest release,
/// `Seam-<version>-windows-x64-setup.exe` (windows/installer.iss), opened in
/// the browser. The Microsoft Store build (`WindowsPackage`) gets
/// [UnavailableUpdater] instead.
class WindowsInstallerUpdater extends GitHubReleaseUpdater {
  const WindowsInstallerUpdater();

  @override
  bool isOwnAsset(String name) =>
      RegExp(r'^Seam-.*-windows-x64-setup\.exe$').hasMatch(name);

  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async {
    await launchUrlString(
      (update.downloadUrl ?? update.releasePage).toString(),
    );
    return const UpdateDownloadOpened();
  }
}
