// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Where a merged contact's online status comes from, as radio buttons that
/// save on tap.
class OnlineStatusChoice extends StatelessWidget {
  final MergedContact contact;

  const OnlineStatusChoice({required this.contact, super.key});

  /// The radio value of the automatic choice, which is stored as none.
  static const _automatic = '';

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final locals = MatrixLocals(l10n);
    final client = contact.rooms.first.client;
    final spaces = spacesByChild(client);
    final networks = {
      for (final room in contact.rooms)
        room.id: networkName(room, spaces[room.id], locals),
    };

    // One network's choice. Only rooms on the same network need the chat's
    // name to be told apart.
    Widget network(Room room) {
      final supported = OnlineStatus.supports(room);
      final name = networks[room.id]!;
      final subtitle = [
        if (networks.values.where((other) => other == name).length > 1)
          room.chatDisplayname(locals),
        if (!supported) l10n.noOnlineStatus,
      ].join(', ');
      return RadioListTile<String>(
        value: room.id,
        enabled: supported,
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
    }

    return RadioGroup<String>(
      groupValue: contact.entry.onlineStatus ?? _automatic,
      onChanged: (value) {
        if (value == null) return;
        showFutureLoadingDialog(
          context: context,
          future: () => MergedContactsStore.forClient(
            client,
          ).setOnlineStatus(contact.id, value == _automatic ? null : value),
        );
      },
      child: Column(
        children: [
          RadioListTile<String>(
            value: _automatic,
            title: Text(l10n.onlineStatusAutomatic),
            subtitle: Text(l10n.onlineStatusAutomaticDescription),
          ),
          for (final room in contact.rooms) network(room),
          RadioListTile<String>(
            value: MergedContactEntry.onlineStatusHidden,
            title: Text(l10n.dontShowOnlineStatus),
          ),
        ],
      ),
    );
  }
}

/// Opens the [OnlineStatusChoice] of the merged contact [contactId] by
/// itself.
Future<void> showOnlineStatusSheet(
  BuildContext context,
  Client client,
  String contactId,
) => showAdaptiveBottomSheet(
  context: context,
  builder: (context) => OnlineStatusSheet(client: client, contactId: contactId),
);

class OnlineStatusSheet extends StatelessWidget {
  final Client client;
  final String contactId;

  const OnlineStatusSheet({
    required this.client,
    required this.contactId,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final store = MergedContactsStore.forClient(client);
    return ListenableBuilder(
      listenable: Listenable.merge([store.revision, OnlineStatus.changes]),
      builder: (context, _) {
        final entry = store.contactById(contactId);
        final contact = entry == null
            ? null
            : MergedContact.resolve(client, entry);
        final offered = contact != null && OnlineStatus.canChooseFor(contact);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        l10n.onlineStatus,
                        style: theme.textTheme.titleLarge,
                      ),
                      Text(
                        // Unmerged here or on another device meanwhile.
                        contact?.displayName(MatrixLocals(l10n)) ??
                            l10n.contactWasUnmerged,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (offered) OnlineStatusChoice(contact: contact),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}
