// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/bootstrap/view_model/bootstrap_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'key_verification_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  testWidgets('lists exactly the devices the request went to', (tester) async {
    await openOwnRequest(tester, [
      // In the fake server's device list, last seen in September 2016.
      FakeDevice('QBUAZIFURK', deviceDisplayName: 'Seam android'),
      FakeDevice('NONAMEDEV'),
      FakeDevice(
        'WINDOWSDEV',
        deviceDisplayName: 'Seam windows',
        confirmed: false,
      ),
      FakeDevice('BLOCKEDDEV', deviceDisplayName: 'Old laptop', blocked: true),
      // This device.
      FakeDevice('ABCD1234', deviceDisplayName: 'This phone'),
    ], onUseRecoveryKey: () {});

    expect(find.text(l10n.openSeamOnOtherDevice), findsOneWidget);
    expect(find.text(l10n.openSeamOnOneOfTheseDevices), findsOneWidget);
    expect(find.text(l10n.waitingForReply), findsOneWidget);
    expect(find.text(l10n.verificationSentTo.toUpperCase()), findsOneWidget);
    expect(find.text('Seam android'), findsOneWidget);
    expect(find.text('NONAMEDEV'), findsOneWidget, reason: 'no name: its ID');
    expect(find.text('Seam windows'), findsNothing, reason: 'not confirmed');
    expect(find.text('Old laptop'), findsNothing, reason: 'blocked');
    expect(find.text('This phone'), findsNothing, reason: 'this device');
    expect(find.textContaining('2016'), findsOneWidget, reason: 'last seen');
    expect(find.text(l10n.notOneOfTheseDevices), findsOneWidget);
    expect(find.text(l10n.useYourRecoveryKeyInstead), findsOneWidget);
    expect(find.text(l10n.cancel), findsOneWidget);
  });

  testWidgets('the setup steps name the same devices', (tester) async {
    final client = await clientWithDevices(tester, [
      FakeDevice('QBUAZIFURK', deviceDisplayName: 'Seam android'),
      FakeDevice(
        'WINDOWSDEV',
        deviceDisplayName: 'Seam windows',
        confirmed: false,
      ),
      FakeDevice('BLOCKEDDEV', deviceDisplayName: 'Old laptop', blocked: true),
      FakeDevice('ABCD1234', deviceDisplayName: 'This phone'),
    ]);
    final devices = await tester.runAsync(
      () => BootstrapCrypto(client).confirmedDevices(),
    );
    expect(devices!.map((device) => device.deviceId), ['QBUAZIFURK']);
  });

  testWidgets('with no device to ask, the recovery key comes first', (
    tester,
  ) async {
    await openOwnRequest(tester, [
      FakeDevice(
        'WINDOWSDEV',
        deviceDisplayName: 'Seam windows',
        confirmed: false,
      ),
    ], onUseRecoveryKey: () {});

    expect(find.text(l10n.noDeviceCanConfirmYet), findsOneWidget);
    expect(find.text(l10n.verificationSentTo.toUpperCase()), findsNothing);
    expect(find.text(l10n.waitingForReply), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.widgetWithText(FilledButton, l10n.useYourRecoveryKeyInstead),
      findsOneWidget,
    );
  });

  testWidgets('the recovery key button leaves for recovery key entry', (
    tester,
  ) async {
    late FakeOwnRequest request;
    var opened = 0;
    request = await openOwnRequest(
      tester,
      [FakeDevice('QBUAZIFURK', deviceDisplayName: 'Seam android')],
      onUseRecoveryKey: () {
        opened++;
        // As the setup steps do: entering the key withdraws the request.
        request.cancel();
      },
    );

    await tester.tap(find.text(l10n.useYourRecoveryKeyInstead));
    await tester.pump();
    expect(opened, 1);
    expect(find.text(l10n.verificationStoppedTitle), findsNothing);
    await verificationFrames(tester);
    expect(find.text('home'), findsOneWidget);
    expect(find.text(l10n.openSeamOnOtherDevice), findsNothing);
  });
}
