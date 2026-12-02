// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/pages/new_private_chat/compose_widgets.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/windows_activation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('chat list activation test');
    addFakeChat(client, '!dm:x', 'Harrison Young', partner: '@harrison:x');
  });

  tearDown(() {
    WindowsActivation.reset();
    tearDownFakeChatList(client);
  });

  testWidgets('a matrix: link Seam was started with opens its chat', (
    tester,
  ) async {
    WindowsActivation.init(['matrix:roomid/dm:x']);
    await pumpFakeChatList(tester, client);
    expect(find.text('opened !dm:x'), findsOneWidget);
    await finishFakeChatList(tester, client);
  }, skip: !Platform.isWindows);

  testWidgets('a matrix: link a second launch forwards opens its chat', (
    tester,
  ) async {
    WindowsActivation.init([]);
    await pumpFakeChatList(tester, client);
    expect(find.text('opened !dm:x'), findsNothing);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      WindowsActivation.channelName,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(
          'arguments',
          Uint8List.fromList([...utf8.encode('matrix:roomid/dm:x'), 0]),
        ),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('opened !dm:x'), findsOneWidget);
    await finishFakeChatList(tester, client);
  }, skip: !Platform.isWindows);

  testWidgets(
    'a share a second launch forwards opens the share sheet over the chat '
    'list',
    (tester) async {
      const link = 'https://chicago.eater.com/ramen';
      WindowsActivation.init([]);
      await pumpFakeChatList(tester, client);
      expect(find.byType(NewPrivateChat), findsNothing);

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        WindowsActivation.channelName,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(
            'arguments',
            Uint8List.fromList([
              ...utf8.encode('${SharedArguments.link}$link'),
              0,
            ]),
          ),
        ),
        (_) {},
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final dialog = find.byType(Dialog);
      expect(
        find.descendant(of: dialog, matching: find.byType(NewPrivateChat)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.descendant(of: dialog, matching: find.byType(ComposeBar)),
          matching: find.text(link),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('share-sheet-close')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(dialog, findsNothing);
      await finishFakeChatList(tester, client);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    skip: !Platform.isWindows,
  );
}
