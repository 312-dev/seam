// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/chat_categories/sent_counts.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// One row of a chat list sorted into categories: a chat of its own, or a
/// category standing for all of its chats.
sealed class ChatListEntry<T> {
  const ChatListEntry();
}

class ChatEntry<T> extends ChatListEntry<T> {
  final T chat;
  const ChatEntry(this.chat);
}

class CategoryEntry<T> extends ChatListEntry<T> {
  final ChatCategory category;

  /// The category's chats in the order of the list, newest first.
  final List<T> chats;

  const CategoryEntry(this.category, this.chats);
}

/// [chats], newest first, with every chat outside Personal folded into one
/// row for its category. A category's row takes the place of its newest
/// chat, so categories and Personal chats interleave by their newest
/// message.
List<ChatListEntry<T>> groupByCategory<T>(
  List<T> chats,
  ChatCategory Function(T chat) categoryOf,
) {
  final entries = <ChatListEntry<T>>[];
  final rows = <ChatCategory, CategoryEntry<T>>{};
  for (final chat in chats) {
    final category = categoryOf(chat);
    if (category == ChatCategory.personal) {
      entries.add(ChatEntry(chat));
      continue;
    }
    final row = rows[category];
    if (row != null) {
      row.chats.add(chat);
    } else {
      entries.add(rows[category] = CategoryEntry(category, [chat]));
    }
  }
  return entries;
}

/// Bridges that carry SMS and RCS, the only chats the rules sort: Google
/// Messages, and iMessage, which relays an iPhone's SMS.
const _smsBridges = {'gmessages', 'imessage'};

/// The category each chat of [client] is listed in: the rules' reading of
/// the chat (see [categorizeChat]), the user's correction over it, and
/// Personal for a category switched off (see [ChatCategorySettings]).
/// Listeners hear when a count of sent messages changes a category.
class ChatCategorizer extends ChangeNotifier {
  ChatCategorizer(this.client, {required this.sentCounts}) {
    sentCounts.addListener(notifyListeners);
    _subscription = client.onSync.stream.listen(_onSync);
  }

  static final _byClient = Expando<ChatCategorizer>();

  /// The one categorizer of [client], made on first use.
  static ChatCategorizer forClient(Client client) => _byClient[client] ??=
      ChatCategorizer(client, sentCounts: SentCounts(client));

  /// Makes [categorizer] the one of [client], for a test that controls
  /// how sent messages are counted.
  @visibleForTesting
  static void debugSetFor(Client client, ChatCategorizer categorizer) =>
      _byClient[client] = categorizer;

  final Client client;
  final SentCounts sentCounts;
  StreamSubscription<SyncUpdate>? _subscription;

  /// Tells listeners when a sync changes the switches or a correction,
  /// which may have come from another device.
  void _onSync(SyncUpdate update) {
    final switches =
        update.accountData?.any(
          (event) => event.type == ChatCategorySettings.accountDataType,
        ) ??
        false;
    final corrections =
        update.rooms?.join?.values.any(
          (room) =>
              room.accountData?.any(
                (event) => event.type == ChatCategorySettings.correctionType,
              ) ??
              false,
        ) ??
        false;
    if (switches || corrections) notifyListeners();
  }

  /// The category [room] is listed in. [savedContact] says whether the
  /// chat's person is a merged contact; [latest] is the chat's newest
  /// message when the room does not have it yet, as in a push. A chat whose
  /// sent messages are not counted yet is Personal until they are, so a
  /// person's chat is never folded away while the count is read.
  ChatCategory categoryOf(
    Room room, {
    bool savedContact = false,
    Event? latest,
  }) {
    final settings = ChatCategorySettings.of(client);
    if (!settings.enabled) return ChatCategory.personal;
    return settings.listedCategory(
      _ruled(room, savedContact, latest ?? room.lastEvent),
      correction: room.chatCategoryCorrection,
    );
  }

  /// The rules' category for [room], see [categoryOf].
  ChatCategory _ruled(Room room, bool savedContact, Event? latest) {
    final isSms = _smsBridges.contains(NetworkColors.bridgeIdOfRoom(room));
    if (!isSms || room.isGroupChat || savedContact) {
      return ChatCategory.personal;
    }
    final sent = sentCounts.of(room);
    if (sent == null) return ChatCategory.personal;
    return categorizeChat(
      ChatCategoryFacts(
        sender: room.getLocalizedDisplayname(),
        text: latest?.body ?? '',
        sentCount: sent,
      ),
    ).category;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    sentCounts.removeListener(notifyListeners);
    super.dispose();
  }
}
