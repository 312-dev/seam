// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_chat/launch_at_startup_tile.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:fluffychat/utils/windows_startup_task.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

void main() {
  late L10n l10n;
  late StartupTaskState state;
  late List<MethodCall> calls;

  setUpAll(() async => l10n = await lookupL10n(const Locale('en')));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    calls = [];
    state = StartupTaskState.disabled;
  });

  tearDown(() => WindowsPackage.debugPackaged = null);

  Future<void> pump(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel(WindowsStartupTask.channelName),
      (call) async {
        calls.add(call);
        if (call.method == 'setEnabled') {
          final enabled = (call.arguments as Map)['enabled'] as bool;
          state = switch (state) {
            StartupTaskState.disabled || StartupTaskState.enabled =>
              enabled ? StartupTaskState.enabled : StartupTaskState.disabled,
            _ => state,
          };
        }
        return state.index;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(WindowsStartupTask.channelName),
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: LaunchAtStartupTile()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Switch theSwitch(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch));

  test('the task states are numbered as WinRT numbers them', () {
    // Windows.ApplicationModel.StartupTaskState.
    expect(StartupTaskState.values.map((s) => s.name), [
      'disabled',
      'disabledByUser',
      'enabled',
      'disabledByPolicy',
      'enabledByPolicy',
    ]);
  });

  test('the task is the one the package declares', () {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as Map;
    final task = (pubspec['msix_config'] as Map)['startup_task'] as Map;
    expect(task['task_id'], WindowsStartupTask.taskId);
    // Off until the user turns it on (Store policy 10.2.8).
    expect(task['enabled'], isFalse);
    expect(task['parameters'], '--hidden');
  });

  group('in the packaged build', () {
    setUp(() => WindowsPackage.debugPackaged = true);

    testWidgets('shows and changes the startup task', (tester) async {
      await pump(tester);
      expect(find.text(l10n.launchAtStartup), findsOneWidget);
      expect(theSwitch(tester).value, isFalse);
      expect(calls.single.method, 'getState');
      expect(calls.single.arguments, WindowsStartupTask.taskId);

      await tester.tap(find.text(l10n.launchAtStartup));
      await tester.pumpAndSettle();
      expect(calls.last.method, 'setEnabled');
      expect(calls.last.arguments, {
        'taskId': WindowsStartupTask.taskId,
        'enabled': true,
      });
      expect(theSwitch(tester).value, isTrue);

      await tester.tap(find.text(l10n.launchAtStartup));
      await tester.pumpAndSettle();
      expect(calls.last.arguments, {
        'taskId': WindowsStartupTask.taskId,
        'enabled': false,
      });
      expect(theSwitch(tester).value, isFalse);
      // The login entry of the unpackaged app is not involved.
      expect(AppSettings.launchAtStartup.value, isFalse);
    });

    testWidgets('one the user turned off in Windows is changed there', (
      tester,
    ) async {
      state = StartupTaskState.disabledByUser;
      await pump(tester);
      expect(theSwitch(tester).value, isFalse);
      expect(theSwitch(tester).onChanged, isNull);
      expect(find.text(l10n.launchAtStartupOffInWindows), findsOneWidget);
      await tester.tap(find.text(l10n.launchAtStartup));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'setEnabled'), isEmpty);
    });

    testWidgets('one set by policy cannot be changed', (tester) async {
      state = StartupTaskState.enabledByPolicy;
      await pump(tester);
      expect(theSwitch(tester).value, isTrue);
      expect(theSwitch(tester).onChanged, isNull);
      expect(find.text(l10n.launchAtStartupByPolicy), findsOneWidget);
    });

    testWidgets('a task that cannot be read shows off and fixed', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(WindowsStartupTask.channelName),
        (call) async => throw PlatformException(code: 'startup_task'),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(body: LaunchAtStartupTile()),
        ),
      );
      await tester.pumpAndSettle();
      expect(theSwitch(tester).value, isFalse);
      expect(theSwitch(tester).onChanged, isNull);
    });
  });

  testWidgets('the unpackaged build keeps its own setting', (tester) async {
    WindowsPackage.debugPackaged = false;
    await AppSettings.launchAtStartup.setItem(true);
    await pump(tester);
    expect(theSwitch(tester).value, isTrue);
    expect(calls, isEmpty);
  });
}
