// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/release_notes/incoming_release_notes.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/widgets/release_notes_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the user answered the update prompt.
enum UpdateNotesAnswer {
  /// Update now.
  update,

  /// Ask again at the next check; also what closing the prompt means.
  later,

  /// Do not offer this version again.
  skip,
}

/// What the update button does, which its label says.
enum UpdateNotesAction {
  /// The update is put in place and the app restarts into it (AppImage,
  /// Velopack).
  installAndRestart,

  /// The update downloads and the system installs it (the Android APK).
  update,

  /// The update's download opens in the browser.
  download,
}

/// Asks whether to update a direct download from [installed] to
/// [incoming], with [notes] (`fetchIncomingReleaseNotes`) for every version
/// in between and the download's size when [downloadBytes] is known. A
/// modal bottom sheet on a phone, a dialog where the app shows columns.
///
/// Answering [UpdateNotesAnswer.update] when there were notes records that
/// [incoming]'s notes were read, so its first start shows no What's new
/// banner. Closing the prompt answers [UpdateNotesAnswer.later].
Future<UpdateNotesAnswer> showUpdateNotesPrompt(
  BuildContext context, {
  required String installed,
  required String incoming,
  required List<ReleaseNote> notes,
  required UpdateNotesAction action,
  int? downloadBytes,
}) async {
  final prompt = UpdateNotesPrompt(
    installed: installed,
    incoming: incoming,
    notes: notes,
    action: action,
    downloadBytes: downloadBytes,
  );
  final answer = FluffyThemes.isColumnMode(context)
      ? await showDialog<UpdateNotesAnswer>(
          context: context,
          builder: (_) => prompt,
        )
      : await showModalBottomSheet<UpdateNotesAnswer>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => prompt,
        );
  if (answer == UpdateNotesAnswer.update && notes.isNotEmpty) {
    final store = await SharedPreferences.getInstance();
    await store.setString(WhatsNew.shownBeforeUpdateStoreKey, incoming);
  }
  return answer ?? UpdateNotesAnswer.later;
}

/// The version the user chose not to be offered again: the key the update
/// banner (`UpdateNotifier`, and `UpdatePrompt` in lib/utils/self_update/)
/// reads.
const String dismissedUpdateStoreKey = 'dismissed_update_version';

/// The whole step a self-updater takes before an update: fetches the notes
/// of every version from the running one up to [incoming], asks with them,
/// and records Skip this version in the key the update banner reads
/// ([dismissedUpdateStoreKey]). True when the user chose to
/// update. [inPlace] says the updater installs and restarts (AppImage,
/// Velopack); otherwise Android's direct download updates through the
/// system and the rest open the download.
Future<bool> askToUpdateWithNotes(
  BuildContext context, {
  required String incoming,
  required bool inPlace,
  int? downloadBytes,
}) async {
  final installed = await PlatformInfos.getVersion();
  final notes = await fetchIncomingReleaseNotes(
    installed: installed,
    incoming: incoming,
  );
  if (!context.mounted) return false;
  final answer = await showUpdateNotesPrompt(
    context,
    installed: installed,
    incoming: incoming,
    notes: notes,
    action: inPlace
        ? UpdateNotesAction.installAndRestart
        : PlatformInfos.isAndroid
        ? UpdateNotesAction.update
        : UpdateNotesAction.download,
    downloadBytes: downloadBytes,
  );
  if (answer == UpdateNotesAnswer.skip) {
    final store = await SharedPreferences.getInstance();
    await store.setString(dismissedUpdateStoreKey, incoming);
  }
  return answer == UpdateNotesAnswer.update;
}

/// The update prompt's content, a sheet's or a dialog's by the layout:
/// "Seam 2.13.0 is available", the installed version and the download's
/// size, the notes, then Skip this version, Later and the update button.
class UpdateNotesPrompt extends StatelessWidget {
  final String installed;
  final String incoming;
  final List<ReleaseNote> notes;
  final UpdateNotesAction action;
  final int? downloadBytes;

  const UpdateNotesPrompt({
    required this.installed,
    required this.incoming,
    required this.notes,
    required this.action,
    this.downloadBytes,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final bytes = downloadBytes;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.seamVersionIsAvailable(incoming),
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        Text(
          bytes == null
              ? l10n.updateYouHave(installed)
              : l10n.updateYouHaveWithSize(installed, bytes.sizeString),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    void answer(UpdateNotesAnswer value) => Navigator.of(context).pop(value);
    final skip = TextButton(
      key: const ValueKey('update-skip'),
      onPressed: () => answer(UpdateNotesAnswer.skip),
      child: Text(l10n.skipThisVersion),
    );
    final later = TextButton(
      key: const ValueKey('update-later'),
      onPressed: () => answer(UpdateNotesAnswer.later),
      child: Text(l10n.later),
    );
    final update = FilledButton(
      key: const ValueKey('update-now'),
      onPressed: () => answer(UpdateNotesAnswer.update),
      child: Text(switch (action) {
        UpdateNotesAction.installAndRestart => l10n.installAndRestart,
        UpdateNotesAction.update => l10n.updateNow,
        UpdateNotesAction.download => l10n.download,
      }),
    );

    if (FluffyThemes.isColumnMode(context)) {
      return ReleaseNotesDialog(
        header: header,
        releases: notes,
        leadingAction: skip,
        actions: [later, update],
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: header,
          ),
          if (notes.isNotEmpty)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 16),
                child: ReleaseNotesList(notes),
              ),
            ),
          Divider(height: 1, color: theme.colorScheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                update,
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: skip),
                    const SizedBox(width: 8),
                    Expanded(child: later),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
