// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The map of known presences is deprecated for reading them, which is not
// what it is used for here.
// ignore_for_file: deprecated_member_use

import 'dart:collection';
import 'dart:typed_data';

import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:matrix/matrix.dart';

/// The app's [Client].
///
/// The SDK's [Client.directChats] copies the whole `m.direct` account data
/// into a new map on every call, and [Room.directChatMatrixID] calls it each
/// time, for a room whose partner it already knows too. The chat list and
/// the merged contacts ask every room whether it is a direct chat, so on an
/// account with hundreds of direct chats that copying dominated each sync.
/// This client builds the map once per `m.direct` event instead, and hands
/// out that one map unmodifiable: no caller in the SDK or the app writes to
/// it, and a write would change it for every later caller.
///
/// It also holds a file's event, once uploaded, for its turn in the room's
/// send queue ([uploadContent]).
class SeamClient extends Client {
  SeamClient(
    super.clientName, {
    required super.database,
    super.httpClient,
    super.verificationMethods,
    super.importantStateEvents,
    super.roomPreviewLastEvents,
    super.customImageResizer,
    super.logLevel,
    super.supportedLoginTypes,
    super.nativeImplementations,
    super.defaultNetworkRequestTimeout,
    super.enableDehydratedDevices,
    super.shareKeysWith,
    super.onSoftLogout,
    super.sendTimelineEventTimeout,
  }) {
    OnlineStatus.changes.addListener(_sendPresence);
    useAppTextCommands(this);
  }

  /// What the app's lifecycle asks for, or offline while online status is
  /// off: whoever sets it, the next sync sends the user's choice.
  @override
  PresenceType? get syncPresence =>
      OnlineStatus.ownPresence(super.syncPresence);

  /// Sends the presence the next sync would, as the running one can take
  /// half a minute.
  Future<void> _sendPresence() async {
    final userId = userID;
    if (userId == null || !isLogged()) return;
    try {
      await setPresence(
        userId,
        syncPresence ?? PresenceType.online,
        statusMsg: presences[userId]?.statusMsg,
      );
    } catch (e, s) {
      Logs().w('Unable to send the presence of $userId', e, s);
    }
  }

  /// A file sent ahead of its turn in its room's send queue uploads at once
  /// and waits here, once uploaded, for the turn to send its event, as
  /// `Room.sendFileEvent` sends it straight after the upload (see
  /// [runAheadOfTurn] and docs/send-order.md).
  @override
  Future<Uri> uploadContent(
    Uint8List file, {
    String? filename,
    String? contentType,
  }) async {
    final uri = await super.uploadContent(
      file,
      filename: filename,
      contentType: contentType,
    );
    await awaitSendTurn();
    return uri;
  }

  @override
  Future<void> dispose({bool closeDatabase = true}) {
    if (closeDatabase) OnlineStatus.changes.removeListener(_sendPresence);
    return super.dispose(closeDatabase: closeDatabase);
  }

  BasicEvent? _directChatsFrom;
  Map<String, List<String>> _directChats = const {};

  @override
  Map<String, List<String>> get directChats {
    final event = accountData['m.direct'];
    if (event == null) return const {};
    if (!identical(event, _directChatsFrom)) {
      _directChatsFrom = event;
      _directChats = UnmodifiableMapView({
        for (final MapEntry(key: userId, value: list) in event.content.entries)
          userId: List.unmodifiable(
            list is List ? list.whereType<String>() : const <String>[],
          ),
      });
    }
    return _directChats;
  }

  /// The SDK stores a presence it could not fetch as offline, in memory and
  /// in the database, so a moment without a connection would hide someone's
  /// status until it next changes. Here only an answer of the server is
  /// stored: the presence, or its refusal to tell. Anything else is asked
  /// for again.
  @override
  Future<CachedPresence> fetchCurrentPresence(
    String userId, {
    bool fetchOnlyFromCached = false,
  }) async {
    final stored = await super.fetchCurrentPresence(
      userId,
      fetchOnlyFromCached: true,
    );
    if (fetchOnlyFromCached || presences.containsKey(userId)) return stored;
    CachedPresence fetched;
    try {
      fetched = CachedPresence.fromPresenceResponse(
        await getPresence(userId),
        userId,
      );
    } catch (e) {
      fetched = CachedPresence.neverSeen(userId);
      final refused =
          e is MatrixException &&
          {
            MatrixError.M_FORBIDDEN,
            MatrixError.M_NOT_FOUND,
            MatrixError.M_UNRECOGNIZED,
          }.contains(e.error);
      if (!refused) return presences[userId] ?? fetched;
    }
    // A sync may have brought something newer meanwhile.
    final newer = presences[userId];
    if (newer != null) return newer;
    presences[userId] = fetched;
    await database.storePresence(userId, fetched);
    return fetched;
  }
}
