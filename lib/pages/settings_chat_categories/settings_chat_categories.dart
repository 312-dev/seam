// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/category_list_item.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The categories the settings switch one by one: every one but Personal,
/// where the chats of a category switched off go.
const switchableCategories = [
  ChatCategory.updates,
  ChatCategory.codes,
  ChatCategory.offers,
  ChatCategory.junk,
];

/// The summary of the Categories row in the chat settings: the categories
/// on, or Off.
String chatCategoriesSummary(L10n l10n, ChatCategorySettings settings) {
  final on = [
    for (final category in switchableCategories)
      if (settings.isOn(category)) category.label(l10n),
  ];
  return on.isEmpty
      ? l10n.chatCategoriesAllOff
      : l10n.chatCategoriesOn(on.join(', '));
}

/// Settings > Chat > Categories: the master switch and one switch per
/// category, all on until the user turns one off. They are kept in the
/// account's data (see [ChatCategorySettings]), so the account's other
/// devices follow them.
class SettingsChatCategories extends StatefulWidget {
  const SettingsChatCategories({super.key});

  @override
  State<SettingsChatCategories> createState() => _SettingsChatCategoriesState();
}

class _SettingsChatCategoriesState extends State<SettingsChatCategories> {
  Future<void> _write(Future<void> Function(Client client) change) async {
    try {
      await change(Matrix.of(context).client);
    } catch (e, s) {
      Logs().w('Could not store the chat category switches', e, s);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final settings = ChatCategorySettings.of(Matrix.of(context).client);
    return SettingsPage(
      title: l10n.chatCategories,
      nested: true,
      children: [
        SettingsGroup(
          children: [
            SettingsSwitchTile(
              title: Text(l10n.sortChatsIntoCategories),
              subtitle: Text(l10n.sortChatsIntoCategoriesDescription),
              value: settings.enabled,
              onChanged: (on) => _write(
                (client) => ChatCategorySettings.setEnabled(client, on),
              ),
            ),
          ],
        ),
        SettingsSectionHeader(
          l10n.chatCategories,
          description: l10n.chatCategoriesSectionDescription,
        ),
        SettingsGroup(
          children: [
            for (final category in switchableCategories)
              SettingsSwitchTile(
                leading: CategoryAvatar(category, size: 40),
                title: Text(category.label(l10n)),
                subtitle: Text(category.description(l10n)!),
                value: !settings.off.contains(category),
                // Disabled while the master switch is off; each keeps its
                // own state for when it comes back on.
                onChanged: settings.enabled
                    ? (on) => _write(
                        (client) => ChatCategorySettings.setCategory(
                          client,
                          category,
                          on,
                        ),
                      )
                    : null,
              ),
          ],
        ),
        SettingsCaption(l10n.chatCategoriesSyncCaption),
      ],
    );
  }
}
