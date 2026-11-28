// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/unread_bubble.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_fakes.dart';

/// A chat marked unread by hand has no count to show: its badge is a full
/// dot, the size and colour of a numbered badge, with no "0" in it.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('unread dot');
  });

  tearDown(() => tearDownFakeChatList(client));

  Room markedUnread(String id, String name) {
    final room = addFakeChat(client, id, name, partner: '@p$id');
    room.roomAccountData['m.marked_unread'] = BasicEvent(
      type: 'm.marked_unread',
      content: {'unread': true},
    );
    return room;
  }

  for (final brightness in Brightness.values) {
    testWidgets('a chat marked unread shows a dot, ${brightness.name}', (
      tester,
    ) async {
      final numbered = addFakeChat(
        client,
        '!n:x',
        'Numbered',
        partner: '@n:x',
        notificationCount: 1,
      );
      final marked = markedUnread('!m:x', 'Marked');
      expect(marked.markedUnread, isTrue);
      final prefs = await SharedPreferences.getInstance();
      late ColorScheme scheme;
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: Builder(
                builder: (context) {
                  scheme = Theme.of(context).colorScheme;
                  return child!;
                },
              ),
            ),
            home: Scaffold(
              body: ListView(
                children: [
                  ChatListItem(numbered, onTap: () {}),
                  ChatListItem(marked, onTap: () {}),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Finder badgeOf(String name) => find.descendant(
        of: find.ancestor(
          of: find.text(name),
          matching: find.byType(ChatListItem),
        ),
        matching: find.byType(UnreadBubble),
      );
      Finder boxOf(String name) => find.descendant(
        of: badgeOf(name),
        matching: find.byType(AnimatedContainer),
      );

      expect(
        find.descendant(of: badgeOf('Marked'), matching: find.text('0')),
        findsNothing,
      );
      final dot = tester.getRect(boxOf('Marked'));
      final one = tester.getRect(boxOf('Numbered'));
      expect(dot.size, one.size);
      // Lined up with the numbered badge.
      expect(dot.center.dx, moreOrLessEquals(one.center.dx, epsilon: 0.5));
      final color =
          (tester.widget<AnimatedContainer>(boxOf('Marked')).decoration!
                  as BoxDecoration)
              .color;
      expect(color, scheme.primary);
    });
  }
}
