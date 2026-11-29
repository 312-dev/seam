// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';

/// Keeps the app and whatever else refreshes the account's access token from
/// doing it at the same time.
///
/// A refresh token is single use: behind Matrix Authentication Service the
/// old one stops working as soon as the new pair is first used, and a
/// refresh that fails then logs the session out. So everything that
/// refreshes takes this lock first, re-reads the stored tokens once it holds
/// it, and refreshes only if they are still expired.
///
/// - iOS: the app and the notification service extension
///   (`refreshAccount` in ios/Notification Service Extension/EventDecryptor.swift)
///   hold an exclusive `flock` on `session-refresh.lock` in the app group.
///   The extension is another process, so a file lock excludes it.
/// - Everywhere else: the app's main isolate and the isolate that handles a
///   push (Android) share one process, where a file lock would not exclude
///   them, so the lock is the existence of a lock file, created atomically.
///   A lock file older than [staleAfter] belongs to a refresh that died and
///   is taken over.
abstract class SessionRefreshLock {
  static const _fileName = 'session-refresh.lock';

  /// How long a lock file may stand before it is taken to be left over.
  static const staleAfter = Duration(seconds: 60);

  /// How long to wait for the lock before refreshing without it.
  static const maxWait = Duration(seconds: 20);

  /// Runs [refresh] while holding the lock. [directory] (tests) replaces the
  /// app's data directory; [wait] and [stale] the waits above.
  static Future<T> run<T>(
    Future<T> Function() refresh, {
    Directory? directory,
    Duration wait = maxWait,
    Duration stale = staleAfter,
  }) async {
    if (PlatformInfos.isIOS && directory == null) return _runIos(refresh);
    return _runLockFile(
      refresh,
      directory: directory,
      wait: wait,
      stale: stale,
    );
  }

  static Future<T> _runIos<T>(Future<T> Function() refresh) async {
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

  static Future<T> _runLockFile<T>(
    Future<T> Function() refresh, {
    Directory? directory,
    required Duration wait,
    required Duration stale,
  }) async {
    File? lock;
    try {
      final folder = directory ?? await getApplicationSupportDirectory();
      await folder.create(recursive: true);
      lock = await _acquire(
        File(path.join(folder.path, '$_fileName.d')),
        wait: wait,
        stale: stale,
      );
    } catch (e, s) {
      Logs().w('Unable to lock the session refresh', e, s);
    }
    try {
      return await refresh();
    } finally {
      try {
        await lock?.delete();
      } catch (e, s) {
        Logs().w('Unable to unlock the session refresh', e, s);
      }
    }
  }

  /// Creates [file], which fails while another holder has it. Null when the
  /// wait runs out: the caller then goes on without the lock.
  static Future<File?> _acquire(
    File file, {
    required Duration wait,
    required Duration stale,
  }) async {
    final deadline = DateTime.now().add(wait);
    while (true) {
      try {
        await file.create(exclusive: true);
        return file;
      } on PathExistsException {
        // Held. Take it over if its holder is long gone.
        try {
          final age = DateTime.now().difference(await file.lastModified());
          if (age > stale) await file.delete();
        } on FileSystemException {
          // Released in the meantime.
        }
      }
      if (DateTime.now().isAfter(deadline)) {
        Logs().w('Waited for the session refresh lock, going on without it');
        return null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}
