// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/state_event_group.dart';
import 'package:fluffychat/pages/chat/events/state_message.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/read_only_conversation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import '../utils/state_event_fixtures.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// The read-only history the compose screen and the chat list's peek show
/// folds runs of system events as the chat does.
void main() {
  late Client client;
  late BridgedChatFixture chat;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    client = await createSearchTestClient();
    chat = BridgedChatFixture(
      client.rooms.firstWhere((room) => room.isDirectChat),
    );
  });

  tearDown(() => client.dispose(closeDatabase: true));

  /// A message, then ten renames and avatar changes by the bridge in a
  /// row, newest first as a timeline holds them.
  List<Event> history() => [
    for (var i = 10; i >= 1; i--)
      i.isEven ? chat.botRenamed(minute: i) : chat.botChangedAvatar(minute: i),
    chat.message('See you there', minute: 0),
  ];

  Future<void> pump(WidgetTester tester, {bool unfoldGroups = true}) async {
    final timeline = Timeline(
      room: chat.room,
      chunk: TimelineChunk(events: history()),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ReadOnlyConversation(
              open: (_) async => timeline,
              listKey: const ValueKey('compose-history'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a run of ten system events shows as one folded group', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(StateEventGroup), findsOneWidget);
    expect(find.byType(StateMessage), findsNothing);
    expect(find.text('+9 more'), findsOneWidget);
    expect(find.text('See you there', findRichText: true), findsOneWidget);
  });

  testWidgets('a tap unfolds the group', (tester) async {
    await pump(tester);
    await tester.tap(find.text('+9 more'));
    await tester.pumpAndSettle();
    expect(
      find.text('Google Messages changed the chat avatar'),
      findsNWidgets(5),
    );
  });
}
