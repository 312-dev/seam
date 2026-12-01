// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_notifications/push_route_section.dart';
import 'package:fluffychat/utils/background_push.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The "Delivered by" choice on the Notifications page: shown only when the
/// build links Firebase and a UnifiedPush distributor is installed.
void main() {
  group('showsPushRouteChoice', () {
    test('is hidden without a distributor', () {
      for (final distributors in [null, <String>[]]) {
        expect(
          showsPushRouteChoice(
            firebaseLinked: true,
            distributors: distributors,
          ),
          isFalse,
        );
      }
    });

    test('is hidden in a build without Firebase', () {
      expect(
        showsPushRouteChoice(
          firebaseLinked: false,
          distributors: ['io.heckel.ntfy'],
        ),
        isFalse,
      );
    });

    test('is shown with Firebase and a distributor', () {
      expect(
        showsPushRouteChoice(
          firebaseLinked: true,
          distributors: ['io.heckel.ntfy'],
        ),
        isTrue,
      );
    });
  });

  test('a known distributor gets its name, an unknown one its package id', () {
    expect(distributorName('io.heckel.ntfy'), 'ntfy');
    expect(distributorName('com.example.up'), 'com.example.up');
  });

  Future<void> pump(
    WidgetTester tester, {
    required AndroidPushPreference preference,
    required ValueChanged<AndroidPushPreference>? onChanged,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PushRouteSection(
            distributor: 'io.heckel.ntfy',
            preference: preference,
            onChanged: onChanged,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the section lists both routes and selects the preference', (
    tester,
  ) async {
    await pump(
      tester,
      preference: AndroidPushPreference.firebase,
      onChanged: (_) {},
    );
    expect(find.text('Delivered by'), findsOneWidget);
    expect(find.text('Seam (Firebase)'), findsOneWidget);
    expect(find.text('Works on any network. Recommended.'), findsOneWidget);
    expect(find.text('ntfy'), findsOneWidget);
    expect(find.text('Your UnifiedPush app'), findsOneWidget);
    expect(find.byType(RadioListTile<AndroidPushPreference>), findsNWidgets(2));
  });

  testWidgets('tapping the distributor row reports UnifiedPush', (
    tester,
  ) async {
    AndroidPushPreference? chosen;
    await pump(
      tester,
      preference: AndroidPushPreference.firebase,
      onChanged: (p) => chosen = p,
    );
    await tester.tap(find.text('ntfy'));
    expect(chosen, AndroidPushPreference.unifiedPush);
  });

  testWidgets('the rows do nothing while a switch is under way', (
    tester,
  ) async {
    await pump(
      tester,
      preference: AndroidPushPreference.firebase,
      onChanged: null,
    );
    await tester.tap(find.text('ntfy'), warnIfMissed: false);
    expect(
      tester
          .widgetList<RadioListTile<AndroidPushPreference>>(
            find.byType(RadioListTile<AndroidPushPreference>),
          )
          .every((r) => !(r.enabled ?? true)),
      isTrue,
    );
  });
}
