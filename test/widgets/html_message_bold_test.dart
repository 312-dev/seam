// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('html message bold');
  });

  tearDown(() => tearDownFakeChatList(client));

  /// The style the span holding exactly [text] is drawn with, merged down
  /// from its ancestors.
  TextStyle? styleOf(WidgetTester tester, String text) {
    TextStyle? search(InlineSpan span, TextStyle inherited) {
      final style = inherited.merge(span.style);
      if (span is! TextSpan) return null;
      if (span.text == text) return style;
      for (final child in span.children ?? const <InlineSpan>[]) {
        final found = search(child, style);
        if (found != null) return found;
      }
      return null;
    }

    for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
      final found = search(rich.text, const TextStyle());
      if (found != null) return found;
    }
    return null;
  }

  testWidgets('<b> renders bold, like <strong>', (tester) async {
    final room = addFakeChat(client, '!bold:x', 'Bold');
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: HtmlMessage(
            html: '<b>tag b</b> and <strong>tag strong</strong>',
            room: room,
            fontSize: 14,
            linkStyle: const TextStyle(),
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(styleOf(tester, 'tag strong')?.fontWeight, FontWeight.bold);
    expect(styleOf(tester, 'tag b')?.fontWeight, FontWeight.bold);
  });
}
