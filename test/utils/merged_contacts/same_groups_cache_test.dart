// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/same_groups.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'fake_rooms.dart';

const _bot = '@imessagebot:x';

/// The merged contacts look for same-people groups after every sync that
/// brings a message. One that brings nothing else only sorts the groups
/// found last again; these check that the result is what a full look gives.
void main() {
  late Client client;
  late ClientMergedContactsBackend backend;
  late StreamSubscription<void> changes;
  var serial = 0;

  void member(Room room, String id) => room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': id},
      senderId: id,
      stateKey: id,
    ),
  );

  /// Group [g] with the people of pair [g] ~/ 2, last active [minutes]
  /// into 2026.
  Room group(int g, int minutes) {
    final id = '!g$g:x';
    final room = Room(id: id, client: client);
    member(room, _bot);
    for (var p = 0; p < 3; p++) {
      member(room, '@imessage_${g ~/ 2}_$p:x');
    }
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {'bridgebot': _bot},
        senderId: _bot,
        stateKey: 'net/$id',
      ),
    );
    room.lastEvent = Event(
      content: {'msgtype': 'm.text', 'body': 'last in $id'},
      type: EventTypes.Message,
      eventId: '\$$id-last',
      senderId: _bot,
      originServerTs: DateTime(2026).add(Duration(minutes: minutes)),
      room: room,
    );
    client.rooms.add(room);
    return room;
  }

  setUp(() async {
    client = await fakeMergedClient();
    for (var g = 0; g < 8; g++) {
      group(g, g);
    }
    // What the features know about bridges settles after the first sync,
    // and a change there has the groups looked for again.
    MatrixFeatures.forClient(client).recompute();
    await client.handleSync(SyncUpdate(nextBatch: 'first'));
    await Future<void>.delayed(
      MatrixFeatures.debounce + const Duration(milliseconds: 100),
    );
    backend = ClientMergedContactsBackend(client, loadMembers: (_) async {});
    changes = backend.onRoomsChanged.listen((_) {});
  });

  tearDown(() async {
    await changes.cancel();
    backend.dispose();
    MatrixFeatures.disposeFor(client);
  });

  List<List<String>> fullLook() => [
    for (final group in findSameGroups(client)) group.roomIds,
  ];

  Future<void> message(String roomId) => client.handleSync(
    SyncUpdate(
      nextBatch: 'b${serial++}',
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              events: [
                MatrixEvent(
                  type: EventTypes.Message,
                  content: {'msgtype': 'm.text', 'body': 'new'},
                  senderId: _bot,
                  eventId: '\$new${serial++}',
                  originServerTs: DateTime(2027).add(Duration(minutes: serial)),
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );

  test('a message reorders the groups without a full look', () async {
    final first = backend.sameGroups();
    expect(first, fullLook());
    expect(first, anyElement(equals(['!g1:x', '!g0:x'])));
    expect(backend.fullLooks, 1);

    // The older thread of the first pair becomes the most recent.
    await message('!g0:x');
    final after = backend.sameGroups();
    expect(after, anyElement(equals(['!g0:x', '!g1:x'])));
    expect(after, fullLook());
    await message('!g5:x');
    await message('!g2:x');
    expect(backend.sameGroups(), fullLook());
    expect(backend.fullLooks, 1);
  });

  test('members loaded outside a sync are looked at again', () async {
    expect(backend.sameGroups(), anyElement(equals(['!g3:x', '!g2:x'])));
    // As when the chat opens and loads its member list.
    member(client.getRoomById('!g2:x')!, '@imessage_other:x');
    // The SDK announces the state on a stream, after this turn.
    await Future<void>.delayed(Duration.zero);
    final after = backend.sameGroups();
    expect(after, fullLook());
    expect(after.expand((group) => group), isNot(contains('!g2:x')));
    expect(backend.fullLooks, 2);
  });

  test('a sync with state is looked at again', () async {
    backend.sameGroups();
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(
          join: {
            '!g4:x': JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: EventTypes.RoomMember,
                  content: {'membership': 'join'},
                  senderId: '@imessage_new:x',
                  stateKey: '@imessage_new:x',
                  eventId: '\$m${serial++}',
                  originServerTs: DateTime(2027),
                ),
              ],
            ),
          },
        ),
      ),
    );
    // The store looks again when the sync is announced, as here.
    await Future<void>.delayed(Duration.zero);
    expect(backend.sameGroups(), fullLook());
    expect(backend.fullLooks, 2);
  });
}
