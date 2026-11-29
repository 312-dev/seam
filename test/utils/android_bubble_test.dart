// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/android_bubble.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const contacts = {'!imsg:x': 'c_1', '!sms:x': 'c_1'};

  String? route(
    String conversationId, {
    Set<String> rooms = const {'!bob:x', '!imsg:x', '!sms:x'},
    Set<String> contactIds = const {'c_1'},
  }) => bubbleRoute(
    conversationId,
    hasRoom: rooms.contains,
    hasContact: contactIds.contains,
    contactIdOf: (roomId) => contacts[roomId],
  );

  group('bubbleRoute', () {
    test('a plain room opens its own chat', () {
      expect(route('!bob:x'), '/rooms/!bob:x');
    });

    test('a merged contact opens the merged screen, not a room', () {
      // The notification's shortcut ID is contact_<id>, which is no room ID.
      expect(route('contact_c_1'), '/rooms/contact/c_1');
    });

    test('a room merged since the bubble was posted opens the contact', () {
      expect(route('!imsg:x'), '/rooms/contact/c_1');
    });

    test('a room not synced yet still gets its route', () {
      expect(route('!new:x', rooms: const {}), '/rooms/!new:x');
    });

    test('a vanished contact has no route', () {
      expect(route('contact_c_9'), isNull);
    });
  });

  group('bubbleAllows', () {
    const bubble = '/rooms/contact/c_1';

    test('the chat and its sub pages stay inside the bubble', () {
      expect(bubbleAllows('/rooms/contact/c_1', bubble), isTrue);
      expect(bubbleAllows('/rooms/contact/c_1?event=%24e', bubble), isTrue);
      expect(bubbleAllows('/rooms/contact/c_1/details', bubble), isTrue);
    });

    test('the chat list, settings and other chats do not', () {
      expect(bubbleAllows('/rooms', bubble), isFalse);
      expect(bubbleAllows('/rooms/settings', bubble), isFalse);
      expect(bubbleAllows('/rooms/!bob:x', bubble), isFalse);
      expect(bubbleAllows('/rooms/contact/c_10', bubble), isFalse);
    });
  });

  group('keepsNotificationForBubble', () {
    test('the open bubble keeps its conversation notification', () {
      expect(keepsNotificationForBubble('contact_c_1', 'contact_c_1'), isTrue);
      expect(keepsNotificationForBubble('!bob:x', '!bob:x'), isTrue);
    });

    test('other conversations are cancelled as usual', () {
      expect(keepsNotificationForBubble('!bob:x', 'contact_c_1'), isFalse);
    });

    test('with no bubble open every notification is cancelled', () {
      expect(keepsNotificationForBubble('contact_c_1', null), isFalse);
    });
  });
}
