// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/widgets/update_notes_prompt.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The update prompts outside Settings: the banner after the daily check at
/// start, and the messages while an update installs.
abstract class UpdatePrompt {
  static const String dismissedUpdateStoreKey = 'dismissed_update_version';

  /// Once a day, if this build updates itself and the user has not turned
  /// automatic checks off, looks for a newer version and shows a banner
  /// offering it. Its install button first shows the notes of every version
  /// up to the new one (`askToUpdateWithNotes`), where the user can also
  /// skip that version. A version the user closed the banner for is not
  /// offered again. Backends with their own schedule (Sparkle) are left to it.
  static Future<void> checkAtStart(BuildContext context) async {
    final updater = await SelfUpdater.instance;
    if (!updater.isAvailable || updater.schedulesOwnChecks) return;
    if (!await updater.getAutomaticChecks()) return;
    if (!context.mounted) return;

    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);

    final today = DateTime.now().toIso8601String().split('T').first;
    if (AppSettings.lastUpdateCheckDate.value == today) return;
    await AppSettings.lastUpdateCheckDate.setItem(today);

    final result = await updater.checkNow();
    if (result is UpdateCheckFailed) {
      Logs().w('Unable to check for updates', result.error);
    }
    if (result is! UpdateAvailable) return;

    final store = await SharedPreferences.getInstance();
    if (store.getString(dismissedUpdateStoreKey) == result.version) return;

    scaffoldMessenger.showMaterialBanner(
      MaterialBanner(
        leading: const Icon(Icons.system_update_outlined),
        content: Text(l10n.updateAvailable(result.version)),
        actions: [
          TextButton(
            onPressed: () {
              store.setString(dismissedUpdateStoreKey, result.version);
              scaffoldMessenger.hideCurrentMaterialBanner();
            },
            child: Text(l10n.close),
          ),
          TextButton(
            onPressed: () async {
              scaffoldMessenger.hideCurrentMaterialBanner();
              if (!await askToUpdateWithNotes(
                context,
                incoming: result.version,
                inPlace: updater.installsInPlace,
              )) {
                return;
              }
              install(scaffoldMessenger, l10n, updater, result);
            },
            child: Text(installLabel(l10n, updater)),
          ),
        ],
      ),
    );
  }

  /// What the button that takes an update says: the AppImage installs it,
  /// the others open a download.
  static String installLabel(L10n l10n, SelfUpdater updater) =>
      updater.installsInPlace ? l10n.installUpdate : l10n.download;

  /// Installs [update] and says how it went: a restart offer once it is in
  /// place, an error if it failed, nothing when a browser or updater window
  /// took over.
  static Future<UpdateInstallResult> install(
    ScaffoldMessengerState scaffoldMessenger,
    L10n l10n,
    SelfUpdater updater,
    UpdateAvailable update,
  ) async {
    final inPlace = updater.installsInPlace;
    if (inPlace) {
      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text(l10n.updatingSeam(update.version)),
          duration: const Duration(minutes: 10),
        ),
      );
    }
    final result = await updater.install(update);
    if (inPlace) scaffoldMessenger.hideCurrentSnackBar();
    switch (result) {
      case UpdateInstalled():
        scaffoldMessenger.showSnackBar(
          SnackBar(
            content: Text(l10n.updateReadyRestart(update.version)),
            duration: const Duration(minutes: 10),
            action: SnackBarAction(
              label: l10n.restartApp,
              onPressed: updater.restart,
            ),
          ),
        );
      case UpdateInstallFailed(:final error):
        Logs().w('Unable to install the update', error);
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.updateInstallFailed)),
        );
      case UpdateDownloadOpened():
        break;
    }
    return result;
  }
}
