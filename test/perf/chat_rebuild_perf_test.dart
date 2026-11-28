// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// Counts every element rebuild by widget type while [body] runs.
Future<Map<String, int>> countBuilds(Future<void> Function() body) async {
  final counts = <String, int>{};
  final previous = widgets.debugOnRebuildDirtyWidget;
  widgets.debugOnRebuildDirtyWidget = (element, builtOnce) {
    final name = element.widget.runtimeType.toString();
    counts[name] = (counts[name] ?? 0) + 1;
  };
  try {
    await body();
  } finally {
    widgets.debugOnRebuildDirtyWidget = previous;
  }
  return counts;
}

int total(Map<String, int> counts) => counts.values.fold(0, (a, b) => a + b);

/// Measures how much of an open chat rebuilds for the sync updates that
/// should not touch its messages, and for a scroll.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late FakeChatListRoom other;
  var serial = 0;

  setUp(() async {
    client = await setUpFakeChatList('chat rebuild perf');
    // The fake client has no homeserver to send typing notifications to.
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!gray:x', 'Gray Adams', partner: '@gray:x');
    other = addFakeChat(client, '!sam:x', 'Sam', partner: '@sam:x');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> sync(WidgetTester tester, SyncUpdate update) async {
    await tester.runAsync(() => client.handleSync(update));
    await settle(tester);
  }

  JoinedRoomUpdate messages(int count, String sender) => JoinedRoomUpdate(
    timeline: TimelineUpdate(
      events: [
        for (var i = 0; i < count; i++)
          MatrixEvent(
            type: EventTypes.Message,
            content: {
              'msgtype': MessageTypes.Text,
              'body': 'Message ${serial++}\nwith a second line',
            },
            senderId: i.isEven ? sender : '@me:x',
            eventId: '\$m$serial',
            originServerTs: DateTime.now(),
          ),
      ],
    ),
  );

  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await settle(tester);
    await sync(
      tester,
      SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(join: {room.id: messages(40, '@gray:x')}),
      ),
    );
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  void report(String name, Map<String, int> counts) {
    final top = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // ignore: avoid_print
    print(
      'PERF $name: total=${total(counts)} Message=${counts['Message'] ?? 0} '
      'top=${top.take(8).map((e) => '${e.key}:${e.value}').join(', ')}',
    );
  }

  testWidgets('sync updates, a scroll and typing leave the messages be', (
    tester,
  ) async {
    await open(tester);
    final visible = find.byType(Message).evaluate().length;
    // ignore: avoid_print
    print('PERF visible Message widgets: $visible');

    final scenarios = <String, SyncUpdate Function()>{
      'typing in this chat': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              ephemeral: [
                BasicEvent(
                  type: 'm.typing',
                  content: {
                    'user_ids': ['@gray:x'],
                  },
                ),
              ],
            ),
          },
        ),
      ),
      'typing in another chat': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(
          join: {
            other.id: JoinedRoomUpdate(
              ephemeral: [
                BasicEvent(
                  type: 'm.typing',
                  content: {
                    'user_ids': ['@sam:x'],
                  },
                ),
              ],
            ),
          },
        ),
      ),
      'read receipt in this chat': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              ephemeral: [
                BasicEvent(
                  type: 'm.receipt',
                  content: {
                    '\$m${serial - 2}': {
                      'm.read': {
                        '@gray:x': {
                          'ts': DateTime.now().millisecondsSinceEpoch,
                        },
                      },
                    },
                  },
                ),
              ],
            ),
          },
        ),
      ),
      'message in another chat': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(join: {other.id: messages(1, '@sam:x')}),
      ),
      'presence of the partner': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        presence: [
          Presence.fromJson({
            'type': 'm.presence',
            'sender': '@gray:x',
            'content': {'presence': 'online', 'currently_active': true},
          }),
        ],
      ),
      'empty sync': () => SyncUpdate(nextBatch: 'b${serial++}'),
      'new message in this chat': () => SyncUpdate(
        nextBatch: 'b${serial++}',
        rooms: RoomsUpdate(join: {room.id: messages(1, '@gray:x')}),
      ),
    };
    for (final MapEntry(key: name, value: update) in scenarios.entries) {
      final counts = await countBuilds(() => sync(tester, update()));
      report(name, counts);
      if (name != 'new message in this chat') {
        expect(counts['Message'] ?? 0, 0, reason: name);
      }
    }

    final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
    final perFrame = <int>[];
    final perFrameTotal = <int>[];
    for (var i = 0; i < 20; i++) {
      final counts = await countBuilds(() async {
        chat.scrollController.jumpTo(chat.scrollController.offset + 12);
        await tester.pump(const Duration(milliseconds: 16));
      });
      perFrame.add(counts['Message'] ?? 0);
      perFrameTotal.add(total(counts));
    }
    // ignore: avoid_print
    print('PERF scroll Message builds per frame: $perFrame');
    // ignore: avoid_print
    print('PERF scroll element rebuilds per frame: $perFrameTotal');
    // Leaving the newest message shows the scroll down button. Only the
    // messages scrolling into view build; none is built twice.
    expect(chat.showScrollDownButton, isTrue);
    expect(perFrame.first, lessThanOrEqualTo(1));

    final composer = await countBuilds(() async {
      for (final c in 'hello'.split('')) {
        chat.sendController.text += c;
        chat.onInputBarChanged(chat.sendController.text);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
    });
    report('typing 5 chars in composer', composer);
    expect(composer['Message'] ?? 0, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
