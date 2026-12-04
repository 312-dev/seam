// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/self_update/github_release_updater.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher_string.dart';

/// The Linux tarball (`SEAM_DISTRIBUTION=tarball`): it only tells. An update
/// opens the release page, where the new tarball is.
class LinuxTarballUpdater extends GitHubReleaseUpdater {
  const LinuxTarballUpdater();

  @override
  bool isOwnAsset(String name) =>
      RegExp(r'^seam-.*-linux-x86_64\.tar\.gz$').hasMatch(name);

  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async {
    await launchUrlString(update.releasePage.toString());
    return const UpdateDownloadOpened();
  }
}

/// The AppImage (`SEAM_DISTRIBUTION=appimage`). The file carries its own
/// update information (`gh-releases-zsync`, see
/// linux/packaging/make-appimage.sh), so AppImageUpdate fetches only the
/// blocks that changed and checks the result against the release's .zsync
/// file before it replaces anything. Seam asks GitHub whether there is a
/// newer release, then hands the file to `appimageupdatetool` (or the
/// AppImageUpdate window) if the machine has one, and otherwise opens
/// AppImageUpdate's download page.
class AppImageUpdater extends GitHubReleaseUpdater {
  static const String appImageUpdatePage =
      'https://github.com/AppImageCommunity/AppImageUpdate/releases';

  /// The running AppImage, from the variable its runtime sets.
  final String? appImagePath;

  AppImageUpdater({String? appImagePath})
    : appImagePath = appImagePath ?? Platform.environment['APPIMAGE'];

  @override
  bool isOwnAsset(String name) =>
      RegExp(r'^Seam-.*x86_64\.AppImage$').hasMatch(name);

  @override
  bool get installsInPlace => true;

  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async {
    final appImage = appImagePath;
    if (appImage == null) {
      await launchUrlString(update.releasePage.toString());
      return const UpdateDownloadOpened();
    }
    final cli = findTool(const ['appimageupdatetool']);
    if (cli != null) {
      // -O writes the update over this file, so every launcher that points
      // here starts the new version; the previous one stays next to it as
      // <file>.zs-old until the next update.
      final result = await Process.run(cli, ['-O', appImage]);
      final output = '${result.stdout}${result.stderr}';
      if (result.exitCode == 0) {
        Logs().i('appimageupdatetool updated $appImage:\n$output');
        return const UpdateInstalled();
      }
      // A download that failed its zsync checksums is left as <file>.part,
      // the size of the whole AppImage; the running file is untouched.
      Logs().w('appimageupdatetool exited with ${result.exitCode}:\n$output');
      final part = File('$appImage.part');
      if (part.existsSync()) part.deleteSync();
      return UpdateInstallFailed(
        'appimageupdatetool exited with ${result.exitCode}',
      );
    }
    final gui = findTool(const ['AppImageUpdate']);
    if (gui != null) {
      await Process.start(gui, [appImage], mode: ProcessStartMode.detached);
      return const UpdateDownloadOpened();
    }
    await launchUrlString(appImageUpdatePage);
    return const UpdateDownloadOpened();
  }

  /// Starts the updated file and quits this copy.
  @override
  Future<void> restart() async {
    final appImage = appImagePath;
    if (appImage == null) return;
    await Process.start(appImage, const [], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// The first of [names] found on PATH, or as an AppImage of that name
  /// (any version suffix) in ~/Applications or next to Seam's own file.
  String? findTool(List<String> names) {
    final env = Platform.environment;
    for (final dir in (env['PATH'] ?? '').split(':')) {
      if (dir.isEmpty) continue;
      for (final name in names) {
        final file = File(p.join(dir, name));
        if (file.existsSync()) return file.path;
      }
    }
    final dirs = [
      if (env['HOME'] != null) p.join(env['HOME']!, 'Applications'),
      if (appImagePath != null) p.dirname(appImagePath!),
    ];
    for (final dir in dirs) {
      final entries = Directory(dir).existsSync()
          ? Directory(dir).listSync()
          : const <FileSystemEntity>[];
      for (final name in names) {
        final pattern = RegExp(
          '^${RegExp.escape(name)}[-_.].*\\.AppImage\$',
          caseSensitive: false,
        );
        for (final entry in entries) {
          if (entry is File && pattern.hasMatch(p.basename(entry.path))) {
            return entry.path;
          }
        }
      }
    }
    return null;
  }
}
