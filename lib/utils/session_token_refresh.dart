// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:fluffychat/utils/session_refresh_lock.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/msc_extensions/msc_unpublished_custom_refresh_token_lifetime/msc_unpublished_custom_refresh_token_lifetime.dart';

/// What [refreshExpiredStoredToken] did.
enum StoredTokenRefresh {
  /// The stored access token is still good.
  notNeeded,

  /// The token was expired and has been refreshed and stored.
  refreshed,

  /// It was expired, but another refresher stored a good one while this one
  /// waited for the lock.
  adopted,

  /// It could not be refreshed. The session is left as it is, logged in:
  /// the caller falls back to a notification without the message.
  failed,
}

/// A refreshed token pair.
typedef RefreshedTokens = ({
  String accessToken,
  String? refreshToken,
  Duration? expiresIn,
});

/// Asks the homeserver for a new token pair for [refreshToken], with the
/// OIDC client [oidcClientId] when the account logged in through OIDC.
typedef TokenRefresher =
    Future<RefreshedTokens> Function(
      Client client,
      String? oidcClientId,
      String refreshToken,
    );

/// A token this close to its end counts as expired.
const tokenExpiryMargin = Duration(minutes: 1);

/// Whether the stored client record [stored] holds an access token that has
/// expired or is about to. A token without an expiry never does.
bool storedTokenNeedsRefresh(Map<String, dynamic>? stored, DateTime now) {
  final expiresAtMs = int.tryParse('${stored?['token_expires_at'] ?? ''}');
  if (expiresAtMs == null) return false;
  return DateTime.fromMillisecondsSinceEpoch(expiresAtMs).difference(now) <=
      tokenExpiryMargin;
}

Future<RefreshedTokens> _refreshOnServer(
  Client client,
  String? oidcClientId,
  String refreshToken,
) async {
  if (oidcClientId != null) {
    final response = await client.oidcRefresh(oidcClientId, refreshToken);
    return (
      accessToken: response.accessToken,
      refreshToken: response.refreshToken,
      expiresIn: response.expiresIn,
    );
  }
  final response = await client.refreshWithCustomRefreshTokenLifetime(
    refreshToken,
  );
  return (
    accessToken: response.accessToken,
    refreshToken: response.refreshToken,
    expiresIn: response.expiresInMs == null
        ? null
        : Duration(milliseconds: response.expiresInMs!),
  );
}

/// For a client that was not initialised, as the one that handles a push
/// while the app is not running: refreshes the access token held in the
/// database if it has expired, because the SDK only looks at an expiry it
/// read when initialising, so it sends the expired token and gets a 401.
///
/// The refresh is made under [SessionRefreshLock], after reading the stored
/// tokens again, so the app refreshing at the same moment is not followed by
/// a second use of its single-use refresh token. The new pair goes into the
/// database, where the app reads it. The session is never cleared here: a
/// refresh the server refuses (`invalid_grant`, an old refresh token) leaves
/// it as it was for the app to sort out, and the push shows without its
/// message.
Future<StoredTokenRefresh> refreshExpiredStoredToken(
  Client client, {
  DateTime Function()? now,
  Directory? lockDirectory,
  TokenRefresher refresher = _refreshOnServer,
}) async {
  now ??= DateTime.now;
  try {
    var stored = await client.database.getClient(client.clientName);
    if (stored == null || !storedTokenNeedsRefresh(stored, now())) {
      return StoredTokenRefresh.notNeeded;
    }
    return await SessionRefreshLock.run(() async {
      stored = await client.database.getClient(client.clientName);
      final current = stored;
      if (current == null) return StoredTokenRefresh.failed;
      if (!storedTokenNeedsRefresh(current, now!())) {
        return StoredTokenRefresh.adopted;
      }
      final refreshToken = current['refresh_token'] as String?;
      final homeserver = current['homeserver_url'] as String?;
      if (refreshToken == null || homeserver == null) {
        return StoredTokenRefresh.failed;
      }
      // Needed to reach the server, and later for the push's own requests.
      client.homeserver ??= Uri.parse(homeserver);

      final tokens = await refresher(
        client,
        current['oidc_client_id'] as String?,
        refreshToken,
      );

      // The app may have stored a sync position or its keys while the
      // request ran, so these are read again right before writing.
      final latest =
          await client.database.getClient(client.clientName) ?? current;
      final expiresIn = tokens.expiresIn;
      await client.database.storeClient(
        homeserverUrl: homeserver,
        token: tokens.accessToken,
        tokenExpiresAt: expiresIn == null ? null : now!().add(expiresIn),
        refreshToken: tokens.refreshToken ?? refreshToken,
        userId: latest['user_id'] as String,
        deviceId: latest['device_id'] as String?,
        deviceName: latest['device_name'] as String?,
        prevBatch: latest['prev_batch'] as String?,
        olmAccount: latest['olm_account'] as String?,
        oidcClientId: latest['oidc_client_id'] as String?,
      );
      await writeSessionBackup(
        client.clientName,
        await client.database.getClient(client.clientName),
      );
      return StoredTokenRefresh.refreshed;
    }, directory: lockDirectory);
  } catch (e, s) {
    Logs().w('Unable to refresh the stored access token', e, s);
    return StoredTokenRefresh.failed;
  }
}

/// The soft logout handler of the app's own client: its refresh under
/// [SessionRefreshLock], so it does not run beside a push's refresh.
Future<void> refreshSessionLocked(Client client) =>
    SessionRefreshLock.run(() async {
      await client.refreshAccessToken();
      // The refresh token rotated: the backup must hold the new one.
      await writeSessionBackup(
        client.clientName,
        await client.database.getClient(client.clientName),
        olmAccount: client.encryption?.pickledOlmAccount,
      );
    });

/// After the homeserver turned down [rejected] with 401 M_UNKNOWN_TOKEN,
/// refreshes the access token of [client] through its soft logout handling,
/// as `MediaAuthHttpClient` does for media: the token can end before the
/// expiry the phone knows of, which is all `ensureNotSoftLoggedOut` looks
/// at. One refresh serves everything waiting for it, the sync loop too.
/// When the client already holds another token, a refresh elsewhere put it
/// there and it is not refreshed again.
///
/// Returns whether the client now holds a token other than [rejected]. A
/// client whose token has no expiry has no refresh token to refresh with.
Future<bool> refreshRejectedToken(Client client, String? rejected) async {
  if (client.accessTokenExpiresAt == null) return false;
  if (client.accessToken == rejected) {
    // Long enough that any token with an expiry counts as due.
    await client.ensureNotSoftLoggedOut(const Duration(days: 365 * 100));
  }
  final current = client.accessToken;
  return current != null && current != rejected;
}
