// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/message_reactions.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

/// A reaction chip hanging off a bubble moves the next bubble of the same
/// run down only when that bubble would reach under the chip; otherwise the
/// run keeps its usual spacing and the chip hangs over the gap, still taking
/// its taps.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  const partner = '@imessage_drew:x';
  const me = '@me:x';
  final start = DateTime(2026, 11, 27, 9);
  var serial = 0;

  setUp(() async {
    client = await setUpFakeChatList('reaction gap');
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!drew:x', 'Drew Andersen', partner: partner);
    for (final user in [partner, me]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join'},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  Event message(String sender, String body) {
    final i = serial++;
    return Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: '\$e$i',
      senderId: sender,
      originServerTs: start.add(Duration(minutes: i)),
      room: room,
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) => ChatPage(roomId: room.id),
            ),
          ],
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
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    await tester.pump();
  }

  Future<void> react(WidgetTester tester, Event target, String from) async {
    final i = serial++;
    await tester.runAsync(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'r$i',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.Reaction,
                      content: {
                        'm.relates_to': {
                          'rel_type': RelationshipTypes.reaction,
                          'event_id': target.eventId,
                          'key': '\u{1F602}',
                        },
                      },
                      senderId: from,
                      eventId: '\$r$i',
                      originServerTs: start.add(Duration(minutes: i)),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.pumpAndSettle();
  }

  /// The bubble and the reaction chips laid out for the message [text].
  ({Rect bubble, Rect chips, RenderBox chipsBox}) parts(
    WidgetTester tester,
    String text,
  ) {
    final box = tester.renderObject<RenderBox>(
      find
          .ancestor(
            of: find.textContaining(text, findRichText: true),
            matching: find.byType(BubbleWithReactions),
          )
          .first,
    );
    final children = <RenderBox>[];
    box.visitChildren((child) => children.add(child as RenderBox));
    Rect rect(RenderBox b) => b.localToGlobal(Offset.zero) & b.size;
    return (
      bubble: rect(children[0]),
      chips: rect(children[1]),
      chipsBox: children[1],
    );
  }

  /// Whether a tap at [point] reaches [target] or something inside it.
  bool reaches(WidgetTester tester, Offset point, RenderObject target) {
    final result = HitTestResult();
    tester.binding.hitTestInView(result, point, tester.view.viewId);
    return result.path.any((entry) {
      for (Object? node = entry.target; node is RenderObject;) {
        if (node == target) return true;
        node = node.parent;
      }
      return false;
    });
  }

  final wide = List.filled(
    3,
    'a long message that fills the whole width of its bubble',
  ).join(' ');

  for (final (side, sender, reactor) in [
    ('another sender\'s', partner, me),
    ('the user\'s own', me, partner),
  ]) {
    group('$side run', () {
      /// A plain message, the long reacted one, then [next], all from
      /// [sender]: returns the plain one's bubble gap to the long one, the
      /// normal spacing of the run.
      Future<double> show(WidgetTester tester, String next) async {
        final plain = message(sender, 'Plain one');
        final long = message(sender, 'Long one $wide');
        final after = message(sender, next);
        room.timelineEvents = [
          for (var i = 0; i < 6; i++) message(i.isEven ? partner : me, 'x$i'),
          plain,
          long,
          after,
        ];
        room.lastEvent = after;
        await open(tester);
        await react(tester, long, reactor);
        return parts(tester, 'Long one').bubble.top -
            parts(tester, 'Plain one').bubble.bottom;
      }

      testWidgets('a short next bubble keeps the run\'s spacing, the chip '
          'hanging over the gap', (tester) async {
        final normal = await show(tester, '*later');
        final long = parts(tester, 'Long one');
        final next = parts(tester, '*later');
        expect(long.chips.isEmpty, isFalse);
        // Not under the chip...
        expect(next.bubble.overlaps(long.chips.inflate(4)), isFalse);
        // ...so no gap opens for it.
        expect(next.bubble.top - long.bubble.bottom, closeTo(normal, 0.5));
        // The part of the chip over the gap still takes its taps, and the
        // next bubble its own.
        expect(
          reaches(
            tester,
            Offset(long.chips.center.dx, long.chips.bottom - 3),
            long.chipsBox,
          ),
          isTrue,
        );
        final nextBox = tester.renderObject(
          find
              .ancestor(
                of: find.textContaining('*later', findRichText: true),
                matching: find.byType(BubbleWithReactions),
              )
              .first,
        );
        expect(
          reaches(tester, next.bubble.topCenter + const Offset(0, 3), nextBox),
          isTrue,
        );
      });

      testWidgets('a long next bubble moves down to clear the chip', (
        tester,
      ) async {
        await show(tester, 'Next one $wide');
        final long = parts(tester, 'Long one');
        final next = parts(tester, 'Next one');
        expect(long.chips.isEmpty, isFalse);
        expect(next.bubble.top, greaterThanOrEqualTo(long.chips.bottom));
      });
    });
  }
}
