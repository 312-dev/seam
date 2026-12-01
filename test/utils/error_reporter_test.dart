// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ThrowsWhileBuilding extends StatelessWidget {
  const _ThrowsWhileBuilding();

  @override
  Widget build(BuildContext context) =>
      throw StateError('thrown while building');
}

/// A widget that throws while building shows as a grey box in a release
/// build; its exception and stack must reach the log to be found again.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  testWidgets('with error reports off, a build error prints its exception '
      'and the stack down to the build method', (tester) async {
    expect(AppSettings.autoSendErrorReports.value, isNot(true));
    final printed = <String>[];
    final previousPrint = debugPrint;
    final previousOnError = FlutterError.onError;
    debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
    // As main() routes it: FlutterError.onError hands the error to the
    // zone, whose handler is ErrorReporter.onFlutterError. Nothing on this
    // path depends on the build mode.
    FlutterError.onError = (details) =>
        ErrorReporter.onFlutterError(details.exception, details.stack);
    try {
      await tester.pumpWidget(const _ThrowsWhileBuilding());
    } finally {
      FlutterError.onError = previousOnError;
      debugPrint = previousPrint;
    }
    final out = printed.join('\n');
    expect(out, contains('Bad state: thrown while building'));
    expect(out, contains('_ThrowsWhileBuilding.build'));
  });
}
