// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// What the network menu returns when its "Send from" row is tapped on a
/// phone, where the submenu takes the menu's place. No room ID looks like
/// it, as those start with "!".
const sendFromChoice = 'send-from';

/// What the network menu returns for a pick in the cascading "Send from"
/// submenu on desktop: this prefix, then the pick (see
/// [showSendFromSubmenu]).
const _pickedPrefix = 'send-from:';

/// The pick in a network menu's answer [value], when it is one.
String? sendFromPickOf(String? value) =>
    value != null && value.startsWith(_pickedPrefix)
    ? value.substring(_pickedPrefix.length)
    : null;

/// The widest the "Send from" submenu grows.
const _submenuMaxWidth = 280.0;

/// The submenu's "Automatic" pick, which clears a chosen address.
const automaticSendFrom = 'automatic';

/// The line under the "Send from" row saying why the chat sends from
/// [state]'s address, [name] being the other person.
String sendFromWhy(L10n l10n, HandleState state, String name) {
  if (!state.changeable) {
    return state.sms ? l10n.sendFromSmsFixed : l10n.sendFromFixed;
  }
  final send = state.sendFrom;
  return switch (state.reason) {
    SendFromReason.addressed =>
      send != null && handleKindOf(send) == HandleKind.email
          ? l10n.sendFromWroteToAddress(name)
          : l10n.sendFromWroteToNumber(name),
    SendFromReason.chosen => switch (state.chosenBy) {
      HandleChooser.appleDevice => l10n.sendFromChosenOnDevice,
      _ => l10n.sendFromChosenHere,
    },
    _ => l10n.sendFromDefault,
  };
}

/// The network menu's "Send from" row for an iMessage direct chat [room]
/// with [name]: "Send from (555) 010-0001" over why (see [sendFromWhy]),
/// then a chevron when it can be switched. With no state event yet it asks
/// the bridge ([HandleSource.fetch]) as the menu opens, reading "Send
/// from", "Not known yet" until it answers or when the bridge is not
/// connected. A chat that cannot switch (SMS) shows the row disabled.
///
/// A tap opens the "Send from" submenu ([showSendFromSubmenu]): with a
/// mouse it cascades to the menu's side, and a pick closes both, the menu
/// answering it (see [sendFromPickOf]); on a phone, or in a window with no
/// room beside the menu, the menu closes with [sendFromChoice] and its
/// opener shows the submenu in its place.
class SendFromMenuEntry extends PopupMenuEntry<String> {
  final Room room;
  final String name;
  final HandleSource source;

  const SendFromMenuEntry({
    required this.room,
    required this.name,
    required this.source,
    super.key,
  });

  @override
  double get height => MenuRows.twoLineHeight;

  @override
  bool represents(String? value) => false;

  @override
  State<SendFromMenuEntry> createState() => _SendFromMenuEntryState();
}

class _SendFromMenuEntryState extends State<SendFromMenuEntry> {
  HandleState? _state;
  SendFromException? _failure;

  @override
  void initState() {
    super.initState();
    _state = widget.source.stateOf(widget.room);
    if (_state == null) _fetch();
  }

  Future<void> _fetch() async {
    try {
      final state = await widget.source.fetch(widget.room);
      if (mounted) setState(() => _state = state);
    } on SendFromException catch (e) {
      Logs().w('Could not read the send-from address of ${widget.room.id}', e);
      if (mounted) setState(() => _failure = e);
    }
  }

  Future<void> _open(HandleState state) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final row = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    // A cascade needs room for the submenu on one side of the menu.
    final fits =
        row.left - 4 >= _submenuMaxWidth ||
        row.right + 4 + _submenuMaxWidth <= overlay.size.width;
    if (!MenuRows.forPointer || !fits) {
      Navigator.of(context).pop(sendFromChoice);
      return;
    }
    final picked = await showSendFromSubmenu(
      context,
      state: state,
      name: widget.name,
      beside: row,
    );
    if (picked == null || !mounted) return;
    Navigator.of(context).pop('$_pickedPrefix$picked');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = _state;
    final failure = _failure;
    final send = state?.sendFrom;
    final enabled = state != null && send != null && state.changeable;
    final String label;
    final String subtitle;
    if (state != null && send != null) {
      label = l10n.sendFromAddress(displayHandle(send));
      subtitle = sendFromWhy(l10n, state, widget.name);
    } else {
      label = l10n.sendFrom;
      subtitle =
          failure == null || failure.failure == SendFromFailure.notConnected
          ? l10n.sendFromNotKnownYet
          : l10n.sendFromCheckFailed(sendFromFailureReason(l10n, failure));
    }
    return InkWell(
      key: const ValueKey('send-from-row'),
      onTap: enabled ? () => _open(state) : null,
      child: Container(
        height: MenuRows.twoLineHeight,
        padding: MenuRows.padding,
        alignment: AlignmentDirectional.centerStart,
        child: DefaultTextStyle(
          style: theme.textTheme.labelLarge!.copyWith(color: colors.onSurface),
          child: MenuRowContent(
            label: label,
            leading: Icon(
              Icons.outbox_outlined,
              color: enabled
                  ? colors.onSurfaceVariant
                  : colors.onSurfaceVariant.withValues(alpha: 0.38),
            ),
            subtitle: subtitle,
            // Keeps the row as wide as the networks' rows above it.
            trailing: SizedBox(
              width: 24,
              child: enabled
                  ? Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the "Send from" submenu for [state], [name] being the other
/// person: "Automatic", the address they write to, then each of the user's
/// addresses the chat can send from, the current choice checked: Automatic
/// unless an address was chosen. With [beside], the "Send from" row's
/// rectangle, it cascades to the left of the menu it is in, or to its
/// right when the left has no room, its first row level with that one; without, it opens where the network menu did, for
/// [anchorContext]'s widget, with a back row first.
///
/// Returns [automaticSendFrom], an address, "back" for the back row, or
/// null when dismissed.
Future<String?> showSendFromSubmenu(
  BuildContext anchorContext, {
  required HandleState state,
  required String name,
  Rect? beside,
}) {
  final l10n = L10n.of(anchorContext);
  final cascade = beside != null;
  final menuHeight = MenuRows.menuHeight(
    cascade ? 0 : 1,
    twoLineRows: 1 + state.available.length,
    dividers: cascade ? 0 : 1,
  );
  final RelativeRect position;
  if (beside != null) {
    final overlay =
        Overlay.of(anchorContext).context.findRenderObject()! as RenderBox;
    final top = beside.top - MenuRows.menuPadding;
    // Left of the menu, its right edge 4 dp from the menu's left edge,
    // when its widest fits there; else right of the menu, 4 dp from its
    // right edge. showMenu grows a menu leftward from [RelativeRect.right]
    // when [RelativeRect.left] is the larger, else rightward from
    // [RelativeRect.left]; the side not used is set just past the other so
    // the direction holds wherever the network menu is.
    final width = overlay.size.width;
    if (beside.left - 4 >= _submenuMaxWidth) {
      final right = width - (beside.left - 4);
      position = RelativeRect.fromLTRB(
        math.max(beside.left - 4, right + 1),
        top,
        right,
        0,
      );
    } else {
      final left = beside.right + 4;
      position = RelativeRect.fromLTRB(
        left,
        top,
        math.max(width - left, left + 1),
        0,
      );
    }
  } else {
    position = networkMenuPosition(anchorContext, menuHeight);
  }
  final current = state.sendFrom;
  Widget check(BuildContext context, bool on) => SizedBox(
    width: 24,
    child: on
        ? Icon(
            Icons.check,
            size: 20,
            color: Theme.of(context).colorScheme.primary,
          )
        : null,
  );
  return showMenu<String>(
    context: anchorContext,
    requestFocus: false,
    position: position,
    constraints: const BoxConstraints(
      minWidth: 200,
      maxWidth: _submenuMaxWidth,
    ),
    items: [
      if (!cascade) ...[
        menuRow(value: 'back', label: l10n.sendFrom, icon: Icons.arrow_back),
        const PopupMenuDivider(height: MenuRows.dividerHeight),
      ],
      PopupMenuItem(
        key: const ValueKey('send-from-automatic'),
        value: automaticSendFrom,
        height: MenuRows.twoLineHeight,
        padding: MenuRows.padding,
        child: Builder(
          builder: (context) => MenuRowContent(
            label: l10n.sendFromAutomatic,
            icon: Icons.auto_mode,
            subtitle: l10n.sendFromAutomaticHint(name),
            trailing: check(context, state.automatic),
          ),
        ),
      ),
      for (final address in state.available)
        PopupMenuItem(
          key: ValueKey('send-from-$address'),
          value: address,
          height: MenuRows.twoLineHeight,
          padding: MenuRows.padding,
          child: Builder(
            builder: (context) {
              final phone = handleKindOf(address) == HandleKind.phone;
              final addressed = state.addressed;
              return MenuRowContent(
                label: displayHandle(address),
                icon: phone ? Icons.phone_outlined : Icons.mail_outline,
                subtitle: addressed != null && sameHandle(address, addressed)
                    ? l10n.sendFromTheyWroteHere(name)
                    : phone
                    ? l10n.phoneNumber
                    : l10n.emailAddress,
                trailing: check(
                  context,
                  !state.automatic &&
                      current != null &&
                      sameHandle(address, current),
                ),
              );
            },
          ),
        ),
    ],
  );
}

/// Makes [room] send as [pick] from [showSendFromSubmenu] asks, behind a
/// loading dialog: an address, or [automaticSendFrom]. Nothing is asked
/// when [pick] is already [state]'s choice. A failure shows a snackbar.
Future<void> applySendFrom(
  BuildContext context, {
  required Room room,
  required HandleSource source,
  required HandleState state,
  required String pick,
}) async {
  final address = pick == automaticSendFrom ? null : pick;
  final current = state.sendFrom;
  final unchanged = address == null
      ? state.automatic
      : !state.automatic && current != null && sameHandle(current, address);
  if (unchanged) return;
  final result = await showFutureLoadingDialog<SendFromException?>(
    context: context,
    future: () async {
      try {
        await source.setSendFrom(room, address);
        return null;
      } on SendFromException catch (e) {
        return e;
      }
    },
  );
  final failure = result.asValue == null
      ? const SendFromException(SendFromFailure.other)
      : result.asValue!.value;
  if (failure == null) return;
  Logs().w('The bridge did not switch ${room.id} to $pick: $failure');
  if (!context.mounted) return;
  final l10n = L10n.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        l10n.sendFromChangeFailed(sendFromFailureReason(l10n, failure)),
      ),
    ),
  );
}
