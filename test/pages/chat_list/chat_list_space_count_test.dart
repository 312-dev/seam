// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A space's row in the chat list counts its chats (ChatListItem, through
/// countChats) in words that agree with the number.
void main() {
  test('a space of one chat says 1 chat, of two 2 chats', () async {
    final l10n = await lookupL10n(const Locale('en'));
    expect(l10n.countChats(1), '1 chat');
    expect(l10n.countChats(2), '2 chats');
    expect(l10n.countChats(0), '0 chats');
  });
}
