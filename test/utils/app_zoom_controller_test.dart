// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  /// A controller on desktop that records what it applied.
  AppZoomController make({double initial = 1.0, List<double>? applied}) =>
      AppZoomController(enabled: true, initial: initial, apply: applied?.add);

  test('the steps are the ones the browsers use, in order', () {
    expect(AppZoomController.steps.map((s) => (s * 100).round()), [
      67,
      75,
      80,
      90,
      100,
      110,
      125,
      150,
      175,
      200,
    ]);
  });

  test('zooming in walks up the steps and stops at 200%', () {
    final applied = <double>[];
    final zoom = make(applied: applied);
    final seen = <int>[];
    for (var i = 0; i < 8; i++) {
      zoom.zoomIn();
      seen.add(zoom.percent);
    }
    expect(seen, [110, 125, 150, 175, 200, 200, 200, 200]);
    expect(applied, [1.10, 1.25, 1.50, 1.75, 2.00], reason: 'no change at 200');
  });

  test('zooming out walks down the steps and stops at 67%', () {
    final zoom = make();
    final seen = <int>[];
    for (var i = 0; i < 7; i++) {
      zoom.zoomOut();
      seen.add(zoom.percent);
    }
    expect(seen, [90, 80, 75, 67, 67, 67, 67]);
  });

  test('a level between steps moves to the next step in each direction', () {
    expect((make(initial: 1.3)..zoomIn()).percent, 150);
    expect((make(initial: 1.3)..zoomOut()).percent, 125);
  });

  test('a restored level outside the range is clamped', () {
    expect(make(initial: 5).percent, 200);
    expect(make(initial: 0.1).percent, 67);
    expect(make(initial: double.nan).percent, 100);
  });

  test('reset goes back to 100% from anywhere', () {
    final applied = <double>[];
    final zoom = make(initial: 1.75, applied: applied)..reset();
    expect(zoom.level, 1.0);
    expect(applied.last, 1.0);
  });

  test('every change counts, also one that stays at the end of the steps', () {
    final zoom = make(initial: 2.0);
    final before = zoom.changes;
    zoom.zoomIn();
    expect(zoom.changes, before + 1);
  });

  test('listeners hear each change', () {
    final zoom = make();
    var heard = 0;
    zoom.addListener(() => heard++);
    zoom
      ..zoomIn()
      ..zoomOut();
    expect(heard, 2);
  });

  group('persistence', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppSettings.init();
    });

    tearDown(() async {
      await AppSettings.store.remove(AppSettings.appZoom.key);
    });

    AppZoomController withStore() => AppZoomController(
      enabled: true,
      initial: AppSettings.appZoom.value,
      persist: AppSettings.appZoom.setItem,
    );

    test('a change is stored and the next start restores it', () async {
      withStore()
        ..zoomIn()
        ..zoomIn();
      await Future<void>.delayed(Duration.zero);
      expect(AppSettings.appZoom.value, 1.25);
      expect(withStore().percent, 125);
    });

    test('a reset is stored as 100%', () async {
      withStore()
        ..zoomIn()
        ..reset();
      await Future<void>.delayed(Duration.zero);
      expect(withStore().percent, 100);
    });

    test('the level is applied to the windows at startup', () async {
      await AppSettings.appZoom.setItem(1.5);
      final applied = <double>[];
      AppZoomController(
        enabled: true,
        initial: AppSettings.appZoom.value,
        apply: applied.add,
      );
      expect(applied, [1.5]);
    });
  });

  group('on a platform that does not zoom', () {
    test('the level stays 1 whatever was stored', () {
      final zoom = AppZoomController(enabled: false, initial: 1.5);
      expect(zoom.level, 1.0);
    });

    test('zoom keys change nothing and apply nothing', () {
      final applied = <double>[];
      final zoom = AppZoomController(enabled: false, apply: applied.add)
        ..zoomIn()
        ..zoomOut()
        ..reset();
      expect(zoom.level, 1.0);
      expect(zoom.changes, 0);
      expect(applied, isEmpty);
    });

    test(
      'the app has no binding to zoom with, so installForApp is off',
      () async {
        SharedPreferences.setMockInitialValues({'chat.fluffy.app_zoom': 1.5});
        await AppSettings.init();
        final zoom = AppZoomController.installForApp(null);
        expect(zoom.enabled, isFalse);
        expect(zoom.level, 1.0);
        expect(AppZoomController.instance, same(zoom));
        AppZoomController.instance = AppZoomController(enabled: false);
      },
    );
  });

  group('a view that handles the keys itself', () {
    test('holds the zoom still until it lets go', () {
      final zoom = make()..suppress();
      expect(zoom.suppressed, isTrue);
      zoom.zoomIn();
      expect(zoom.level, 1.0);
      zoom
        ..releaseSuppression()
        ..zoomIn();
      expect(zoom.level, 1.1);
    });

    test('two views must both let go', () {
      final zoom = make()
        ..suppress()
        ..suppress()
        ..releaseSuppression();
      expect(zoom.suppressed, isTrue);
      zoom.releaseSuppression();
      expect(zoom.suppressed, isFalse);
    });
  });
}
