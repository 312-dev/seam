// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/utils/edited_mark.dart';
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

/// A timeline interaction that only knows which message shows its time.
class _Interaction implements TimelineInteraction {
  final String? Function() revealed;
  final void Function(String? id) reveal;
  _Interaction(this.revealed, this.reveal);

  @override
  bool timeRevealed(Event event) => revealed() == event.eventId;
  @override
  void onToggleTime(Event event) =>
      reveal(revealed() == event.eventId ? null : event.eventId);

  @override
  Set<String> get bigEmojis => const {};
  @override
  bool animatesIn(Event event) => false;
  @override
  bool highlights(Event event) => false;
  @override
  bool showsReadMarker(Event event) => false;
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

  Event text(
    String id,
    String body, {
    String? sender,
    EventStatus status = EventStatus.synced,
    Map<String, Object?> extra = const {},
    int minute = 0,
  }) => Event(
    content: {'msgtype': 'm.text', 'body': body, ...extra},
    type: EventTypes.Message,
    eventId: id,
    senderId: sender ?? alice,
    originServerTs: at.add(Duration(minutes: minute)),
    room: room,
    status: status,
  );

  const hard = Radius.circular(4);
  const round = Radius.circular(20);

  late String? revealed;
  late void Function() rebuild;

  /// Lists [events] (oldest first, so top to bottom) as the chat does.
  Future<void> pump(
    WidgetTester tester,
    List<Event> events, {
    TextDirection direction = TextDirection.ltr,
    Widget? Function(Event event, Event? older)? networkBadge,
    bool disableAnimations = false,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    revealed = null;
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events.reversed.toList()),
    );
    final entries = TimelineEntries.of(timeline);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: disableAnimations),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = () => setState(() {});
                final interaction = _Interaction(() => revealed, (id) {
                  revealed = id;
                  setState(() {});
                });
                return Align(
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (var i = events.length - 1; i >= 0; i--)
                          TimelineEntry(
                            entries: entries,
                            index: i,
                            interaction: interaction,
                            expandedStateGroups: <String>{},
                            networkBadge: networkBadge,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder body(String text) => find.text(text, findRichText: true);

  /// The bubble holding [text].
  Finder bubble(String text) => find
      .ancestor(
        of: body(text),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.clipBehavior == Clip.antiAlias &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).borderRadius != null,
        ),
      )
      .first;

  BorderRadius radius(WidgetTester tester, String text) =>
      (tester.widget<Container>(bubble(text)).decoration! as BoxDecoration)
              .borderRadius!
          as BorderRadius;

  Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

  /// The time under a message, which reads like "8:16 PM".
  final timeText = find.textContaining(RegExp(r'^\d{1,2}:\d\d [AP]M$'));

  Future<void> reveal(WidgetTester tester, String id) async {
    revealed = id;
    rebuild();
    await tester.pumpAndSettle();
  }

  group('a run of three with the time shown on the middle one', () {
    late List<Event> run;
    setUp(() {
      run = [text(r'$1', 'one'), text(r'$2', 'two'), text(r'$3', 'three')];
    });

    testWidgets('the line sits 4dp under its bubble and 16dp over the next', (
      tester,
    ) async {
      await pump(tester, run);
      final before =
          rectOf(tester, bubble('three')).top -
          rectOf(tester, bubble('two')).bottom;
      expect(before, 2, reason: 'joined bubbles sit 2dp apart');

      await reveal(tester, r'$2');

      final two = rectOf(tester, bubble('two'));
      final line = rectOf(tester, timeText);
      final three = rectOf(tester, bubble('three'));
      expect(line.top - two.bottom, 4);
      expect(three.top - line.bottom, 16);
    });

    testWidgets("the line starts 8dp in from the bubble's edge", (
      tester,
    ) async {
      await pump(tester, run);
      await reveal(tester, r'$2');

      final two = rectOf(tester, bubble('two'));
      expect(rectOf(tester, timeText).left - two.left, Message.statusLineInset);
      expect(rectOf(tester, body('two')).left - two.left, 16);
    });

    testWidgets('the corners across the line round, the others stay joined', (
      tester,
    ) async {
      await pump(tester, run);
      expect(radius(tester, 'two').bottomLeft, hard);
      expect(radius(tester, 'three').topLeft, hard);

      await reveal(tester, r'$2');

      expect(radius(tester, 'two').bottomLeft, round);
      expect(radius(tester, 'three').topLeft, round);
      expect(radius(tester, 'two').topLeft, hard);
      expect(radius(tester, 'one').bottomLeft, hard);
      expect(radius(tester, 'three').bottomLeft, round);
    });

    testWidgets('hiding the time closes the gap and the corners again', (
      tester,
    ) async {
      await pump(tester, run);
      await reveal(tester, r'$2');
      revealed = null;
      rebuild();
      await tester.pumpAndSettle();

      expect(
        rectOf(tester, bubble('three')).top -
            rectOf(tester, bubble('two')).bottom,
        2,
      );
      expect(radius(tester, 'two').bottomLeft, hard);
      expect(radius(tester, 'three').topLeft, hard);
    });

    testWidgets('gap, corners and line move together', (tester) async {
      await pump(tester, run);
      revealed = r'$2';
      rebuild();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final gap =
          rectOf(tester, bubble('three')).top -
          rectOf(tester, bubble('two')).bottom;
      expect(gap, greaterThan(2));
      expect(gap, lessThan(20));
      expect(radius(tester, 'two').bottomLeft.x, greaterThan(4));
      expect(radius(tester, 'two').bottomLeft.x, lessThan(20));
      expect(
        radius(tester, 'three').topLeft.x,
        radius(tester, 'two').bottomLeft.x,
      );
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion opens it all at once', (tester) async {
      await pump(tester, run, disableAnimations: true);
      revealed = r'$2';
      rebuild();
      await tester.pump();

      expect(radius(tester, 'three').topLeft, round);
      expect(
        rectOf(tester, bubble('three')).top - rectOf(tester, timeText).bottom,
        16,
      );
    });
  });

  testWidgets(
    "the user's own messages mirror it: the line ends 8dp in from the "
    'bubble\'s edge',
    (tester) async {
      final me = client.userID!;
      await pump(tester, [
        text(r'$1', 'one', sender: me),
        text(r'$2', 'two', sender: me),
        text(r'$3', 'three', sender: me),
      ]);
      await reveal(tester, r'$2');

      final two = rectOf(tester, bubble('two'));
      final line = rectOf(tester, timeText);
      expect(two.right - line.right, Message.statusLineInset);
      expect(line.top - two.bottom, 4);
      expect(radius(tester, 'two').bottomRight, round);
      expect(radius(tester, 'three').topRight, round);
      expect(radius(tester, 'two').topRight, hard);
    },
  );

  testWidgets('a failed message keeps the next apart too', (tester) async {
    final me = client.userID!;
    await pump(tester, [
      text(r'$1', 'one', sender: me),
      text(r'$2', 'two', sender: me, status: EventStatus.error),
      text(r'$3', 'three', sender: me),
    ]);

    final failed = find.textContaining('Not sent');
    expect(failed, findsOneWidget);
    expect(
      rectOf(tester, bubble('three')).top - rectOf(tester, failed).bottom,
      16,
    );
    expect(radius(tester, 'two').bottomRight, round);
    expect(radius(tester, 'three').topRight, round);
  });

  testWidgets('a message that says it is sending keeps the next apart', (
    tester,
  ) async {
    final me = client.userID!;
    await pump(tester, [
      text(r'$1', 'one', sender: me, status: EventStatus.sending),
      text(r'$2', 'two', sender: me),
    ], settle: false);
    await tester.pump(const Duration(seconds: 1));

    final sending = find.text('Sending');
    expect(sending, findsOneWidget);
    expect(
      rectOf(tester, bubble('two')).top - rectOf(tester, sending).bottom,
      16,
    );
    expect(radius(tester, 'two').topRight, round);
  });

  testWidgets('an edited message keeps the next apart and its mark in line', (
    tester,
  ) async {
    final me = client.userID!;
    final first = text(r'$1', 'one', sender: me);
    final second = text(r'$2', 'two', sender: me);
    final edit = Event(
      content: {
        'msgtype': 'm.text',
        'body': '* uno',
        'm.new_content': {'msgtype': 'm.text', 'body': 'uno'},
        'm.relates_to': {'rel_type': RelationshipTypes.edit, 'event_id': r'$1'},
      },
      type: EventTypes.Message,
      eventId: r'$e1',
      senderId: me,
      originServerTs: at.add(const Duration(minutes: 1)),
      room: room,
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [second, first]),
    )..addAggregatedEvent(edit);
    expect(first.showsEditedMarkIn(timeline), isTrue);
    final entries = TimelineEntries.of(timeline);
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: Column(
                children: [
                  for (var i = 1; i >= 0; i--)
                    TimelineEntry(
                      entries: entries,
                      index: i,
                      interaction: _Interaction(() => null, (_) {}),
                      expandedStateGroups: <String>{},
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final mark = find.text('(edited)');
    final upper = rectOf(tester, bubble('uno'));
    expect(rectOf(tester, mark).top - upper.bottom, 4);
    // Alone on its line, the mark ends the status line inset in from the
    // bubble's edge, with no space before it.
    expect(upper.right - rectOf(tester, mark).right, Message.statusLineInset);
    expect(rectOf(tester, bubble('two')).top - rectOf(tester, mark).bottom, 16);
  });

  testWidgets('a merged contact\'s network badge opens the line too', (
    tester,
  ) async {
    await pump(
      tester,
      [text(r'$1', 'one'), text(r'$2', 'two')],
      networkBadge: (event, older) =>
          event.eventId == r'$1' ? const Text('Badge') : null,
    );

    final badge = find.text('Badge');
    expect(badge, findsOneWidget);
    expect(
      rectOf(tester, bubble('two')).top - rectOf(tester, badge).bottom,
      16,
    );
    expect(
      rectOf(tester, badge).left - rectOf(tester, bubble('one')).left,
      Message.statusLineInset,
    );
    expect(radius(tester, 'two').topLeft, round);
  });

  testWidgets('the newest message keeps its distance to the composer', (
    tester,
  ) async {
    await pump(tester, [text(r'$1', 'one'), text(r'$2', 'two')]);
    final bare =
        rectOf(tester, find.byType(TimelineEntry).last).bottom -
        rectOf(tester, bubble('two')).bottom;
    await reveal(tester, r'$2');

    final line = rectOf(tester, timeText);
    expect(
      rectOf(tester, find.byType(TimelineEntry).last).bottom - line.bottom,
      bare,
    );
    expect(bare, 1);
  });

  testWidgets(
    'right to left: the bubbles keep their sides, and so does the line',
    (tester) async {
      final me = client.userID!;
      await pump(tester, [
        text(r'$1', 'one'),
        text(r'$2', 'two'),
        text(r'$3', 'mine', sender: me),
        text(r'$4', 'mine too', sender: me),
      ], direction: TextDirection.rtl);
      await reveal(tester, r'$1');
      final one = rectOf(tester, bubble('one'));
      var line = rectOf(tester, timeText);
      expect(line.left - one.left, Message.statusLineInset);
      expect(rectOf(tester, bubble('two')).top - line.bottom, 16);
      expect(radius(tester, 'two').topLeft, round);

      await reveal(tester, r'$3');
      final mine = rectOf(tester, bubble('mine'));
      line = rectOf(tester, timeText);
      expect(mine.right - line.right, Message.statusLineInset);
      expect(radius(tester, 'mine too').topRight, round);
    },
  );

  testWidgets("a photo's line starts 8dp in from the media's edge", (
    tester,
  ) async {
    final photo = Event(
      content: {
        'msgtype': 'm.image',
        'body': 'a.jpg',
        'info': {'mimetype': 'image/jpeg', 'w': 400, 'h': 300},
        'url': 'mxc://example.org/a',
      },
      type: EventTypes.Message,
      eventId: r'$p',
      senderId: alice,
      originServerTs: at,
      room: room,
    );
    await pump(tester, [photo, text(r'$2', 'two')]);
    await reveal(tester, r'$p');

    final line = rectOf(tester, timeText);
    final media = rectOf(tester, find.byType(ImageBubble).first);
    expect(line.left - media.left, Message.statusLineInset);
    expect(rectOf(tester, bubble('two')).top - line.bottom, 16);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(seconds: 11));
  });
}
