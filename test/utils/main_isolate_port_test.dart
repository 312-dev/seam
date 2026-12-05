// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:isolate';
import 'dart:ui';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where a notification button's press goes: to the app's own isolate when
/// it is there, and on iOS also when it is only about to be, because a
/// press that launches the app starts both isolates at once.
void main() {
  final ports = <ReceivePort>[];

  SendPort register() {
    final port = ReceivePort();
    ports.add(port);
    IsolateNameServer.registerPortWithName(
      port.sendPort,
      AppConfig.mainIsolatePortName,
    );
    return port.sendPort;
  }

  tearDown(() {
    IsolateNameServer.removePortNameMapping(AppConfig.mainIsolatePortName);
    for (final port in ports) {
      port.close();
    }
    ports.clear();
  });

  test('the app that runs is found at once', () async {
    final app = register();
    expect(await mainIsolatePort(wait: false), app);
    expect(await mainIsolatePort(wait: true), app);
  });

  test('without waiting, an app that is not there yet is not found', () async {
    expect(await mainIsolatePort(wait: false), isNull);
  });

  test('waiting finds the app that starts a moment later', () async {
    late SendPort app;
    Future<void>.delayed(
      const Duration(milliseconds: 120),
      () => app = register(),
    );
    final found = await mainIsolatePort(
      wait: true,
      timeout: const Duration(seconds: 2),
      interval: const Duration(milliseconds: 10),
    );
    expect(found, isNotNull);
    expect(found, app);
  });

  test('waiting gives up when the app never starts', () async {
    final watch = Stopwatch()..start();
    final found = await mainIsolatePort(
      wait: true,
      timeout: const Duration(milliseconds: 150),
      interval: const Duration(milliseconds: 10),
    );
    expect(found, isNull);
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(150));
  });
}
