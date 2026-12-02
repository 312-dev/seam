// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('chat.fluffy.fluffychat/media_picker');
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function(MethodCall call) handler) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call);
          return handler(call);
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    PlatformInfos.debugOperatingSystem = null;
  });

  test('Android and iOS answer the channel; other platforms have none', () {
    for (final os in ['android', 'ios']) {
      PlatformInfos.debugOperatingSystem = os;
      expect(EarlyMediaPicker.instance, isNotNull, reason: os);
    }
    for (final os in ['macos', 'windows', 'linux']) {
      PlatformInfos.debugOperatingSystem = os;
      expect(EarlyMediaPicker.instance, isNull, reason: os);
    }
  });

  test('the owner goes with pick and takeLost', () async {
    answer((_) async => <Object?>[]);
    final picker = ChannelEarlyMediaPicker();
    await picker.pick(owner: 'u|room:!a');
    await picker.takeLost(owner: 'u|room:!a');
    expect(calls.map((c) => c.method), ['pick', 'takeLost']);
    expect(calls.map((c) => (c.arguments as Map)['owner']), [
      'u|room:!a',
      'u|room:!a',
    ]);
  });

  test('a picker that cannot open sends the caller to its fallback', () async {
    final picker = ChannelEarlyMediaPicker();
    for (final code in ['no_activity', 'launch_failed']) {
      answer((_) async => throw PlatformException(code: code));
      expect(await picker.pick(owner: 'x'), isNull, reason: code);
    }
  });

  test('a pick is the media the platform listed', () async {
    answer(
      (_) async => <Object?>[
        {
          'id': '1',
          'uri': 'content://media/1',
          'mimeType': 'video/mp4',
          'name': 'a.mp4',
          'size': 5,
        },
      ],
    );
    final picked = await ChannelEarlyMediaPicker().pick(owner: 'x');
    expect(picked!.single.name, 'a.mp4');
    expect(picked.single.size, 5);
  });

  test('the owner key tells accounts, contacts and rooms apart', () {
    String key({String? user = '@a:x', String? contact, String room = '!r'}) =>
        pickOwnerKey(userId: user, contactId: contact, roomId: room);
    expect(key(), isNot(key(user: '@b:x')));
    expect(key(), isNot(key(room: '!s')));
    expect(key(contact: 'c1', room: '!r'), key(contact: 'c1', room: '!s'));
    expect(key(contact: 'c1'), isNot(key(contact: 'c2')));
    expect(key(contact: 'c1'), isNot(key()));
  });
}
