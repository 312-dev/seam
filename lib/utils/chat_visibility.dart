// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

/// Archive and Delete for a chat, which Matrix has no event for. Both are
/// private markers in the user's room account data, which reaches every
/// device of the account and no one else, and no bridge: a bridge acts on
/// room tags (`m.tag`, some of which it carries to the remote network) and
/// on `com.beeper.delete_chat`, neither of which is used here.
///
/// Each marker names the chat's newest message when it was set, by event
/// ID. The chat stays out of the chat list until a fresh message (see
/// [isFresh]) arrives after that event in the order the server delivers
/// events, never by timestamp: a bridge stamps a message with the remote
/// network's time, so a message that lands late, after a resync, can be
/// older by the clock than the marker and still be new to the user.
///
/// * Archive, under [archivedType]: `{"event_id": <id>}`, and `{}` once a
///   fresh message or Unarchive ends it. History stays.
/// * Delete, under [clearedType]: the event ID as `event_id`, its time in
///   milliseconds as `origin_server_ts`, and `"hidden": true`. The chat
///   page shows nothing up to and including that event (see [clearedCut]);
///   `hidden` turns false when a fresh message brings the chat back, and
///   the cut stays. The timestamp serves message search alone, whose hits
///   have no place in the timeline (see [ChatVisibilityRoom.clearedHides]).
///
/// The first device to see the fresh message writes the change (see
/// [ChatVisibilityWatcher]). Until its echo arrives every device already
/// lists the chat, as [ChatVisibilityRoom.isArchivedChat] also looks at the
/// chat's newest message.
abstract final class ChatVisibility {
  static const String archivedType = 'dev.seam.archived';
  static const String clearedType = 'dev.seam.cleared';

  static const _freshTypes = {
    EventTypes.Message,
    EventTypes.Encrypted,
    EventTypes.Sticker,
    EventTypes.CallInvite,
    'm.poll.start',
    'org.matrix.msc3381.poll.start',
  };

  /// Whether [event] in [room] is a fresh message, one that brings an
  /// archived or deleted chat back: a message, sticker, poll or call from
  /// anyone (the user too, from any device), but not an edit, a reaction, a
  /// redaction, a state change, a message that arrived redacted, or a
  /// message of the bridge bot itself.
  static bool isFresh(MatrixEvent event, Room room) {
    if (!_freshTypes.contains(event.type)) return false;
    if (event.unsigned?['redacted_because'] != null) return false;
    final relation = event.content['m.relates_to'];
    // An encrypted edit keeps its relation in the clear, so this holds for
    // one too.
    if (relation is Map && relation['rel_type'] == RelationshipTypes.edit) {
      return false;
    }
    final bot = MatrixFeatures.forClient(room.client).bridgeOf(room)?.bot;
    return bot == null || event.senderId != bot;
  }

  /// Whether [event] is the one [marker] names, as the server sent it or,
  /// for the user's own message, as the local echo it was set on.
  static bool _isMarker(MatrixEvent event, String? marker) =>
      marker != null &&
      (event.eventId == marker || event.unsigned?['transaction_id'] == marker);

  /// The events of [batch], oldest first as a sync lists them, that came
  /// after [marker]: the ones after it when it is in the batch, else all of
  /// them, as a sync's batch holds a room's newest events and the marker
  /// named the newest one when it was set.
  static Iterable<MatrixEvent> after(List<MatrixEvent> batch, String? marker) {
    final index = batch.lastIndexWhere((event) => _isMarker(event, marker));
    return index == -1 ? batch : batch.skip(index + 1);
  }

  /// Whether [room]'s newest message is a fresh one other than [marker].
  /// The SDK moves `Room.lastEvent` in the order events arrive, whatever
  /// their timestamps, so this holds as soon as a fresh message is synced.
  static bool newestIsFreshSince(Room room, String? marker) {
    final last = room.lastEvent;
    if (last == null || _isMarker(last, marker)) return false;
    if (marker != null && last.transactionId == marker) return false;
    return isFresh(last, room);
  }

  /// Takes [rooms] out of the chat list until a fresh message, keeping
  /// their history.
  static Future<void> archive(Iterable<Room> rooms) => Future.wait([
    for (final room in rooms)
      _write(room, archivedType, {'event_id': room.lastEvent?.eventId}),
  ]);

  /// Puts archived [rooms] back in the chat list.
  static Future<void> unarchive(Iterable<Room> rooms) => Future.wait([
    for (final room in rooms)
      if (room.hasArchiveMarker) _write(room, archivedType, const {}),
  ]);

  /// Hides every message of [rooms] so far, on all of the user's devices,
  /// and takes them out of the chat list until a fresh message. Nothing is
  /// removed for anyone else, nor on a bridged network.
  static Future<void> deleteForMe(Iterable<Room> rooms) async {
    final list = rooms.toList();
    await Future.wait([
      for (final room in list)
        _write(room, clearedType, {
          'event_id': room.lastEvent?.eventId,
          'origin_server_ts':
              room.lastEvent?.originServerTs.millisecondsSinceEpoch,
          'hidden': true,
        }),
    ]);
    // A deleted chat is not also archived, so Unarchive does not list it.
    await unarchive(list);
  }

  /// Ends what hides [room] once a fresh message came: its archive, and the
  /// hiding (not the cut) of a delete.
  static Future<void> bringBack(Room room) async {
    if (room.hasArchiveMarker) {
      await _write(room, archivedType, const {});
    }
    if (room.clearedHidesChat) {
      await _write(room, clearedType, {...?room._cleared, 'hidden': false});
    }
  }

  /// Writes [content] under [type] to [room]'s account data, and keeps it
  /// locally at once so the chat list need not wait for the echo.
  static Future<void> _write(
    Room room,
    String type,
    Map<String, Object?> content,
  ) async {
    final client = room.client;
    await client.setAccountDataPerRoom(client.userID!, room.id, type, content);
    room.roomAccountData[type] = BasicEvent(type: type, content: content);
  }
}

extension ChatVisibilityRoom on Room {
  Map<String, Object?>? get _archived =>
      roomAccountData[ChatVisibility.archivedType]?.content;

  Map<String, Object?>? get _cleared =>
      roomAccountData[ChatVisibility.clearedType]?.content;

  /// Whether an archive marker is set, whether or not a fresh message has
  /// since ended it.
  bool get hasArchiveMarker => _archived?.containsKey('event_id') ?? false;

  /// The newest message when the chat was archived.
  String? get archivedEventId => _archived?.tryGet<String>('event_id');

  /// The newest message when the chat was deleted: it and everything
  /// before it are hidden.
  String? get clearedEventId => _cleared?.tryGet<String>('event_id');

  /// Whether a delete still keeps the chat out of the chat list, by its
  /// marker alone.
  bool get clearedHidesChat => _cleared?['hidden'] == true;

  /// Whether the message [eventId] sent at [timestamp], as a search found
  /// it, is among those the user deleted for themselves. A search hit has
  /// no place in the timeline to compare, so this goes by the time of the
  /// newest deleted message: one older or as old is deleted.
  bool clearedHides(String eventId, DateTime timestamp) {
    final cleared = _cleared;
    if (cleared == null) return false;
    if (eventId == clearedEventId) return true;
    final ts = cleared.tryGet<int>('origin_server_ts');
    return ts != null && timestamp.millisecondsSinceEpoch <= ts;
  }

  /// Whether the chat is archived and no fresh message has come since.
  bool get isArchivedChat =>
      hasArchiveMarker &&
      !ChatVisibility.newestIsFreshSince(this, archivedEventId);

  /// Whether the chat was deleted and no fresh message has come since.
  bool get isDeletedForMe =>
      clearedHidesChat &&
      !ChatVisibility.newestIsFreshSince(this, clearedEventId);

  /// Whether the chat list leaves the chat out.
  bool get isHiddenFromChatList => isArchivedChat || isDeletedForMe;
}

/// Brings archived and deleted chats back when a fresh message arrives,
/// for the account of one client: on every sync it looks at the rooms with
/// a marker, at the events the sync brought after the marker and at the
/// newest message, and writes the change once (see
/// [ChatVisibility.bringBack]) so every device agrees, even when what came
/// after the fresh message was an edit or a bridge notice.
class ChatVisibilityWatcher {
  final Client client;

  /// Rooms whose change is being written, so a burst of syncs writes once.
  final _writing = <String>{};

  ChatVisibilityWatcher(this.client);

  StreamSubscription<SyncUpdate> listen() => client.onSync.stream.listen(check);

  /// Writes the change for each room [sync] brought a fresh message to.
  /// Returns when the writes are done.
  Future<void> check(SyncUpdate sync) async {
    final writes = <Future<void>>[];
    for (final room in client.rooms) {
      if (room.membership != Membership.join) continue;
      final archived = room.hasArchiveMarker;
      final cleared = room.clearedHidesChat;
      if (!archived && !cleared) continue;
      if (_writing.contains(room.id)) continue;
      final batch = [...?sync.rooms?.join?[room.id]?.timeline?.events];
      bool freshSince(String? marker) =>
          ChatVisibility.after(
            batch,
            marker,
          ).any((event) => ChatVisibility.isFresh(event, room)) ||
          ChatVisibility.newestIsFreshSince(room, marker);
      if ((archived && freshSince(room.archivedEventId)) ||
          (cleared && freshSince(room.clearedEventId))) {
        _writing.add(room.id);
        writes.add(
          ChatVisibility.bringBack(room)
              .catchError(
                (Object e, StackTrace s) => Logs().w(
                  'Unable to bring ${room.id} back to the chat list',
                  e,
                  s,
                ),
              )
              .whenComplete(() => _writing.remove(room.id)),
        );
      }
    }
    await Future.wait(writes);
  }
}

/// The events of a timeline that a delete leaves showing, newest first as
/// a timeline lists them: in each room with a delete marker (see
/// [ChatVisibilityRoom.clearedEventId]), only the events after the marker.
/// [cut] tells whether a marker was found, so the chat shows that earlier
/// messages were deleted and loads no more history.
({List<Event> events, bool cut}) clearedCut(List<Event> events) {
  // A merged contact's timeline holds several rooms, each with its own.
  final markers = <String, String?>{};
  final past = <String>{};
  final shown = <Event>[];
  for (final event in events) {
    final room = event.room;
    if (past.contains(room.id)) continue;
    final marker = markers.putIfAbsent(room.id, () => room.clearedEventId);
    if (marker != null &&
        (event.eventId == marker || event.transactionId == marker)) {
      past.add(room.id);
      continue;
    }
    shown.add(event);
  }
  return (events: shown, cut: past.isNotEmpty);
}

/// A bridged one-to-one chat the user left. Its bridge, asked to look up
/// the person again (`resolve_identifier`), drops that room on some
/// networks (iMessage, Telegram) and makes a new one, so the compose screen
/// does not ask about them (see [LeftPortals.matching]).
class LeftPortal {
  final String roomId;

  /// The bridge bot's Matrix ID, which names the bridge.
  final String bot;
  final String? network;

  /// The other person's Matrix ID in the room, their puppet on the bridge.
  final String? ghost;

  /// How the person can be found: `tel:` and `mailto:` URIs.
  final List<String> identifiers;

  const LeftPortal({
    required this.roomId,
    required this.bot,
    this.network,
    this.ghost,
    this.identifiers = const [],
  });

  Map<String, Object?> toJson() => {
    'room_id': roomId,
    'bot': bot,
    'network': ?network,
    'ghost': ?ghost,
    'identifiers': identifiers,
  };

  /// Reads the form written by [toJson]; null for anything else, as other
  /// versions may have written the list.
  static LeftPortal? fromJson(Object? json) {
    if (json is! Map) return null;
    final roomId = json['room_id'];
    final bot = json['bot'];
    if (roomId is! String || bot is! String) return null;
    final network = json['network'];
    final ghost = json['ghost'];
    final identifiers = json['identifiers'];
    return LeftPortal(
      roomId: roomId,
      bot: bot,
      network: network is String ? network : null,
      ghost: ghost is String ? ghost : null,
      identifiers: identifiers is List
          ? identifiers.whereType<String>().toList()
          : const [],
    );
  }

  /// Whether this is the person asked about as [identifier] (a phone
  /// number, email, Matrix ID or network user ID), or as one of [userIds],
  /// [phones] or [emails].
  bool matches({
    String? identifier,
    Iterable<String> userIds = const [],
    Iterable<String> phones = const [],
    Iterable<String> emails = const [],
  }) {
    final known = {?ghost, for (final uri in identifiers) uri.toLowerCase()};
    final asked = {
      if (identifier != null) ...[
        identifier,
        'tel:$identifier',
        'mailto:${identifier.toLowerCase()}',
      ],
      ...userIds,
      for (final phone in phones) 'tel:$phone',
      for (final email in emails) 'mailto:${email.toLowerCase()}',
    };
    return asked.any(known.contains);
  }
}

/// The bridged one-to-one chats the user left, in the account data under
/// [type] as `{"portals": [...]}`, newest last, at most [limit].
abstract final class LeftPortals {
  static const String type = 'dev.seam.left_portals';
  static const int limit = 200;

  static List<LeftPortal> of(Client client) {
    final list = client.accountData[type]?.content['portals'];
    if (list is! List) return const [];
    return [for (final json in list) ?LeftPortal.fromJson(json)];
  }

  /// What to record of [room] before the user leaves it: null unless it is
  /// a bridged one-to-one chat.
  static LeftPortal? portalOf(Room room) {
    final bot = MatrixFeatures.forClient(room.client).bridgeOf(room)?.bot;
    if (bot == null || !room.isOneToOne) return null;
    final identifiers = MergeSuggestionService.forClient(
      room.client,
    ).identifiersOf(room);
    return LeftPortal(
      roomId: room.id,
      bot: bot,
      network: MatrixFeatures.forClient(room.client).bridgeOf(room)?.network,
      ghost: room.oneToOnePartnerId,
      identifiers: [
        for (final identifier in identifiers)
          if (identifier.type == IdentifierType.phone)
            'tel:${identifier.value}'
          else if (identifier.type == IdentifierType.email)
            'mailto:${identifier.value.toLowerCase()}',
      ],
    );
  }

  /// Adds [portals] to the list, replacing older records of their rooms.
  static Future<void> record(Client client, List<LeftPortal> portals) async {
    if (portals.isEmpty) return;
    final ids = {for (final portal in portals) portal.roomId};
    final list = [
      ...of(client).where((portal) => !ids.contains(portal.roomId)),
      ...portals,
    ];
    final kept = list.length > limit ? list.sublist(list.length - limit) : list;
    final content = {
      'portals': [for (final portal in kept) portal.toJson()],
    };
    await client.setAccountData(client.userID!, type, content);
    client.accountData[type] = BasicEvent(type: type, content: content);
  }

  /// The chat the user left with the person a compose screen would ask
  /// the bridge whose bot is [bot] about, if any, unless the user is in a
  /// chat with them on that bridge again. See [LeftPortal.matches].
  static LeftPortal? matching(
    Client client, {
    required String? bot,
    String? identifier,
    Iterable<String> userIds = const [],
    Iterable<String> phones = const [],
    Iterable<String> emails = const [],
  }) {
    if (bot == null) return null;
    for (final portal in of(client).reversed) {
      if (portal.bot != bot) continue;
      if (!portal.matches(
        identifier: identifier,
        userIds: userIds,
        phones: phones,
        emails: emails,
      )) {
        continue;
      }
      final rejoined = client.rooms.any(
        (room) =>
            room.membership == Membership.join &&
            room.isOneToOne &&
            room.oneToOnePartnerId == portal.ghost &&
            MatrixFeatures.forClient(client).bridgeOf(room)?.bot == bot,
      );
      if (rejoined) return null;
      return portal;
    }
    return null;
  }
}

/// Thrown instead of asking a bridge about someone whose chat on it the
/// user left (see [LeftPortals.matching]).
class LeftPortalException implements Exception {
  final LeftPortal portal;

  const LeftPortalException(this.portal);

  @override
  String toString() =>
      'You left your chat with them on ${portal.network ?? 'this network'}';
}
