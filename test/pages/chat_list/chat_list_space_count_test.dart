// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'chat_list_fakes.dart';

/// A space's row in the chat list counts its chats in words that agree
/// with the number.
void main() {
  testWidgets('a space of one chat says 1 chat, of two 2 chats', (
    tester,
  ) async {
    final client = await setUpFakeChatList('space count');
    addFakeChat(client, '!a:x', 'Ann', partner: '@imessage_ann:x');
    addFakeChat(client, '!b:x', 'Bea', partner: '@whatsapp_bea:x');
    addFakeChat(client, '!c:x', 'Cal', partner: '@whatsapp_cal:x');
    addFakeSpace(client, '!sp-im:x', 'iMessage', ['!a:x']);
    addFakeSpace(client, '!sp-wa:x', 'WhatsApp', ['!b:x', '!c:x']);
    await pumpFakeChatList(tester, client);
    expect(find.text('1 chat'), findsOneWidget);
    expect(find.text('1 chats'), findsNothing);
    expect(find.text('2 chats'), findsOneWidget);
    await finishFakeChatList(tester, client);
    tearDownFakeChatList(client);
  });
}
