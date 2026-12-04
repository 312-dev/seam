// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// The notes of [releases], newest first: each version with its date, the
/// summary, then each section's bullets, with a divider between versions.
/// [inset] is the space on each side, 24 as in a dialog or sheet.
class ReleaseNotesList extends StatelessWidget {
  final List<ReleaseNote> releases;
  final double inset;

  const ReleaseNotesList(this.releases, {this.inset = 24, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final dateFormat = DateFormat.yMMMMd(l10n.localeName);
    final children = <Widget>[];
    for (final (index, release) in releases.indexed) {
      if (index > 0) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Divider(height: 1, color: scheme.outlineVariant),
          ),
        );
      }
      children.addAll([
        Text(
          l10n.releaseNotesVersion(release.version),
          style: theme.textTheme.titleMedium,
        ),
        Text(
          dateFormat.format(release.date),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Text(release.summary, style: theme.textTheme.bodyLarge),
      ]);
      for (final section in release.sections) {
        children.addAll([
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              section.title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          for (final item in section.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 16,
                    child: ExcludeSemantics(
                      child: Text(
                        '•',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (item.lead case final lead?)
                            TextSpan(
                              text: '$lead ',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          TextSpan(text: item.text),
                        ],
                      ),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ]);
      }
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// Opens What's new with [notes]: a modal bottom sheet on a phone, a dialog
/// at most 560 wide where the app shows columns. With [showEarlier] an
/// Earlier versions button adds every older bundled version below.
Future<void> showReleaseNotes(
  BuildContext context, {
  required List<ReleaseNote> notes,
  bool showEarlier = false,
}) {
  if (FluffyThemes.isColumnMode(context)) {
    return showDialog<void>(
      context: context,
      builder: (_) => _WhatsNew(notes: notes, showEarlier: showEarlier),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _WhatsNew(notes: notes, showEarlier: showEarlier),
  );
}

class _WhatsNew extends StatefulWidget {
  final List<ReleaseNote> notes;
  final bool showEarlier;

  const _WhatsNew({required this.notes, required this.showEarlier});

  @override
  State<_WhatsNew> createState() => _WhatsNewState();
}

class _WhatsNewState extends State<_WhatsNew> {
  /// The older versions, once Earlier versions was pressed.
  List<ReleaseNote>? _earlier;

  Future<void> _showEarlier() async {
    final oldest = widget.notes.last.version;
    final all = await WhatsNew.bundled;
    if (!mounted) return;
    setState(
      () => _earlier = [
        for (final note in all)
          if (compareVersions(note.version, oldest) < 0) note,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final earlier = _earlier;
    final releases = [...widget.notes, ...?earlier];
    final earlierButton = widget.showEarlier && earlier == null
        ? TextButton(
            key: const ValueKey('whats-new-earlier'),
            onPressed: _showEarlier,
            child: Text(l10n.earlierVersions),
          )
        : null;
    final title = Text(l10n.whatsNew, style: theme.textTheme.headlineSmall);

    if (FluffyThemes.isColumnMode(context)) {
      return ReleaseNotesDialog(
        header: title,
        releases: releases,
        leadingAction: earlierButton,
        actions: [
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.done),
          ),
        ],
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: title,
            ),
            ReleaseNotesList(releases),
            if (earlierButton != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: earlierButton,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A dialog in the About dialog's shape for release notes: 24dp insets, at
/// most 560 wide and 640 tall, [header] above a divider, the notes
/// scrolling between dividers, [leadingAction] at the bottom left and
/// [actions] at the bottom right.
class ReleaseNotesDialog extends StatelessWidget {
  final Widget header;
  final List<ReleaseNote> releases;
  final List<Widget> actions;
  final Widget? leadingAction;

  const ReleaseNotesDialog({
    required this.header,
    required this.releases,
    required this.actions,
    this.leadingAction,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final divider = Divider(
      height: 1,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
              child: header,
            ),
            divider,
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: ReleaseNotesList(releases),
              ),
            ),
            divider,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 24, 24),
              child: Row(
                children: [
                  ?leadingAction,
                  const Spacer(),
                  for (final action in actions) ...[
                    const SizedBox(width: 8),
                    action,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The What's new row in Settings > About: the newest bundled version not
/// newer than the running one, with its date. Tapping it opens every
/// bundled version. Absent when no bundled version applies.
class WhatsNewSettingsTile extends StatefulWidget {
  const WhatsNewSettingsTile({super.key});

  @override
  State<WhatsNewSettingsTile> createState() => _WhatsNewSettingsTileState();
}

class _WhatsNewSettingsTileState extends State<WhatsNewSettingsTile> {
  late final Future<(String, List<ReleaseNote>)> _load = () async {
    final version = await PlatformInfos.getVersion();
    try {
      return (version, await WhatsNew.bundled);
    } catch (_) {
      return (version, const <ReleaseNote>[]);
    }
  }();

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<(String, List<ReleaseNote>)>(
        future: _load,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null) return const SizedBox.shrink();
          final (version, all) = data;
          final notes = [
            for (final note in all)
              if (compareVersions(note.version, version) <= 0) note,
          ];
          if (notes.isEmpty) return const SizedBox.shrink();
          final l10n = L10n.of(context);
          final newest = notes.first;
          return SettingsTile(
            key: const ValueKey('whats-new-row'),
            leading: const Icon(Icons.new_releases_outlined),
            title: Text(l10n.whatsNew),
            subtitle: Text(
              l10n.whatsNewSubtitle(
                newest.version,
                DateFormat.MMMMd(l10n.localeName).format(newest.date),
              ),
            ),
            onTap: () => showReleaseNotes(context, notes: notes),
          );
        },
      );
}
