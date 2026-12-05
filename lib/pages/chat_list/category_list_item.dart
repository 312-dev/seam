// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/message_preview_cache.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/room_unread.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// How a category looks: its name, icon and the hue of its avatar.
extension ChatCategoryStyle on ChatCategory {
  String label(L10n l10n) => switch (this) {
    ChatCategory.personal => l10n.chatCategoryPersonal,
    ChatCategory.updates => l10n.chatCategoryUpdates,
    ChatCategory.codes => l10n.chatCategoryCodes,
    ChatCategory.offers => l10n.chatCategoryOffers,
    ChatCategory.junk => l10n.chatCategoryJunk,
  };

  /// What the category's switch in the settings covers.
  String? description(L10n l10n) => switch (this) {
    ChatCategory.personal => null,
    ChatCategory.updates => l10n.chatCategoryUpdatesDescription,
    ChatCategory.codes => l10n.chatCategoryCodesDescription,
    ChatCategory.offers => l10n.chatCategoryOffersDescription,
    ChatCategory.junk => l10n.chatCategoryJunkDescription,
  };

  /// person for people; receipt_long for orders, bills and trips; pin for
  /// a number to type in (password is Seam's own password settings); sell,
  /// a price tag, for marketing; report for likely scams.
  IconData get icon => switch (this) {
    ChatCategory.personal => Icons.person_outline,
    ChatCategory.updates => Icons.receipt_long_outlined,
    ChatCategory.codes => Icons.pin_outlined,
    ChatCategory.offers => Icons.sell_outlined,
    ChatCategory.junk => Icons.report_outlined,
  };

  /// The seed of the category's tonal colours; null for Junk, which takes
  /// the theme's neutral container, as a grey seed comes out blue.
  Color? get _seed => switch (this) {
    ChatCategory.personal => const Color(0xFF1A73E8),
    ChatCategory.updates => const Color(0xFF8E44AD),
    ChatCategory.codes => const Color(0xFF188038),
    ChatCategory.offers => const Color(0xFFD93025),
    ChatCategory.junk => null,
  };

  /// The container and the colour on it of the category's avatar in
  /// [theme].
  ({Color container, Color onContainer}) colors(ThemeData theme) {
    final seed = _seed;
    if (seed == null) {
      return (
        container: theme.colorScheme.surfaceContainerHighest,
        onContainer: theme.colorScheme.onSurfaceVariant,
      );
    }
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: theme.brightness,
    );
    return (
      container: scheme.primaryContainer,
      onContainer: scheme.onPrimaryContainer,
    );
  }
}

/// A category's avatar: its icon on its tonal container.
class CategoryAvatar extends StatelessWidget {
  final ChatCategory category;
  final double size;

  const CategoryAvatar(
    this.category, {
    this.size = Avatar.defaultSize,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = category.colors(Theme.of(context));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.container,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Icon(
        category.icon,
        size: size * 26 / 48,
        color: colors.onContainer,
      ),
    );
  }
}

/// The row a category stands in the chat list for all of its [rooms],
/// newest first: the category's avatar and name, the newest chat's name
/// and message, its time, and how many of the chats are unread. The Codes
/// row shows a code that can still be copied (see [chatListOneTimeCode])
/// as "Code 482913" with the copy button under it.
class CategoryListItem extends StatelessWidget {
  final ChatCategory category;
  final List<Room> rooms;
  final void Function() onTap;

  const CategoryListItem({
    required this.category,
    required this.rooms,
    required this.onTap,
    super.key,
  });

  /// How many of [rooms] are unread.
  int get unreadChats => rooms.where((room) => room.countsAsUnread).length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final newest = rooms.first;
    final unread = unreadChats;
    final oneTimeCode = category == ChatCategory.codes
        ? chatListOneTimeCode(newest)
        : null;
    final lastEvent = newest.lastEvent;
    final preview = oneTimeCode != null
        ? l10n.oneTimeCodePreview(oneTimeCode.code)
        : lastEvent == null
        ? ''
        : MessagePreviewCache.preview(lastEvent, l10n, MatrixLocals(l10n)).text;
    final textColor = unread > 0
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Material(
        borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        clipBehavior: Clip.hardEdge,
        color: Colors.transparent,
        child: ListTile(
          minVerticalPadding: 9,
          minTileHeight: 0,
          titleAlignment: ListTileTitleAlignment.titleHeight,
          contentPadding: const EdgeInsets.only(left: 8, right: 8),
          onTap: onTap,
          leading: ExcludeSemantics(child: CategoryAvatar(category)),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  category.label(l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: unread > 0 ? FontWeight.w700 : null,
                    color: textColor,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4.0),
                child: Text(
                  newest.latestEventReceivedTime.localizedTimeShort(context),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: unread > 0 ? FontWeight.bold : null,
                    color: unread > 0
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${newest.getLocalizedDisplayname()}: ',
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          TextSpan(text: preview),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: TextStyle(color: textColor),
                    ),
                  ),
                  if (unread > 0) _UnreadChats(unread),
                ],
              ),
              if (oneTimeCode != null)
                Theme(data: theme, child: CopyCodeButton(oneTimeCode)),
            ],
          ),
        ),
      ),
    );
  }
}

/// How many of a category's chats are unread, in the badge of a chat's
/// unread count.
class _UnreadChats extends StatelessWidget {
  final int count;
  const _UnreadChats(this.count);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Container(
        height: 20,
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          '$count',
          style: TextStyle(
            color: theme.colorScheme.onPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            height: 1,
          ),
        ),
      ),
    );
  }
}
