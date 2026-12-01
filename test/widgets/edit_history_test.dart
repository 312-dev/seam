// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import 'edit_history_harness.dart';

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
  });

  Event message(String id, String body, DateTime at) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: client.userID!,
    originServerTs: at,
    room: room,
  );

  Event edit(String id, String body, DateTime at) => Event(
    content: {
      'msgtype': 'm.text',
      'body': '* $body',
      'm.new_content': {'msgtype': 'm.text', 'body': body},
      'm.relates_to': {
        'rel_type': RelationshipTypes.edit,
        'event_id': r'$orig',
      },
    },
    type: EventTypes.Message,
    eventId: id,
    senderId: client.userID!,
    originServerTs: at,
    room: room,
  );

  final base = DateTime(2026, 11, 20, 18, 2);

  /// An edited message under another message, listed newest first.
  Future<void> pump(WidgetTester tester) async {
    final other = message(r'$other', 'What time tomorrow?', base);
    final orig = message(
      r'$orig',
      'Lets do 7',
      base.add(const Duration(minutes: 1)),
    );
    final timeline =
        Timeline(
            room: room,
            chunk: TimelineChunk(events: [orig, other]),
          )
          ..addAggregatedEvent(
            edit(r'$e1', 'Lets do 7:30', base.add(const Duration(minutes: 2))),
          )
          ..addAggregatedEvent(
            edit(
              r'$e2',
              'Lets do 7:30 on Clark',
              base.add(const Duration(minutes: 3)),
            ),
          );
    final entries = TimelineEntries.of(timeline);
    String? open;
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                final interaction = EditHistoryInteraction(
                  open: () => open,
                  setOpen: (id) => setState(() => open = id),
                );
                return ListView(
                  children: [
                    for (var i = 0; i < entries.events.length; i++)
                      TimelineEntry(
                        entries: entries,
                        index: i,
                        expandedStateGroups: {},
                        interaction: interaction,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder text(String text) => find.text(text, findRichText: true);

  /// The lowest opacity [of] is drawn at, by an Opacity or a fade around it.
  double opacityOf(WidgetTester tester, Finder of) => [
    ...tester
        .widgetList<Opacity>(
          find.ancestor(of: of, matching: find.byType(Opacity)),
        )
        .map((o) => o.opacity),
    ...tester
        .widgetList<FadeTransition>(
          find.ancestor(of: of, matching: find.byType(FadeTransition)),
        )
        .map((f) => f.opacity.value),
    1.0,
  ].reduce((a, b) => a < b ? a : b);

  testWidgets('folded: the current text and a tappable Edited mark', (
    tester,
  ) async {
    await pump(tester);
    expect(text('Lets do 7:30 on Clark'), findsOneWidget);
    expect(text('Lets do 7'), findsNothing);
    expect(find.text('(edited)'), findsOneWidget);
    expect(find.text('Hide edits'), findsNothing);
  });

  testWidgets(
    'tapping Edited unfolds the faded versions, Hide edits folds them',
    (tester) async {
      await pump(tester);
      await tester.tap(find.text('(edited)'));
      await tester.pumpAndSettle();

      // Oldest first, above the current bubble, each under its own label.
      final original = tester.getTopLeft(text('Lets do 7'));
      final intermediate = tester.getTopLeft(text('Lets do 7:30'));
      final current = tester.getTopLeft(text('Lets do 7:30 on Clark'));
      expect(original.dy, lessThan(intermediate.dy));
      expect(intermediate.dy, lessThan(current.dy));
      expect(opacityOf(tester, text('Lets do 7')), 0.4);
      expect(opacityOf(tester, text('Lets do 7:30')), 0.4);
      expect(opacityOf(tester, text('Lets do 7:30 on Clark')), 1);
      expect(find.textContaining('Original · '), findsOneWidget);
      expect(find.textContaining('Edited · '), findsOneWidget);
      expect(find.textContaining('Current · '), findsOneWidget);
      expect(find.text('Hide edits'), findsOneWidget);
      // Each label sits under its own bubble.
      expect(
        tester.getTopLeft(find.textContaining('Original · ')).dy,
        greaterThan(original.dy),
      );
      expect(
        tester.getTopLeft(find.textContaining('Original · ')).dy,
        lessThan(intermediate.dy),
      );
      // The rest of the timeline dims.
      expect(opacityOf(tester, text('What time tomorrow?')), lessThan(0.5));

      await tester.tap(find.text('Hide edits'));
      await tester.pumpAndSettle();
      expect(text('Lets do 7'), findsNothing);
      expect(text('Lets do 7:30'), findsNothing);
      expect(find.textContaining('Original · '), findsNothing);
      expect(find.text('Hide edits'), findsNothing);
      expect(find.text('(edited)'), findsOneWidget);
      expect(opacityOf(tester, text('What time tomorrow?')), 1);
    },
  );

  testWidgets('tapping the dimmed timeline folds the versions', (tester) async {
    await pump(tester);
    await tester.tap(find.text('(edited)'));
    await tester.pumpAndSettle();
    expect(text('Lets do 7'), findsOneWidget);
    await tester.tapAt(tester.getCenter(text('What time tomorrow?')));
    await tester.pumpAndSettle();
    expect(text('Lets do 7'), findsNothing);
    expect(find.text('(edited)'), findsOneWidget);
  });
}
