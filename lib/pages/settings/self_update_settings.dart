// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/utils/self_update/update_prompt.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:fluffychat/widgets/update_notes_prompt.dart';
import 'package:material_ui/material_ui.dart';

/// Settings' Updates section: whether Seam checks for updates on its own,
/// and a check on demand. Only builds that update themselves show it
/// ([SelfUpdater.isAvailable]); store builds show nothing.
class SelfUpdateSettings extends StatefulWidget {
  const SelfUpdateSettings({super.key});

  @override
  State<SelfUpdateSettings> createState() => _SelfUpdateSettingsState();
}

class _SelfUpdateSettingsState extends State<SelfUpdateSettings> {
  SelfUpdater? _updater;
  bool? _automatic;
  bool _checking = false;
  bool _installing = false;
  UpdateCheckResult? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final updater = await SelfUpdater.instance;
    final automatic = updater.isAvailable && await updater.getAutomaticChecks();
    if (!mounted) return;
    setState(() {
      _updater = updater;
      _automatic = automatic;
    });
  }

  Future<void> _setAutomatic(bool value) async {
    setState(() => _automatic = value);
    await _updater!.setAutomaticChecks(value);
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _result = null;
    });
    final result = await _updater!.checkNow();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _result = result;
    });
  }

  /// Shows the notes of every version up to [update] first, and installs
  /// it if the user chooses to.
  Future<void> _install(UpdateAvailable update) async {
    if (!await askToUpdateWithNotes(
          context,
          incoming: update.version,
          inPlace: _updater!.installsInPlace,
        ) ||
        !mounted) {
      return;
    }
    setState(() => _installing = true);
    final result = await UpdatePrompt.install(
      ScaffoldMessenger.of(context),
      L10n.of(context),
      _updater!,
      update,
    );
    if (!mounted) return;
    setState(() {
      _installing = false;
      // Installed: the restart offer has taken over, so the row stops
      // offering it.
      if (result is UpdateInstalled) _result = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final updater = _updater;
    final automatic = _automatic;
    if (updater == null || automatic == null || !updater.isAvailable) {
      return const SizedBox.shrink();
    }
    final l10n = L10n.of(context);
    final result = _result;
    final status = _checking
        ? l10n.checkingForUpdates
        : switch (result) {
            UpToDate() => l10n.seamIsUpToDate,
            UpdateAvailable(:final version) => l10n.updateAvailable(version),
            UpdateCheckFailed() => l10n.updateCheckFailed,
            UpdateCheckHandedOff() || null => null,
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(l10n.updates),
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              leading: const Icon(Icons.update_outlined),
              title: Text(l10n.checkForUpdatesAutomatically),
              value: automatic,
              onChanged: _setAutomatic,
            ),
            SettingsTile(
              leading: const Icon(Icons.system_update_outlined),
              title: Text(l10n.checkForUpdatesNow),
              subtitle: status == null ? null : Text(status),
              enabled: !_checking && !_installing,
              onTap: _check,
              trailing: result is UpdateAvailable
                  ? FilledButton.tonal(
                      onPressed: _installing ? null : () => _install(result),
                      child: Text(UpdatePrompt.installLabel(l10n, updater)),
                    )
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
