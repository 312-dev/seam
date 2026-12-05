// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the chat list on a Pixel 10 in the dark theme with What's new
// showing to build/banner_top_gap/<STAGE>.png, STAGE (before or after)
// naming the code being rendered. Asserts nothing; the layout itself is
// checked in test/pages/chat_list/banner_top_gap_test.dart.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/banner_top_gap';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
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
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    client = await setUpFakeChatList('banner top gap render');
    addFakeChat(client, '!grp:x', 'Squad Goals');
    addFakeChat(
      client,
      '!dm:x',
      'Payton Adams',
      partner: '@payton:x',
      lastMessageTime: DateTime(2025),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  testWidgets('render', (tester) async {
    const dpr = 2.625;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(1080, 2410);
    tester.view.padding = const FakeViewPadding(top: 170);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client, brightness: Brightness.dark);
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      ReleaseNote(
        version: '2.13.0',
        date: DateTime(2026, 12),
        summary:
            'Pick photos right in the chat, choose which address you send '
            'from, and see sharper profile pictures.',
        sections: const [],
      ),
    ]);
    await tester.pumpAndSettle();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: find.byType(ChatList),
            matching: find.byType(RepaintBoundary),
          )
          .last,
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      Directory(_out).createSync(recursive: true);
      File('$_out/$_stage.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });

    await finishFakeChatList(tester, client);
  });
}
