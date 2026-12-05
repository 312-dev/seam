// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the page this device shows while its request to the account's
// other devices waits, light, on a phone, to build/sent_to/:
// populated.png, with two devices the request went to (a third, not yet
// confirmed, is left out); empty.png, with no device to send it to.
//
//   flutter test test/mockups/sent_to_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/key_verification_harness.dart';

const _out = 'build/sent_to';
const _shot = ValueKey('shot');

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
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

  Future<void> save(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_shot),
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

  testWidgets('populated', (tester) async {
    await openOwnRequest(
      tester,
      [
        FakeDevice('QBUAZIFURK', deviceDisplayName: 'Seam android'),
        FakeDevice('NONAMEDEV'),
        FakeDevice(
          'WINDOWSDEV',
          deviceDisplayName: 'Seam windows',
          confirmed: false,
        ),
      ],
      onUseRecoveryKey: () {},
      boundary: _shot,
    );
    await save(tester, 'populated');
  });

  testWidgets('empty', (tester) async {
    await openOwnRequest(
      tester,
      [
        FakeDevice(
          'WINDOWSDEV',
          deviceDisplayName: 'Seam windows',
          confirmed: false,
        ),
      ],
      onUseRecoveryKey: () {},
      boundary: _shot,
    );
    await save(tester, 'empty');
  });
}
