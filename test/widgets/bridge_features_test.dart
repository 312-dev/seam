// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/room_features_fixtures.dart';

/// Records the redactions asked of the server, by room and event.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  final redactions = <(String, String, String?)>[];

  @override
  Future<String?> redactEvent(
    String roomId,
    String eventId,
    String txnId, {
    String? reason,
  }) async {
    redactions.add((roomId, eventId, reason));
    return '\$redaction${redactions.length}';
  }
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A chat offers only what the bridge of its room says it supports in
/// `com.beeper.room_features`, and leaves the rest out rather than showing
/// it disabled: the message menu, the selection bars, swiping to reply,
/// double tapping to react, the reaction row, the attachment panel and the
/// composer's keys. A plain Matrix room offers everything, and a changed
/// declaration shows in the open chat.
void main() {
  late _Client client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'bridge features',
      create: (name, database) => _Client(name, database: database),
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    // Opening the chat disposes the audio players, which has no host here.
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async => <String, Object?>{},
    );
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  var declarations = 0;

  /// Publishes [content] as the room's features, newer than any before, as
  /// a bridge updating its declaration does.
  void declare(Map<String, Object?> content) {
    declarations++;
    room.setState(
      Event(
        type: RoomFeatures.eventType,
        content: content,
        eventId: '\$features$declarations',
        senderId: '@bridgebot:x',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(declarations),
        stateKey: 'fi.mau.test://bridge',
        room: room,
      ),
    );
  }

  /// A message of the user's saying [body], sent [ago].
  Event own(String body, Duration ago) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: '\$${body.replaceAll(' ', '-')}',
    senderId: client.userID!,
    originServerTs: DateTime.now().subtract(ago),
    room: room,
  );

  /// [count] edits by the user of [target], each keeping its text.
  List<Event> editsOf(Event target, int count) => [
    for (var i = 0; i < count; i++)
      Event(
        content: {
          'msgtype': 'm.text',
          'body': '* ${target.body}',
          'm.new_content': {'msgtype': 'm.text', 'body': target.body},
          'm.relates_to': {
            'rel_type': RelationshipTypes.edit,
            'event_id': target.eventId,
          },
        },
        type: EventTypes.Message,
        eventId: '\$edit-$i-${target.eventId}',
        senderId: client.userID!,
        originServerTs: target.originServerTs.add(Duration(seconds: i + 1)),
        room: room,
      ),
  ];

  /// Opens a chat with Alex, whose room declares [features] unless null:
  /// Alex's message, then the user's Mine, sent a minute ago, and the
  /// events [extra] makes in the new room after them.
  Future<ChatController> open(
    WidgetTester tester, {
    Map<String, Object?>? features,
    List<Event> Function()? extra,
    Size size = const Size(412, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    room = addFakeChat(client, '!a:x', 'Alex', partner: '@alex:x');
    room.setMessages(['From Alex'], partner: '@alex:x');
    room.timelineEvents!
      ..add(own('Mine', const Duration(minutes: 1)))
      ..addAll(extra?.call() ?? const []);
    room.lastEvent = room.timelineEvents!.last;
    if (features != null) declare(features);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<AppLock>.value(
        value: AppLock(),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            theme: ThemeData(brightness: Brightness.dark),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
          ),
        ),
      ),
    );
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  L10n l10nOf(WidgetTester tester) =>
      L10n.of(tester.element(find.byType(ChatPageWithRoom)));

  Finder text(String body) => find.text(body, findRichText: true);

  final card = find.byKey(const ValueKey('message-menu-card'));
  final pill = find.byKey(const ValueKey('message-menu-pill'));
  Finder row(String label) =>
      find.descendant(of: card, matching: find.text(label));

  Future<void> openMenu(WidgetTester tester, String body) async {
    await tester.tapAt(
      tester.getCenter(text(body)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(card, findsOneWidget);
  }

  Future<void> closeMenu(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(card, findsNothing);
  }

  Event eventSaying(ChatController chat, String body) =>
      chat.timeline!.events.firstWhere((e) => e.body == body);

  group('message menu', () {
    testWidgets('a plain Matrix room offers every action and reaction', (
      tester,
    ) async {
      await open(tester);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'Mine');
      for (final label in [
        l10n.reply,
        l10n.replyInThread,
        l10n.edit,
        l10n.undoSend,
        l10n.copyToClipboard,
      ]) {
        expect(row(label), findsOneWidget, reason: label);
      }
      for (final emoji in AppConfig.defaultReactions) {
        expect(
          find.descendant(of: pill, matching: find.text(emoji)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: pill, matching: find.byTooltip(l10n.addReaction)),
        findsOneWidget,
      );
    });

    for (final level in [2, 1, 0, -1, -2]) {
      final offered = level >= CapabilityLevel.partial;
      testWidgets('at level $level, Reply, Reply in thread, Edit, Delete and '
          'the reactions are ${offered ? 'there' : 'left out'}', (
        tester,
      ) async {
        await open(
          tester,
          features: {
            'reply': level,
            'thread': level,
            'edit': level,
            'delete': level,
            'reaction': level,
          },
        );
        final l10n = l10nOf(tester);
        await openMenu(tester, 'Mine');
        final matcher = offered ? findsOneWidget : findsNothing;
        expect(row(l10n.reply), matcher);
        expect(row(l10n.replyInThread), matcher);
        expect(row(l10n.edit), matcher);
        expect(row(l10n.undoSend), matcher);
        expect(pill, matcher);
        // Not a disabled row in their place: the rest are as before.
        expect(row(l10n.copyToClipboard), findsOneWidget);
        expect(row(l10n.info), findsOneWidget);
      });
    }

    testWidgets('Google Messages SMS leaves out Reply, Reply in thread, '
        'Edit and Delete and keeps the reactions', (tester) async {
      await open(tester, features: googleMessagesSmsFeatures);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'Mine');
      expect(row(l10n.reply), findsNothing);
      expect(row(l10n.replyInThread), findsNothing);
      expect(row(l10n.edit), findsNothing);
      expect(row(l10n.undoSend), findsNothing);
      expect(pill, findsOneWidget);
    });

    testWidgets('allowed_reactions puts only its emoji in the pill and no '
        'button for others', (tester) async {
      await open(
        tester,
        features: {
          'reaction': 2,
          'allowed_reactions': ['👍', '‼️'],
        },
      );
      await openMenu(tester, 'From Alex');
      expect(find.descendant(of: pill, matching: find.text('👍')), findsOne);
      expect(find.descendant(of: pill, matching: find.text('‼️')), findsOne);
      expect(
        find.descendant(of: pill, matching: find.text('😂')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: pill,
          matching: find.byTooltip(l10nOf(tester).addReaction),
        ),
        findsNothing,
      );
    });

    testWidgets('iMessage: Edit goes 15 minutes after sending and Delete '
        'after 2', (tester) async {
      await open(
        tester,
        features: iMessageDmFeatures,
        extra: () => [
          own('Five minutes ago', const Duration(minutes: 5)),
          own('Twenty minutes ago', const Duration(minutes: 20)),
        ],
      );
      final l10n = l10nOf(tester);

      // Mine, a minute old.
      await openMenu(tester, 'Mine');
      expect(row(l10n.edit), findsOneWidget);
      expect(row(l10n.undoSend), findsOneWidget);
      expect(row(l10n.replyInThread), findsNothing);
      await closeMenu(tester);

      await openMenu(tester, 'Five minutes ago');
      expect(row(l10n.edit), findsOneWidget);
      expect(row(l10n.undoSend), findsNothing);
      await closeMenu(tester);

      await openMenu(tester, 'Twenty minutes ago');
      expect(row(l10n.edit), findsNothing);
      expect(row(l10n.undoSend), findsNothing);
      expect(row(l10n.reply), findsOneWidget);
    });

    testWidgets('iMessage: Edit goes after five edits', (tester) async {
      await open(
        tester,
        features: iMessageDmFeatures,
        extra: () {
          final four = own('Edited four times', const Duration(seconds: 30));
          final five = own('Edited five times', const Duration(seconds: 30));
          return [four, five, ...editsOf(four, 4), ...editsOf(five, 5)];
        },
      );
      final l10n = l10nOf(tester);
      await openMenu(tester, 'Edited four times');
      expect(row(l10n.edit), findsOneWidget);
      await closeMenu(tester);
      await openMenu(tester, 'Edited five times');
      expect(row(l10n.edit), findsNothing);
    });
  });

  group('selection mode', () {
    testWidgets('a plain room offers Edit, Reply in thread, Delete, Reply '
        'and the reaction row', (tester) async {
      final chat = await open(tester);
      final l10n = l10nOf(tester);
      chat.onSelectMessage(eventSaying(chat, 'Mine'));
      await settle(tester);
      expect(find.byTooltip(l10n.edit), findsOneWidget);
      expect(find.byTooltip(l10n.replyInThread), findsOneWidget);
      expect(find.byTooltip(l10n.undoSend), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.reply), findsOneWidget);
      expect(find.byIcon(Icons.add_reaction_outlined), findsOneWidget);
      expect(find.text(AppConfig.defaultReactions.first), findsOneWidget);
    });

    testWidgets('Xbox, which only deletes, leaves out the rest', (
      tester,
    ) async {
      final chat = await open(tester, features: xboxFeatures);
      final l10n = l10nOf(tester);
      chat.onSelectMessage(eventSaying(chat, 'Mine'));
      await settle(tester);
      expect(find.byTooltip(l10n.edit), findsNothing);
      expect(find.byTooltip(l10n.replyInThread), findsNothing);
      expect(find.byTooltip(l10n.undoSend), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.reply), findsNothing);
      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
      expect(find.text(AppConfig.defaultReactions.first), findsNothing);
    });

    testWidgets('allowed_reactions fills the reaction row, with no button '
        'for others', (tester) async {
      final chat = await open(
        tester,
        features: {
          'reaction': 2,
          'allowed_reactions': ['‼️'],
        },
      );
      chat.onSelectMessage(eventSaying(chat, 'From Alex'));
      await settle(tester);
      expect(find.text('‼️'), findsOneWidget);
      expect(find.text(AppConfig.defaultReactions.first), findsNothing);
      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
    });
  });

  group('delete for me', () {
    // Where the network deletes only for the user, Delete (for the user
    // alone) takes Undo send's place; a redaction is all the bridge gets,
    // so a room that deletes for everyone offers Undo send alone.
    for (final (name, features, delete, forMe) in [
      ('a plain room', null, true, false),
      ('Google Messages SMS', googleMessagesSmsFeatures, false, true),
      ('Google Messages RCS', googleMessagesRcsFeatures, false, true),
      ('Telegram', telegramDmFeatures, true, false),
      (
        'a room that deletes for everyone and for me',
        <String, Object?>{'delete': 2, 'delete_for_me': true},
        true,
        false,
      ),
      (
        'a room that rejects deletes and deletes for me',
        <String, Object?>{'delete': -2, 'delete_for_me': true},
        false,
        true,
      ),
    ]) {
      testWidgets('in $name the menu has '
          '${delete ? 'Undo send' : 'no Undo send'} and '
          '${forMe ? 'Delete for the user alone' : 'no Delete'}', (
        tester,
      ) async {
        await open(tester, features: features);
        final l10n = l10nOf(tester);
        await openMenu(tester, 'Mine');
        expect(row(l10n.undoSend), delete ? findsOneWidget : findsNothing);
        expect(row(l10n.deleteForMe), forMe ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('the selection bar of a Google Messages chat offers Delete '
        'in place of Undo send', (tester) async {
      final chat = await open(tester, features: googleMessagesSmsFeatures);
      final l10n = l10nOf(tester);
      chat.onSelectMessage(eventSaying(chat, 'Mine'));
      await settle(tester);
      expect(find.byTooltip(l10n.deleteForMe), findsOneWidget);
      expect(find.byTooltip(l10n.undoSend), findsNothing);
    });

    testWidgets('Delete says the others keep the message, then redacts it '
        'with no reason', (tester) async {
      await open(tester, features: googleMessagesRcsFeatures);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'Mine');
      await tester.tap(row(l10n.deleteForMe));
      await settle(tester);
      expect(find.text(l10n.deleteForMeDescription), findsOneWidget);
      expect(client.redactions, isEmpty);
      // The dialog's title says Delete too; its button comes last.
      await tester.tap(find.text(l10n.delete).last);
      await settle(tester);
      expect(client.redactions, [(room.id, r'$Mine', null)]);
    });
  });

  group('labels', () {
    /// The colour [label]'s row in the open menu paints its text in.
    Color? colorOf(WidgetTester tester, String label) => tester
        .widget<RichText>(
          find
              .descendant(of: row(label), matching: find.byType(RichText))
              .first,
        )
        .text
        .style
        ?.color;

    testWidgets('the user\'s own message offers Undo send, in red', (
      tester,
    ) async {
      await open(tester);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'Mine');
      expect(row(l10n.undoSend), findsOneWidget);
      expect(row(l10n.removeMessage), findsNothing);
      expect(
        colorOf(tester, l10n.undoSend),
        Theme.of(tester.element(card)).colorScheme.error,
      );
    });

    testWidgets('a moderator removes someone else\'s message with Remove, '
        'in red, and the question says Remove too', (tester) async {
      await open(tester);
      room.setState(
        Event(
          type: EventTypes.RoomPowerLevels,
          content: {
            'users': {client.userID!: 100},
          },
          eventId: r'$power',
          senderId: client.userID!,
          originServerTs: DateTime(2026),
          stateKey: '',
          room: room,
        ),
      );
      await settle(tester);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'From Alex');
      expect(row(l10n.removeMessage), findsOneWidget);
      expect(row(l10n.undoSend), findsNothing);
      expect(
        colorOf(tester, l10n.removeMessage),
        Theme.of(tester.element(card)).colorScheme.error,
      );
      await tester.tap(row(l10n.removeMessage));
      await settle(tester);
      // Its title, and the button that removes.
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text(l10n.removeMessage),
        ),
        findsNWidgets(2),
      );
    });

    testWidgets('Block names the sender, and Save, Info, Copy, Report and '
        'Add reaction say so', (tester) async {
      await open(tester);
      final l10n = l10nOf(tester);
      await openMenu(tester, 'From Alex');
      expect(row('Block Alex'), findsOneWidget);
      for (final label in ['Copy', 'Info', 'Report', 'Pin']) {
        expect(row(label), findsOneWidget, reason: label);
      }
      expect(
        find.descendant(of: pill, matching: find.byTooltip('Add reaction')),
        findsOneWidget,
      );
      expect(l10n.saveAttachment, 'Save');
    });
  });

  group('Seam-wide actions stay in a bridged chat', () {
    testWidgets('the message menu keeps Pin where the bridge declares no '
        'pinned messages', (tester) async {
      await open(tester, features: xboxFeatures);
      await openMenu(tester, 'Mine');
      expect(row(l10nOf(tester).pinMessage), findsOneWidget);
    });

    testWidgets('the chat list menu keeps Pin, Mark as unread and Archive '
        'where the bridge declares none of them', (tester) async {
      room = addFakeChat(client, '!sms:x', 'Ana', partner: '@sms_1:x');
      addFakeBridge(room, bot: '@gmessagesbot:x', network: 'Google Messages');
      declare(googleMessagesSmsFeatures);
      expect(RoomFeatures.of(room).markAsUnread, isFalse);
      await pumpFakeChatList(tester, client);
      await tester.tap(find.text('Ana').first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      final l10n = L10n.of(tester.element(find.text('Ana').first));
      for (final label in [l10n.pin, l10n.markAsUnread, l10n.archive]) {
        expect(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
          ),
          findsOneWidget,
          reason: label,
        );
      }
      await finishFakeChatList(tester, client);
    });
  });

  group('custom emoji', () {
    for (final (name, features, stickers) in [
      ('a plain room', null, true),
      ('iMessage', iMessageDmFeatures, false),
      ('Telegram', telegramDmFeatures, true),
    ]) {
      testWidgets('the reaction row\'s sheet for any emoji '
          '${stickers ? 'has' : 'has no'} Stickers tab in $name', (
        tester,
      ) async {
        final chat = await open(tester, features: features);
        final l10n = l10nOf(tester);
        chat.onSelectMessage(eventSaying(chat, 'From Alex'));
        await settle(tester);
        await tester.tap(find.byIcon(Icons.add_reaction_outlined));
        await settle(tester);
        expect(find.text(l10n.customReaction), findsOneWidget);
        expect(
          find.widgetWithText(Tab, l10n.stickers),
          stickers ? findsOneWidget : findsNothing,
        );
        expect(
          find.widgetWithText(Tab, l10n.emojis),
          stickers ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  group('gestures and keys', () {
    for (final (name, features, replies) in [
      ('a plain room', null, true),
      ('Google Messages SMS', googleMessagesSmsFeatures, false),
    ]) {
      testWidgets(
        'a swipe on a message ${replies ? 'replies' : 'does '
                  'nothing'} in $name',
        (tester) async {
          final chat = await open(tester, features: features);
          final gesture = await tester.startGesture(
            tester.getCenter(text('From Alex')),
          );
          for (var i = 0; i < 10; i++) {
            await gesture.moveBy(const Offset(15, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await gesture.up();
          await settle(tester);
          expect(chat.replyEvent?.body, replies ? 'From Alex' : isNull);
        },
      );
    }

    for (final (name, features, reacts) in [
      ('a plain room', null, true),
      ('a room without reactions', xboxFeatures, false),
      (
        'a room whose reactions leave out the double tap one',
        <String, Object?>{
          'reaction': 2,
          'allowed_reactions': ['👍'],
        },
        false,
      ),
    ]) {
      testWidgets('a double tap ${reacts ? 'reacts' : 'does nothing'} in '
          '$name', (tester) async {
        await AppSettings.doubleTapToReact.setItem(true);
        await open(tester, features: features);
        room.recordEvents = true;
        await tester.tap(text('From Alex'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(text('From Alex'));
        await settle(tester);
        final reactions = room.sentEvents.where(
          (e) => e.content['m.relates_to'] is Map,
        );
        expect(reactions, hasLength(reacts ? 1 : 0));
      });
    }

    for (final (name, features, edits) in [
      ('a plain room', null, true),
      ('Google Messages RCS', googleMessagesRcsFeatures, false),
    ]) {
      testWidgets(
        'Up in an empty composer ${edits ? 'edits' : 'does not '
                  'edit'} the last message in $name',
        (tester) async {
          final chat = await open(
            tester,
            features: features,
            size: const Size(1000, 800),
          );
          chat.inputFocus.requestFocus();
          await settle(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await settle(tester);
          expect(chat.editEvent?.body, edits ? 'Mine' : isNull);
        },
      );
    }

    for (final (name, features, bold) in [
      ('a plain room', null, true),
      ('Telegram', telegramDmFeatures, true),
      (
        'a room that drops bold',
        <String, Object?>{
          'formatting': {'bold': -1},
        },
        false,
      ),
    ]) {
      testWidgets('Ctrl+B ${bold ? 'bolds' : 'leaves'} the selection in '
          '$name', (tester) async {
        final chat = await open(
          tester,
          features: features,
          size: const Size(1000, 800),
        );
        chat.inputFocus.requestFocus();
        chat.sendController.value = const TextEditingValue(
          text: 'hi',
          selection: TextSelection(baseOffset: 0, extentOffset: 2),
        );
        await settle(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(tester);
        expect(chat.sendController.text, bold ? '**hi**' : 'hi');
      });
    }
  });

  group('attachment panel', () {
    Future<void> openPanel(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('composer-attach')));
      await settle(tester);
    }

    for (final (name, features, location, poll) in [
      ('a plain room', null, true, true),
      ('Google Messages RCS', googleMessagesRcsFeatures, false, false),
      ('a Telegram DM', telegramDmFeatures, true, false),
      ('a Telegram group', telegramGroupFeatures, true, true),
      ('LinkedIn', linkedInFeatures, false, false),
    ]) {
      testWidgets('in $name, Location is ${location ? 'there' : 'left out'} '
          'and Poll ${poll ? 'there' : 'left out'}', (tester) async {
        PlatformInfos.debugOperatingSystem = 'android';
        await open(tester, features: features);
        await openPanel(tester);
        final l10n = l10nOf(tester);
        expect(find.bySemanticsLabel(l10n.gallery), findsOneWidget);
        expect(
          find.bySemanticsLabel(l10n.location),
          location ? findsOneWidget : findsNothing,
        );
        expect(
          find.bySemanticsLabel(l10n.poll),
          poll ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  group('a changed declaration shows in the open chat', () {
    testWidgets('the selection bar drops Edit at once and the next menu '
        'follows the new declaration', (tester) async {
      final chat = await open(tester, features: telegramDmFeatures);
      final l10n = l10nOf(tester);
      chat.onSelectMessage(eventSaying(chat, 'Mine'));
      await settle(tester);
      expect(find.byTooltip(l10n.edit), findsOneWidget);

      // The bridge now says the room only deletes, while the message is
      // still selected.
      declare(xboxFeatures);
      await settle(tester);
      expect(find.byTooltip(l10n.edit), findsNothing);
      expect(find.byTooltip(l10n.undoSend), findsOneWidget);

      chat.clearSelectedEvents();
      await settle(tester);
      await openMenu(tester, 'Mine');
      expect(row(l10n.reply), findsNothing);
      expect(row(l10n.edit), findsNothing);
      expect(row(l10n.undoSend), findsOneWidget);
      expect(pill, findsNothing);
      await closeMenu(tester);

      // And back.
      declare(telegramDmFeatures);
      await settle(tester);
      await openMenu(tester, 'Mine');
      expect(row(l10n.reply), findsOneWidget);
      expect(row(l10n.edit), findsOneWidget);
      expect(pill, findsOneWidget);
    });

    testWidgets('the open attachment panel gains Poll when the bridge '
        'starts taking polls', (tester) async {
      PlatformInfos.debugOperatingSystem = 'android';
      await open(tester, features: telegramDmFeatures);
      await tester.tap(find.byKey(const ValueKey('composer-attach')));
      await settle(tester);
      final l10n = l10nOf(tester);
      expect(find.bySemanticsLabel(l10n.poll), findsNothing);
      declare(telegramGroupFeatures);
      await settle(tester);
      expect(find.bySemanticsLabel(l10n.poll), findsOneWidget);
      // The chat takes state changes at most once a second.
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
