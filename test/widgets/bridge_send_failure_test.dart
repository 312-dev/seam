// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/failed_send_sheet.dart';
import 'package:fluffychat/utils/bridge_send_status.dart';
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

const _bot = '@imessagebot:example.org';
const _reason = "You're not logged in (receiver login is not logged in)";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = Room(id: '!imessage:example.org', client: client);
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {'bridgebot': _bot},
        senderId: _bot,
        stateKey: 'imessage',
      ),
    );
  });

  Event sent(String body) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: '\$mine',
    senderId: client.userID!,
    originServerTs: DateTime(2026, 12, 5, 11, 50),
    status: EventStatus.synced,
    room: room,
  );

  Event botNotice() => Event(
    content: {
      'msgtype': 'm.notice',
      'body': '⚠️ Your message was not bridged: $_reason',
      'm.relates_to': {
        'm.in_reply_to': {'event_id': '\$mine'},
      },
    },
    type: EventTypes.Message,
    eventId: '\$notice',
    senderId: _bot,
    originServerTs: DateTime(2026, 12, 5, 11, 51),
    status: EventStatus.synced,
    room: room,
  );

  Widget app(Widget child) => Provider<MatrixState>.value(
    value: _FakeMatrix(client),
    child: MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: child),
    ),
  );

  Future<void> tidy(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  testWidgets('a message its bridge did not deliver shows as failed, and a '
      'tap opens its options', (tester) async {
    final event = sent('Hey');
    final opened = <Event>[];
    await tester.pumpWidget(
      app(
        Message(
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
          timeline: Timeline(
            room: room,
            chunk: TimelineChunk(events: [event]),
          ),
          showDeliveryStatus: true,
          bridgeFailure: const BridgeSendFailure(reason: _reason),
          onToggleTime: (_) {},
          onFailedOptions: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('failed-send-marker')), findsOneWidget);
    expect(find.text('Not delivered. Tap for options'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('failed-send-status')));
    await tester.pump();
    expect(opened, [event]);
    await tidy(tester);
  });

  testWidgets("the timeline shows the bridge bot's notice as the failed "
      'message, not as a message of its own', (tester) async {
    final entries = TimelineEntries.of(
      Timeline(
        room: room,
        chunk: TimelineChunk(events: [botNotice(), sent('Hey')]),
      ),
    );
    await tester.pumpWidget(
      app(
        Column(
          children: [
            for (var i = entries.events.length - 1; i >= 0; i--)
              TimelineEntry(
                entries: entries,
                index: i,
                expandedStateGroups: <String>{},
              ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hey', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('failed-send-marker')), findsOneWidget);
    expect(
      find.textContaining('Your message was not bridged', findRichText: true),
      findsNothing,
    );
    await tidy(tester);
  });

  group('the options sheet of an undelivered message', () {
    /// Opens the sheet for [failure]; the returned function gives what it
    /// closed with.
    Future<FailedSendChoice? Function()> openSheet(
      WidgetTester tester,
      BridgeSendFailure failure,
    ) async {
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
                      preview: 'Hey',
                      network: null,
                      networkColor: null,
                      bridgeFailure: failure,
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
      return () => choice;
    }

    testWidgets("says the bridge's reason and offers Send again, no Cancel", (
      tester,
    ) async {
      final choice = await openSheet(
        tester,
        const BridgeSendFailure(reason: _reason),
      );
      expect(find.text('Message not delivered'), findsOneWidget);
      expect(find.text('Hey'), findsOneWidget);
      expect(find.text(_reason), findsOneWidget);
      expect(find.text('Sends it as a new message'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Cancel message'), findsNothing);
      await tester.tap(find.text('Send again'));
      await tester.pumpAndSettle();
      expect(choice(), isA<SendFailedAgain>());
    });

    testWidgets('without a reason from the bridge, says so plainly', (
      tester,
    ) async {
      await openSheet(tester, const BridgeSendFailure());
      expect(
        find.text('The bridge could not deliver it to the other network.'),
        findsOneWidget,
      );
    });
  });
}
