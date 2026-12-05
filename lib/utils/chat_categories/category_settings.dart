// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:matrix/matrix.dart';

/// Which categories the chat list sorts chats into, kept in the account's
/// data so every Seam signed in to it agrees:
///
/// ```json
/// {"version": 1, "enabled": true, "categories": {"offers": false},
///  "updated_at": 1764950400000}
/// ```
///
/// Anything absent or not a boolean counts as on, so a new category starts
/// on and a client that does not know a key cannot turn it off. A write
/// changes one key of the stored event and keeps every other, including
/// keys a newer version added, and never lowers `version`.
class ChatCategorySettings {
  /// The account data event of the switches.
  static const String accountDataType = 'dev.threeonetwo.seam.chat_categories';

  /// The room account data event of a chat's correction, the category the
  /// user moved it to: `{"version": 1, "category": "updates", "set_at":
  /// 1764950400000}`, or `{}` once cleared. Per room, so moving one chat
  /// rewrites one small event rather than a list of every chat.
  static const String correctionType = 'dev.threeonetwo.seam.chat_category';

  static const int _version = 1;

  /// The master switch: off, every chat is listed on its own.
  final bool enabled;

  /// The categories switched off; their chats are listed on their own.
  final Set<ChatCategory> off;

  const ChatCategorySettings({required this.enabled, required this.off});

  /// The switches stored in [client]'s account data.
  static ChatCategorySettings of(Client client) {
    final content = client.accountData[accountDataType]?.content ?? const {};
    final categories = content['categories'];
    return ChatCategorySettings(
      enabled: content['enabled'] != false,
      off: {
        if (categories is Map)
          for (final category in ChatCategory.values)
            if (categories[category.name] == false) category,
      },
    );
  }

  /// Whether chats of [category] are sorted into it. Personal is always on:
  /// it is where every other chat goes.
  bool isOn(ChatCategory category) =>
      category == ChatCategory.personal || (enabled && !off.contains(category));

  /// Where a chat is listed: the user's [correction] if there is one, else
  /// the category the rules [ruled], and Personal when that category is off.
  ChatCategory listedCategory(
    ChatCategory ruled, {
    required ChatCategory? correction,
  }) {
    final category = correction ?? ruled;
    return isOn(category) ? category : ChatCategory.personal;
  }

  /// Turns the master switch on or off.
  static Future<void> setEnabled(Client client, bool enabled) =>
      _update(client, (content) => content['enabled'] = enabled);

  /// Turns sorting into [category] on or off.
  static Future<void> setCategory(
    Client client,
    ChatCategory category,
    bool on,
  ) => _update(client, (content) {
    final categories = content['categories'];
    content['categories'] = {
      if (categories is Map) ...categories,
      category.name: on,
    };
  });

  /// Writes the stored event back with [change] made to a copy of it.
  static Future<void> _update(
    Client client,
    void Function(Map<String, Object?> content) change,
  ) async {
    final userId = client.userID;
    if (userId == null) return;
    final content = {...?client.accountData[accountDataType]?.content};
    change(content);
    final version = content['version'];
    content['version'] = version is int && version > _version
        ? version
        : _version;
    content['updated_at'] = DateTime.now().millisecondsSinceEpoch;
    await client.setAccountData(userId, accountDataType, content);
    // The SDK updates its copy once the write comes back in a sync; keep it
    // at once so the chat list need not wait.
    client.accountData[accountDataType] = BasicEvent(
      type: accountDataType,
      content: content,
    );
  }
}

extension ChatCategoryRoom on Room {
  /// The category the user moved this chat to, or null when they did not
  /// or it names a category this version does not know.
  ChatCategory? get chatCategoryCorrection {
    final name = roomAccountData[ChatCategorySettings.correctionType]
        ?.content['category'];
    return ChatCategory.values.where((c) => c.name == name).firstOrNull;
  }

  /// Moves this chat to [category] on every device of the account, or with
  /// null gives it back to the rules.
  Future<void> setChatCategoryCorrection(ChatCategory? category) async {
    const type = ChatCategorySettings.correctionType;
    final content = category == null
        ? const <String, Object?>{}
        : {
            'version': ChatCategorySettings._version,
            'category': category.name,
            'set_at': DateTime.now().millisecondsSinceEpoch,
          };
    await client.setAccountDataPerRoom(client.userID!, id, type, content);
    roomAccountData[type] = BasicEvent(type: type, content: content);
  }
}
