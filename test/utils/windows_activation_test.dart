// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/windows_activation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// What the runner of a second launch sends: each argument in UTF-8,
/// followed by a zero byte.
Uint8List _copyData(List<String> arguments) => Uint8List.fromList([
  for (final argument in arguments) ...[...utf8.encode(argument), 0],
]);

Future<void> _forward(WidgetTester tester, List<String> arguments) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      WindowsActivation.channelName,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('arguments', _copyData(arguments)),
      ),
      (_) {},
    );

void main() {
  tearDown(WindowsActivation.reset);

  group('the matrix: link Windows starts Seam with', () {
    test('is found among the arguments', () {
      expect(
        matrixLinkFromArguments(['matrix:u/alice:example.org']),
        'matrix:u/alice:example.org',
      );
      expect(
        matrixLinkFromArguments([
          '--hidden',
          'matrix:roomid/abc:example.org?action=join',
        ]),
        'matrix:roomid/abc:example.org?action=join',
      );
    });

    test('is absent from what a toast or the startup task passes', () {
      expect(matrixLinkFromArguments([]), isNull);
      expect(matrixLinkFromArguments(['-ToastActivated']), isNull);
      expect(
        matrixLinkFromArguments(['-ToastActivated', '-Embedding']),
        isNull,
      );
      expect(matrixLinkFromArguments(['--hidden']), isNull);
      expect(matrixLinkFromArguments(['integration_test']), isNull);
      expect(matrixLinkFromArguments([r'C:\Users\a\file.txt']), isNull);
      expect(matrixLinkFromArguments(['https://matrix.to/#/@a:b']), isNull);
    });
  });

  test('the arguments a second launch forwards are read back', () {
    expect(argumentsFromCopyData(_copyData([])), isEmpty);
    expect(
      argumentsFromCopyData(_copyData(['matrix:u/zoë:example.org', '-x'])),
      ['matrix:u/zoë:example.org', '-x'],
    );
  });

  group('a link', () {
    testWidgets('Seam was started with waits for the chat list', (
      tester,
    ) async {
      WindowsActivation.init(['matrix:u/alice:example.org']);
      final opened = <String>[];
      WindowsActivation.attach(opened.add);
      expect(opened, ['matrix:u/alice:example.org']);

      // It is opened once, not again for the next chat list.
      final later = <String>[];
      WindowsActivation.attach(later.add);
      expect(later, isEmpty);
    });

    testWidgets('forwarded by a second launch opens in the running app', (
      tester,
    ) async {
      WindowsActivation.init([]);
      final opened = <String>[];
      WindowsActivation.attach(opened.add);
      await _forward(tester, ['matrix:r/room:example.org']);
      expect(opened, ['matrix:r/room:example.org']);

      // A second launch without a link only brings the window forward.
      await _forward(tester, []);
      await _forward(tester, ['-ToastActivated']);
      expect(opened, hasLength(1));
    });

    testWidgets('forwarded while no chat list shows waits for one', (
      tester,
    ) async {
      WindowsActivation.init([]);
      void first(String link) => fail('detached, yet opened $link');
      WindowsActivation.attach(first);
      WindowsActivation.detach(first);
      await _forward(tester, ['matrix:u/bob:example.org']);
      final opened = <String>[];
      WindowsActivation.attach(opened.add);
      expect(opened, ['matrix:u/bob:example.org']);
    });
  });

  group('a share from the Windows share sheet', () {
    (SharedMediaType, String, String?) described(SharedMediaFile file) =>
        (file.type, file.path, file.mimeType);

    test('is read from the arguments the runner adds', () {
      final shared = sharedMediaFromArguments([
        '-ToastActivated',
        '${SharedArguments.text}Dinner at 7?\nBring a jacket',
        '${SharedArguments.link}https://chicago.eater.com/ramen',
        '${SharedArguments.file}C:\\Users\\a\\Pictures\\ramen.JPG',
        '${SharedArguments.file}C:\\Users\\a\\Videos\\clip.mp4',
        '${SharedArguments.file}C:\\Users\\a\\notes.txt',
        '${SharedArguments.file}C:\\Users\\a\\archive',
        SharedArguments.unreadable,
      ]);
      expect(shared.map(described), [
        (SharedMediaType.text, 'Dinner at 7?\nBring a jacket', null),
        (SharedMediaType.url, 'https://chicago.eater.com/ramen', null),
        (
          SharedMediaType.image,
          'C:\\Users\\a\\Pictures\\ramen.JPG',
          'image/jpeg',
        ),
        (SharedMediaType.video, 'C:\\Users\\a\\Videos\\clip.mp4', 'video/mp4'),
        (SharedMediaType.file, 'C:\\Users\\a\\notes.txt', 'text/plain'),
        (SharedMediaType.file, 'C:\\Users\\a\\archive', null),
        (SharedMediaType.error, '', null),
      ]);
    });

    test('is absent from other launches', () {
      expect(sharedMediaFromArguments([]), isEmpty);
      expect(
        sharedMediaFromArguments([
          'matrix:u/alice:example.org',
          '--hidden',
          '-ToastActivated',
          r'C:\Users\a\file.txt',
        ]),
        isEmpty,
      );
    });

    testWidgets('Seam was started with waits for the chat list', (
      tester,
    ) async {
      WindowsActivation.init(['${SharedArguments.link}https://example.org']);
      final received = <List<SharedMediaFile>>[];
      WindowsActivation.attachShares(received.add);
      expect(received.map((files) => files.map(described)), [
        [(SharedMediaType.url, 'https://example.org', null)],
      ]);

      // It is received once, not again for the next chat list.
      final later = <List<SharedMediaFile>>[];
      WindowsActivation.attachShares(later.add);
      expect(later, isEmpty);
    });

    testWidgets('forwarded by a second launch reaches the running app', (
      tester,
    ) async {
      WindowsActivation.init([]);
      final received = <List<SharedMediaFile>>[];
      WindowsActivation.attachShares(received.add);
      final links = <String>[];
      WindowsActivation.attach(links.add);
      await _forward(tester, [
        '${SharedArguments.text}Look at this',
        '${SharedArguments.file}C:\\shared\\ramen.png',
      ]);
      expect(received.map((files) => files.map(described)), [
        [
          (SharedMediaType.text, 'Look at this', null),
          (SharedMediaType.image, 'C:\\shared\\ramen.png', 'image/png'),
        ],
      ]);
      // A share is no link to open.
      expect(links, isEmpty);

      // A second launch without a share only brings the window forward.
      await _forward(tester, []);
      await _forward(tester, ['matrix:u/bob:example.org']);
      expect(received, hasLength(1));
      expect(links, ['matrix:u/bob:example.org']);
    });

    testWidgets('forwarded while no chat list shows waits for one', (
      tester,
    ) async {
      WindowsActivation.init([]);
      void first(List<SharedMediaFile> files) => fail('detached, yet got it');
      WindowsActivation.attachShares(first);
      WindowsActivation.detachShares(first);
      await _forward(tester, ['${SharedArguments.text}hi']);
      final received = <List<SharedMediaFile>>[];
      WindowsActivation.attachShares(received.add);
      expect(received, hasLength(1));
    });
  });

  group('the Windows runner', () {
    String read(String name) => File('windows/runner/$name').readAsStringSync();

    test('forwards a second launch\'s arguments to the running app', () {
      final mainCpp = read('main.cpp');
      final window = read('flutter_window.cpp');
      expect(mainCpp, contains('ForwardArguments('));
      expect(mainCpp, contains('#include "activation.h"'));
      expect(window, contains('#include "activation.h"'));
      expect(window, contains('WM_COPYDATA'));
      expect(window, contains('kForwardedArgumentsTag'));
    });

    test('adds what the share sheet hands it to the arguments, before a '
        'second launch forwards them', () {
      final mainCpp = read('main.cpp');
      expect(mainCpp, contains('#include "share_target.h"'));
      final taken = mainCpp.indexOf('TakeSharedContent()');
      expect(taken, isNot(-1));
      expect(taken, lessThan(mainCpp.indexOf('ForwardArguments(')));
      expect(mainCpp, contains('ForwardArguments(running, arguments)'));
      expect(
        read('CMakeLists.txt'),
        contains('"share_target.cpp"'),
      );
    });

    test('names the arguments the app reads a share from', () {
      final shareTarget = read('share_target.cpp');
      for (final argument in [
        SharedArguments.text,
        SharedArguments.link,
        SharedArguments.file,
        SharedArguments.unreadable,
      ]) {
        expect(shareTarget, contains('"$argument"'));
      }
    });

    test('names the channel the app listens on', () {
      expect(
        read('activation.h'),
        contains('"${WindowsActivation.channelName}"'),
      );
    });
  });
}
