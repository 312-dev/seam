// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_foundation/path_provider_foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:universal_html/html.dart' as html;

import 'cipher.dart';

Future<DatabaseApi> flutterMatrixSdkDatabaseBuilder(String clientName) async {
  try {
    return await _constructDatabase(clientName);
  } catch (e, s) {
    // A file another isolate has locked holds the account; deleting it
    // would sign the user out.
    if (isDatabaseBusy(e)) rethrow;
    Logs().wtf('Unable to construct database!', e, s);

    try {
      // Send error notification:
      final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
      // We expect that the database cannot be open on iOS 2.8.0 due to that
      // the team ID has changed and te app can no longer access the database
      // key in the iOS keychain. This should be removed from 2.9.0 on.
      if (!PlatformInfos.isIOS) {
        ClientManager.sendInitNotification(l10n.initAppError, e.toString());
      }
    } catch (e, s) {
      Logs().e('Unable to send error notification', e, s);
    }

    // Delete database file:
    if (!kIsWeb) {
      final dbFile = File(await _getDatabasePath(clientName));
      if (await dbFile.exists()) await dbFile.delete();
    }

    // Try again
    return await _constructDatabase(clientName);
  }
}

/// How long a statement waits for another connection's lock before SQLite
/// answers "database is locked" (code 5). Another isolate of the app (a
/// notification action while the app starts, say) holds the file for the
/// length of its statement, and without a timeout the one that arrives
/// second fails at once.
const databaseBusyTimeout = Duration(seconds: 10);

/// Whether [e] says the database file is in use by another connection
/// (SQLite's "database is locked" or "database table is locked"), which
/// passes and does not mean the file is broken.
bool isDatabaseBusy(Object e) {
  if (e is DatabaseException) {
    final code = e.getResultCode();
    if (code == 5 || code == 6) return true;
  }
  final text = e.toString();
  return text.contains('database is locked') ||
      text.contains('database table is locked');
}

/// The options Seam opens its database with. Applies the encryption key
/// first when there is a [helper]. [singleInstance] false gives each open its
/// own connection, as another isolate has, for tests.
OpenDatabaseOptions seamDatabaseOptions({
  SQfLiteEncryptionHelper? helper,
  bool singleInstance = true,
  Duration busyTimeout = databaseBusyTimeout,
}) => OpenDatabaseOptions(
  version: 1,
  singleInstance: singleInstance,
  onConfigure: (db) async {
    // First, so that the statements below wait for a busy file too. It is a
    // setting of the connection and does not read the database.
    await db.rawQuery('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
    // most important : apply encryption when opening the DB
    await helper?.applyPragmaKey(db, ensureIncrementalAutoVacuum: true);
  },
);

/// Opens the database file at [path]. A file that cannot be opened is
/// deleted and created again; [deleteFile] does that, and tests replace it.
/// A file that is only busy (see [isDatabaseBusy]) is left alone and the
/// error goes to the caller: it holds the account.
Future<Database> openSeamDatabase(
  DatabaseFactory factory,
  String path,
  OpenDatabaseOptions options, {
  Future<void> Function(String path)? deleteFile,
}) async {
  try {
    return await factory.openDatabase(path, options: options);
  } catch (e, s) {
    if (isDatabaseBusy(e)) {
      Logs().w('The database is in use by another connection', e, s);
      rethrow;
    }
    Logs().wtf('Unable to open database! Delete file and try again...', e, s);
    await (deleteFile ?? (path) => File(path).delete())(path);
    return await factory.openDatabase(path, options: options);
  }
}

Future<Directory?> getFileStorageLocation() async {
  try {
    late final Directory temporaryDirectory;
    if (PlatformInfos.isIOS) {
      final containerPath = await PathProviderFoundation().getContainerPath(
        appGroupIdentifier: AppConfig.seamAppGroupId,
      );
      temporaryDirectory = Directory(containerPath!);
    } else if (PlatformInfos.isLinux) {
      temporaryDirectory = await getApplicationCacheDirectory();
    } else {
      temporaryDirectory = await getTemporaryDirectory();
    }
    return await Directory(
      join(temporaryDirectory.path, 'fluffychat_download_cache'),
    ).create(recursive: true);
  } on MissingPlatformDirectoryException catch (_) {
    Logs().w(
      'No temporary directory for file cache available on this platform.',
    );
  }
  return null;
}

/// The SQLCipher key each client's database was opened with, by client name.
/// The value is null where the platform could not provide a key and the
/// database is stored unencrypted. Clients without an SQLite database have no
/// entry.
///
/// Other databases holding the same data, such as the message search index,
/// take their key from here. They cannot ask [getDatabaseCipher] again,
/// because a failed read there discards the stored key.
final Map<String, String?> databaseCiphers = {};

Future<MatrixSdkDatabase> _constructDatabase(String clientName) async {
  if (kIsWeb) {
    html.window.navigator.storage?.persist();
    return await MatrixSdkDatabase.init(clientName);
  }

  final cipher = await getDatabaseCipher();
  databaseCiphers[clientName] = cipher;

  final fileStorageLocation = await getFileStorageLocation();

  final path = await _getDatabasePath(clientName);

  // import the SQLite / SQLCipher shared objects / dynamic libraries
  final factory = createDatabaseFactoryFfi();

  // required for [getDatabasesPath]
  databaseFactory = factory;

  // migrate from potential previous SQLite database path to current one
  await _migrateLegacyLocation(path, clientName);

  // in case we got a cipher, we use the encryption helper
  // to manage SQLite encryption
  final helper = cipher == null
      ? null
      : SQfLiteEncryptionHelper(factory: factory, path: path, cipher: cipher);

  // check whether the DB is already encrypted and otherwise do so
  await helper?.ensureDatabaseFileEncrypted();

  final database = await openSeamDatabase(
    factory,
    path,
    seamDatabaseOptions(helper: helper),
  );

  final secureStorage = cipher == null
      ? null
      : FlutterSecureStorage(iOptions: iosOptions);

  return await MatrixSdkDatabase.init(
    clientName,
    database: database,
    maxFileSize: 1000 * 1000 * 10,
    fileStorageLocation: fileStorageLocation?.uri,
    deleteFilesAfterDuration: const Duration(days: 30),
    secureStorage: secureStorage == null
        ? null
        : (
            read: (key) => secureStorage.read(key: key),
            write: (key, value) => secureStorage.write(key: key, value: value),
            delete: (key) => secureStorage.delete(key: key),
          ),
  );
}

Future<String> _getDatabaseDirectory() async {
  if (PlatformInfos.isIOS) {
    final containerPath = await PathProviderFoundation().getContainerPath(
      appGroupIdentifier: AppConfig.seamAppGroupId,
    );
    if (containerPath == null) {
      Logs().w('No container path found for iOS app!');
      return (await getLibraryDirectory()).path;
    }
    return containerPath;
  }
  if (PlatformInfos.isMacOS) {
    return (await getLibraryDirectory()).path;
  }
  return (await getApplicationSupportDirectory()).path;
}

Future<String> _getDatabasePath(String clientName) async {
  final databaseDirectory = await _getDatabaseDirectory();

  return join(databaseDirectory, '$clientName.sqlite');
}

Future<void> _migrateLegacyLocation(
  String sqlFilePath,
  String clientName,
) async {
  final oldPath = PlatformInfos.isDesktop
      ? (await getApplicationSupportDirectory()).path
      : PlatformInfos.isIOS
      ? (await getLibraryDirectory()).path
      : await getDatabasesPath();

  final oldFilePath = join(oldPath, '$clientName.sqlite');
  if (oldFilePath == sqlFilePath) return;

  final maybeOldFile = File(oldFilePath);
  if (await maybeOldFile.exists()) {
    Logs().i(
      'Migrate legacy location for database from "$oldFilePath" to "$sqlFilePath"',
    );
    await maybeOldFile.copy(sqlFilePath);
    await maybeOldFile.delete();
  }
}
