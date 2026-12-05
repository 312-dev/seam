// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/chat_emoji_picker.dart';
import 'package:fluffychat/pages/chat/emoji_popover.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the emoji picker to react with any emoji, in the shell of the
/// composer's emoji popover (see EmojiPopover): the menu surface, its size
/// and corners, here with its top left at [position] in window coordinates,
/// where the button in the message menu's reaction pill was, kept inside
/// the window.
/// Returns the emoji picked, or null when the popover is dismissed.
Future<String?> pickReactionEmoji(BuildContext context, Offset position) =>
    showGeneralDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => _ReactionEmojiPopover(position),
    );

class _ReactionEmojiPopover extends StatelessWidget {
  final Offset position;

  const _ReactionEmojiPopover(this.position);

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    const inset = EmojiPopoverGeometry.inset;
    final width = math.max(
      0.0,
      math.min(EmojiPopoverGeometry.width, window.width - 2 * inset),
    );
    final height = math.max(
      0.0,
      math.min(EmojiPopoverGeometry.height, window.height - 2 * inset),
    );
    final surface = FluffyThemes.menuColor(Theme.of(context).colorScheme);
    return Stack(
      children: [
        Positioned(
          left: position.dx.clamp(inset, window.width - inset - width),
          top: position.dy.clamp(inset, window.height - inset - height),
          width: width,
          height: height,
          child: Material(
            key: const ValueKey('reaction-emoji-popover'),
            color: surface,
            surfaceTintColor: Colors.transparent,
            elevation: FluffyThemes.menuElevation,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(EmojiPopoverGeometry.radius),
            ),
            clipBehavior: Clip.antiAlias,
            child: EmojiPicker(
              onEmojiSelected: (_, emoji) =>
                  Navigator.of(context).pop(emoji.emoji),
              config: emojiPickerConfig(
                context,
                background: surface,
                columns: EmojiPopoverGeometry.columns,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
