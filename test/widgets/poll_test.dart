// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/poll.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// The fake homeserver, holding the poll events sent until [hold]
/// completes and refusing them while [refuse] is set.
class _Server extends http.BaseClient {
  final _api = FakeMatrixApi();
  final sent = <String>[];
  Completer<void>? hold;
  bool refuse = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (request.method == 'PUT' && path.contains('/send/org.matrix.msc3381')) {
      sent.add(path.split('/send/').last.split('/').first);
      await hold?.future;
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode(
              refuse
                  ? {'errcode': 'M_UNKNOWN', 'error': 'no'}
                  : {'event_id': '\$sent${sent.length}'},
            ),
          ),
        ),
        refuse ? 500 : 200,
        headers: {'content-type': 'application/json'},
      );
    }
    return _api.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = _Server();
  late Client client;
  late Room room;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere(
      (room) => !room.isSpace && room.canSendDefaultMessages,
    );
  });

  setUp(() {
    server.sent.clear();
    server.hold = null;
    server.refuse = false;
  });

  var polls = 0;

  /// Shows a poll the user started, rebuilt on every change of its
  /// timeline as the chat does.
  Future<void> pumpPoll(WidgetTester tester) async {
    final poll = Event(
      content: {
        PollEventContent.mTextJsonKey: 'Lunch?',
        PollEventContent.startType: {
          'question': {PollEventContent.mTextJsonKey: 'Lunch?'},
          'kind': PollKind.disclosed.name,
          'max_selections': 1,
          'answers': [
            {'id': 'pizza', PollEventContent.mTextJsonKey: 'Pizza'},
            {'id': 'tacos', PollEventContent.mTextJsonKey: 'Tacos'},
          ],
        },
      },
      type: PollEventContent.startType,
      eventId: '\$poll${polls++}',
      senderId: client.userID!,
      originServerTs: DateTime(2026, 11, 20),
      room: room,
    );
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [poll]),
      onUpdate: () => changes.value++,
      onInsert: (_) => changes.value++,
      onChange: (_) => changes.value++,
    );
    addTearDown(timeline.cancelSubscriptions);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: changes,
            builder: (context, _, _) => PollWidget(
              event: poll,
              timeline: timeline,
              textColor: Colors.black,
              linkColor: Colors.blue,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets the SDK's database work, which runs outside the fake clock, and
  /// shows what it caused, half a second in all: past the loading dialog's
  /// 300 ms delay.
  Future<void> moment(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder loader() => find.byWidgetPredicate((w) => w is LoadingDialog);

  bool voted(WidgetTester tester, String answer) =>
      tester
          .widget<CheckboxListTile>(
            find.ancestor(
              of: find.text(answer),
              matching: find.byType(CheckboxListTile),
            ),
          )
          .value ??
      false;

  testWidgets('a vote shows at once, without a loading dialog', (tester) async {
    server.hold = Completer();
    await pumpPoll(tester);
    await tester.tap(find.text('Pizza'));
    await moment(tester);
    expect(loader(), findsNothing);
    expect(voted(tester, 'Pizza'), isTrue);
    expect(server.sent, [PollEventContent.responseType]);

    server.hold!.complete();
    await moment(tester);
    expect(voted(tester, 'Pizza'), isTrue);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a refused vote goes and says so', (tester) async {
    server.refuse = true;
    await pumpPoll(tester);
    await tester.tap(find.text('Pizza'));
    await moment(tester);
    await moment(tester);
    expect(loader(), findsNothing);
    expect(voted(tester, 'Pizza'), isFalse);
    expect(find.text("Couldn't send your vote"), findsOneWidget);
  });

  testWidgets('ending the poll shows at once, without a loading dialog', (
    tester,
  ) async {
    server.hold = Completer();
    await pumpPoll(tester);
    await tester.tap(find.text('End poll'));
    await moment(tester);
    expect(loader(), findsNothing);
    expect(find.text('End poll'), findsNothing);
    expect(server.sent, [PollEventContent.endType]);
    server.hold!.complete();
    await moment(tester);
    expect(find.text('End poll'), findsNothing);
  });

  testWidgets('a refused end brings the poll back and says so', (tester) async {
    server.refuse = true;
    await pumpPoll(tester);
    await tester.tap(find.text('End poll'));
    await moment(tester);
    await moment(tester);
    expect(loader(), findsNothing);
    expect(find.text('End poll'), findsOneWidget);
    expect(find.text("Couldn't end the poll"), findsOneWidget);
  });
}
