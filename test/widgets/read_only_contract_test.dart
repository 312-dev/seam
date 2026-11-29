// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/read_only_conversation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// The read-only history (the compose screen's and the chat list's peek)
/// only reads: showing it, and tapping in it, sends no receipt and moves no
/// read marker.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('read-only contract');
    room = addFakeChat(client, '!dm:x', 'Drew Andersen', partner: '@drew:x')
      ..setMessages(['Hey', 'Hi there', 'What time?'], partner: '@drew:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  testWidgets('reading the history sends no receipt and moves no marker', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ReadOnlyConversation(
              open: (onUpdate) => room.getTimeline(onUpdate: onUpdate),
              listKey: const ValueKey('compose-history'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('What time?', findRichText: true), findsOneWidget);
    // A tap on a bubble selects nothing and opens nothing either.
    await tester.tap(find.text('Hi there', findRichText: true));
    await tester.pumpAndSettle();
    expect(room.calls, ['timeline']);
    expect(room.readMarkers, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
