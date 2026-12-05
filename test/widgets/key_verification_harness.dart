// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/key_verification/key_verification_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../utils/message_search/search_test_client.dart';

/// This device's request to all of the account's other devices.
class FakeOwnRequest extends Fake implements KeyVerification {
  FakeOwnRequest(this.client);

  @override
  final Client client;
  @override
  String get userId => client.userID!;
  @override
  String? get deviceId => '*';
  @override
  KeyVerificationState state = KeyVerificationState.waitingAccept;
  @override
  void Function()? onUpdate;
  @override
  String? canceledCode;

  @override
  Future<void> cancel([String code = 'm.unknown', bool quiet = false]) async {
    canceledCode = code;
    state = KeyVerificationState.error;
    onUpdate?.call();
  }
}

/// One of the account's devices. [confirmed] stands for its keys chaining to
/// the account's master key, which the SDK checks with signatures.
class FakeDevice extends Fake implements DeviceKeys {
  FakeDevice(
    this.deviceId, {
    this.deviceDisplayName,
    this.confirmed = true,
    this.blocked = false,
  });

  @override
  final String deviceId;
  @override
  final String? deviceDisplayName;
  final bool confirmed;
  @override
  final bool blocked;

  @override
  bool hasValidSignatureChain({
    bool verifiedOnly = true,
    Set<String>? visited,
    Set<String>? onlyValidateUserIds,
    bool verifiedByTheirMasterKey = false,
  }) => confirmed && verifiedByTheirMasterKey;
}

/// A logged-in client whose account has [devices], disposed after the test.
Future<Client> clientWithDevices(
  WidgetTester tester,
  List<FakeDevice> devices,
) async {
  final client = await tester.runAsync(createSearchTestClient) as Client;
  addTearDown(() => tester.runAsync(client.dispose));
  // Marked current, so the client's key refresh leaves it alone instead of
  // replacing it with the fake server's devices.
  client.userDeviceKeys[client.userID!] = DeviceKeysList(client.userID!, client)
    ..deviceKeys = {for (final device in devices) device.deviceId: device}
    ..outdated = false;
  return client;
}

/// Runs page transitions to their end. The waiting spinner never stops, so
/// pumpAndSettle would wait forever.
Future<void> verificationFrames(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Opens the waiting page for this device's request on a 360 by 800 phone,
/// with [devices] as the account's devices. With [boundary], the app sits
/// in a RepaintBoundary under that key and uses Seam's light theme, for
/// rendering to an image.
Future<FakeOwnRequest> openOwnRequest(
  WidgetTester tester,
  List<FakeDevice> devices, {
  VoidCallback? onUseRecoveryKey,
  Key? boundary,
}) async {
  final client = await clientWithDevices(tester, devices);
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final Widget app = Builder(
    builder: (context) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: boundary == null
          ? null
          : FluffyThemes.buildTheme(context, Brightness.light),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: const Scaffold(body: Text('home')),
    ),
  );
  await tester.pumpWidget(
    boundary == null ? app : RepaintBoundary(key: boundary, child: app),
  );
  // The localizations load before anything under them builds.
  for (var i = 0; i < 40 && find.text('home').evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  final request = FakeOwnRequest(client);
  unawaited(
    KeyVerificationDialog(
      request: request,
      onUseRecoveryKey: onUseRecoveryKey,
    ).show(navigator.context),
  );
  await verificationFrames(tester);
  // The server's device list, for when each was last seen.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  await verificationFrames(tester);
  expect(
    client.userDeviceKeys[client.userID!]!.deviceKeys.keys,
    devices.map((device) => device.deviceId),
    reason: 'the injected devices are still the account\'s',
  );
  return request;
}
