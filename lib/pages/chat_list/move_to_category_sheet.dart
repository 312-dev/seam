// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/category_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The categories the sheet offers. Junk is left out: it is where the
/// rules put likely scams, not a place to file a chat.
const movableCategories = [
  ChatCategory.personal,
  ChatCategory.updates,
  ChatCategory.codes,
  ChatCategory.offers,
];

/// Asks which category [room] is listed in, from the one it is in now, and
/// stores the pick as the chat's correction (see
/// [ChatCategoryRoom.setChatCategoryCorrection]), which the account's other
/// devices follow too.
Future<void> showMoveToCategorySheet(
  ChatListController controller,
  Room room,
) async {
  final context = controller.context;
  final current = controller.categoryOf(room);
  final picked = await showModalBottomSheet<ChatCategory>(
    context: context,
    showDragHandle: true,
    // Its own height, up to the screen's, scrolling past that: the default
    // cap of 9/16 of the screen cuts off the last option in a short window.
    isScrollControlled: true,
    builder: (context) => MoveToCategorySheet(room: room, current: current),
  );
  if (picked == null || picked == current) return;
  try {
    await room.setChatCategoryCorrection(picked);
  } catch (e, s) {
    Logs().w('Could not move ${room.id} to ${picked.name}', e, s);
  }
  controller.chatsChanged();
}

class MoveToCategorySheet extends StatelessWidget {
  final Room room;
  final ChatCategory current;

  const MoveToCategorySheet({
    required this.room,
    required this.current,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final name = room.getLocalizedDisplayname(MatrixLocals(l10n));
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text(
                l10n.moveChatToCategoryTitle(name),
                style: theme.textTheme.titleLarge,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                l10n.moveChatToCategoryDescription(name),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            RadioGroup<ChatCategory>(
              groupValue: current,
              onChanged: (category) => Navigator.of(context).pop(category),
              child: Column(
                children: [
                  for (final category in movableCategories)
                    RadioListTile<ChatCategory>(
                      value: category,
                      secondary: Icon(category.icon),
                      title: Text(category.label(l10n)),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
