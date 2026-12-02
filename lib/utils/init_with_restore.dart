// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ui';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';

class SessionBackup {
  final String? olmAccount;
  final String accessToken;
  final String userId;
  final String homeserver;
  final String? deviceId;
  final String? deviceName;

  /// What a restored session needs to ask for a new access token once the
  /// one stored has expired: the refresh token, the time the access token
  /// ends, and the OIDC client the account signed in with. Backups made
  /// before they were kept have none.
  final String? refreshToken;
  final DateTime? tokenExpiresAt;
  final String? oidcClientId;

  const SessionBackup({
    required this.olmAccount,
    required this.accessToken,
    required this.userId,
    required this.homeserver,
    required this.deviceId,
    this.deviceName,
    this.refreshToken,
    this.tokenExpiresAt,
    this.oidcClientId,
  });

  factory SessionBackup.fromJsonString(String json) =>
      SessionBackup.fromJson(jsonDecode(json));

  factory SessionBackup.fromJson(Map<String, dynamic> json) => SessionBackup(
    olmAccount: json['olm_account'],
    accessToken: json['access_token'],
    userId: json['user_id'],
    homeserver: json['homeserver'],
    deviceId: json['device_id'],
    deviceName: json['device_name'],
    refreshToken: json['refresh_token'],
    tokenExpiresAt: json['token_expires_at'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(json['token_expires_at'] as int),
    oidcClientId: json['oidc_client_id'],
  );

  Map<String, dynamic> toJson() => {
    'olm_account': olmAccount,
    'access_token': accessToken,
    'user_id': userId,
    'homeserver': homeserver,
    'device_id': deviceId,
    if (deviceName != null) 'device_name': deviceName,
    if (refreshToken != null) 'refresh_token': refreshToken,
    if (tokenExpiresAt != null)
      'token_expires_at': tokenExpiresAt!.millisecondsSinceEpoch,
    if (oidcClientId != null) 'oidc_client_id': oidcClientId,
  };

  @override
  String toString() => jsonEncode(toJson());
}

/// The session backup of the client record [stored], as the SDK keeps it in
/// its database, or null when the record lacks what a session needs.
SessionBackup? sessionBackupFromStored(Map<String, dynamic>? stored) {
  final accessToken = stored?['token'] as String?;
  final homeserver = stored?['homeserver_url'] as String?;
  final userId = stored?['user_id'] as String?;
  if (accessToken == null || homeserver == null || userId == null) return null;
  return SessionBackup(
    olmAccount: stored?['olm_account'] as String?,
    accessToken: accessToken,
    userId: userId,
    homeserver: homeserver,
    deviceId: stored?['device_id'] as String?,
    deviceName: stored?['device_name'] as String?,
    refreshToken: stored?['refresh_token'] as String?,
    tokenExpiresAt: _expiryOf(stored),
    oidcClientId: stored?['oidc_client_id'] as String?,
  );
}

DateTime? _expiryOf(Map<String, dynamic>? stored) {
  final ms = int.tryParse('${stored?['token_expires_at'] ?? ''}');
  return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}

/// Where session backups are kept: the platform's secure storage on mobile
/// and Linux, nowhere on the other platforms. Tests keep them in memory.
abstract interface class SessionBackupStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);

  /// The storage of this platform, or null where there is none.
  static SessionBackupStorage? get platform =>
      PlatformInfos.isMobile || PlatformInfos.isLinux
      ? const _SecureSessionBackupStorage()
      : null;
}

class _SecureSessionBackupStorage implements SessionBackupStorage {
  const _SecureSessionBackupStorage();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// The secure-storage key of a client's session backup. It is fixed rather than
/// derived from the app's display name, so renaming the app (FluffyChat to
/// Seam) does not orphan the backups already stored.
String _sessionBackupKey(String clientName) =>
    'FluffyChat_session_backup_$clientName';

/// Writes the session backup of [stored], the client record in the database,
/// to secure storage where there is one (mobile and Linux). Called when the
/// client starts and whenever its tokens are refreshed, so the refresh token
/// in it is the one the server last issued: they are single use.
///
/// [olmAccount] is the live pickled account when there is one, as it is
/// newer than the stored one.
Future<void> writeSessionBackup(
  String clientName,
  Map<String, dynamic>? stored, {
  String? olmAccount,
  SessionBackupStorage? storage,
}) async {
  storage ??= SessionBackupStorage.platform;
  if (storage == null) return;
  final backup = sessionBackupFromStored(stored);
  if (backup == null) return;
  try {
    await storage.write(
      _sessionBackupKey(clientName),
      SessionBackup(
        olmAccount: olmAccount ?? backup.olmAccount,
        accessToken: backup.accessToken,
        userId: backup.userId,
        homeserver: backup.homeserver,
        deviceId: backup.deviceId,
        deviceName: backup.deviceName,
        refreshToken: backup.refreshToken,
        tokenExpiresAt: backup.tokenExpiresAt,
        oidcClientId: backup.oidcClientId,
      ).toString(),
    );
  } catch (e, s) {
    Logs().w('Unable to store the session backup', e, s);
  }
}

extension InitWithRestoreExtension on Client {
  static Future<void> deleteSessionBackup(String clientName) async {
    await SessionBackupStorage.platform?.delete(_sessionBackupKey(clientName));
  }

  /// Starts the client again from [backup], as after its database lost the
  /// session.
  Future<void> restoreSession(
    SessionBackup backup, {
    void Function()? onMigration,
  }) => init(
    newToken: backup.accessToken,
    newOlmAccount: backup.olmAccount,
    newDeviceID: backup.deviceId,
    newDeviceName: backup.deviceName,
    newHomeserver: Uri.tryParse(backup.homeserver),
    newUserID: backup.userId,
    // Without these the restored session ends with its access token: it has
    // nothing to ask the server for a new one with.
    newRefreshToken: backup.refreshToken,
    newTokenExpiresAt: backup.tokenExpiresAt,
    newOidcClientId: backup.oidcClientId,
    waitForFirstSync: false,
    waitUntilLoadCompletedLoaded: false,
    onInitStateChanged: (state) {
      if (state == InitState.migratingDatabase) onMigration?.call();
    },
  );

  /// Starts the client, and when that fails restores the session from its
  /// backup in [storage] (the platform's by default). [notify] tells the user
  /// the session was restored or lost; it posts a notification by default.
  Future<void> initWithRestore({
    void Function()? onMigration,
    SessionBackupStorage? storage,
    Future<void> Function(String title, String body)? notify,
  }) async {
    final storageKey = _sessionBackupKey(clientName);
    storage ??= SessionBackupStorage.platform;
    notify ??= ClientManager.sendInitNotification;

    try {
      await init(
        onInitStateChanged: (state) {
          if (state == InitState.migratingDatabase) onMigration?.call();
        },
        waitForFirstSync: false,
        waitUntilLoadCompletedLoaded: false,
      );
      if (isLogged()) {
        Logs().v('Store session in backup');
        await writeSessionBackup(
          clientName,
          await database.getClient(clientName),
          olmAccount: encryption?.pickledOlmAccount,
          storage: storage,
        );
      }
    } catch (e, s) {
      Logs().wtf('Client init failed!', e, s);
      final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
      final sessionBackupString = await storage?.read(storageKey);
      if (sessionBackupString == null) {
        notify(
          l10n.initAppError,
          l10n.sessionLostBody(AppConfig.newIssueUrl.toString(), e.toString()),
        );
        rethrow;
      }

      try {
        await restoreSession(
          SessionBackup.fromJsonString(sessionBackupString),
          onMigration: onMigration,
        );
        notify(
          l10n.initAppError,
          l10n.restoreSessionBody(
            AppConfig.newIssueUrl.toString(),
            e.toString(),
          ),
        );
      } catch (e, s) {
        Logs().wtf('Restore client failed!', e, s);
        notify(
          l10n.initAppError,
          l10n.sessionLostBody(AppConfig.newIssueUrl.toString(), e.toString()),
        );
        rethrow;
      }
    }
  }
}
