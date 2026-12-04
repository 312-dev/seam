// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The dropdown's "Automatic" pick, which clears a chosen address.
const automaticSendFrom = 'automatic';

/// Why the chat sends from [state]'s address, [name] being the other
/// person: the "From" line's tooltip and part of its semantics label.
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

/// The third line of the selected iMessage network's row in the network
/// menu, for an iMessage direct chat [room] with [name]: "From (555)
/// 010-0001", why in its tooltip and semantics label (see [sendFromWhy]),
/// then a compact "Edit" text button at its end when the chat can switch.
/// [height] high.
///
/// With no state event yet it asks the bridge ([HandleSource.fetch]) as the
/// menu opens, reading "From: checking…" until it answers and "From: not
/// known yet" when it cannot tell (the reason in the tooltip). An SMS chat
/// shows its address without Edit.
///
/// Edit opens a dropdown under it ([showSendFromDropdown]); a pick switches
/// the address through the bridge and the line follows, the network menu
/// staying open, as a field inside a panel does. A failure shows a
/// snackbar; after a 409 the bridge is asked again, so Edit goes.
class SendFromLine extends StatefulWidget {
  final Room room;
  final String name;
  final HandleSource source;

  const SendFromLine({
    required this.room,
    required this.name,
    required this.source,
    super.key,
  });

  static const double height = 28;

  @override
  State<SendFromLine> createState() => _SendFromLineState();
}

class _SendFromLineState extends State<SendFromLine> {
  HandleState? _state;
  SendFromException? _failure;
  bool _checking = false;
  bool _switching = false;
  final _edit = GlobalKey();

  @override
  void initState() {
    super.initState();
    _state = widget.source.stateOf(widget.room);
    if (_state == null) _fetch();
  }

  Future<void> _fetch() async {
    _checking = true;
    try {
      final state = await widget.source.fetch(widget.room);
      if (mounted) setState(() => _state = state);
    } on SendFromException catch (e) {
      Logs().w('Could not read the send-from address of ${widget.room.id}', e);
      if (mounted) setState(() => _failure = e);
    } finally {
      _checking = false;
    }
  }

  Future<void> _openDropdown(HandleState state) async {
    final pick = await showSendFromDropdown(
      _edit.currentContext!,
      state: state,
      name: widget.name,
    );
    if (pick == null || !mounted) return;
    final address = pick == automaticSendFrom ? null : pick;
    final current = state.sendFrom;
    final unchanged = address == null
        ? state.automatic
        : !state.automatic && current != null && sameHandle(current, address);
    if (unchanged) return;
    setState(() => _switching = true);
    try {
      final now = await widget.source.setSendFrom(widget.room, address);
      if (mounted) setState(() => _state = now);
    } on SendFromException catch (e) {
      Logs().w('The bridge did not switch ${widget.room.id} to $pick: $e');
      if (!mounted) return;
      final l10n = L10n.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            l10n.sendFromChangeFailed(sendFromFailureReason(l10n, e)),
          ),
        ),
      );
      // After a 409 the source has asked again and knows it is fixed.
      setState(() => _state = widget.source.stateOf(widget.room) ?? _state);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final state = _state;
    final failure = _failure;
    final send = state?.sendFrom;
    final String text;
    final String? why;
    if (state != null && send != null) {
      text = l10n.sendFromLine(displayHandle(send));
      why = sendFromWhy(l10n, state, widget.name);
    } else if (_checking || (state == null && failure == null)) {
      text = l10n.sendFromChecking;
      why = null;
    } else {
      text = l10n.sendFromUnknown;
      why = failure == null ? null : sendFromFailureReason(l10n, failure);
    }
    final canEdit = state != null && send != null && state.changeable;
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return SizedBox(
      height: SendFromLine.height,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              key: const ValueKey('send-from-line'),
              container: true,
              label: why == null ? text : '$text. $why',
              excludeSemantics: true,
              child: why == null ? label : Tooltip(message: why, child: label),
            ),
          ),
          if (_switching)
            const Padding(
              padding: EdgeInsetsDirectional.only(start: 8, end: 8),
              child: SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (canEdit)
            Tooltip(
              message: l10n.sendFromEditTooltip,
              child: TextButton(
                key: _edit,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size(0, SendFromLine.height),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: theme.textTheme.labelMedium,
                ),
                onPressed: () => _openDropdown(state),
                child: KeyedSubtree(
                  key: const ValueKey('send-from-edit'),
                  child: Text(l10n.edit),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Opens the dropdown of addresses under [anchorContext]'s widget, the
/// "From" line's Edit button, lined up with its end: "Automatic", the
/// address [name] writes to, then each of the user's addresses the chat
/// can send from ([HandleState.available]) with a phone or mail icon, the
/// current choice checked: Automatic unless an address was chosen.
///
/// Returns [automaticSendFrom], an address, or null when dismissed.
Future<String?> showSendFromDropdown(
  BuildContext anchorContext, {
  required HandleState state,
  required String name,
}) {
  final l10n = L10n.of(anchorContext);
  final box = anchorContext.findRenderObject()! as RenderBox;
  final overlay =
      Overlay.of(anchorContext).context.findRenderObject()! as RenderBox;
  final button = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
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
    // 4 dp under the button; showMenu lines the dropdown up with the
    // button's end when that is nearer the right of the screen.
    position: RelativeRect.fromLTRB(
      button.left,
      button.bottom + 4,
      overlay.size.width - button.right,
      0,
    ),
    constraints: const BoxConstraints(minWidth: 200, maxWidth: 280),
    items: [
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
