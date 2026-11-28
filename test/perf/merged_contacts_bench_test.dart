// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/merged_contact_list.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/same_groups.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/seam_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../utils/merged_contacts/fake_rooms.dart';

const _bot = '@imessagebot:x';

/// Times the work the merged contacts do on the UI isolate for each sync,
/// on an account the size of a heavy bridged one: 300 bridged groups, half
/// of them sharing their people with another, and 500 direct chats.
void main() {
  late Client client;

  tearDown(() => MergedContactsStore.disposeFor(client));

  void member(Room room, String id) => room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': id},
      senderId: id,
      stateKey: id,
    ),
  );

  void populate() {
    for (var g = 0; g < 300; g++) {
      final id = '!g$g:x';
      final room = Room(id: id, client: client);
      member(room, _bot);
      // Groups 2k and 2k+1 have the same five people.
      for (var p = 0; p < 5; p++) {
        member(room, '@imessage_${g ~/ 2}_$p:x');
      }
      room.setState(
        StrippedStateEvent(
          type: 'm.bridge',
          content: {
            'bridgebot': _bot,
            'protocol': {'id': 'imessage', 'displayname': 'iMessage'},
          },
          senderId: _bot,
          stateKey: 'net/$id',
        ),
      );
      room.lastEvent = Event(
        content: {'msgtype': 'm.text', 'body': 'last in $id'},
        type: EventTypes.Message,
        eventId: '\$$id-last',
        senderId: '@imessage_${g ~/ 2}_0:x',
        originServerTs: DateTime(2026, 1, 1).add(Duration(minutes: g)),
        room: room,
      );
      client.rooms.add(room);
    }
    for (var d = 0; d < 500; d++) {
      addDirectChat(
        client,
        id: '!d$d:x',
        partner: '@person$d:x',
        name: 'Person $d',
        lastMessageTime: DateTime(2025, 1, 1).add(Duration(minutes: d)),
      );
    }
  }

  for (final seam in [false, true]) {
    test('time per call of the per-sync merged contact work, '
        '${seam ? 'SeamClient' : 'SDK Client'}', () async {
      if (seam) {
        sqfliteFfiInit();
        client = SeamClient(
          'merged contacts bench',
          database: await MatrixSdkDatabase.init(
            'merged contacts bench',
            database: await databaseFactoryFfi.openDatabase(':memory:'),
            sqfliteFactory: databaseFactoryFfi,
          ),
        );
      } else {
        client = await fakeMergedClient();
      }
      populate();
      expect(findSameGroups(client), hasLength(150));

      double timeMs(void Function() body, {int runs = 50}) {
        for (var i = 0; i < 5; i++) {
          body();
        }
        final watch = Stopwatch()..start();
        for (var i = 0; i < runs; i++) {
          body();
        }
        return watch.elapsedMicroseconds / runs / 1000;
      }

      final rooms = [...client.rooms]
        ..sort(
          (a, b) =>
              b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
        );
      final sameGroups = timeMs(() => findSameGroups(client));
      final listBuild = timeMs(
        () => MergedChatList.build(client, rooms, (_) => true),
      );
      // After the first look, a sync bringing only messages sorts the groups
      // found then again.
      final backend = ClientMergedContactsBackend(
        client,
        loadMembers: (_) async {},
      );
      backend.sameGroups();
      final resorted = timeMs(backend.sameGroups);
      expect(backend.fullLooks, 1);
      backend.dispose();
      // ignore: avoid_print
      print(
        'PERF ${client.runtimeType} same groups after a message-only sync: '
        '${resorted.toStringAsFixed(2)} ms',
      );
      final joined = client.rooms;
      final features = MatrixFeatures.forClient(client);
      final groups = joined.where((r) => r.isGroupChat).toList();
      // ignore: avoid_print
      print(
        'PERF ${client.runtimeType} parts: isGroupChat=${timeMs(() {
          for (final r in joined) {
            r.isGroupChat;
          }
        }).toStringAsFixed(2)} '
        'isDirectChat=${timeMs(() {
          for (final r in joined) {
            r.isDirectChat;
          }
        }).toStringAsFixed(2)} '
        'bridgeOf=${timeMs(() {
          for (final r in groups) {
            features.bridgeOf(r);
          }
        }).toStringAsFixed(2)} '
        'groupPeopleOf=${timeMs(() {
          for (final r in groups) {
            groupPeopleOf(r, _bot);
          }
        }).toStringAsFixed(2)} '
        'getParticipants=${timeMs(() {
          for (final r in groups) {
            r.getParticipants();
          }
        }).toStringAsFixed(2)}',
      );
      // ignore: avoid_print
      print(
        'PERF ${client.runtimeType} merged contacts, 800 rooms: findSameGroups='
        '${sameGroups.toStringAsFixed(2)} ms, MergedChatList.build='
        '${listBuild.toStringAsFixed(2)} ms',
      );
    });
  }
}
