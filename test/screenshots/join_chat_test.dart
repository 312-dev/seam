// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Renders the sheet that joins a chat to the open one, dark theme, to PNG
// files under build/join_chat:
//
//   flutter test test/screenshots/join_chat_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../widgets/join_chat_harness.dart';

final _out = Directory('build/join_chat');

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
    await tester.pump(const Duration(seconds: 1));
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

  Future<JoinFixture> setUp(WidgetTester tester) async {
    final fix = (await tester.runAsync(JoinFixture.create))!;
    addTearDown(() => tearDownFakeChatList(fix.client));
    fix.addNicksSms();
    return fix;
  }

  testWidgets('suggested, search and confirm', (tester) async {
    final fix = await setUp(tester);
    await fix.open(tester, boundary: key);
    await fix.tapPlus(tester);
    await capture(tester, 'suggested');
    await fix.search(tester, 'shadow');
    await capture(tester, 'search');
    await tester.tap(find.text('Add'));
    await fix.settle(tester);
    await capture(tester, 'confirm');
  });

  testWidgets('wide', (tester) async {
    final fix = await setUp(tester);
    await fix.open(tester, size: const Size(1280, 800), boundary: key);
    await fix.tapPlus(tester);
    await fix.search(tester, 'shadow');
    await capture(tester, 'wide');
  });
}
