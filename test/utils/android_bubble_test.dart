// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/android_bubble.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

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

  group('the main window back in front after a bubble', () {
    const bubble = MethodChannel('chat.fluffy.fluffychat/bubble');
    const notifications = MethodChannel(
      'dexterous.com/flutter/local_notifications',
    );
    late Client client;
    late GoRouter router;
    late List<String> native;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    /// The native side calling [method] on Dart, as BubbleActivity and
    /// MainActivity do.
    Future<void> fromNative(String method, [Object? arguments]) =>
        messenger.handlePlatformMessage(
          bubble.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );

    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();

    Future<void> showApp(WidgetTester tester, String at) async {
      PlatformInfos.debugOperatingSystem = 'android';
      native = [];
      messenger.setMockMethodCallHandler(bubble, (call) async {
        native.add(call.method);
        return null;
      });
      messenger.setMockMethodCallHandler(notifications, (_) async => null);
      client = (await tester.runAsync(createSearchTestClient))!;
      router = GoRouter(
        initialLocation: at,
        routes: [
          GoRoute(path: '/rooms', builder: (_, _) => const SizedBox()),
          GoRoute(
            path: '/rooms/:roomid',
            builder: (_, state) => Text(state.pathParameters['roomid']!),
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      AndroidBubble.init(router, () => [client]);
      await tester.pumpAndSettle();
    }

    tearDown(() async {
      AndroidBubble.leave();
      messenger
        ..setMockMethodCallHandler(bubble, null)
        ..setMockMethodCallHandler(notifications, null);
      PlatformInfos.debugOperatingSystem = null;
      MergedContactsStore.disposeFor(client);
      await client.dispose();
    });

    testWidgets('a bubble for another chat over the open one leaves the '
        'window on its own chat', (tester) async {
      await showApp(tester, '/rooms/!a:x');
      // The bubble expands over the window: the router shows its chat.
      await fromNative('openRoom', '!b:x');
      await tester.pumpAndSettle();
      expect(location(), '/rooms/!b:x');
      expect(AndroidBubble.isActive.value, isTrue);
      // Collapsed: the window takes the engine back and resumes.
      await fromNative('leaveBubble');
      await tester.pumpAndSettle();
      expect(AndroidBubble.isActive.value, isFalse);
      expect(location(), '/rooms/!a:x');
    });

    testWidgets('a bubble for the chat the window shows leaves it there', (
      tester,
    ) async {
      await showApp(tester, '/rooms/!a:x');
      await fromNative('openRoom', '!a:x');
      await tester.pumpAndSettle();
      await fromNative('leaveBubble');
      await tester.pumpAndSettle();
      expect(location(), '/rooms/!a:x');
    });

    testWidgets('"Open in app" keeps the bubble\'s chat in the window', (
      tester,
    ) async {
      await showApp(tester, '/rooms/!a:x');
      await fromNative('openRoom', '!b:x');
      await tester.pumpAndSettle();
      await AndroidBubble.openInApp();
      expect(native, contains('openInApp'));
      await fromNative('leaveBubble');
      await tester.pumpAndSettle();
      expect(location(), '/rooms/!b:x');
    });
  });
}
