// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';

/// Keeps the app and the iOS notification service extension from refreshing
/// the access token at the same time.
///
/// A refresh token is single use. The extension refreshes an expired token
/// itself to load the message a push points at
/// (`refreshAccount` in ios/Notification Service Extension/EventDecryptor.swift)
/// and writes the new pair where the SDK reads it for its next refresh. Both
/// sides hold an exclusive lock on `session-refresh.lock` in the app group
/// while they refresh, so whoever comes second starts from the first one's
/// result.
///
/// On every other platform only the app refreshes, and [run] just runs.
abstract class SessionRefreshLock {
  static const _fileName = 'session-refresh.lock';

  static Future<T> run<T>(Future<T> Function() refresh) async {
    if (!PlatformInfos.isIOS) return refresh();
    RandomAccessFile? file;
    try {
      final folder = await PathProviderFoundation().getContainerPath(
        appGroupIdentifier: AppConfig.seamAppGroupId,
      );
      if (folder != null) {
        file = await File('$folder/$_fileName').open(mode: FileMode.write);
        await file.lock(FileLock.blockingExclusive);
      }
    } catch (e, s) {
      // Refreshing unlocked beats not refreshing: without a token nothing
      // works, and the extension only refreshes once the token has expired.
      Logs().w('Unable to lock the session refresh', e, s);
    }
    try {
      return await refresh();
    } finally {
      try {
        await file?.unlock();
        await file?.close();
      } catch (e, s) {
        Logs().w('Unable to unlock the session refresh', e, s);
      }
    }
  }
}
