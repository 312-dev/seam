// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/self_update/macos_updater.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/widgets/mac_menu_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The Seam menu has Check for Updates… only in a build with an updater, and
/// the item starts a check.
///
/// [SelfUpdater.instance] picks its backend by the operating system the test
/// runs on, so each test hands the menu the macOS backend itself
/// ([SelfUpdater.debugInstance]), made over a channel that stands for the
/// build's native side.
void main() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SelfUpdater.debugReset();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(MacosUpdater.channel, null);
    SelfUpdater.debugReset();
  });

  /// The labels of the app menu's items, and the items themselves.
  Future<Map<String, PlatformMenuItem>> appMenu(WidgetTester tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MacMenuBar(router: router, child: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    final bar = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar));
    final menu = bar.menus.first as PlatformMenu;
    return {
      for (final group in menu.menus.whereType<PlatformMenuItemGroup>())
        for (final item in group.members)
          if (item is! PlatformProvidedMenuItem) item.label: item,
    };
  }

  /// Makes the menu's updater the macOS backend over the channel as it
  /// stands. The channel answers outside the test's fake clock when nothing
  /// handles it, hence runAsync.
  Future<void> useMacosBackend(WidgetTester tester) async {
    final updater = await tester.runAsync(MacosUpdater.create);
    SelfUpdater.debugInstance = updater!;
  }

  testWidgets('a build with Sparkle has the item, and it starts a check', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    messenger.setMockMethodCallHandler(MacosUpdater.channel, (call) async {
      calls.add(call.method);
      return call.method == 'isAvailable' ? true : null;
    });
    await useMacosBackend(tester);
    final items = await appMenu(tester);
    expect(items.keys, contains('Check for Updates…'));
    items['Check for Updates…']!.onSelected!();
    await tester.pump();
    expect(calls, contains('checkNow'));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a build without an updater has no such item', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    // No handler on the channel: the App Store build.
    await useMacosBackend(tester);
    final items = await appMenu(tester);
    expect(items.keys, isNot(contains('Check for Updates…')));
    debugDefaultTargetPlatformOverride = null;
  });
}
