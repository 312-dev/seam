// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/failed_send_sheet.dart';
import 'package:fluffychat/utils/failed_send.dart';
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

  Event failedEvent(String body, {EventStatus status = EventStatus.error}) =>
      Event(
        content: {'msgtype': 'm.text', 'body': body},
        type: EventTypes.Message,
        eventId: '\$failed',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 11, 20, 10, 58),
        status: status,
        room: room,
      );

  const networkBlue = Color(0xFF1E88E5);

  Future<List<Event>> pumpMessage(
    WidgetTester tester,
    Event event, {
    String? network,
    Color? networkColor,
  }) async {
    final opened = <Event>[];
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [event]),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Message(
              event,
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
              networkColor: networkColor,
              failedNetworkName: network,
              onToggleTime: (_) {},
              onFailedOptions: opened.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  /// The decoration of the container that paints the bubble holding [text].
  BoxDecoration bubbleDecoration(WidgetTester tester, String text) {
    final container = tester.widget<Container>(
      find
          .ancestor(
            of: find.text(text, findRichText: true),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).borderRadius
                      is BorderRadius &&
                  w.clipBehavior == Clip.antiAlias,
            ),
          )
          .first,
    );
    return container.decoration! as BoxDecoration;
  }

  group('a failed message', () {
    testWidgets('keeps the bubble colour it has when sent', (tester) async {
      await pumpMessage(
        tester,
        failedEvent('Failed one'),
        networkColor: networkBlue,
      );
      final failedColor = bubbleDecoration(tester, 'Failed one').color;
      final theme = Theme.of(tester.element(find.byType(Message)));
      expect(failedColor, theme.ownBubbleColors(networkBlue).$1);
      expect(failedColor, isNot(Colors.redAccent));

      await pumpMessage(
        tester,
        failedEvent('Sent one', status: EventStatus.synced),
        networkColor: networkBlue,
      );
      expect(bubbleDecoration(tester, 'Sent one').color, failedColor);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('shows an outlined error circle left of the bubble', (
      tester,
    ) async {
      await pumpMessage(tester, failedEvent('Failed one'));
      final error = Theme.of(
        tester.element(find.byType(Message)),
      ).colorScheme.error;
      final marker = find.byKey(const ValueKey('failed-send-marker'));
      expect(marker, findsOneWidget);
      final circle = tester.widget<Container>(
        find.descendant(of: marker, matching: find.byType(Container)),
      );
      final decoration = circle.decoration! as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(decoration.color, isNull);
      expect(decoration.border!.top.color, error);
      expect(
        tester
            .getSize(
              find.descendant(of: marker, matching: find.byType(Container)),
            )
            .width,
        20,
      );
      final bang = tester.widget<Text>(
        find.descendant(of: marker, matching: find.text('!')),
      );
      expect(bang.style!.color, error);

      final bubble = tester.getRect(find.text('Failed one'));
      final circleRect = tester.getRect(
        find.descendant(of: marker, matching: find.byType(Container)),
      );
      expect(circleRect.right, lessThan(bubble.left));
      expect(circleRect.center.dy, closeTo(bubble.center.dy, 1.0));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('says which network in a linked chat', (tester) async {
      await pumpMessage(tester, failedEvent('Failed one'), network: 'iMessage');
      expect(
        find.text('Not sent via iMessage. Tap for options'),
        findsOneWidget,
      );
      expect(find.text('Could not be sent'), findsNothing);
      final error = Theme.of(
        tester.element(find.byType(Message)),
      ).colorScheme.error;
      expect(
        tester
            .widget<Text>(find.text('Not sent via iMessage. Tap for options'))
            .style!
            .color,
        error,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    testWidgets('says only "Not sent" in a chat with one network', (
      tester,
    ) async {
      await pumpMessage(tester, failedEvent('Failed one'));
      expect(find.text('Not sent. Tap for options'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });

    for (final (name, finder) in [
      ('the circle', find.byKey(const ValueKey('failed-send-marker'))),
      ('the status line', find.byKey(const ValueKey('failed-send-status'))),
      ('the bubble', find.text('Failed one', findRichText: true)),
    ]) {
      testWidgets('opens its options on a tap on $name', (tester) async {
        final event = failedEvent('Failed one');
        final opened = await pumpMessage(tester, event);
        await tester.tap(finder);
        await tester.pump();
        expect(opened, [event]);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });
    }

    testWidgets('a sent message shows no circle and opens no options', (
      tester,
    ) async {
      final event = failedEvent('Sent one', status: EventStatus.synced);
      final opened = await pumpMessage(tester, event);
      expect(find.byKey(const ValueKey('failed-send-marker')), findsNothing);
      expect(find.byKey(const ValueKey('failed-send-status')), findsNothing);
      await tester.tap(find.text('Sent one', findRichText: true));
      await tester.pump();
      expect(opened, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  });

  group('the options sheet', () {
    Room other(String id) => Room(id: id, client: client);

    Future<FailedSendChoice?> pumpSheet(
      WidgetTester tester, {
      String? network,
      List<FailedSendTarget> others = const [],
    }) async {
      FailedSendChoice? choice;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  choice = await showModalBottomSheet<FailedSendChoice>(
                    context: context,
                    builder: (_) => FailedSendSheet(
                      preview: 'Incredible. Did you see that??',
                      network: network,
                      networkColor: networkBlue,
                      others: others,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return choice;
    }

    testWidgets('lists the same network first, then each other network, '
        'then Cancel message', (tester) async {
      await pumpSheet(
        tester,
        network: 'iMessage',
        others: [
          FailedSendTarget(
            room: other('!gm:x'),
            name: 'Google Messages',
            color: Colors.green,
          ),
          FailedSendTarget(
            room: other('!wa:x'),
            name: 'WhatsApp',
            color: Colors.teal,
          ),
        ],
      );
      expect(find.text('Message not sent'), findsOneWidget);
      expect(find.text('Incredible. Did you see that??'), findsOneWidget);
      final titles = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.byType(Text),
          ),
        ))
          text.data,
      ];
      expect(titles, [
        'Try again via iMessage',
        'Same network as before',
        'Send via Google Messages',
        'The failed copy is removed',
        'Send via WhatsApp',
        'The failed copy is removed',
        'Cancel message',
      ]);
      final cancel = tester.widget<Text>(find.text('Cancel message'));
      expect(
        cancel.style!.color,
        Theme.of(tester.element(find.text('Cancel message'))).colorScheme.error,
      );
    });

    testWidgets('a chat with one network offers Try again and Cancel only', (
      tester,
    ) async {
      await pumpSheet(tester);
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Same network as before'), findsNothing);
      expect(find.text('Cancel message'), findsOneWidget);
    });

    testWidgets('a row closes the sheet with its choice', (tester) async {
      final target = other('!gm:x');
      final results = <FailedSendChoice?>[];
      for (final (key, check) in [
        (
          const ValueKey('failed-send-retry'),
          (FailedSendChoice? c) => c is RetryFailedSend,
        ),
        (
          const ValueKey('failed-send-via-!gm:x'),
          (FailedSendChoice? c) => c is ResendFailedVia && c.room == target,
        ),
        (
          const ValueKey('failed-send-cancel'),
          (FailedSendChoice? c) => c is CancelFailedSend,
        ),
      ]) {
        FailedSendChoice? choice;
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    choice = await showModalBottomSheet<FailedSendChoice>(
                      context: context,
                      builder: (_) => FailedSendSheet(
                        preview: 'x',
                        network: 'iMessage',
                        networkColor: networkBlue,
                        others: [
                          FailedSendTarget(
                            room: target,
                            name: 'Google Messages',
                            color: null,
                          ),
                        ],
                      ),
                    ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        results.add(choice);
        expect(check(choice), isTrue, reason: '$key gave $choice');
      }
      expect(results, hasLength(3));
    });
  });

  group('FailedSend', () {
    Future<Timeline> timelineOf(Room r, Event event) async => Timeline(
      room: r,
      chunk: TimelineChunk(events: [event]),
    );

    testWidgets('cancel removes the failed message from the database', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final event = failedEvent('To cancel');
        await client.database.storeEventUpdate(
          room.id,
          event,
          EventUpdateType.timeline,
          client,
        );
        expect(
          await client.database.getEventById(event.eventId, room),
          isNotNull,
        );
        await FailedSend.cancel(event, await timelineOf(room, event));
        expect(await client.database.getEventById(event.eventId, room), isNull);
      });
    });

    testWidgets('resendVia sends the content to the chosen room and cancels '
        'the failed copy', (tester) async {
      await tester.runAsync(() async {
        final event = failedEvent('Move me');
        await client.database.storeEventUpdate(
          room.id,
          event,
          EventUpdateType.timeline,
          client,
        );
        final sent = <Map<String, dynamic>>[];
        final target = _RecordingRoom(room.id, client, sent);
        await FailedSend.resendVia(
          event,
          target,
          await timelineOf(room, event),
        );
        expect(sent, hasLength(1));
        expect(sent.single['body'], 'Move me');
        expect(await client.database.getEventById(event.eventId, room), isNull);
      });
    });
  });
}

/// A room that records what is sent through it instead of sending.
class _RecordingRoom extends Room {
  final List<Map<String, dynamic>> sent;

  _RecordingRoom(String id, Client client, this.sent)
    : super(id: id, client: client);

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    sent.add(content);
    return '\$sent';
  }
}
