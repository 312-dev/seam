// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// The question asked before [contact] is unmerged: "Unmerge Jordan?",
/// and which of its chats will show separately again, by the names the
/// chat list shows them under; chats that share a name say their network
/// too, "Nick (iMessage)". Two or three chats are all named, more as the
/// first two and how many others.
({String title, String message}) unmergeQuestion(
  MergedContact contact,
  L10n l10n,
) {
  final locals = MatrixLocals(l10n);
  final rooms = contact.rooms;
  var names = [for (final room in rooms) room.chatDisplayname(locals)];
  if (names.toSet().length < names.length) {
    final spaces = spacesByChild(rooms.first.client);
    names = [
      for (final (i, room) in rooms.indexed)
        l10n.nameOnNetwork(
          names[i],
          networkName(room, spaces[room.id], locals),
        ),
    ];
  }
  final name = contact.displayName(locals);
  return (
    title: name.isEmpty
        ? l10n.unmergeContactQuestion
        : l10n.unmergeContactNamed(name),
    message: names.length < 2
        ? l10n.unmergeContactDescription
        : l10n.unmergeContactChats(
            switch (names.length) {
              2 => 'two',
              3 => 'three',
              _ => 'other',
            },
            names[0],
            names[1],
            names.length > 2 ? names[2] : '',
            names.length - 2,
          ),
  );
}

/// Asks whether to unmerge [contact] (see [unmergeQuestion]); true when the
/// user agrees.
Future<bool> askUnmerge(BuildContext context, MergedContact contact) async {
  final l10n = L10n.of(context);
  final question = unmergeQuestion(contact, l10n);
  final ok = await showOkCancelAlertDialog(
    context: context,
    title: question.title,
    message: question.message,
    okLabel: l10n.unmerge,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  return ok == OkCancelResult.ok;
}
