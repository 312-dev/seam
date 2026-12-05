// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/reactors_sheet.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

/// The fake homeserver, recording the requests that change something,
/// failing the redactions while [failRedactions] is set and holding them
/// until [holdRedactions] completes.
class _Server extends http.BaseClient {
  final _api = FakeMatrixApi();
  final writes = <String>[];
  bool failRedactions = false;
  Completer<void>? holdRedactions;

  Iterable<String> get redactions =>
      writes.where((w) => w.contains('/redact/'));
  Iterable<String> get reactionsSent =>
      writes.where((w) => w.contains('/send/m.reaction/'));

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'PUT') {
      writes.add('${request.method} ${Uri.decodeFull(request.url.path)}');
      if (request.url.path.contains('/redact/')) {
        await holdRedactions?.future;
      }
      if (failRedactions && request.url.path.contains('/redact/')) {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({'errcode': 'M_UNKNOWN', 'error': 'no'})),
          ),
          500,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    return _api.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = _Server();
  late Client client;
  late Room room;
  late Room otherRoom;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    // A room the user can write in shows the reaction picker; any other
    // room stands for the second network of a merged contact.
    final rooms = client.rooms.where((room) => !room.isSpace).toList();
    room = rooms.firstWhere((room) => room.canSendDefaultMessages);
    otherRoom = rooms.firstWhere((other) => other != room);
    for (final id in [
      '@alice:example.org',
      '@bob:example.org',
      '@carol:example.org',
    ]) {
      await room.requestUser(id, ignoreErrors: true);
    }
  });

  setUp(() {
    server.writes.clear();
    server.failRedactions = false;
    server.holdRedactions = null;
  });

  final sentAt = DateTime(2026, 11, 20, 10, 58);
  const me = '@test:fakeServer.notExisting';

  Event reaction(
    String eventId,
    String key,
    String sender, {
    Room? inRoom,
    EventStatus status = EventStatus.synced,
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
    room: inRoom ?? room,
    status: status,
  );

  const alice = '@alice:example.org';
  const bob = '@bob:example.org';
  const carol = '@carol:example.org';

  /// Shows the message `$msg` by alice, the way the chat does, and returns
  /// its timeline and a function that rebuilds the chat after the timeline
  /// changed (the chat's update callback).
  Future<({Timeline timeline, void Function() changed})> pumpMessage(
    WidgetTester tester, {
    required List<Event> reactions,
    bool selected = false,
    bool settle = true,
  }) async {
    final message = Event(
      content: {'msgtype': 'm.text', 'body': 'Hello there'},
      type: EventTypes.Message,
      eventId: '\$msg',
      senderId: alice,
      originServerTs: sentAt,
      room: room,
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [message, ...reactions]),
    );
    final changes = ValueNotifier(0);
    final scrollController = ScrollController();
    addTearDown(changes.dispose);
    addTearDown(scrollController.dispose);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: ThemeData(brightness: Brightness.dark),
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
                    singleSelected: selected,
                    hideReactionPicker: !selected,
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
      await tester.pump(const Duration(milliseconds: 100));
    }
    return (
      timeline: timeline,
      // What ChatController.updateView does on a timeline update.
      changed: () {
        ReactionChanges.notify(timeline);
        changes.value++;
      },
    );
  }

  /// Lets a request through the SDK's database, which runs outside the
  /// test's fake clock, and shows what it caused.
  Future<void> settleRequest(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.pumpAndSettle();
  }

  Finder chip(String key) =>
      find.ancestor(of: find.text(key), matching: find.byType(InkWell));

  Finder rowOf(Event reaction) =>
      find.byKey(ValueKey('reactor-${reaction.eventId}'));

  Finder tab(String key) => find.byKey(ValueKey('reactors-tab-$key'));

  /// The names on the rows of the sheet, top to bottom.
  List<String> names(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      (tile.title! as Text).data!,
  ];

  bool tabSelected(WidgetTester tester, String key) =>
      tester.widget<ChoiceChip>(tab(key)).selected;

  group('tapping a reaction chip', () {
    testWidgets("another's chip sends nothing and opens on its emoji", (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [
          reaction('\$a', '👍', alice),
          reaction('\$b', '👍', bob),
          reaction('\$c', '😂', carol),
        ],
      );

      await tester.tap(chip('😂'));
      await tester.pumpAndSettle();

      expect(server.writes, isEmpty);
      expect(find.byKey(const ValueKey('reactors-handle')), findsOneWidget);
      expect(tabSelected(tester, '😂'), isTrue);
      expect(tabSelected(tester, 'all'), isFalse);
      expect(names(tester), hasLength(1));
      // The tab row shows All with the total, then a tab per reaction.
      expect(find.text('All 3'), findsOneWidget);
    });

    testWidgets("the user's own chip opens the sheet and removes nothing", (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', me), reaction('\$b', '👍', bob)],
      );

      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      expect(server.writes, isEmpty);
      expect(tab('👍'), findsOneWidget);
      expect(tabSelected(tester, '👍'), isTrue);
    });

    testWidgets('a long press opens the same sheet', (tester) async {
      await pumpMessage(tester, reactions: [reaction('\$a', '👍', bob)]);

      await tester.longPress(chip('👍'));
      await tester.pumpAndSettle();

      expect(server.writes, isEmpty);
      expect(tab('👍'), findsOneWidget);
    });

    testWidgets('a chip says its emoji, count and what a tap does', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', alice), reaction('\$b', '👍', bob)],
      );

      final node = tester.getSemantics(chip('👍'));
      expect(node.label, '👍, 2 reactions. Tap to show who reacted');
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
    });
  });

  group('the rows', () {
    testWidgets('the user is first, named You, and the only tappable row', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [
          reaction('\$a', '👍', bob),
          reaction('\$b', '👍', me),
          reaction('\$c', '😂', carol),
        ],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();
      await tester.tap(tab('all'));
      await tester.pumpAndSettle();

      final shown = names(tester);
      expect(shown, hasLength(3));
      expect(shown.first, 'You');
      expect(find.text('Tap to remove'), findsOneWidget);
      final tappable = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .where((tile) => tile.onTap != null);
      expect(tappable, hasLength(1));
      expect((tappable.single.title! as Text).data, 'You');
    });

    testWidgets('a reactor without a display name does not crash', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', '@ghost:example.org')],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(names(tester), ['Ghost']);
    });

    testWidgets('a custom emoji draws as an image on its tab and row', (
      tester,
    ) async {
      const mxc = 'mxc://example.org/party';
      await pumpMessage(
        tester,
        reactions: [reaction('\$a', mxc, bob)],
        settle: false,
      );
      await tester.tap(find.byType(ReactionGlyph).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // The chip, the tab and the row.
      expect(find.byType(ReactionGlyph), findsNWidgets(3));
      expect(find.text(mxc), findsNothing);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a person who reacted twice has a row for each', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', bob), reaction('\$b', '😂', bob)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();
      await tester.tap(tab('all'));
      await tester.pumpAndSettle();

      expect(names(tester), hasLength(2));
      expect(find.text('All 2'), findsOneWidget);
    });
  });

  group('removing', () {
    testWidgets('the own row redacts that reaction once and nothing else', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$mine', '👍', me), reaction('\$b', '👍', bob)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(reaction('\$mine', '', me)));
      await settleRequest(tester);

      expect(server.redactions, hasLength(1));
      expect(server.redactions.single, contains('/redact/\$mine/'));
      expect(server.writes, hasLength(1));
    });

    testWidgets('another reactor\'s row does nothing', (tester) async {
      await pumpMessage(
        tester,
        reactions: [reaction('\$mine', '👍', me), reaction('\$b', '👍', bob)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(reaction('\$b', '', bob)));
      await settleRequest(tester);

      expect(server.writes, isEmpty);
      expect(find.byType(ReactorsSheet), findsOneWidget);
    });

    testWidgets('in a merged chat the reaction goes to the room it is in', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [
          reaction('\$mine', '👍', me, inRoom: otherRoom),
          reaction('\$b', '👍', bob),
        ],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(reaction('\$mine', '', me)));
      await settleRequest(tester);

      expect(server.redactions, hasLength(1));
      expect(server.redactions.single, contains(Uri.decodeFull(otherRoom.id)));
      expect(server.redactions.single, isNot(contains(room.id)));
    });

    testWidgets('the own row goes at once, without a loading dialog', (
      tester,
    ) async {
      server.holdRedactions = Completer();
      await pumpMessage(
        tester,
        reactions: [reaction('\$mine', '👍', me), reaction('\$b', '👍', bob)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(reaction('\$mine', '', me)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byWidgetPredicate((w) => w is LoadingDialog), findsNothing);
      expect(rowOf(reaction('\$mine', '', me)), findsNothing);
      expect(rowOf(reaction('\$b', '', bob)), findsOneWidget);

      server.holdRedactions!.complete();
      await settleRequest(tester);
      expect(server.redactions, hasLength(1));
      expect(rowOf(reaction('\$mine', '', me)), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a failed removal brings the row back and says so', (
      tester,
    ) async {
      server.failRedactions = true;
      await pumpMessage(
        tester,
        reactions: [reaction('\$mine', '👍', me), reaction('\$b', '👍', bob)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(reaction('\$mine', '', me)));
      await settleRequest(tester);

      expect(find.byWidgetPredicate((w) => w is LoadingDialog), findsNothing);
      expect(find.byType(ReactorsSheet), findsOneWidget);
      expect(rowOf(reaction('\$mine', '', me)), findsOneWidget);
      expect(find.text("Couldn't remove the reaction"), findsOneWidget);
    });

    testWidgets('a reaction still sending is removed without a redaction', (
      tester,
    ) async {
      await pumpMessage(
        tester,
        reactions: [
          reaction('\$mine', '👍', me, status: EventStatus.sending),
          reaction('\$b', '👍', bob),
        ],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      expect(find.text('You'), findsOneWidget);
      await tester.tap(rowOf(reaction('\$mine', '', me)));
      await settleRequest(tester);

      expect(server.redactions, isEmpty);
    });
  });

  group('while open', () {
    testWidgets('a reaction arriving and leaving updates the rows', (
      tester,
    ) async {
      final shown = await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', alice)],
      );
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();
      expect(names(tester), hasLength(1));

      final arriving = reaction('\$b', '👍', bob);
      shown.timeline.addAggregatedEvent(arriving);
      shown.changed();
      await tester.pumpAndSettle();
      expect(names(tester), hasLength(2));

      shown.timeline.removeAggregatedEvent(arriving);
      shown.changed();
      await tester.pumpAndSettle();
      expect(names(tester), hasLength(1));
    });

    testWidgets('the sheet falls back to All when its emoji is gone', (
      tester,
    ) async {
      final laugh = reaction('\$c', '😂', carol);
      final shown = await pumpMessage(
        tester,
        reactions: [reaction('\$a', '👍', alice), laugh],
      );
      await tester.tap(chip('😂'));
      await tester.pumpAndSettle();
      expect(tabSelected(tester, '😂'), isTrue);

      shown.timeline.removeAggregatedEvent(laugh);
      shown.changed();
      await tester.pumpAndSettle();

      expect(tab('😂'), findsNothing);
      expect(tabSelected(tester, 'all'), isTrue);
      expect(names(tester), hasLength(1));
    });

    testWidgets('the sheet closes when no reaction is left', (tester) async {
      final only = reaction('\$a', '👍', alice);
      final shown = await pumpMessage(tester, reactions: [only]);
      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();
      expect(find.byType(ReactorsSheet), findsOneWidget);

      shown.timeline.removeAggregatedEvent(only);
      shown.changed();
      await tester.pumpAndSettle();

      expect(find.byType(ReactorsSheet), findsNothing);
    });
  });

  group('layout', () {
    testWidgets('a wide window shows a dialog without the handle', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpMessage(tester, reactions: [reaction('\$a', '👍', bob)]);

      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      expect(find.byType(ReactorsSheet), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byKey(const ValueKey('reactors-handle')), findsNothing);
    });

    testWidgets('a phone shows a bottom sheet with the handle', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpMessage(tester, reactions: [reaction('\$a', '👍', bob)]);

      await tester.tap(chip('👍'));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byKey(const ValueKey('reactors-handle')), findsOneWidget);
    });
  });

  group('reacting', () {
    testWidgets("the message's own picker still sends a reaction", (
      tester,
    ) async {
      await pumpMessage(tester, reactions: const [], selected: true);

      final emoji = find.descendant(
        of: find.byType(IconButton),
        matching: find.byType(Text),
      );
      expect(emoji, findsWidgets);
      await tester.tap(emoji.first);
      await settleRequest(tester);

      expect(server.reactionsSent, hasLength(1));
    });
  });
}
