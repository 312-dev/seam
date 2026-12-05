// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:clock/clock.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/widgets/local_notifications_extension.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// No notifications are showing, so no summary needs updating.
class _NoNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => [];
}

/// A notification for a message with a one-time code offers to copy it,
/// and the button copies the code and marks the message read.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late L10n l10n;
  String? clipboard;

  setUp(() async {
    client = await setUpFakeChatList('notification copy code');
    room = addFakeChat(
      client,
      '!bank:x',
      'Bank',
      partner: '@bank:x',
      notificationCount: 1,
    );
    l10n = await lookupL10n(const Locale('en'));
    FlutterLocalNotificationsPlatform.instance = _NoNotifications();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    tearDownFakeChatList(client);
  });

  Event message(
    String body, {
    String sender = '@bank:x',
    Map<String, Object?> extra = const {},
    DateTime? sentAt,
  }) => Event(
    content: {'msgtype': MessageTypes.Text, 'body': body, ...extra},
    type: EventTypes.Message,
    eventId: r'$code',
    senderId: sender,
    originServerTs: sentAt ?? clock.now(),
    room: room,
  );

  const otp = 'Your Apple Account Code is: 837669. Do not share it.';

  group('Android', () {
    test('a code takes the place of mute, first of the three', () {
      final actions = androidNotificationActions(message(otp), l10n)!;
      expect(actions.map((a) => a.id), [
        FluffyChatNotificationActions.copyCode.name,
        FluffyChatNotificationActions.reply.name,
        FluffyChatNotificationActions.markAsRead.name,
      ]);
      expect(actions.first.title, 'Copy "837669"');
      // The plugin copies it natively; the background isolate cannot.
      expect(actions.first.clipboardText, '837669');
      expect(actions.first.cancelNotification, isTrue);
    });

    test('a code older than 10 minutes keeps reply, mark as read and mute, '
        'as a push that arrives late has a code too old to type', () {
      final late = message(
        otp,
        sentAt: clock.now().subtract(const Duration(minutes: 11)),
      );
      expect(androidNotificationActions(late, l10n)!.map((a) => a.id), [
        FluffyChatNotificationActions.reply.name,
        FluffyChatNotificationActions.markAsRead.name,
        FluffyChatNotificationActions.mute.name,
      ]);
    });

    test('a message without a code keeps reply, mark as read and mute', () {
      final actions = androidNotificationActions(
        message('See you at 1830'),
        l10n,
      )!;
      expect(actions.map((a) => a.id), [
        FluffyChatNotificationActions.reply.name,
        FluffyChatNotificationActions.markAsRead.name,
        FluffyChatNotificationActions.mute.name,
      ]);
      expect(actions.every((a) => a.clipboardText == null), isTrue);
    });

    test('invisible ink never offers its code', () {
      final ink = message(
        otp,
        extra: {messageEffectKey: MessageEffect.invisibleInk.id},
      );
      expect(
        androidNotificationActions(ink, l10n)!.map((a) => a.id),
        isNot(contains(FluffyChatNotificationActions.copyCode.name)),
      );
    });
  });

  group('Windows', () {
    final payload = FluffyChatPushPayload(
      'notification copy code',
      '!bank:x',
      r'$code',
    ).toString();

    test('a code adds a copy button before reply and mark as read', () {
      final actions = windowsNotificationActions(message(otp), l10n, payload);
      expect(actions.map((a) => a.content), [
        'Copy "837669"',
        l10n.reply,
        l10n.markAsRead,
      ]);
      final response = unpackWindowsResponse(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: actions.first.arguments,
          payload: actions.first.arguments,
        ),
      );
      expect(response.actionId, FluffyChatNotificationActions.copyCode.name);
      expect(response.payload, payload);
      expect(response.data[windowsCopyCodeKey], '837669');
    });

    test('invisible ink never offers its code', () {
      final ink = message(
        otp,
        extra: {messageEffectKey: MessageEffect.invisibleInk.id},
      );
      expect(windowsNotificationActions(ink, l10n, payload), hasLength(2));
    });

    test('the copy button copies the code and marks the message read, '
        'through the toast activation handler', () async {
      final arguments = windowsNotificationActionArguments(
        FluffyChatNotificationActions.copyCode,
        payload,
        code: '837669',
      );
      await notificationTap(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: arguments,
          payload: arguments,
        ),
        clients: [client],
        l10n: l10n,
      );
      expect(clipboard, '837669');
      expect(room.readMarkers, [r'$code']);
      // Windows unpacks toast arguments only on Windows.
    }, testOn: 'windows');
  });

  group('iOS and macOS', () {
    /// Each button's identifier, title and type: `text` takes typed input.
    List<(String, String, String)> buttons(
      DarwinNotificationCategory category,
    ) => [
      for (final action in category.actions)
        (action.identifier, action.title, action.type.name),
    ];

    test('a message offers reply, mark as read and mute; a code message '
        'offers to copy it first and no mute', () {
      final categories = darwinNotificationCategories(l10n);
      expect(categories.map((c) => c.identifier), [
        darwinMessageCategory,
        darwinCodeCategory,
      ]);
      expect(buttons(categories.first), [
        (FluffyChatNotificationActions.reply.name, l10n.reply, 'text'),
        (
          FluffyChatNotificationActions.markAsRead.name,
          l10n.markAsRead,
          'plain',
        ),
        (FluffyChatNotificationActions.mute.name, l10n.mute, 'plain'),
      ]);
      expect(buttons(categories.last), [
        (FluffyChatNotificationActions.copyCode.name, 'Copy code', 'plain'),
        (FluffyChatNotificationActions.reply.name, l10n.reply, 'text'),
        (
          FluffyChatNotificationActions.markAsRead.name,
          l10n.markAsRead,
          'plain',
        ),
      ]);
      // Mute, reply and mark as read act without opening the app.
      for (final action in [
        ...categories.first.actions,
        ...categories.last.actions.skip(1),
      ]) {
        expect(action.options, isEmpty, reason: action.identifier);
      }
    });

    test('the category follows the code in the message', () {
      expect(darwinMessageCategoryOf(message(otp)), darwinCodeCategory);
      expect(
        darwinMessageCategoryOf(message('See you at 1830')),
        darwinMessageCategory,
      );
      expect(
        darwinMessageCategoryOf(
          message(
            otp,
            extra: {messageEffectKey: MessageEffect.invisibleInk.id},
          ),
        ),
        darwinMessageCategory,
      );
      // Nor is a code older than 10 minutes.
      expect(
        darwinMessageCategoryOf(
          message(
            otp,
            sentAt: clock.now().subtract(const Duration(minutes: 11)),
          ),
        ),
        darwinMessageCategory,
      );
      // The user's own message is never offered for copying.
      expect(
        darwinMessageCategoryOf(message(otp, sender: client.userID!)),
        darwinMessageCategory,
      );
    });

    test('the payload carries the code after the event, and a payload '
        'without one still reads', () {
      final withCode = FluffyChatPushPayload(
        'notification copy code',
        '!bank:x',
        r'$code',
        code: '837669',
      ).toString();
      expect(withCode, r'notification copy code|!bank:x|$code|837669');
      final read = FluffyChatPushPayload.fromString(withCode);
      expect(
        (read.clientName, read.roomId, read.eventId, read.code),
        ('notification copy code', '!bank:x', r'$code', '837669'),
      );
      final plain = FluffyChatPushPayload.fromString(
        r'notification copy code|!bank:x|$code',
      );
      expect(
        (plain.clientName, plain.roomId, plain.eventId, plain.code),
        ('notification copy code', '!bank:x', r'$code', null),
      );
      expect(plain.toString(), r'notification copy code|!bank:x|$code');
    });

    NotificationResponse press(
      FluffyChatNotificationActions action, {
      String? code,
    }) => NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      actionId: action.name,
      payload: FluffyChatPushPayload(
        client.clientName,
        '!bank:x',
        r'$code',
        code: code,
      ).toString(),
    );

    test('copy code copies the code the payload carries and marks the '
        'message read', () async {
      await notificationTap(
        press(FluffyChatNotificationActions.copyCode, code: '837669'),
        clients: [client],
        l10n: l10n,
      );
      expect(clipboard, '837669');
      expect(room.readMarkers, [r'$code']);
      // Toast arguments are unpacked on Windows, which carries no plain
      // action ids.
    }, testOn: '!windows');

    test('mute turns the chat to mentions only', () async {
      await notificationTap(
        press(FluffyChatNotificationActions.mute),
        clients: [client],
        l10n: l10n,
      );
      expect(room.calls, contains('push:${PushRuleState.mentionsOnly.name}'));
      expect(clipboard, isNull);
    }, testOn: '!windows');
  });
}
