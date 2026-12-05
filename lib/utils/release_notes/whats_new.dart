// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/self_update/macos_updater.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/widgets/release_notes_view.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What's new after an update, from any store or a direct download: the
/// first plain start of a newer version shows a banner over the chat list,
/// once, and its button opens the notes of every version since the one the
/// user had. The notes are CHANGELOG.md, bundled as an asset.
abstract class WhatsNew {
  /// The version the app last started as. Kept from FluffyChat's update
  /// dialog, so installs that had it know where they came from.
  static const String versionStoreKey = 'last_known_version';

  /// The version whose notes the update prompt of a direct download showed
  /// before it was installed (`showUpdateNotesPrompt`). That version's
  /// first start then shows no banner.
  static const String shownBeforeUpdateStoreKey =
      'release_notes_shown_before_update';

  /// The bundled notes, read once.
  static Future<List<ReleaseNote>> get bundled => _bundled ??= rootBundle
      .loadString('CHANGELOG.md')
      .then(parseReleaseNotes);
  static Future<List<ReleaseNote>>? _bundled;

  @visibleForTesting
  static set debugBundled(Future<List<ReleaseNote>>? notes) => _bundled = notes;

  /// The notes the first start of [current] announces, newest first, given
  /// the version the app last started as ([previous], null on a first
  /// install) and the version whose notes were shown before the update
  /// ([shownBeforeUpdate]). Nothing on a first install, on the same version
  /// or a downgrade, when the notes were already shown, or when no version
  /// in between has notes.
  static List<ReleaseNote> toAnnounce({
    required String current,
    required String? previous,
    required String? shownBeforeUpdate,
    required List<ReleaseNote> notes,
    bool updaterShowsNotes = false,
  }) {
    if (previous == null) return const [];
    if (compareVersions(current, previous) <= 0) return const [];
    if (updaterShowsNotes) return const [];
    if (shownBeforeUpdate != null &&
        compareVersions(shownBeforeUpdate, current) == 0) {
      return const [];
    }
    return releaseNotesBetween(notes, after: previous, upTo: current);
  }

  /// Whether the app was started by the user rather than for something:
  /// the chat list is at [location] `/rooms` with no share sheet up. A
  /// notification, a link or a share opens a chat, the new chat page or the
  /// share sheet instead, and the banner waits for the next plain start.
  static bool isPlainStart({
    required String location,
    required bool shareSheetShowing,
  }) => location == '/rooms' && !shareSheetShowing;

  /// Called by the chat list once the first sync is done: shows the banner
  /// when this is the first plain start of a newer version with notes, and
  /// records the version. A start that was not plain records nothing, so
  /// the banner is not lost.
  static Future<void> checkAtStart(BuildContext context) async {
    final store = await SharedPreferences.getInstance();
    final current = await PlatformInfos.getVersion();
    final previous = store.getString(versionStoreKey);
    if (previous == current) return;

    List<ReleaseNote> notes;
    try {
      notes = toAnnounce(
        current: current,
        previous: previous,
        shownBeforeUpdate: store.getString(shownBeforeUpdateStoreKey),
        notes: await bundled,
        // Sparkle, the macOS direct download's updater, shows the appcast's
        // notes in its own window before it installs.
        updaterShowsNotes: await SelfUpdater.instance is MacosUpdater,
      );
    } catch (e, s) {
      Logs().w('Unable to read the bundled release notes', e, s);
      notes = const [];
    }

    if (notes.isNotEmpty) {
      if (!context.mounted) return;
      final location = GoRouter.of(
        context,
      ).routerDelegate.currentConfiguration.uri.path;
      if (!isPlainStart(
        location: location,
        shareSheetShowing: ShareSheet.active.value,
      )) {
        return;
      }
      showBanner(context, current, notes);
    }
    await store.setString(versionStoreKey, current);
    await store.remove(shownBeforeUpdateStoreKey);
  }

  /// The banner over the chat list: the version, the newest notes' summary,
  /// Close, and See what's new, which opens [notes].
  static void showBanner(
    BuildContext context,
    String version,
    List<ReleaseNote> notes,
  ) {
    final messenger = ScaffoldMessenger.of(context);
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    messenger.showMaterialBanner(
      MaterialBanner(
        key: const ValueKey('whats-new-banner'),
        padding: const EdgeInsetsDirectional.fromSTEB(24, 16, 16, 4),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.seamWasUpdated(version),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              notes.first.summary,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: messenger.hideCurrentMaterialBanner,
            child: Text(l10n.close),
          ),
          TextButton(
            onPressed: () {
              messenger.hideCurrentMaterialBanner();
              showReleaseNotes(context, notes: notes, showEarlier: true);
            },
            child: Text(l10n.seeWhatsNew),
          ),
        ],
      ),
    );
  }
}
