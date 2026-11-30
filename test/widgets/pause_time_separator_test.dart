// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/events/timeline_slot.dart';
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
  void onContextMenu(Event event, Offset position) {}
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

  Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

  /// The texts of the time rows the list shows, oldest first.
  List<String> timeRows(WidgetTester tester) => [
    for (final e in find.byType(TimelineDateSeparator).evaluate())
      tester
          .widget<Text>(
            find.descendant(
              of: find.byWidget(e.widget),
              matching: find.byType(Text),
            ),
          )
          .data!,
  ];

  /// Whether the two bubbles are joined as one sender's run.
  bool joined(WidgetTester tester, String older, String newer) =>
      rectOf(tester, bubble(newer)).top - rectOf(tester, bubble(older)).bottom <
      4;

  group('a pause between messages names its time', () {
    testWidgets('3 minutes apart: joined, no time between them', (
      tester,
    ) async {
      await pump(tester, [text(r'$1', 'one'), text(r'$2', 'two', minute: 3)]);
      expect(timeRows(tester), hasLength(1), reason: 'only the first');
      expect(joined(tester, 'one', 'two'), isTrue);
    });

    testWidgets('8 minutes apart: the newer message\'s time, once', (
      tester,
    ) async {
      await pump(tester, [text(r'$1', 'one'), text(r'$2', 'two', minute: 8)]);
      final rows = timeRows(tester);
      expect(rows, hasLength(2));
      expect(rows.last, endsWith('8:24 PM'));
      expect(rows.first, endsWith('8:16 PM'));
      expect(joined(tester, 'one', 'two'), isFalse);
    });

    testWidgets('70 minutes apart: only the existing separator', (
      tester,
    ) async {
      await pump(tester, [text(r'$1', 'one'), text(r'$2', 'two', minute: 70)]);
      final rows = timeRows(tester);
      expect(rows, hasLength(2), reason: 'the first and the hour break');
      expect(rows.last, endsWith('9:26 PM'));
    });

    testWidgets('across senders: a reply 20 minutes later shows its time', (
      tester,
    ) async {
      await pump(tester, [
        text(r'$1', 'one'),
        text(r'$2', 'reply', sender: client.userID!, minute: 20),
      ]);
      final rows = timeRows(tester);
      expect(rows, hasLength(2));
      expect(rows.last, endsWith('8:36 PM'));
    });

    testWidgets('across a day change: the existing separator only', (
      tester,
    ) async {
      await pump(tester, [
        text(r'$1', 'late', minute: 220),
        text(r'$2', 'next day', minute: 228),
      ]);
      expect(timeRows(tester), hasLength(2));
    });

    testWidgets('a photo with its caption after an 8 minute pause', (
      tester,
    ) async {
      final photo = Event(
        content: {
          'msgtype': 'm.image',
          'body': 'A caption for the photo',
          'filename': 'a.jpg',
          'info': {'mimetype': 'image/jpeg', 'w': 300, 'h': 400},
          'url': 'mxc://example.org/a',
        },
        type: EventTypes.Message,
        eventId: r'$p',
        senderId: client.userID!,
        originServerTs: at.add(const Duration(minutes: 8)),
        room: room,
      );
      await pump(tester, [text(r'$1', 'one', sender: client.userID!), photo]);
      final rows = timeRows(tester);
      expect(rows, hasLength(2));
      expect(rows.last, endsWith('8:24 PM'));
    });

    testWidgets('the message\'s own time shown under it folds the pause '
        'time away, so no time is on screen twice', (tester) async {
      await pump(tester, [text(r'$1', 'one'), text(r'$2', 'two', minute: 8)]);
      expect(timeRows(tester), hasLength(2));
      revealed = r'$2';
      rebuild();
      await tester.pumpAndSettle();
      expect(timeRows(tester), hasLength(1), reason: 'only the first');
      expect(find.byType(TimelineDateSeparator), findsOneWidget);
      revealed = null;
      rebuild();
      await tester.pumpAndSettle();
      expect(timeRows(tester), hasLength(2));
    });
  });
}
