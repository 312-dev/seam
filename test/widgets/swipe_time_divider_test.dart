// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/events/timeline_slot.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;
  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// A timeline interaction in which every message can be replied to and
/// nothing else happens; the "New messages" line, if any, sits under
/// [readMarker].
class _Interaction implements TimelineInteraction {
  final String? readMarker;
  _Interaction({this.readMarker});

  @override
  bool timeRevealed(Event event) => false;
  @override
  void onToggleTime(Event event) {}

  @override
  Set<String> get bigEmojis => const {};
  @override
  bool animatesIn(Event event) => false;
  @override
  bool highlights(Event event) => false;
  @override
  bool showsReadMarker(Event event) => event.eventId == readMarker;
  @override
  bool isSelected(Event event) => false;
  @override
  bool isSingleSelected(Event event) => false;
  @override
  Key? get readMarkerKey => null;
  @override
  bool get selecting => false;
  @override
  bool get hideReactionPicker => true;
  @override
  String? get editHistoryEventId => null;
  @override
  void onEditHistory(Event? event) {}
  @override
  void onSelect(Event event) {}
  @override
  void onFailedOptions(Event event) {}
  @override
  String? failedNetworkName(Event event) => null;
  @override
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  }) {}
  @override
  void onInfo(Event event) {}
  @override
  void onSwipe(Event event) {}
  @override
  void onMention(Event event) {}
  @override
  void onEdit() {}
  @override
  void scrollToEventId(String eventId) {}
  @override
  void Function(String eventId)? get enterThread => null;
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
    await room.requestUser('@alice:example.org', ignoreErrors: true);
  });

  final at = DateTime(2026, 11, 20, 20, 16);
  const alice = '@alice:example.org';

  Event text(String id, String body, {String? sender, int minute = 0}) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: sender ?? alice,
    originServerTs: at.add(Duration(minutes: minute)),
    room: room,
  );

  /// Lists [events] (oldest first, so top to bottom) in a list as wide as
  /// the screen, as the chat does.
  Future<void> pump(
    WidgetTester tester,
    List<Event> events, {
    TextDirection direction = TextDirection.ltr,
    String? readMarker,
  }) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events.reversed.toList()),
    );
    final entries = TimelineEntries.of(timeline);
    final interaction = _Interaction(readMarker: readMarker);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) =>
              Directionality(textDirection: direction, child: child!),
          home: Scaffold(
            body: ListView(
              children: [
                for (var i = events.length - 1; i >= 0; i--)
                  TimelineEntry(
                    entries: entries,
                    index: i,
                    interaction: interaction,
                    expandedStateGroups: <String>{},
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder body(String text) => find.text(text, findRichText: true);

  /// The time rows the list shows, oldest first.
  List<Finder> timeRows() => [
    for (final e in find.byType(TimelineDateSeparator).evaluate())
      find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)),
  ];

  /// Holds a reply swipe on [message] partway, runs [check], and lets go.
  Future<void> midSwipe(
    WidgetTester tester,
    String message,
    double dx,
    Future<void> Function() check,
  ) async {
    final gesture = await tester.startGesture(tester.getCenter(body(message)));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(Offset(dx / 6, 0));
      await tester.pump();
    }
    await check();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  for (final direction in TextDirection.values) {
    final dx = direction == TextDirection.ltr ? 48.0 : -48.0;
    group('${direction.name}: a reply swipe moves the bubble, not the lines '
        'around it', () {
      testWidgets('the first message of the conversation', (tester) async {
        await pump(tester, [
          text(r'$1', 'first'),
          text(r'$2', 'second', minute: 1),
        ], direction: direction);
        final row = timeRows().single;
        final rowBefore = tester.getRect(row);
        final bubbleBefore = tester.getRect(body('first'));
        await midSwipe(tester, 'first', dx, () async {
          expect(
            tester.getRect(body('first')).left,
            isNot(bubbleBefore.left),
            reason: 'the bubble follows the finger',
          );
          expect(tester.getRect(row), rowBefore);
        });
      });

      testWidgets('the first message after a pause', (tester) async {
        await pump(tester, [
          text(r'$1', 'one'),
          text(r'$2', 'after a pause', minute: 8),
        ], direction: direction);
        final row = timeRows().last;
        final rowBefore = tester.getRect(row);
        final bubbleBefore = tester.getRect(body('after a pause'));
        await midSwipe(tester, 'after a pause', dx, () async {
          expect(
            tester.getRect(body('after a pause')).left,
            isNot(bubbleBefore.left),
            reason: 'the bubble follows the finger',
          );
          expect(tester.getRect(row), rowBefore);
        });
      });

      testWidgets('the last read message, with "New messages" under it', (
        tester,
      ) async {
        await pump(
          tester,
          [text(r'$1', 'read'), text(r'$2', 'unread', minute: 1)],
          direction: direction,
          readMarker: r'$1',
        );
        final line = find.text('New messages');
        final lineBefore = tester.getRect(line);
        final bubbleBefore = tester.getRect(body('read'));
        await midSwipe(tester, 'read', dx, () async {
          expect(
            tester.getRect(body('read')).left,
            isNot(bubbleBefore.left),
            reason: 'the bubble follows the finger',
          );
          expect(tester.getRect(line), lineBefore);
        });
      });
    });
  }
}
