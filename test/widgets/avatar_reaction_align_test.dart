// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:math';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/message_reactions.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// The sender's avatar beside a received group message stands on the
/// bubble's bottom edge, with or without reaction chips hanging under it.

/// Stands in for the app's Matrix widget, which widgets only ask for its
/// client.
class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
    room.summary.mJoinedMemberCount = 3;
    room.summary.mInvitedMemberCount = 0;
    // Showing a sender looks them up in the database. Doing it here, outside
    // the tests' fake clock, keeps that lookup's lock timer out of them.
    for (final id in [
      '@alice:example.org',
      '@bob:example.org',
      '@carol:example.org',
    ]) {
      await room.requestUser(id, ignoreErrors: true);
    }
  });

  final sentAt = DateTime(2026, 11, 20, 10, 58);

  Event textEvent(String eventId, String body, {String? senderId}) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: eventId,
    senderId: senderId ?? client.userID!,
    originServerTs: sentAt,
    room: room,
  );

  Event reaction(
    String eventId,
    String key, {
    String sender = '@alice:example.org',
  }) => Event(
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': '\$msg',
        'key': key,
      },
    },
    type: EventTypes.Reaction,
    eventId: eventId,
    senderId: sender,
    originServerTs: sentAt,
    room: room,
  );

  /// Shows the message `$msg` and returns a function that rebuilds it the
  /// way the chat screen does when the timeline reports a change, and one
  /// that selects or unselects it.
  Future<
    ({
      Timeline timeline,
      void Function() rebuild,
      void Function(bool selected) select,
    })
  >
  pumpMessage(
    WidgetTester tester, {
    bool own = false,
    List<Event> reactions = const [],
    bool disableAnimations = false,
    bool selected = false,
    bool settle = true,
    TextDirection direction = TextDirection.ltr,
  }) async {
    final message = textEvent(
      '\$msg',
      'Hello there',
      senderId: own ? null : '@alice:example.org',
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [message, ...reactions]),
    );
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: disableAnimations),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: changes,
              builder: (context, _, _) => ListView(
                controller: scrollController,
                children: [
                  Message(
                    message,
                    bigEmojis: const {},
                    onSelect: (_) {},
                    selected: selected,
                    longPressSelect: false,
                    onInfoTab: (_) {},
                    scrollToEventId: (_) {},
                    onSwipe: () {},
                    onMention: () {},
                    onEdit: () {},
                    enterThread: null,
                    singleSelected: false,
                    hideReactionPicker: true,
                    timeline: timeline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // Frames a millisecond apart, until the localizations have loaded
      // and the message is built.
      for (var i = 0; i < 10 && find.byType(Message).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }
    return (
      timeline: timeline,
      rebuild: () => changes.value++,
      select: (bool value) {
        selected = value;
        changes.value++;
      },
    );
  }

  /// Avatar bottom minus bubble bottom, in logical pixels.
  double gap(WidgetTester tester) {
    final bubble = tester.getRect(
      find.byKey(const ValueKey('message_focus_ring')),
    );
    final avatar = tester.getRect(find.byType(Avatar));
    return avatar.bottom - bubble.bottom;
  }

  group('the sender avatar of a group message', () {
    testWidgets('stands on the bubble without reactions', (tester) async {
      await pumpMessage(tester);
      expect(find.byType(Avatar), findsOneWidget);
      expect(gap(tester), closeTo(0, 0.01));
    });

    testWidgets('stands on the bubble with a reaction under it', (
      tester,
    ) async {
      await pumpMessage(tester, reactions: [reaction('\$r1', '\u2764')]);
      final bubble = tester.getRect(
        find.byKey(const ValueKey('message_focus_ring')),
      );
      final row = tester.getRect(find.byType(BubbleWithReactions));
      // The chips do hang below the bubble.
      expect(row.bottom - bubble.bottom, greaterThan(10));
      expect(gap(tester), closeTo(0, 0.01));
    });

    testWidgets('does the same right to left', (tester) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$r1', '\u2764')],
        direction: TextDirection.rtl,
      );
      expect(gap(tester), closeTo(0, 0.01));
    });

    testWidgets('follows the chips as they open and close', (tester) async {
      final shown = await pumpMessage(tester);
      expect(gap(tester), closeTo(0, 0.01));
      final heart = reaction('\$r1', '\u2764');
      shown.timeline.addAggregatedEvent(heart);
      shown.rebuild();
      await tester.pump();
      var tallest = 0.0;
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        tallest = max(
          tallest,
          tester.getSize(find.byType(BubbleWithReactions)).height,
        );
        expect(gap(tester), closeTo(0, 0.01), reason: 'frame $i opening');
      }
      await tester.pumpAndSettle();
      expect(gap(tester), closeTo(0, 0.01));
      // The chips really opened, so the check above ran against them.
      final bubbleHeight = tester
          .getSize(find.byKey(const ValueKey('message_focus_ring')))
          .height;
      expect(tallest, greaterThan(bubbleHeight + 10));
      shown.timeline.removeAggregatedEvent(heart);
      shown.rebuild();
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(gap(tester), closeTo(0, 0.01), reason: 'frame $i closing');
      }
      await tester.pumpAndSettle();
      expect(gap(tester), closeTo(0, 0.01));
    });

    testWidgets('takes taps where it stands', (tester) async {
      await pumpMessage(tester, reactions: [reaction('\$r1', '\u2764')]);
      final avatar = tester.renderObject(find.byType(Avatar));
      bool hitsAvatar(Offset at) => tester
          .hitTestOnBinding(at)
          .path
          .map((entry) => entry.target)
          .whereType<RenderObject>()
          .any((target) {
            for (RenderObject? up = target; up != null; up = up.parent) {
              if (up == avatar) return true;
            }
            return false;
          });
      expect(hitsAvatar(tester.getCenter(find.byType(Avatar))), isTrue);
      // Where the avatar would stand without the lift is not the avatar.
      final below =
          tester.getBottomLeft(find.byType(Avatar)) + const Offset(16, 10);
      expect(hitsAvatar(below), isFalse);
    });

    testWidgets('is absent on the own message', (tester) async {
      await pumpMessage(
        tester,
        own: true,
        reactions: [reaction('\$r1', '\u2764')],
      );
      expect(find.byType(Avatar), findsNothing);
    });
  });
}
