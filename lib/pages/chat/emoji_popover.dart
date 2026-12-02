// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/chat_emoji_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chat.dart';

/// Where the emoji popover goes and how big it is.
abstract final class EmojiPopoverGeometry {
  /// Emoji per row: nine of the picker's 28 dp emoji in 40 dp cells.
  static const int columns = 9;

  static const double width = 360;

  /// Nine rows and part of a tenth under the category bar, so the grid
  /// reads as one that scrolls. The Stickers tab, when there, comes out of
  /// the same height, so the popover is one size in every chat.
  static const double height = 420;

  /// Between the composer's pill and the popover.
  static const double gap = 8;

  /// The least it keeps from the window's edges.
  static const double inset = 12;

  /// Material 3's menu container shape (md.comp.menus.container.shape).
  static const double radius = 16;

  /// The glyph's size in the emoji button.
  static const double glyph = 24;

  /// The popover for the emoji [button] (the button's box, its glyph
  /// centred in it) and the composer's [pill], both in window coordinates,
  /// in a [window] of that size: its right edge on the glyph's right edge
  /// and its bottom [gap] above the pill, then moved and cut down to stay
  /// [inset] inside the window.
  static Rect rectFor({
    required Rect button,
    required Rect pill,
    required Size window,
  }) {
    final glyphRight = button.center.dx + glyph / 2;
    final w = math.max(0.0, math.min(width, window.width - 2 * inset));
    final left = (glyphRight - w).clamp(inset, window.width - inset - w);
    final bottom = pill.top - gap;
    final h = math.max(0.0, math.min(height, bottom - inset));
    return Rect.fromLTWH(left, bottom - h, w, h);
  }
}

/// The composer's emoji button, with the emoji picker opening over the
/// chat as a popover anchored to it while
/// [ChatController.emojiPickerAsPopover] says so. A click on the button
/// does not count as one outside the popover.
class EmojiPopoverAnchor extends StatefulWidget {
  final ChatController controller;

  /// The emoji button.
  final Widget child;

  const EmojiPopoverAnchor({
    required this.controller,
    required this.child,
    super.key,
  });

  /// The tap region of the popover and its button.
  static const tapRegion = EmojiPopoverAnchor;

  @override
  State<EmojiPopoverAnchor> createState() => _EmojiPopoverAnchorState();
}

class _EmojiPopoverAnchorState extends State<EmojiPopoverAnchor> {
  /// Always shown: the overlay holds the popover while it is open and
  /// nothing otherwise.
  final _portal = OverlayPortalController()..show();

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final open = controller.showEmojiPicker && controller.emojiPickerAsPopover;
    return OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) => open
          ? EmojiPopover(controller, button: context)
          : const SizedBox.shrink(),
      child: TapRegion(
        key: const ValueKey('emoji-popover-anchor'),
        groupId: EmojiPopoverAnchor.tapRegion,
        child: widget.child,
      ),
    );
  }
}

/// The emoji picker over the chat, in Material 3's menu surface: the app's
/// menu colour (FluffyThemes.menuColor), menu elevation, and 16 dp corners.
/// It takes focus while open; Escape, a click outside it and the emoji
/// button close it and give the composer focus back.
class EmojiPopover extends StatefulWidget {
  final ChatController controller;

  /// Where the emoji button is.
  final BuildContext button;

  const EmojiPopover(this.controller, {required this.button, super.key});

  @override
  State<EmojiPopover> createState() => _EmojiPopoverState();
}

class _EmojiPopoverState extends State<EmojiPopover> {
  final _focus = FocusNode(debugLabel: 'emoji popover');

  @override
  void initState() {
    super.initState();
    // A composer that grows by a line moves the popover up with it.
    widget.controller.sendController.addListener(_composerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    widget.controller.sendController.removeListener(_composerChanged);
    _focus.dispose();
    super.dispose();
  }

  void _composerChanged() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) setState(() {});
  });

  static Rect? _rectOf(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final button = _rectOf(widget.button);
    final pill = _rectOf(widget.controller.composerPillKey.currentContext);
    if (button == null || pill == null) return const SizedBox.shrink();
    final rect = EmojiPopoverGeometry.rectFor(
      button: button,
      pill: pill,
      window: window,
    );
    final surface = FluffyThemes.menuColor(Theme.of(context).colorScheme);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: rect,
          child: TapRegion(
            groupId: EmojiPopoverAnchor.tapRegion,
            onTapOutside: (_) => widget.controller.closeEmojiPopover(),
            child: Focus(
              focusNode: _focus,
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent ||
                    event.logicalKey != LogicalKeyboardKey.escape) {
                  return KeyEventResult.ignored;
                }
                widget.controller.closeEmojiPopover();
                return KeyEventResult.handled;
              },
              child: Material(
                key: const ValueKey('emoji-popover'),
                color: surface,
                surfaceTintColor: Colors.transparent,
                elevation: FluffyThemes.menuElevation,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    EmojiPopoverGeometry.radius,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: ChatEmojiPickerContent(
                  widget.controller,
                  background: surface,
                  columns: EmojiPopoverGeometry.columns,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
