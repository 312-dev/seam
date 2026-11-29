// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/data_detectors/dart_data_detector.dart';
import 'package:fluffychat/utils/data_detectors/data_detector_platform.dart';
import 'package:fluffychat/utils/data_detectors/detection.dart';
import 'package:fluffychat/utils/data_detectors/detection_actions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'data_detector_fakes.dart';

/// "Add to calendar" on Android, where the system classifier finds the date
/// and Seam's own chip is shown for it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const tail =
      '. Questions? Please call 3128343575. Reply \'c\' to confirm.  Reply '
      "'off' to stop receiving reminders.";
  const nov =
      'Grayson has an appt. with Anne Chodzko, Ph.D. on Nov 30th at 5:00 PM '
      'AMERICA/CHICAGO time$tail';
  const oct =
      'Grayson has an appt. with Anne Chodzko, Ph.D. on Oct 26th at 4:00 PM '
      'AMERICA/CHICAGO time$tail';

  // Sunday, Nov 29 2026 for the November message; Oct 19 for the October one.
  final sentNov = DateTime(2026, 11, 29, 9);
  final sentOct = DateTime(2026, 10, 19, 9);

  /// What the system classifier answers: the date span `span`, no actions
  /// (the case in the bug report, where Seam's chip shows).
  void classifierFinds(String text, String span) {
    final start = text.indexOf(span);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChannelDataDetector.channel, (call) async {
          if (call.method != 'detect') return null;
          return [
            {
              'type': 'datetime',
              'start': start,
              'end': start + span.length,
              'token': 't',
              'actions': const [],
            },
          ];
        });
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ChannelDataDetector.channel, null);
    DetectionActions.launcher = const DetectionLauncher();
  });

  Future<Detection> detected(String text, String span, DateTime sent) async {
    classifierFinds(text, span);
    final all = await ChannelDataDetector().detect(text, referenceTime: sent);
    return all.singleWhere((d) => d.type == DetectionType.dateTime);
  }

  group('a date the system classifier found', () {
    test('November 30th reads as 5 pm Chicago time', () async {
      final d = await detected(nov, 'Nov 30th at 5:00 PM', sentNov);
      expect(d.text, 'Nov 30th at 5:00 PM');
      expect(d.hasTime, isTrue);
      // 17:00 CST (UTC-6).
      expect(d.when, DateTime.utc(2026, 11, 30, 23));
    });

    test('October 26th is one date and time, not the time alone', () async {
      final d = await detected(oct, '4:00 PM', sentOct);
      expect(d.text, 'Oct 26th at 4:00 PM');
      // 16:00 CDT (UTC-5).
      expect(d.when, DateTime.utc(2026, 10, 26, 21));
    });
  });

  group('the Dart detector', () {
    test('reads the zone after the time, outside the underline', () {
      final d = DartDataDetector.detectSync(
        oct,
        referenceTime: sentOct,
      ).singleWhere((d) => d.type == DetectionType.dateTime);
      expect(d.text, 'Oct 26th at 4:00 PM');
      expect(d.when, DateTime.utc(2026, 10, 26, 21));
    });
  });

  group('running Add to calendar', () {
    Future<void> tap(
      WidgetTester tester,
      Detection detection,
      FakeLauncher launcher,
    ) async {
      DetectionActions.launcher = launcher;
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (c) {
                context = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = chipActionFor(detection, L10n.of(context));
      expect(action.kind, SeamActionKind.addToCalendar);
      await DetectionActions.run(context, detection, action, messageText: nov);
      await tester.pump();
    }

    testWidgets('a detection with no moment says so', (tester) async {
      const bare = Detection(
        type: DetectionType.dateTime,
        start: 0,
        end: 5,
        text: 'Nov 3',
      );
      final launcher = FakeLauncher();
      await tap(tester, bare, launcher);
      expect(launcher.calls, isEmpty);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('a launch that fails says so', (tester) async {
      final d = await tester.runAsync(
        () => detected(nov, 'Nov 30th at 5:00 PM', sentNov),
      );
      final launcher = FakeLauncher()..opens = false;
      await tap(tester, d!, launcher);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });
}
