// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' as ui;

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

/// The online status in a chat's header: a dot on the avatar and a line
/// under the title, and nothing of it in the chat list.
void main() {
  late OnlineStatusFixture sam;

  setUp(() async => sam = await OnlineStatusFixture.create());
  tearDown(() => tearDownFakeChatList(sam.client));

  final xboxChip = find.byKey(const ValueKey('network-!xbox:x'));
  final imessageChip = find.byKey(const ValueKey('network-!imsg:x'));

  Future<void> openMerged(WidgetTester tester) =>
      sam.show(tester, const ChatPage(roomId: '!imsg:x', contactId: 'c_1'));

  /// Picks the network of [chip] in the app bar's network menu.
  Future<void> tapChip(WidgetTester tester, Finder chip) async {
    await tester.tap(find.byKey(const ValueKey('network-menu-button')));
    await sam.settle(tester);
    await tester.tap(chip);
    await sam.settle(tester);
    // The wait before looking for merge suggestions after the change.
    await tester.pump(const Duration(seconds: 4));
  }

  /// The parts of the line under the title.
  Finder parts() => find.descendant(
    of: find.byType(OnlineStatusLine),
    matching: find.byType(RichText),
  );

  /// The line under the title, or null without one.
  String? line(WidgetTester tester) => parts().evaluate().isEmpty
      ? null
      : tester
            .widgetList<RichText>(parts())
            .map((part) => part.text.toPlainText())
            .join();

  void expectStatus(WidgetTester tester, String? text, Color? color) {
    expect(line(tester), text);
    expect(dotColor(tester), color);
  }

  testWidgets('is automatic, named on a network other than its own', (
    tester,
  ) async {
    sam.link();
    sam.setPresence(PresenceType.offline);
    await openMerged(tester);
    expectStatus(tester, null, null);
    final title = find.descendant(
      of: find.byType(ChatAppBarTitle),
      matching: find.text('Sam Example'),
    );
    final bar = tester.getCenter(find.byType(ChatAppBarTitle)).dy;
    expect(tester.getCenter(title).dy, moreOrLessEquals(bar, epsilon: 1));

    sam.setPresence(PresenceType.online);
    await sam.settle(tester);
    expectStatus(tester, 'Online on Xbox', Colors.green);
    expect(tester.getCenter(title).dy, lessThan(bar - 4));

    await tapChip(tester, xboxChip);
    expectStatus(tester, 'Online', Colors.green);
    await tapChip(tester, imessageChip);
    expectStatus(tester, 'Online on Xbox', Colors.green);
  });

  testWidgets('of several networks the one providing a status, as it changes', (
    tester,
  ) async {
    sam.addChat('!xbox2:x', 'SamPlays', '@xbox_43:x', 'Xbox');
    sam.link(rooms: ['!imsg:x', '!xbox:x', '!xbox2:x']);
    await openMerged(tester);
    expectStatus(tester, null, null);
    Future<void> set(PresenceType type, String user, [String? game]) async {
      sam.setPresence(type, user: user, status: game);
      await sam.settle(tester);
    }

    await set(PresenceType.unavailable, '@xbox_42:x');
    expectStatus(tester, 'Away on Xbox', Colors.orange);
    await set(PresenceType.online, '@xbox_43:x', 'Halo');
    expectStatus(tester, 'Playing Halo on Xbox', Colors.green);
    await set(PresenceType.online, '@xbox_42:x', 'Forza');
    expectStatus(tester, 'Playing Forza on Xbox', Colors.green);
    await set(PresenceType.offline, '@xbox_42:x');
    expectStatus(tester, 'Playing Halo on Xbox', Colors.green);
    await set(PresenceType.offline, '@xbox_43:x');
    expectStatus(tester, null, null);
  });

  testWidgets('follows the network of the message being answered', (
    tester,
  ) async {
    sam.link();
    sam.setPresence(PresenceType.online);
    await openMerged(tester);
    expectStatus(tester, 'Online on Xbox', Colors.green);
    final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
    chat.replyAction(
      replyTo: Event(
        content: {'msgtype': 'm.text', 'body': 'gg'},
        type: EventTypes.Message,
        eventId: r'$gg',
        senderId: OnlineStatusFixture.ghost,
        originServerTs: DateTime(2026),
        room: sam.xbox,
      ),
    );
    await sam.settle(tester);
    expectStatus(tester, 'Online', Colors.green);
  });

  testWidgets('online, away, playing and offline as they come in', (
    tester,
  ) async {
    sam.link(sendVia: '!xbox:x');
    await openMerged(tester);
    expectStatus(tester, null, null);
    for (final (type, status, text, color) in [
      (PresenceType.online, null, 'Online', Colors.green),
      (PresenceType.unavailable, null, 'Away', Colors.orange),
      (
        PresenceType.online,
        'Halo\nInfinite',
        'Playing Halo Infinite',
        Colors.green,
      ),
      (PresenceType.unavailable, 'Halo', 'Away', Colors.orange),
      (PresenceType.online, '', 'Online', Colors.green),
      (PresenceType.offline, null, null, null),
    ]) {
      sam.setPresence(type, status: status);
      await sam.settle(tester);
      expectStatus(tester, text, color);
    }
  });

  testWidgets('a pinned network says where the status is from', (tester) async {
    sam.link(onlineStatus: '!xbox:x');
    sam.setPresence(PresenceType.online);
    await openMerged(tester);
    expectStatus(tester, 'Online on Xbox', Colors.green);
    sam.setPresence(PresenceType.unavailable);
    await sam.settle(tester);
    expectStatus(tester, 'Away on Xbox', Colors.orange);
    sam.setPresence(PresenceType.online, status: 'Halo');
    await sam.settle(tester);
    expectStatus(tester, 'Playing Halo on Xbox', Colors.green);
    await tapChip(tester, xboxChip);
    expectStatus(tester, 'Playing Halo', Colors.green);
    sam.setPresence(PresenceType.offline);
    await sam.settle(tester);
    expectStatus(tester, null, null);
  });

  testWidgets('hidden shows none, and a choice shows at once', (tester) async {
    sam.link(onlineStatus: 'hidden', sendVia: '!xbox:x');
    sam.setPresence(PresenceType.online);
    await openMerged(tester);
    expectStatus(tester, null, null);
    final store = MergedContactsStore.forClient(sam.client);
    await tester.runAsync(() => store.setOnlineStatus('c_1', null));
    await sam.settle(tester);
    expectStatus(tester, 'Online', Colors.green);
    await tester.runAsync(() => store.setOnlineStatus('c_1', 'hidden'));
    await sam.settle(tester);
    expectStatus(tester, null, null);
  });

  testWidgets('a chat that is not linked shows its own', (tester) async {
    sam.setPresence(PresenceType.online);
    await sam.show(tester, const ChatPage(roomId: '!xbox:x'));
    expectStatus(tester, 'Online', Colors.green);
  });

  testWidgets('an iMessage chat shows none, whatever its presence', (
    tester,
  ) async {
    sam.setPresence(
      PresenceType.online,
      user: '@imessage_tel=3a+15555550123:x',
    );
    await sam.show(tester, const ChatPage(roomId: '!imsg:x'));
    expectStatus(tester, null, null);
  });

  testWidgets('a group shows its members and no status', (tester) async {
    sam.addChat('!grp:x', 'Squad', null, 'Xbox');
    sam.setPresence(PresenceType.online, user: '@someone:x');
    await sam.show(tester, const ChatPage(roomId: '!grp:x'));
    expect(find.byType(GroupMembersLine), findsOneWidget);
    expectStatus(tester, null, null);
  });

  testWidgets('a linked chat shown alone keeps its network line, with the '
      'dot', (tester) async {
    sam.link();
    sam.setPresence(PresenceType.online);
    await sam.show(tester, const ChatPage(roomId: '!xbox:x'));
    expect(find.byType(OnlineStatusLine), findsNothing);
    expect(
      find.descendant(
        of: find.byType(ChatAppBarTitle),
        matching: find.text('Xbox'),
      ),
      findsOneWidget,
    );
    expect(dotColor(tester), Colors.green);
  });

  testWidgets('a long game takes one line', (tester) async {
    sam.link(sendVia: '!xbox:x');
    sam.setPresence(PresenceType.online, status: 'Halo ' * 40);
    await openMerged(tester);
    expect(parts(), findsOneWidget);
    expect(tester.getSize(parts()).height, lessThan(20));
    final text = tester.widget<RichText>(parts());
    expect(text.overflow, TextOverflow.ellipsis);
    expect(text.text.style?.fontSize, 11);
    expect(tester.takeException(), isNull);
  });

  for (final (scale, rtl) in [(1.0, false), (2.0, false), (1.0, true)]) {
    testWidgets('a game elsewhere is cut off before its network, text scale '
        '$scale${rtl ? ', right to left' : ''}', (tester) async {
      await loadAppFonts();
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const long =
          'The Elder Scrolls V: Skyrim Special Edition Anniversary Upgrade';
      sam.link();
      sam.setPresence(PresenceType.online, status: 'Halo Infinite');
      await sam.show(
        tester,
        Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: const ChatPage(roomId: '!imsg:x', contactId: 'c_1'),
        ),
      );
      expect(find.byKey(const ValueKey('network-menu-button')), findsOneWidget);
      RenderParagraph part(int index) =>
          tester.renderObject<RenderParagraph>(parts().at(index));
      void expectFixedPartsWhole(String game) {
        expect(line(tester), 'Playing $game on Xbox');
        expect(parts(), findsNWidgets(3));
        for (final index in [0, 2]) {
          expect(part(index).didExceedMaxLines, isFalse);
          expect(
            part(index).size.width,
            moreOrLessEquals(
              part(index).getMaxIntrinsicWidth(double.infinity),
              epsilon: 1,
            ),
          );
        }
      }

      expectFixedPartsWhole('Halo Infinite');
      sam.setPresence(PresenceType.online, status: long);
      await sam.settle(tester);
      expectFixedPartsWhole(long);
      expect(part(1).didExceedMaxLines, isTrue);
      final game = tester.getRect(parts().at(1));
      final network = tester.getRect(parts().at(2));
      final whole = tester.getRect(find.byType(OnlineStatusLine));
      if (rtl) {
        expect(network.right, moreOrLessEquals(game.left, epsilon: 1));
        expect(network.left, greaterThanOrEqualTo(whole.left - 1));
      } else {
        expect(game.right, moreOrLessEquals(network.left, epsilon: 1));
        expect(network.right, lessThanOrEqualTo(whole.right + 1));
      }
      expect(
        find.bySemanticsLabel(RegExp('Sam Example\nPlaying $long on Xbox\$')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('a line whose fixed parts do not fit is cut off at its end', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 60,
            child: OnlineStatusLine((
              start: 'Playing ',
              game: 'Halo',
              end: ' on Some Network',
            )),
          ),
        ),
      ),
    );
    expect(parts(), findsOneWidget);
    expect(line(tester), 'Playing Halo on Some Network');
    expect(
      tester.renderObject<RenderParagraph>(parts()).didExceedMaxLines,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the title moves rather than jumps', (tester) async {
    sam.link(sendVia: '!xbox:x');
    await openMerged(tester);
    final size = find.byType(OnlineStatusLine);
    expect(tester.getSize(size).height, 0);
    sam.setPresence(PresenceType.online);
    await tester.idle();
    await tester.pump();
    final heights = <double>[];
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      heights.add(tester.getSize(size).height);
    }
    await tester.pump(const Duration(milliseconds: 60));
    final full = tester.getSize(size).height;
    expect(heights.first, inExclusiveRange(0, full));
    expect(heights, orderedEquals([...heights]..sort()));
  });

  testWidgets('a screen reader hears the line, and no extra stop', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    sam.link(sendVia: '!xbox:x');
    await openMerged(tester);
    int stops() {
      var count = 0;
      void visit(SemanticsNode node) {
        count++;
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      return count;
    }

    final before = stops();
    sam.setPresence(PresenceType.online);
    await sam.settle(tester);
    expect(
      find.bySemanticsLabel(RegExp('Sam Example\nOnline')),
      findsOneWidget,
    );
    expect(stops(), before);
    semantics.dispose();
  });

  testWidgets('the avatar flies to the details without the dot', (
    tester,
  ) async {
    sam.link(sendVia: '!xbox:x');
    sam.setPresence(PresenceType.online);
    await openMerged(tester);
    final hero = find.descendant(
      of: find.byType(ChatAppBarTitle),
      matching: find.byType(Hero),
    );
    expect(hero, findsOneWidget);
    expect(
      find.descendant(of: hero, matching: find.byType(PresenceDot)),
      findsNothing,
    );
    final context = tester.element(find.byType(ChatAppBarTitle));
    GoRouter.of(context).push('/details');
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);
    }
    await sam.settle(tester);
    GoRouter.of(context).pop();
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);
    }
    await sam.settle(tester);
    expectStatus(tester, 'Online', Colors.green);
  });

  testWidgets('the ring around the dot is what is behind the avatar', (
    tester,
  ) async {
    const behind = Color(0xFF123456);
    const avatar = Color(0xFFFF00FF);
    final key = GlobalKey();
    Future<Color Function(double x, double y)> paint(Color? dot) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: ColoredBox(
              color: behind,
              child: Align(
                alignment: Alignment.topLeft,
                child: PresenceDot(
                  color: dot,
                  child: const ColoredBox(
                    color: avatar,
                    child: SizedBox.square(dimension: 32),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = (await tester.runAsync(
        () => tester
            .renderObject<RenderRepaintBoundary>(find.byKey(key))
            .toImage(pixelRatio: 4),
      ))!;
      final bytes = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      return (x, y) {
        final at = ((y * 4).floor() * image.width + (x * 4).floor()) * 4;
        return Color.fromARGB(
          bytes.getUint8(at + 3),
          bytes.getUint8(at),
          bytes.getUint8(at + 1),
          bytes.getUint8(at + 2),
        );
      };
    }

    // The dot is centered 27 in, 5 in radius, in a ring 8 in radius.
    var at = await paint(Colors.green);
    expect(at(27, 27).toARGB32(), Colors.green.toARGB32());
    expect(at(27, 20.5).toARGB32(), behind.toARGB32());
    expect(at(27, 18).toARGB32(), avatar.toARGB32());
    expect(at(16, 16).toARGB32(), avatar.toARGB32());
    // None: the avatar is whole.
    at = await paint(null);
    expect(at(27, 27).toARGB32(), avatar.toARGB32());
    expect(at(27, 20.5).toARGB32(), avatar.toARGB32());
  });

  testWidgets('the chat list shows nothing of it', (tester) async {
    for (final choice in [null, '!xbox:x']) {
      MergedContactsStore.disposeFor(sam.client);
      sam.link(sendVia: '!xbox:x', onlineStatus: choice);
      sam.setPresence(PresenceType.online, status: 'Halo');
      final contact = MergedContact.ofRoom(sam.client, '!xbox:x');
      await sam.show(
        tester,
        Scaffold(
          body: ListView(
            children: [
              ChatListItem(sam.xbox, contact: contact, onTap: () {}),
              ChatListItem(sam.xbox, onTap: () {}),
            ],
          ),
        ),
      );
      expect(find.byType(ChatListItem), findsNWidgets(2));
      expect(find.byType(PresenceBuilder), findsNothing);
      expect(find.byType(PresenceDot), findsNothing);
      expect(find.textContaining('Playing'), findsNothing);
      expect(find.textContaining('Online'), findsNothing);
    }
  });
}
