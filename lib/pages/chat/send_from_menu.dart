// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// What the network menu returns when its From item is picked in a window
/// too narrow to cascade, where the submenu of addresses takes the menu's
/// place. No room ID looks like it, as those start with "!".
const sendFromChoice = 'send-from';

/// The submenu's "Automatic" pick, which clears a chosen address.
const automaticSendFrom = 'automatic';

/// What the submenu returns for its back row, shown when it takes the
/// network menu's place.
const sendFromBack = 'back';

/// The widest the submenu of addresses grows.
const _submenuMaxWidth = 280.0;

/// The narrowest window the submenu cascades in: Material 3's medium window
/// width. Narrower, it takes the network menu's place.
const _cascadeMinWindowWidth = 600.0;

/// Why the chat sends from [state]'s address, [name] being the other
/// person: the From item's tooltip and part of its semantics label.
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

/// The address an iMessage direct chat [room] with [name] sends from, as
/// the network menu's From item shows it, kept by the network button
/// across the menu's openings so that a switch still going on shows when
/// the menu opens again.
///
/// [load] reads it from the bridge's state event, or asks the bridge
/// ([HandleSource.fetch]) when there is none; [choose] switches it, calling
/// [onFailure] when the bridge refuses.
class SendFromController extends ChangeNotifier {
  final Room room;
  final String name;
  final HandleSource source;
  final void Function(SendFromException failure)? onFailure;

  SendFromController({
    required this.room,
    required this.name,
    required this.source,
    this.onFailure,
  });

  HandleState? _state;
  SendFromException? _failure;
  bool _checking = false;
  bool _switching = false;
  bool _disposed = false;

  /// The bridge's answer, or null before it has one.
  HandleState? get state => _state;

  /// Why the bridge could not be asked, when it could not.
  SendFromException? get failure => _failure;

  /// Whether the bridge is being asked for the address.
  bool get checking => _checking;

  /// Whether a switch is going on.
  bool get switching => _switching;

  /// Whether a pick can be made: the address is known and the chat can
  /// switch, and no switch is going on.
  bool get canChoose {
    final state = _state;
    return !_switching &&
        state != null &&
        state.sendFrom != null &&
        state.changeable;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Reads the address from the state event, or asks the bridge when there
  /// is none and it is not being asked already.
  void load() {
    if (_switching) return;
    final known = source.stateOf(room);
    if (known != null) {
      _state = known;
      _failure = null;
      _changed();
    } else if (!_checking) {
      _fetch();
    }
  }

  Future<void> _fetch() async {
    _checking = true;
    _failure = null;
    _changed();
    try {
      _state = await source.fetch(room);
    } on SendFromException catch (e) {
      Logs().w('Could not read the send-from address of ${room.id}', e);
      _failure = e;
    } finally {
      _checking = false;
      _changed();
    }
  }

  /// Makes the chat send as [pick] from the submenu: an address, or
  /// [automaticSendFrom]. Nothing is asked when it is already the choice.
  Future<void> choose(String pick) async {
    final state = _state;
    if (state == null || _switching) return;
    final address = pick == automaticSendFrom ? null : pick;
    final current = state.sendFrom;
    final unchanged = address == null
        ? state.automatic
        : !state.automatic && current != null && sameHandle(current, address);
    if (unchanged) return;
    _switching = true;
    _changed();
    try {
      _state = await source.setSendFrom(room, address);
    } on SendFromException catch (e) {
      Logs().w('The bridge did not switch ${room.id} to $pick: $e');
      // After a 409 the source has asked again and knows it is fixed.
      _state = source.stateOf(room) ?? _state;
      if (!_disposed) onFailure?.call(e);
    } finally {
      _switching = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The network menu's From item, a row of its own right under the selected
/// iMessage network and nested under it: "From (555) 010-0001" lined up
/// with the network's name, a "↳" in the logo's place, why in its tooltip
/// and semantics label (see [sendFromWhy]), and a chevron at its end when
/// the chat can switch, the submenu of addresses being one step away.
///
/// It reads "From: checking…" while the bridge is asked and "From: not
/// known yet" when it cannot tell (the reason in the tooltip), and is
/// disabled then, in an SMS chat, which cannot switch, and after a 409. A
/// switch going on shows a progress ring in the chevron's place.
///
/// A tap, or the arrow towards the line's end, opens the submenu
/// ([showSendFromSubmenu]): in a window of Material 3's medium width or
/// wider, with room beside the menu, it cascades there and a pick switches
/// the address with the menu left open; narrower, the menu closes with
/// [sendFromChoice] and its opener shows the submenu in its place.
class SendFromMenuEntry extends PopupMenuEntry<String> {
  final SendFromController controller;

  const SendFromMenuEntry(this.controller, {super.key});

  @override
  double get height => MenuRows.height;

  @override
  bool represents(String? value) => false;

  @override
  State<SendFromMenuEntry> createState() => _SendFromMenuEntryState();
}

class _SendFromMenuEntryState extends State<SendFromMenuEntry> {
  SendFromController get _controller => widget.controller;

  Future<void> _open() async {
    final state = _controller.state;
    if (state == null || !_controller.canChoose) return;
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final row = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    // A cascade needs a medium window and room on one side of the menu.
    final fits =
        overlay.size.width >= _cascadeMinWindowWidth &&
        (row.left - 4 >= _submenuMaxWidth ||
            row.right + 4 + _submenuMaxWidth <= overlay.size.width);
    if (!fits) {
      Navigator.of(context).pop(sendFromChoice);
      return;
    }
    final picked = await showSendFromSubmenu(
      context,
      state: state,
      name: _controller.name,
      beside: row,
    );
    if (picked == null || !mounted) return;
    _controller.choose(picked);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    if (event.logicalKey != forward || !_controller.canChoose) {
      return KeyEventResult.ignored;
    }
    _open();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final l10n = L10n.of(context);
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final state = _controller.state;
      final failure = _controller.failure;
      final send = state?.sendFrom;
      final String text;
      final String? why;
      if (state != null && send != null) {
        text = l10n.sendFromLine(displayHandle(send));
        why = sendFromWhy(l10n, state, _controller.name);
      } else if (_controller.checking || failure == null) {
        text = l10n.sendFromChecking;
        why = null;
      } else {
        text = l10n.sendFromUnknown;
        why = sendFromFailureReason(l10n, failure);
      }
      final enabled = _controller.canChoose;
      final faded = colors.onSurface.withValues(alpha: 0.38);
      final Widget? trailing;
      if (_controller.switching) {
        trailing = const SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      } else if (enabled) {
        trailing = Icon(
          Icons.chevron_right,
          size: 20,
          color: colors.onSurfaceVariant,
        );
      } else {
        trailing = null;
      }
      final row = InkWell(
        key: const ValueKey('send-from-item'),
        onTap: enabled ? _open : null,
        child: Container(
          height: MenuRows.height,
          padding: MenuRows.padding,
          alignment: AlignmentDirectional.centerStart,
          child: DefaultTextStyle(
            style: theme.textTheme.labelLarge!.copyWith(
              color: enabled || _controller.switching
                  ? colors.onSurfaceVariant
                  : faded,
            ),
            child: MenuRowContent(
              label: text,
              // The nesting mark, in the network logo's place, so the text
              // lines up with the network's name.
              leading: Icon(
                Icons.subdirectory_arrow_right,
                color: enabled ? colors.onSurfaceVariant : faded,
              ),
              // Keeps the row as wide as the networks' rows above it.
              trailing: SizedBox(
                width: 24,
                child: trailing == null ? null : Center(child: trailing),
              ),
            ),
          ),
        ),
      );
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Semantics(
          container: true,
          button: true,
          enabled: enabled,
          label: why == null ? text : '$text. $why',
          excludeSemantics: true,
          onTap: enabled ? _open : null,
          child: why == null ? row : Tooltip(message: why, child: row),
        ),
      );
    },
  );
}

/// A submenu row that closes the submenu on the arrow towards the line's
/// start, as Escape does, answering [onBack]. With [autofocus] the row
/// takes focus as the submenu opens, as Material 3 asks of a menu opened
/// from the keyboard.
class _SubmenuRow extends PopupMenuEntry<String> {
  final PopupMenuItem<String> item;
  final String? onBack;
  final bool autofocus;

  const _SubmenuRow(this.item, {this.onBack, this.autofocus = false});

  @override
  double get height => item.height;

  @override
  bool represents(String? value) => item.represents(value);

  @override
  State<_SubmenuRow> createState() => _SubmenuRowState();
}

class _SubmenuRowState extends State<_SubmenuRow> {
  // Not focusable itself: the item's own focus is its child.
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _node.children.firstOrNull?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    onKeyEvent: (node, event) {
      final backward = Directionality.of(context) == TextDirection.rtl
          ? LogicalKeyboardKey.arrowRight
          : LogicalKeyboardKey.arrowLeft;
      if (event is KeyUpEvent || event.logicalKey != backward) {
        return KeyEventResult.ignored;
      }
      Navigator.of(context).pop(widget.onBack);
      return KeyEventResult.handled;
    },
    child: widget.item,
  );
}

/// Opens the submenu of addresses for [state], [name] being the other
/// person: "Automatic", the address they write to, then each of the user's
/// addresses the chat can send from with a phone or mail icon, the current
/// choice checked: Automatic unless an address was chosen.
///
/// With [beside], the From item's rectangle, it cascades to the left of the
/// menu it is in, or to its right when the left has no room, its first row
/// level with the item. Without, it opens where the network menu did, for
/// [anchorContext]'s widget, with a "‹ From" back row first. The arrow
/// towards the line's start closes it, as Escape does, the back row's way
/// when it has one.
///
/// Returns [automaticSendFrom], an address, [sendFromBack], or null when
/// dismissed.
Future<String?> showSendFromSubmenu(
  BuildContext anchorContext, {
  required HandleState state,
  required String name,
  Rect? beside,
}) {
  final l10n = L10n.of(anchorContext);
  final cascade = beside != null;
  final back = cascade ? null : sendFromBack;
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
    // With a keyboard, as on desktop, focus moves into the submenu so its
    // arrows work; on a phone it stays put, keeping the keyboard up.
    requestFocus: MenuRows.forPointer,
    position: position,
    constraints: const BoxConstraints(
      minWidth: 200,
      maxWidth: _submenuMaxWidth,
    ),
    items: [
      if (!cascade) ...[
        _SubmenuRow(
          PopupMenuItem(
            key: const ValueKey('send-from-back'),
            value: sendFromBack,
            height: MenuRows.height,
            padding: MenuRows.padding,
            child: MenuRowContent(
              label: l10n.sendFrom,
              icon: Icons.chevron_left,
            ),
          ),
          onBack: back,
          autofocus: MenuRows.forPointer,
        ),
        const PopupMenuDivider(height: MenuRows.dividerHeight),
      ],
      _SubmenuRow(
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
        onBack: back,
        autofocus: cascade && MenuRows.forPointer,
      ),
      for (final address in state.available)
        _SubmenuRow(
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
          onBack: back,
        ),
    ],
  );
}
