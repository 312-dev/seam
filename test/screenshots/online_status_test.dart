// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Renders the online status in a chat's header and in the contact's sheet,
// dark theme at phone size, to PNG files under build/online_status:
//
//   flutter test test/screenshots/online_status_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../widgets/online_status_harness.dart';

final _out = Directory('build/online_status');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _out.createSync(recursive: true);
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await iconLoader.load();
    }
  });

  final key = GlobalKey();

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  const online = PresenceType.online;
  for (final (file, type, status, choice, sendVia, name, scrolled) in [
    ('online', online, null, null, '!xbox:x', 'Sam Example', true),
    ('online_flat', online, null, null, '!xbox:x', 'Sam Example', false),
    (
      'away',
      PresenceType.unavailable,
      null,
      null,
      '!xbox:x',
      'Sam Example',
      true,
    ),
    ('playing', online, 'Halo Infinite', null, '!xbox:x', 'Sam Example', true),
    (
      'playing_long',
      online,
      'The Elder Scrolls V: Skyrim Special Edition Anniversary Upgrade',
      null,
      '!xbox:x',
      'Samantha Alexandra Example-Featherstone',
      true,
    ),
    ('pinned', online, null, '!xbox:x', '!imsg:x', 'Sam Example', true),
    (
      'pinned_playing',
      online,
      'Halo Infinite',
      '!xbox:x',
      '!imsg:x',
      'Sam Example',
      true,
    ),
    (
      'offline',
      PresenceType.offline,
      null,
      null,
      '!xbox:x',
      'Sam Example',
      true,
    ),
    ('hidden', online, null, 'hidden', '!xbox:x', 'Sam Example', true),
    ('not_supported', online, null, null, '!imsg:x', 'Sam Example', true),
  ]) {
    testWidgets('header $file', (tester) async {
      final sam = (await tester.runAsync(
        () => OnlineStatusFixture.create(name: name),
      ))!;
      addTearDown(() => tearDownFakeChatList(sam.client));
      for (final room in [sam.imessage, sam.xbox]) {
        room.setMessages([
          for (var i = 0; i < (scrolled ? 30 : 2); i++) 'message $i',
        ], partner: room.directChatMatrixID!);
      }
      sam.link(onlineStatus: choice, sendVia: sendVia);
      sam.setPresence(type, status: status);
      await sam.show(
        tester,
        RepaintBoundary(
          key: key,
          child: const ChatPage(roomId: '!imsg:x', contactId: 'c_1'),
        ),
      );
      await capture(tester, 'header_$file');
    });
  }

  testWidgets('header single room', (tester) async {
    final sam = (await tester.runAsync(OnlineStatusFixture.create))!;
    addTearDown(() => tearDownFakeChatList(sam.client));
    sam.link();
    sam.setPresence(online);
    await sam.show(
      tester,
      RepaintBoundary(
        key: key,
        child: const ChatPage(roomId: '!xbox:x'),
      ),
    );
    await capture(tester, 'header_single_room');
  });

  for (final choice in [null, '!xbox:x']) {
    testWidgets('manage sheet $choice', (tester) async {
      final sam = (await tester.runAsync(OnlineStatusFixture.create))!;
      addTearDown(() => tearDownFakeChatList(sam.client));
      sam.link(onlineStatus: choice);
      await sam.show(
        tester,
        RepaintBoundary(
          key: key,
          child: const ManageMergedContactSheet(contactId: 'c_1'),
        ),
      );
      tester.view.physicalSize = const Size(411 * 2, 1100 * 2);
      await sam.settle(tester);
      await capture(
        tester,
        choice == null ? 'manage_default' : 'manage_pinned',
      );
    });
  }
}
