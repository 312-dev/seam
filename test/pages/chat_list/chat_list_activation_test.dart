// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/windows_activation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
