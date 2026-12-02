// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:fluffychat/utils/windows_startup_task.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:material_ui/material_ui.dart';

/// "Start with Windows". The direct download build keeps the choice in its
/// settings and a login entry; the packaged build shows and changes its
/// startup task, which the user can also change in Windows.
class LaunchAtStartupTile extends StatelessWidget {
  const LaunchAtStartupTile({super.key});

  @override
  Widget build(BuildContext context) {
    if (WindowsPackage.isPackaged) return const _StartupTaskTile();
    return SettingsSwitchListTile.adaptive(
      title: L10n.of(context).launchAtStartup,
      setting: AppSettings.launchAtStartup,
      onChanged: WindowsDesktop.setLaunchAtStartup,
    );
  }
}

class _StartupTaskTile extends StatefulWidget {
  const _StartupTaskTile();

  @override
  State<_StartupTaskTile> createState() => _StartupTaskTileState();
}

class _StartupTaskTileState extends State<_StartupTaskTile> {
  /// Null until read, and when it cannot be read.
  StartupTaskState? _state;

  @override
  void initState() {
    super.initState();
    WindowsStartupTask.state().then(_show);
  }

  void _show(StartupTaskState? state) {
    if (mounted) setState(() => _state = state);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final state = _state;
    final note = switch (state) {
      StartupTaskState.disabledByUser => l10n.launchAtStartupOffInWindows,
      StartupTaskState.disabledByPolicy ||
      StartupTaskState.enabledByPolicy => l10n.launchAtStartupByPolicy,
      _ => null,
    };
    return SettingsSwitchTile(
      title: Text(l10n.launchAtStartup),
      subtitle: note == null ? null : Text(note),
      value: state?.isOn ?? false,
      onChanged: state != null && state.canChange
          ? (on) async => _show(await WindowsStartupTask.setEnabled(on))
          : null,
    );
  }
}
