// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/effects/played_message_effects.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/status_mark.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// Stands in for the app's Matrix widget, which widgets only ask for its
/// client.
class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// How far in from the bubble's outer edge the line sits, in dp. Written out
/// here, not read from Message.statusLineInset, so that changing the constant
/// fails these tests.
const _inset = 8.0;

/// The line under a bubble (its time, its read mark, or the Replay link of
/// an effect) sits 8dp in from the bubble's outer edge: the user's on the
/// right, someone else's on the left.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    MatrixFeatures.scanStoredState = false;
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event message(String id, {required bool own, MessageEffect? effect}) {
    final content = {'msgtype': 'm.text', 'body': 'Hello there $id'};
    return Event(
      content: effect == null ? content : withEffect(content, effect),
      type: EventTypes.Message,
      eventId: id,
      senderId: own ? client.userID! : '@alice:example.org',
      originServerTs: DateTime(2026, 12, 2, 19, 42),
      status: EventStatus.synced,
      room: room,
    );
  }

  Future<void> pump(WidgetTester tester, Event event) async {
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [event]),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ListView(
              children: [
                Message(
                  event,
                  timeRevealed: true,
                  showDeliveryStatus: true,
                  bigEmojis: const {},
                  onSelect: (_) {},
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
    );
    await tester.pump(const Duration(seconds: 3));
  }

  /// The bubble around [event]'s text.
  Rect bubbleOf(WidgetTester tester, Event event) {
    final finder = find
        .ancestor(
          of: find.text(event.body, findRichText: true),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).borderRadius is BorderRadius &&
                w.clipBehavior == Clip.antiAlias,
          ),
        )
        .first;
    return tester.getRect(finder);
  }

  Finder timeOf(Event event) => find.textContaining(RegExp(r'\d:\d\d'));

  testWidgets('the user\'s line ends 8dp in from the bubble\'s edge', (
    tester,
  ) async {
    final event = message(r'$own', own: true);
    await pump(tester, event);
    final bubble = bubbleOf(tester, event);
    final mark = tester.getRect(find.byType(StatusMark));
    expect(mark.right, moreOrLessEquals(bubble.right - _inset, epsilon: 0.5));
  });

  testWidgets('someone else\'s line starts 8dp in from the bubble\'s edge', (
    tester,
  ) async {
    final event = message(r'$theirs', own: false);
    await pump(tester, event);
    final bubble = bubbleOf(tester, event);
    final time = tester.getRect(timeOf(event).first);
    expect(time.left, moreOrLessEquals(bubble.left + _inset, epsilon: 0.5));
  });

  for (final own in [true, false]) {
    testWidgets('the Replay line of ${own ? 'the user\'s' : 'someone else\'s'} '
        'effect message is in line with it too', (tester) async {
      await AppSettings.playedMessageEffects.setItem('[]');
      PlayedMessageEffects.resetForTest();
      final event = message(
        own ? r'$fxown' : r'$fxtheirs',
        own: own,
        effect: MessageEffect.slam,
      );
      PlayedMessageEffects.markPlayed(event);
      await pump(tester, event);
      final bubble = bubbleOf(tester, event);
      final line = find.byKey(const ValueKey('message_effect_replay_line'));
      expect(line, findsOneWidget);
      if (own) {
        final mark = tester.getRect(
          find.descendant(of: line, matching: find.byType(StatusMark)),
        );
        expect(
          mark.right,
          moreOrLessEquals(bubble.right - _inset, epsilon: 0.5),
        );
      } else {
        // The time leads the line, as far in as the mark is when alone.
        final time = tester.getRect(
          find.descendant(
            of: line,
            matching: find.textContaining(RegExp(r'\d:\d\d')),
          ),
        );
        expect(time.left, moreOrLessEquals(bubble.left + _inset, epsilon: 0.5));
      }
    });
  }
}
