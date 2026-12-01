// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:fluffychat/widgets/seam_startup.dart';
import 'package:fluffychat/widgets/seam_stitch_loader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

typedef M = SeamStitchMotion;

const _res = 'android/app/src/main/res';

/// The motion constants brand/source/splash_icon.py wrote into the splash
/// icon, from the comment it leaves at the top of the file.
Map<String, String> _iconMotion(String xml) {
  final line = RegExp(r'<!-- motion (.*?) -->').firstMatch(xml)!.group(1)!;
  return {
    for (final pair in line.split(' '))
      pair.split('=').first: pair.split('=').last,
  };
}

double _cubic(double t, double a, double b, double c, double d) {
  final m = 1 - t;
  return m * m * m * a + 3 * m * m * t * b + 3 * m * t * t * c + t * t * t * d;
}

List<double> _pose(SeamStitchLoaderState state) {
  final m = state.motion;
  return [...m.cut, m.wiggleNow, m.tailAngle()];
}

List<double> _poseAt(double t) {
  final m = SeamStitchMotion()
    ..clock = t
    ..evalAt(t);
  return [...m.cut, m.wiggleNow, m.tailAngle()];
}

void main() {
  group('the splash icon matches the loader', () {
    final xml = File('$_res/drawable/seam_splash_icon.xml').readAsStringSync();
    final motion = _iconMotion(xml);
    double v(String key) => double.parse(motion[key]!);

    test('it was drawn with the loader\'s motion', () {
      expect(v('t0'), M.t0);
      expect(v('per'), M.per);
      expect(v('draw'), M.draw);
      expect(v('wigAt'), M.wigAt.first);
      expect(v('wig'), M.wig);
      expect(v('wigAng'), M.wigAng);
      expect(v('wigOut'), M.wigOut);
      expect(v('pivot'), M.pivot);
      expect(v('swingHz'), M.swingHz);
      expect(v('swing'), M.swing);
      expect(v('endR'), M.endR);
      expect(v('splashEnd'), M.splashEnd);
      // the stitches' ease: the icon's control points give the loader's curve
      final c = motion['decel']!.split(',').map(double.parse).toList();
      for (var x = .05; x < 1; x += .1) {
        var lo = 0.0, hi = 1.0;
        for (var i = 0; i < 40; i++) {
          final m = (lo + hi) / 2;
          if (_cubic(m, 0, c[0], c[2], 1) < x) {
            lo = m;
          } else {
            hi = m;
          }
        }
        expect(M.decel(x), closeTo(_cubic(lo, 0, c[1], c[3], 1), 1e-5));
      }
    });

    test('it plays until splashEnd, as long as Android 12 is told', () {
      final ends = RegExp(
        r'android:startOffset="(\d+)"\s+android:duration="(\d+)"',
      ).allMatches(xml).map((m) => int.parse(m[1]!) + int.parse(m[2]!));
      expect(ends.reduce((a, b) => a > b ? a : b), M.splashEnd * 1000);
      for (final styles in ['values-v31', 'values-night-v31']) {
        final s = File('$_res/$styles/styles.xml').readAsStringSync();
        expect(
          s,
          contains(
            '<item name="android:windowSplashScreenAnimationDuration">'
            '${(M.splashEnd * 1000).round()}</item>',
          ),
        );
        expect(s, contains('@drawable/seam_splash_icon'));
      }
    });

    test('the app ships the brand kit\'s copies', () {
      for (final name in ['seam_splash_icon', 'seam_splash_mark']) {
        expect(
          File('$_res/drawable/$name.xml').readAsStringSync(),
          File('brand/android/res/drawable/$name.xml').readAsStringSync(),
        );
      }
    });

    test('it ends on a pose that can rest', () {
      // the first stitch sewn, the next not begun
      final end = SeamStitchMotion()..evalAt(M.splashEnd);
      expect(end.cut[0], M.ub[0]);
      expect(end.cut.sublist(1), M.ua.sublist(1));
      // the needle's lean and the loose end's sway at their turning points:
      // a frame either side, the needle's far end and the loose end's tip
      // move less than a fifth of a pixel at 4 px per dp
      const pxPerUnit = 4 * 192 / 432 * .81;
      final rest = SeamStitchMotion()
        ..clock = M.splashEnd
        ..evalAt(M.splashEnd);
      for (final dt in [-1 / 60, 1 / 60]) {
        final m = SeamStitchMotion()
          ..clock = M.splashEnd + dt
          ..evalAt(M.splashEnd + dt);
        final lean = (m.wiggleNow - rest.wiggleNow) * M.wigAng * (M.pivot + 6);
        final out = (m.out - rest.out) * M.wigOut;
        final needle = math.sqrt(lean * lean + out * out);
        final tail = (m.tailAngle() - rest.tailAngle()).abs() * 69;
        expect(needle * pxPerUnit, lessThan(.2));
        expect(tail * pxPerUnit, lessThan(.2));
      }
    });
  });

  group('the loader follows another clock', () {
    Widget host(Widget child) => MaterialApp(home: Center(child: child));

    testWidgets('it draws the followed moment, then runs on from it', (
      tester,
    ) async {
      final key = GlobalKey<SeamStitchLoaderState>();
      await tester.pumpWidget(host(SeamStitchLoader(key: key)));
      final state = key.currentState!;
      var at = .3;
      state.follow(() => at);
      await tester.pump(const Duration(milliseconds: 16));
      expect(state.tau, .3);
      expect(_pose(state), _poseAt(.3));
      at = .75;
      await tester.pump(const Duration(milliseconds: 500));
      expect(_pose(state), _poseAt(.75));
      state.release();
      for (var i = 0; i < 7; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(state.tau, closeTo(.75 + .1, .02));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with reduced motion it does not follow', (tester) async {
      final key = GlobalKey<SeamStitchLoaderState>();
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Center(child: SeamStitchLoader(key: key)),
          ),
        ),
      );
      expect(key.currentState!.canFollow, isFalse);
    });
  });

  group('the start screen takes over from the splash screen', () {
    MethodCall takeOver(int? start) => MethodCall('takeOver', start);
    SeamStitchLoaderState loader(WidgetTester tester) =>
        tester.state<SeamStitchLoaderState>(find.byType(SeamStitchLoader));

    testWidgets('mid-animation, at the moment the icon is at', (tester) async {
      final app = Completer<Widget>();
      await tester.pumpWidget(SeamStartup(app: app.future));
      final start = DateTime.now().millisecondsSinceEpoch - 400;
      final answer = SeamStartup.onSplash(takeOver(start));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(await answer, 'drawn');
      // the wall clock since the icon began, give or take the test's own time
      expect(loader(tester).tau, inInclusiveRange(.4, .6));
      await SeamStartup.onSplash(const MethodCall('released'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('after the icon has stopped: holds its last pose until the '
        'splash screen has gone', (tester) async {
      final app = Completer<Widget>();
      await tester.pumpWidget(SeamStartup(app: app.future));
      final start = DateTime.now().millisecondsSinceEpoch - 3000;
      final answer = SeamStartup.onSplash(takeOver(start));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(await answer, 'drawn');
      final state = loader(tester);
      expect(state.tau, M.splashEnd);
      await tester.pump(const Duration(milliseconds: 200));
      expect(state.tau, M.splashEnd);
      expect(_pose(state), _poseAt(M.splashEnd));
      await SeamStartup.onSplash(const MethodCall('released'));
      for (var i = 0; i < 13; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(state.tau, closeTo(M.splashEnd + .2, .02));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('runs on by itself if the splash screen never says it has '
        'gone', (tester) async {
      final app = Completer<Widget>();
      await tester.pumpWidget(SeamStartup(app: app.future));
      final answer = SeamStartup.onSplash(
        takeOver(DateTime.now().millisecondsSinceEpoch - 3000),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(await answer, 'drawn');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(loader(tester).tau, greaterThan(M.splashEnd));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a splash screen with no animated icon fades', (tester) async {
      final app = Completer<Widget>();
      await tester.pumpWidget(SeamStartup(app: app.future));
      expect(await SeamStartup.onSplash(takeOver(null)), 'fade');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('with reduced motion it fades', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = Completer<Widget>();
      await tester.pumpWidget(SeamStartup(app: app.future));
      expect(
        await SeamStartup.onSplash(
          takeOver(DateTime.now().millisecondsSinceEpoch),
        ),
        'fade',
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('once the app is showing it fades', (tester) async {
      await tester.pumpWidget(const SizedBox());
      expect(
        await SeamStartup.onSplash(
          takeOver(DateTime.now().millisecondsSinceEpoch),
        ),
        'fade',
      );
    });
  });
}
