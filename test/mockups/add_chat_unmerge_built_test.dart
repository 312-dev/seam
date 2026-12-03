// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders "Add a chat" over Nick's chat, dark, on a phone, to
// build/add_chat_unmerge/: 1_greyed.png, a search that finds only a merged
// contact with two Xbox chats; 2_confirm.png, the question tapping it asks;
// 3_unmerged.png, the list once it is unmerged.
//
//   flutter test test/mockups/add_chat_unmerge_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../widgets/join_chat_harness.dart';

const _out = 'build/add_chat_unmerge';

void main() {
  late JoinFixture fix;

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

  setUp(() async => fix = await JoinFixture.create());
  tearDown(() => tearDownFakeChatList(fix.client));

  testWidgets('greyed, asked, unmerged', (tester) async {
    final drew = fix.add(
      '!drewxb:x',
      'Drewster2461',
      'Xbox',
      partner: '@xbox_drew:x',
    );
    final runner = fix.add(
      '!runner:x',
      'runnerkid777',
      'Xbox',
      partner: '@xbox_runner:x',
    );
    final jackets = fix.add(
      '!jackets:x',
      'yelowjackets',
      'Xbox',
      partner: '@xbox_jackets:x',
    );
    await fix.store.merge([drew.id, runner.id, jackets.id]);
    await fix.store.loaded;
    const shot = ValueKey('shot');
    await fix.open(tester, boundary: shot);
    await fix.tapPlus(tester);
    await fix.search(tester, 'yelowjacke');

    Future<void> save(String name) async {
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(shot),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$_out/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    await save('1_greyed');
    await tester.tap(find.text('Has two Xbox chats'));
    await fix.settle(tester);
    await save('2_confirm');
    await fix.tapText(tester, 'Unmerge');
    await save('3_unmerged');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
