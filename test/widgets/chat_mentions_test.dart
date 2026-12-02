// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

const _drew = '@imessage_drew:x';
const _mia = '@imessage_mia:x';

/// Mentions picked from the composer's suggestions are bound to their
/// members: they go out as mentions of them, come back with a draft, and
/// come back when a message with them is edited.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('chat mentions');
    // Typing would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!squad:x', 'Squad Goals')
      ..recordEvents = true
      ..recordFiles = true
      ..timelineEvents = [];
    for (final (id, name) in [
      (_drew, 'Drew Andersen'),
      (_mia, 'Mia Chen'),
      (client.userID!, 'Gray'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: id,
          stateKey: id,
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    await AppSettings.sendTypingNotifications.setItem(true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the chat page, of [contactId]'s merged chat when given.
  Future<ChatController> open(WidgetTester tester, {String? contactId}) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) =>
                  ChatPage(roomId: room.id, contactId: contactId),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  }

  final field = find.descendant(
    of: find.byType(ChatComposer),
    matching: find.byType(EditableText),
  );

  /// Types [text] into the composer, as a keyboard does.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await settle(tester);
  }

  /// Picks the suggestion naming [name].
  Future<void> pick(WidgetTester tester, String name) async {
    // The suggestion, not the app bar's list of members.
    await tester.tap(find.textContaining(name, findRichText: true).first);
    await settle(tester);
  }

  testWidgets('a picked suggestion is the name, bound to its member, and a '
      'second can follow it', (tester) async {
    final chat = await open(tester);
    await type(tester, '@dr');
    await pick(tester, 'Drew Andersen');
    expect(chat.sendController.text, 'Drew Andersen ');
    expect(chat.sendController.mentions, [const ComposerMention(0, 13, _drew)]);
    await type(tester, 'Drew Andersen @mi');
    await pick(tester, 'Mia Chen');
    expect(chat.sendController.text, 'Drew Andersen Mia Chen ');
    expect(chat.sendController.mentions, [
      const ComposerMention(0, 13, _drew),
      const ComposerMention(14, 22, _mia),
    ]);
    await leave(tester);
  });

  testWidgets('Backspace on a hardware keyboard shortens the mention, '
      'keeping it bound', (tester) async {
    final chat = await open(tester);
    await type(tester, '@dr');
    await pick(tester, 'Drew Andersen');
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
    expect(chat.sendController.text, 'Drew');
    expect(chat.sendController.mentions, [const ComposerMention(0, 4, _drew)]);
    // Still drawn as a mention, even where a spell checker has looked at
    // the text: the composer leaves spell checking off while it holds one.
    final shown = tester.state<EditableTextState>(field).buildTextSpan();
    final drew = shown.children!.whereType<TextSpan>().firstWhere(
      (span) => span.text == 'Drew',
    );
    expect(drew.style?.fontWeight, FontWeight.w600);
    await leave(tester);
  });

  testWidgets('sending mentions them, with their names as typed', (
    tester,
  ) async {
    final chat = await open(tester);
    await type(tester, '@dr');
    await pick(tester, 'Drew Andersen');
    // Backspace at its end, from a soft keyboard: "Drew" is left.
    chat.sendController.value = const TextEditingValue(
      text: 'Drew Andersen',
      selection: TextSelection.collapsed(offset: 13),
    );
    chat.sendController.value = const TextEditingValue(
      text: 'Drew Anderse',
      selection: TextSelection.collapsed(offset: 12),
    );
    expect(chat.sendController.text, 'Drew');
    await type(tester, 'Drew see this');
    await tester.tap(find.byKey(const Key('send_button')));
    await settle(tester);
    final content = room.sentEvents.single.content;
    expect(content['body'], '@Drew see this');
    expect(
      content['formatted_body'],
      '<a href="https://matrix.to/#/$_drew">Drew</a> see this',
    );
    expect(content['m.mentions'], {
      'user_ids': [_drew],
    });
    await leave(tester);
  });

  testWidgets('a caption with a mention mentions them', (tester) async {
    final chat = await open(tester);
    await type(tester, '@dr');
    await pick(tester, 'Drew Andersen');
    await type(tester, 'Drew Andersen menu');
    chat.pendingAttachments.add(
      XFile.fromData(
        Uint8List.fromList(utf8.encode('soup')),
        name: 'menu.txt',
        mimeType: 'text/plain',
      ),
    );
    await tester.tap(find.byKey(const Key('send_button')));
    await settle(tester);
    expect(room.sentFiles.single.extra?['m.mentions'], {
      'user_ids': [_drew],
    });
    await leave(tester);
  });

  testWidgets('a draft keeps its mentions when the chat is left and '
      'opened again', (tester) async {
    await open(tester);
    await type(tester, '@dr');
    await pick(tester, 'Drew Andersen');
    await type(tester, 'Drew Andersen hi');
    // The draft is kept a moment after the last keystroke.
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    await leave(tester);
    final chat = await open(tester);
    expect(chat.sendController.text, 'Drew Andersen hi');
    expect(chat.sendController.mentions, [const ComposerMention(0, 13, _drew)]);
    await leave(tester);
  });

  testWidgets('a draft kept before mentions were bound loads as its text', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('draft_${room.id}', 'Drew see this');
    final chat = await open(tester);
    expect(chat.sendController.text, 'Drew see this');
    expect(chat.sendController.mentions, isEmpty);
    await leave(tester);
  });

  testWidgets('editing a sent message brings its mentions back bound', (
    tester,
  ) async {
    final sent = Event(
      content: {
        'msgtype': MessageTypes.Text,
        'body': '@Drew see this',
        'format': 'org.matrix.custom.html',
        'formatted_body':
            '<a href="https://matrix.to/#/$_drew">Drew</a> see this',
      },
      type: EventTypes.Message,
      eventId: r'$sent',
      senderId: client.userID!,
      originServerTs: DateTime(2026, 12, 1),
      status: EventStatus.synced,
      room: room,
    );
    room.timelineEvents = [sent];
    final chat = await open(tester);
    chat.selectedEvents.add(
      chat.timeline!.events.firstWhere((e) => e.eventId == r'$sent'),
    );
    chat.editSelectedEventAction();
    await settle(tester);
    expect(chat.sendController.text, 'Drew see this');
    expect(chat.sendController.mentions, [const ComposerMention(0, 4, _drew)]);
    await leave(tester);
  });

  group('a merged chat, the next message switched to another network', () {
    const drewOnGoogle = '@gmessages_drew:x';
    late FakeChatListRoom google;

    setUp(() {
      // Squad Goals on iMessage (room) and on Google Messages, where Drew
      // has a ghost of his own and Mia none.
      addFakeBridge(room);
      google = addFakeChat(client, '!squad-gm:x', 'Squad Goals')
        ..recordEvents = true
        ..timelineEvents = [];
      addFakeBridge(google, bot: '@gmessagesbot:x', network: 'Google Messages');
      for (final (id, name) in [
        (drewOnGoogle, 'Drew Andersen'),
        (client.userID!, 'Gray'),
      ]) {
        google.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': name},
            senderId: id,
            stateKey: id,
          ),
        );
      }
      setMergedContacts(client, {
        'c_squad': {
          'rooms': [room.id, google.id],
          'send_via': room.id,
          'updated': 1,
        },
      });
    });

    Future<void> switchTo(
      WidgetTester tester,
      ChatController chat,
      Room network,
    ) async {
      await tester.runAsync(() => chat.setMergedSendVia(network.id));
      chat.pickSendViaRoom(network.id);
      await settle(tester);
    }

    testWidgets('a mention picked on iMessage mentions Drew\'s Google '
        'Messages ghost', (tester) async {
      final chat = await open(tester, contactId: 'c_squad');
      await type(tester, '@dr');
      await pick(tester, 'Drew Andersen');
      await switchTo(tester, chat, google);
      await type(tester, 'Drew Andersen see this');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      final content = google.sentEvents.single.content;
      expect(content['body'], '@Drew Andersen see this');
      expect(
        content['formatted_body'],
        '<a href="https://matrix.to/#/$drewOnGoogle">Drew Andersen</a> '
        'see this',
      );
      expect(content['m.mentions'], {
        'user_ids': [drewOnGoogle],
      });
      expect(room.sentEvents, isEmpty);
      await leave(tester);
    });

    testWidgets('a person with no one on that network is sent, and drawn, '
        'as plain text, and is a mention again back on theirs', (tester) async {
      final chat = await open(tester, contactId: 'c_squad');
      await type(tester, '@mi');
      await pick(tester, 'Mia Chen');
      await switchTo(tester, chat, google);
      TextSpan mia() => tester
          .state<EditableTextState>(field)
          .buildTextSpan()
          .children!
          .whereType<TextSpan>()
          .firstWhere((span) => span.text == 'Mia Chen');
      expect(mia().style?.fontWeight, isNot(FontWeight.w600));
      await switchTo(tester, chat, room);
      expect(mia().style?.fontWeight, FontWeight.w600);
      await switchTo(tester, chat, google);
      await type(tester, 'Mia Chen see this');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      final content = google.sentEvents.single.content;
      expect(content['body'], 'Mia Chen see this');
      expect(content.containsKey('formatted_body'), isFalse);
      expect(content.containsKey('m.mentions'), isFalse);
      await leave(tester);
    });
  });
}
