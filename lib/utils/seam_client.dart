// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';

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
  });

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
}
