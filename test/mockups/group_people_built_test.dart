// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders "Add a chat" over Squad Goals, dark, on a phone, to
// build/group_people/, with Grayson's two Xbox groups and Drew's chats
// linked: 1_suggested.png, the Xbox groups suggested for the people in
// common; 2_confirm.png, the question tapping Add asks, saying who is in
// both and who is not.
//
//   flutter test test/mockups/group_people_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../widgets/join_chat_harness.dart';

const _out = 'build/group_people';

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

  testWidgets('suggested by people, asked with who differs', (tester) async {
    await fix.squadAndXbox(twice: true, linked: true);
    const shot = ValueKey('shot');
    await fix.open(tester, room: '!squad:x', boundary: shot);
    await fix.tapPlus(tester);

    Future<void> save(String name) async {
      // pumpAndSettle times out with this chat open; settle in fixed steps.
      await fix.settle(tester);
      await tester.pump(const Duration(seconds: 1));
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

    await save('1_suggested');
    await tester.tap(find.text('Add'));
    await fix.settle(tester);
    await save('2_confirm');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
