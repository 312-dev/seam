// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

/// Counts the chat list rows built while [body] runs, by room ID, and
/// every element rebuild in [all].
Future<Map<String, int>> countRows(
  Future<void> Function() body, {
  Map<String, int>? all,
}) async {
  final rows = <String, int>{};
  final previous = widgets.debugOnRebuildDirtyWidget;
  widgets.debugOnRebuildDirtyWidget = (element, builtOnce) {
    final widget = element.widget;
    if (all != null) {
      final name = widget.runtimeType.toString();
      all[name] = (all[name] ?? 0) + 1;
    }
    if (widget is ChatListItem) {
      rows[widget.room.id] = (rows[widget.room.id] ?? 0) + 1;
    }
  };
  try {
    await body();
  } finally {
    widgets.debugOnRebuildDirtyWidget = previous;
  }
  return rows;
}

/// Measures which chat list rows rebuild for a sync that touches one chat.
void main() {
  late FakeChatListClient client;
  final ids = <String>[];
  var serial = 0;

  setUp(() async {
    client = await setUpFakeChatList('chat list rebuild perf');
    ids.clear();
    for (var i = 0; i < 30; i++) {
      final name = 'Person $i';
      final id = '!p$i:x';
      ids.add(id);
      addFakeChat(
        client,
        id,
        name,
        partner: '@p$i:x',
        lastMessageTime: DateTime(2026, 1, 30 - i),
      );
    }
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> sync(WidgetTester tester, SyncUpdate update) async {
    await tester.runAsync(() => client.handleSync(update));
    // Past the list's one second rate limit.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  SyncUpdate typing(String roomId, List<String> users) => SyncUpdate(
    nextBatch: 'b${serial++}',
    rooms: RoomsUpdate(
      join: {
        roomId: JoinedRoomUpdate(
          ephemeral: [
            BasicEvent(type: 'm.typing', content: {'user_ids': users}),
          ],
        ),
      },
    ),
  );

  SyncUpdate message(String roomId, String sender) => SyncUpdate(
    nextBatch: 'b${serial++}',
    rooms: RoomsUpdate(
      join: {
        roomId: JoinedRoomUpdate(
          timeline: TimelineUpdate(
            events: [
              MatrixEvent(
                type: EventTypes.Message,
                content: {'msgtype': MessageTypes.Text, 'body': 'Hi $serial'},
                senderId: sender,
                eventId: '\$e${serial++}',
                originServerTs: DateTime(2026, 2),
              ),
            ],
          ),
        ),
      },
    ),
  );

  void report(String name, Map<String, int> rows, Map<String, int> all) {
    // ignore: avoid_print
    print(
      'PERF $name: rows rebuilt=${rows.length} '
      '(${rows.keys.take(4).join(', ')}${rows.length > 4 ? ', ...' : ''}) '
      'elements=${all.values.fold(0, (a, b) => a + b)} '
      'top=${(all.entries.toList()..sort((a, b) => b.value - a.value)).take(12).map((e) => '${e.key}:${e.value}').join(', ')}',
    );
  }

  testWidgets('a sync touching one chat rebuilds only its row', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client);
    final shown = find.byType(ChatListItem).evaluate().length;
    // ignore: avoid_print
    print('PERF rows mounted: $shown');

    // The third chat is on screen, below the top of the list.
    final target = ids[2];

    var all = <String, int>{};
    var rows = await countRows(
      () => sync(tester, typing(target, ['@p2:x'])),
      all: all,
    );
    report('typing starts in one chat', rows, all);
    final typingStart = rows;

    all = {};
    rows = await countRows(() => sync(tester, typing(target, [])), all: all);
    report('typing stops in one chat', rows, all);
    final typingStop = rows;

    all = {};
    rows = await countRows(
      () => sync(tester, message(ids[5], '@p5:x')),
      all: all,
    );
    report('message in one chat', rows, all);
    // The swipe frame around a row is built again with its row alone.
    expect(all['ChatListSwipe'] ?? 0, lessThanOrEqualTo(1));
    final newMessage = rows;

    all = {};
    rows = await countRows(
      () => sync(tester, SyncUpdate(nextBatch: 'b${serial++}')),
      all: all,
    );
    report('empty sync', rows, all);

    expect(typingStart.keys, everyElement(target));
    expect(typingStop.keys, everyElement(target));
    // A new message moves its chat to the top; the rows it passes keep
    // what they show.
    expect(newMessage.keys, everyElement(ids[5]));

    await finishFakeChatList(tester, client);
  });

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client);
  }

  testWidgets('typing in any room of a merged contact shows on its row', (
    tester,
  ) async {
    setMergedContacts(client, {
      'c_1': {
        'rooms': [ids[3], ids[4]],
        'send_via': ids[3],
        'updated': 1,
      },
    });
    await pumpList(tester);
    expect(find.textContaining('typing'), findsNothing);
    final rows = await countRows(() => sync(tester, typing(ids[4], ['@p4:x'])));
    expect(rows, isNotEmpty);
    expect(find.textContaining('typing'), findsOneWidget);
    await finishFakeChatList(tester, client);
  });

  testWidgets('account data rebuilds every row', (tester) async {
    await pumpList(tester);
    final shown = find.byType(ChatListItem).evaluate().length;
    final rows = await countRows(
      () => sync(
        tester,
        SyncUpdate(
          nextBatch: 'b${serial++}',
          accountData: [
            BasicEvent(
              type: 'm.direct',
              content: {
                '@p0:x': [ids[0]],
              },
            ),
          ],
        ),
      ),
    );
    expect(rows.length, greaterThanOrEqualTo(shown));
    await finishFakeChatList(tester, client);
  });

  testWidgets('a sync touching one chat leaves the pinned row be', (
    tester,
  ) async {
    for (var i = 0; i < 5; i++) {
      (client.getRoomById(ids[i])! as FakeChatListRoom).pin(i / 8);
    }
    await pumpList(tester);
    final all = <String, int>{};
    await countRows(() => sync(tester, typing(ids[10], ['@p10:x'])), all: all);
    // ignore: avoid_print
    print(
      'PERF pinned row, typing in an unpinned chat: '
      '_PinnedChat=${all['_PinnedChat'] ?? 0} '
      'elements=${all.values.fold(0, (a, b) => a + b)}',
    );
    expect(all['_PinnedChat'] ?? 0, 0);

    // A message in a pinned chat shows on its pin, over the avatar.
    all.clear();
    await countRows(() => sync(tester, message(ids[1], '@p1:x')), all: all);
    expect(all['_PinnedChat'], 1);
    await finishFakeChatList(tester, client);
  });
}
