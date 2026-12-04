// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/mac_window_chrome.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The macOS window buttons float over the app's top left corner, so the
/// app's content starts below the band they take, and at the very top in
/// full screen, where the window reports no band.
void main() {
  const channel = MethodChannel('dev.threeonetwo.seam/window_chrome');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    MacWindowChrome.debugReset();
  });

  /// What the runner sends when the window enters or leaves full screen.
  Future<void> windowReports(double height) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall('changed', height)),
    (_) {},
  );

  /// The top padding the app's pages are given, as last built.
  late double topPadding;

  Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MacTitleBarInset(child: child!),
      home: Builder(
        builder: (context) {
          topPadding = MediaQuery.paddingOf(context).top;
          return Scaffold(appBar: AppBar(title: const Text('Chats')));
        },
      ),
    ),
  );

  testWidgets('a header starts below the window buttons', (tester) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'titleBarHeight' ? 28.0 : null,
    );
    await tester.runAsync(MacWindowChrome.init);
    await pumpApp(tester);

    // The bar's background runs to the top of the window; its title sits
    // below the band.
    expect(tester.getTopLeft(find.byType(AppBar)).dy, 0);
    expect(tester.getSize(find.byType(AppBar)).height, 28 + kToolbarHeight);
    expect(tester.getTopLeft(find.text('Chats')).dy, greaterThanOrEqualTo(28));
    expect(topPadding, 28);
  });

  testWidgets('full screen gives the band back, and leaving it takes it', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'titleBarHeight' ? 28.0 : null,
    );
    await tester.runAsync(MacWindowChrome.init);
    await pumpApp(tester);

    await windowReports(0);
    await tester.pump();
    expect(tester.getSize(find.byType(AppBar)).height, kToolbarHeight);
    expect(topPadding, 0);

    await windowReports(28);
    await tester.pump();
    expect(tester.getSize(find.byType(AppBar)).height, 28 + kToolbarHeight);
  });

  testWidgets('a window that reports nothing leaves the app as it is', (
    tester,
  ) async {
    // No handler: every platform but macOS.
    await pumpApp(tester);
    expect(tester.getSize(find.byType(AppBar)).height, kToolbarHeight);
    expect(topPadding, 0);
  });
}
