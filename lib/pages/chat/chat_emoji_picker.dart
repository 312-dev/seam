// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/pages/chat/trust_user_key_dialog.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'chat.dart';

/// The emoji picker as a panel under the composer, in the keyboard's place,
/// on a phone and on a tablet showing one column. Elsewhere the composer's
/// emoji button opens it as a popover instead (EmojiPopover), and this
/// stays closed.
class ChatEmojiPicker extends StatelessWidget {
  final ChatController controller;
  const ChatEmojiPicker(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final open = controller.showEmojiPicker && !controller.emojiPickerAsPopover;
    return AnimatedContainer(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(),
      height: open ? MediaQuery.sizeOf(context).height / 2 : 0,
      child: open ? ChatEmojiPickerContent(controller) : null,
    );
  }
}

/// What the panel and the popover show: the emoji, and beside them a
/// Stickers tab where the chat offers stickers.
class ChatEmojiPickerContent extends StatelessWidget {
  final ChatController controller;

  /// Behind the emoji and their categories; the panel's own colours when
  /// null.
  final Color? background;

  /// Emoji per row; the picker's default when null.
  final int? columns;

  const ChatEmojiPickerContent(
    this.controller, {
    this.background,
    this.columns,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final stickers = MatrixFeatures.forClient(
      controller.room.client,
    ).isRelevant(MatrixFeature.customEmotes, room: controller.room);
    return DefaultTabController(
      initialIndex: stickers ? controller.emojiPickerInitialTab : 0,
      length: stickers ? 2 : 1,
      child: Column(
        children: [
          if (stickers)
            TabBar(
              tabs: [
                Tab(text: L10n.of(context).emojis),
                Tab(text: L10n.of(context).stickers),
              ],
            ),
          Expanded(
            child: TabBarView(
              children: [
                EmojiPicker(
                  onEmojiSelected: controller.onEmojiSelected,
                  onBackspacePressed: controller.emojiPickerBackspace,
                  config: emojiPickerConfig(
                    context,
                    background: background,
                    columns: columns,
                  ),
                ),
                if (stickers)
                  StickerPickerDialog(
                    room: controller.room,
                    onSelected: (sticker) async {
                      final target = await controller.askBeforeSending(
                        controller.composerRoom,
                      );
                      if (target == null || !context.mounted) return;
                      final proceed = await showTrustUserInRoomDialog(
                        context,
                        target,
                      );
                      if (!proceed) return;
                      target.sendEvent(
                        {
                          'body': sticker.body,
                          'info': sticker.info ?? {},
                          'url': sticker.url.toString(),
                        },
                        type: EventTypes.Sticker,
                        threadRootEventId: controller.activeThreadId,
                        threadLastEventId: controller.threadLastEventId,
                      );
                      controller.hideEmojiPicker();
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class NoRecent extends StatelessWidget {
  const NoRecent({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Text(
          L10n.of(context).emoteKeyboardNoRecents,
          style: Theme.of(context).textTheme.bodyLarge,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

/// The emoji picker's look, as the composer's picker has it: [background]
/// behind the grid and its category bar, [columns] emoji per row. The
/// reaction picker of a message's menu looks the same (see
/// pickReactionEmoji).
Config emojiPickerConfig(
  BuildContext context, {
  Color? background,
  int? columns,
}) {
  final theme = Theme.of(context);
  return Config(
    locale: Localizations.localeOf(context),
    emojiViewConfig: EmojiViewConfig(
      columns: columns ?? const EmojiViewConfig().columns,
      noRecents: const NoRecent(),
      backgroundColor: background ?? theme.colorScheme.onInverseSurface,
    ),
    bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
    categoryViewConfig: CategoryViewConfig(
      backspaceColor: theme.colorScheme.primary,
      iconColor: theme.colorScheme.primary.withAlpha(128),
      iconColorSelected: theme.colorScheme.primary,
      indicatorColor: theme.colorScheme.primary,
      backgroundColor: background ?? theme.colorScheme.surface,
    ),
    skinToneConfig: SkinToneConfig(
      dialogBackgroundColor: Color.lerp(
        theme.colorScheme.surface,
        theme.colorScheme.primaryContainer,
        0.75,
      )!,
      indicatorColor: theme.colorScheme.onSurface,
    ),
  );
}
