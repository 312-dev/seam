// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:math';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/message_reactions.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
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
    await room.requestUser('@bob:example.org', ignoreErrors: true);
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

  late Timeline shownTimeline;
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
    List<Event> reactions = const [],
  }) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    revealed = null;
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events.reversed.toList()),
    );
    for (final reaction in reactions) {
      timeline.addAggregatedEvent(reaction);
    }
    shownTimeline = timeline;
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

  Rect rectOf(WidgetTester tester, Finder finder) => tester.getRect(finder);

  /// The time under a message, which reads like "8:16 PM".
  final timeText = find.textContaining(RegExp(r'^\d{1,2}:\d\d [AP]M$'));

  Future<void> reveal(WidgetTester tester, String id) async {
    revealed = id;
    rebuild();
    await tester.pumpAndSettle();
  }

  Event heart(String target, String id, {String key = '\u2764\uFE0F'}) => Event(
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': target,
        'key': key,
      },
    },
    type: EventTypes.Reaction,
    eventId: id,
    senderId: '@bob:example.org',
    originServerTs: at,
    room: room,
  );

  /// The chip row, null without any.
  Rect? chips(WidgetTester tester) {
    final found = find.byType(MessageReactions);
    return found.evaluate().isEmpty ? null : tester.getRect(found);
  }

  // Wide enough that the time fits beside a chip under its corner.
  const wide = 'a second message wide enough for the time';

  group('the status line beside reaction chips', () {
    late List<Event> run;
    setUp(() {
      run = [text(r'$1', 'one'), text(r'$2', wide), text(r'$3', 'three')];
    });

    testWidgets('sits 4dp under the bubble, left of the chip', (tester) async {
      await pump(tester, run, reactions: [heart(r'$2', r'$h')]);
      await reveal(tester, r'$2');
      final two = rectOf(tester, bubble(wide));
      final line = rectOf(tester, timeText);
      final chip = chips(tester)!;
      expect(line.top - two.bottom, 4, reason: 'not pushed under the chip');
      expect(chip.bottom, greaterThan(line.top), reason: 'chip overhangs');
      expect(line.right + 8, lessThanOrEqualTo(chip.left));
      expect(line.left - two.left, Message.statusLineInset);
    });

    testWidgets('the next bubble is 16dp under the lower of the two', (
      tester,
    ) async {
      await pump(tester, run, reactions: [heart(r'$2', r'$h')]);
      await reveal(tester, r'$2');
      final line = rectOf(tester, timeText);
      final chip = chips(tester)!;
      final three = rectOf(tester, bubble('three'));
      expect(three.top - max(line.bottom, chip.bottom), 16);
    });

    testWidgets('own messages mirror it', (tester) async {
      final me = client.userID!;
      await pump(
        tester,
        [
          text(r'$1', 'one', sender: me),
          text(r'$2', wide, sender: me),
          text(r'$3', 'three', sender: me),
        ],
        reactions: [heart(r'$2', r'$h')],
      );
      await reveal(tester, r'$2');
      final two = rectOf(tester, bubble(wide));
      final line = rectOf(tester, timeText);
      final chip = chips(tester)!;
      expect(line.top - two.bottom, 4);
      expect(chip.right, lessThan(line.left - 7));
      expect(two.right - line.right, Message.statusLineInset);
      final three = rectOf(tester, bubble('three'));
      expect(three.top - max(line.bottom, chip.bottom), 16);
    });

    testWidgets('right to left keeps the sides', (tester) async {
      await pump(
        tester,
        run,
        reactions: [heart(r'$2', r'$h')],
        direction: TextDirection.rtl,
      );
      await reveal(tester, r'$2');
      final two = rectOf(tester, bubble(wide));
      final line = rectOf(tester, timeText);
      final chip = chips(tester)!;
      expect(line.top - two.bottom, 4);
      expect(line.right + 8, lessThanOrEqualTo(chip.left));
    });

    testWidgets('a line too long for the room drops under the chips', (
      tester,
    ) async {
      // A short bubble leaves little room beside the chip.
      await pump(
        tester,
        [text(r'$1', 'one'), text(r'$2', 'ok'), text(r'$3', 'three')],
        reactions: [
          heart(r'$2', r'$h'),
          heart(r'$2', r'$h2', key: 'x'),
        ],
      );
      await reveal(tester, r'$2');
      final line = rectOf(tester, timeText);
      final chip = chips(tester)!;
      final ok = rectOf(tester, bubble('ok'));
      expect(line.top, greaterThanOrEqualTo(chip.bottom));
      expect(line.top - chip.bottom, 4);
      expect(ok.bottom, lessThan(chip.bottom));
      final three = rectOf(tester, bubble('three'));
      expect(three.top - line.bottom, 16);
    });

    testWidgets(
      'chips coming and going while the time shows never overlap it',
      (tester) async {
        await pump(tester, run);
        await reveal(tester, r'$2');
        final heartEvent = heart(r'$2', r'$h');
        void check(String when) {
          final two = rectOf(tester, bubble(wide));
          final line = rectOf(tester, timeText);
          final chip = chips(tester);
          expect(line.top - two.bottom, 4, reason: when);
          if (chip != null && chip.height > 0 && chip.overlaps(line)) {
            fail('$when: chip $chip overlaps line $line');
          }
        }

        shownTimeline.addAggregatedEvent(heartEvent);
        rebuild();
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          check('opening frame $i');
        }
        await tester.pumpAndSettle();
        check('open');
        shownTimeline.removeAggregatedEvent(heartEvent);
        rebuild();
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          check('closing frame $i');
        }
        await tester.pumpAndSettle();
        check('closed');
      },
    );

    testWidgets('without reactions nothing moves', (tester) async {
      await pump(tester, run);
      await reveal(tester, r'$2');
      final two = rectOf(tester, bubble(wide));
      final line = rectOf(tester, timeText);
      final three = rectOf(tester, bubble('three'));
      expect(line.top - two.bottom, 4);
      expect(three.top - line.bottom, 16);
    });
  });
}
