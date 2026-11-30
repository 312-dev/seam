// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/join_rules.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Asks whether the two sides of [plan] are the same person (or group),
/// saying what speaks against it and which chats would join. [spaces] is
/// [spacesByChild] of the client. Anything but the confirming button is a
/// no.
Future<bool> showJoinChatDialog(
  BuildContext context,
  JoinPlan plan,
  Map<String, Room> spaces,
) async =>
    await showAdaptiveDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      builder: (context) => _JoinChatDialog(plan, spaces),
    ) ??
    false;

class _JoinChatDialog extends StatefulWidget {
  final JoinPlan plan;
  final Map<String, Room> spaces;

  const _JoinChatDialog(this.plan, this.spaces);

  @override
  State<_JoinChatDialog> createState() => _JoinChatDialogState();
}

class _JoinChatDialogState extends State<_JoinChatDialog> {
  /// How long after opening the dialog does not answer to the confirming
  /// button, so the second press of a double press of Add, which may land
  /// on it, confirms nothing.
  static const _guard = Duration(milliseconds: 400);

  bool _guarded = true;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_guard, () => _guarded = false);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _confirm() {
    if (_guarded) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final locals = MatrixLocals(l10n);
    final plan = widget.plan;

    String networks(List<Room> rooms) => {
      for (final room in rooms)
        networkName(room, widget.spaces[room.id], locals),
    }.join(', ');
    final currentName =
        plan.into?.displayName(locals) ??
        plan.current.first.chatDisplayname(locals);
    final incomingName =
        plan.from?.displayName(locals) ??
        plan.incoming.first.chatDisplayname(locals);
    final reasons = <String>[
      if (plan.dismissed)
        plan.isGroup ? l10n.markedNotSameGroup : l10n.markedNotSamePerson,
      ...switch (plan.names) {
        NameMatch.same => const <String>[],
        NameMatch.different => [l10n.namesAreDifferent],
        NameMatch.missing => [l10n.noNameToCompare],
      },
      if (!plan.isGroup)
        ...switch (plan.identifiers) {
          IdentifierMatch.common => const <String>[],
          IdentifierMatch.different => [l10n.noIdentifierInCommon],
          IdentifierMatch.missing => [l10n.noIdentifierToCompare],
        },
    ];
    final detail = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget bullet(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: SizedBox(width: 18, child: Text('•', style: detail)),
          ),
          Expanded(child: Text(text, style: detail)),
        ],
      ),
    );

    return AlertDialog.adaptive(
      title: Text(
        plan.isGroup ? l10n.sameGroupQuestion : l10n.samePersonQuestion,
      ),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 14,
                children: [
                  Avatar(
                    name: currentName,
                    mxContent:
                        plan.into?.avatar ?? plan.current.first.chatAvatar,
                    size: 48,
                  ),
                  ExcludeSemantics(
                    child: Text('+', style: theme.textTheme.titleLarge),
                  ),
                  Avatar(
                    name: incomingName,
                    mxContent:
                        plan.from?.avatar ?? plan.incoming.first.chatAvatar,
                    size: 48,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              for (final (name, rooms) in [
                (currentName, plan.current),
                (incomingName, plan.incoming),
              ])
                Text(
                  l10n.nameOnNetwork(name, networks(rooms)),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              const SizedBox(height: 16),
              ...reasons.map(bullet),
              if (reasons.isNotEmpty) const SizedBox(height: 12),
              if (plan.from != null) ...[
                Text(l10n.allChatsOfContactJoin(incomingName), style: detail),
                const SizedBox(height: 2),
                for (final room in plan.incoming)
                  bullet(
                    l10n.nameOnNetwork(
                      room.chatDisplayname(locals),
                      networks([room]),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              Text(l10n.joinChatsDescription, style: detail),
            ],
          ),
        ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        AdaptiveDialogAction(
          onPressed: _confirm,
          child: Text(plan.isGroup ? l10n.sameGroup : l10n.samePerson),
        ),
      ],
    );
  }
}
