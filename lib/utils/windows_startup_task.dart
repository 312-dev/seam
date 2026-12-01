// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// Windows.ApplicationModel.StartupTaskState, in WinRT's order: the runner
/// sends a state as its index.
enum StartupTaskState {
  disabled,

  /// Turned off in Settings > Apps > Startup or Task Manager. Only the user
  /// can turn it back on, and only there.
  disabledByUser,
  enabled,
  disabledByPolicy,
  enabledByPolicy;

  bool get isOn => this == enabled || this == enabledByPolicy;

  /// Whether the app may turn the task on or off.
  bool get canChange => this == disabled || this == enabled;
}

/// The packaged build's "Start with Windows": the startup task its manifest
/// declares (msix_config in pubspec.yaml), read and changed through WinRT's
/// StartupTask in the runner (windows/runner/startup_task_channel.cpp). The
/// unpackaged build uses a login entry instead (WindowsDesktop).
abstract final class WindowsStartupTask {
  /// The TaskId of the manifest's startup task.
  static const taskId = 'SeamStartup';

  static const channelName = 'dev.threeonetwo.seam/startup_task';

  static const _channel = MethodChannel(channelName);

  /// The task's state, or null when it cannot be read.
  static Future<StartupTaskState?> state() => _call('getState', taskId);

  /// Asks Windows to turn the task on or off and returns the state it ends
  /// in, which stays [StartupTaskState.disabledByUser] or a policy state
  /// whatever was asked; null when it cannot be changed.
  static Future<StartupTaskState?> setEnabled(bool enabled) =>
      _call('setEnabled', {'taskId': taskId, 'enabled': enabled});

  static Future<StartupTaskState?> _call(
    String method,
    Object arguments,
  ) async {
    try {
      final index = await _channel.invokeMethod<int>(method, arguments);
      if (index == null ||
          index < 0 ||
          index >= StartupTaskState.values.length) {
        return null;
      }
      return StartupTaskState.values[index];
    } catch (e, s) {
      Logs().w('Unable to reach the startup task', e, s);
      return null;
    }
  }
}
