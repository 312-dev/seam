// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/key_verification/key_verification_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// This device's request to its other devices, still waiting for one.
class _OwnRequest extends Fake implements KeyVerification {
  _OwnRequest(this.client);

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

  /// What another of the account's devices, or this device's bootstrap,
  /// does when the request is settled some other way.
  void settledElsewhere() {
    canceledCode = 'm.accepted';
    state = KeyVerificationState.error;
    onUpdate?.call();
  }

  @override
  Future<void> cancel([String code = 'm.unknown', bool quiet = false]) async {
    canceledCode = code;
    state = KeyVerificationState.error;
    onUpdate?.call();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late L10n l10n;
  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  /// Runs page transitions to their end. The waiting page's spinner never
  /// stops, so pumpAndSettle would wait forever.
  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<NavigatorState> pumpApp(WidgetTester tester) async {
    client = await tester.runAsync(createSearchTestClient) as Client;
    addTearDown(() => tester.runAsync(() => client.dispose()));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: Text('home')),
      ),
    );
    // The localizations load before anything under them builds.
    for (var i = 0; i < 40 && find.text('home').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    return tester.state<NavigatorState>(find.byType(Navigator).first);
  }

  testWidgets(
    'a waiting request settled elsewhere closes its page, not the one on top',
    (tester) async {
      final navigator = await pumpApp(tester);
      final request = _OwnRequest(client);
      final context = navigator.context;
      unawaited(KeyVerificationDialog(request: request).show(context));
      await frames(tester);
      expect(find.text(l10n.openSeamOnOtherDevice), findsOneWidget);

      // The verification the other device started opens over it.
      unawaited(
        navigator.push(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('incoming')),
          ),
        ),
      );
      await frames(tester);

      request.settledElsewhere();
      await frames(tester);
      expect(find.text('incoming'), findsOneWidget);
      expect(
        find.text(l10n.openSeamOnOtherDevice, skipOffstage: false),
        findsNothing,
      );
      expect(
        find.text(l10n.verificationStoppedTitle, skipOffstage: false),
        findsNothing,
      );

      navigator.pop();
      await frames(tester);
      expect(find.text('home'), findsOneWidget);
    },
  );

  testWidgets('on top, a request settled elsewhere closes its page', (
    tester,
  ) async {
    final navigator = await pumpApp(tester);
    final request = _OwnRequest(client);
    unawaited(KeyVerificationDialog(request: request).show(navigator.context));
    await frames(tester);

    request.settledElsewhere();
    await frames(tester);
    expect(find.text('home'), findsOneWidget);
    expect(find.text(l10n.verificationStoppedTitle), findsNothing);
  });

  testWidgets('a request the user cancels still says it stopped', (
    tester,
  ) async {
    final navigator = await pumpApp(tester);
    final request = _OwnRequest(client);
    unawaited(KeyVerificationDialog(request: request).show(navigator.context));
    await frames(tester);

    await request.cancel('m.user');
    await frames(tester);
    expect(find.text(l10n.verificationStoppedTitle), findsOneWidget);
  });
}
