// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// Support levels a bridge gives a feature in `com.beeper.room_features`,
/// as defined by `CapabilitySupportLevel` in mautrix-go
/// (`event/capabilities.go`).
abstract final class CapabilityLevel {
  /// Unsupported, and messages using it are rejected.
  static const int rejected = -2;

  /// Unsupported with no fallback: the message goes through, but data may be
  /// lost.
  static const int dropped = -1;

  /// Unsupported, but the bridge may have a fallback.
  static const int unsupported = 0;

  /// Partially supported, for example converted to another format.
  static const int partial = 1;

  /// Fully supported.
  static const int full = 2;

  /// Whether content at [level] arrives intact: neither dropped nor
  /// rejected.
  static bool usable(int level) => level >= unsupported;

  /// Whether a bridge refuses a message using a feature at [level]
  /// (mautrix-go `CapabilitySupportLevel.Reject`).
  static bool rejects(int level) => level <= rejected;

  /// Whether the app offers an action at [level]: partly or fully
  /// supported (mautrix-go `CapabilitySupportLevel.Partial`, which bridgev2
  /// itself checks before it passes a reply, thread or edit on).
  static bool offered(int level) => level >= partial;
}

/// Keys of the `formatting` map, mautrix-go's `FormattingFeature`, that the
/// app has a control for.
abstract final class FormattingFeature {
  static const String bold = 'bold';
  static const String italic = 'italic';
}

/// Message types that are keys of the `file` map. Besides the real
/// `msgtype` values, mautrix uses the voice flag's key for voice messages.
abstract final class CapabilityMsgType {
  static const String image = MessageTypes.Image;
  static const String video = MessageTypes.Video;
  static const String audio = MessageTypes.Audio;
  static const String file = MessageTypes.File;
  static const String voice = 'org.matrix.msc3245.voice';
}

/// Keys of the `member_actions` map: membership changes the user may ask
/// the bridge to make on the remote network, mautrix-go's `MemberAction`.
abstract final class MemberAction {
  static const String ban = 'ban';
  static const String kick = 'kick';
  static const String leave = 'leave';
  static const String revokeInvite = 'revoke_invite';
  static const String invite = 'invite';
}

/// What a room accepts for one message type: one entry of the `file` map,
/// mautrix-go's `FileFeatures`.
class FileFeatures {
  /// Support level per mime type. Keys are exact (`image/png`), a subtype
  /// wildcard (`image/*`) or `*/*`.
  final Map<String, int> mimeTypes;

  /// Support level for a caption on this message type. Absent is 0.
  final int caption;

  /// Largest accepted file in bytes, or null for no limit.
  final int? maxSize;

  const FileFeatures({
    required this.mimeTypes,
    this.caption = CapabilityLevel.unsupported,
    this.maxSize,
  });

  /// Parses one entry, or returns null when [json] is not an object.
  /// Members of the wrong type are skipped.
  static FileFeatures? fromJson(Object? json) {
    if (json is! Map) return null;
    final mimeTypes = <String, int>{};
    final rawMimes = json['mime_types'];
    if (rawMimes is Map) {
      for (final entry in rawMimes.entries) {
        final key = entry.key;
        final level = entry.value;
        if (key is String && level is int) {
          mimeTypes[key.toLowerCase()] = level;
        }
      }
    }
    final caption = json['caption'];
    final maxSize = json['max_size'];
    return FileFeatures(
      mimeTypes: mimeTypes,
      caption: caption is int ? caption : CapabilityLevel.unsupported,
      maxSize: maxSize is int && maxSize > 0 ? maxSize : null,
    );
  }

  /// The support level of [mimeType], looked up as mautrix-go's
  /// `GetMimeSupport` does: the exact type, then the type without
  /// parameters, then `type/*`, then `*/*`, else rejected. The most specific
  /// listed key wins even when a wildcard has a higher level.
  int mimeSupport(String mimeType) {
    final mime = mimeType.toLowerCase().trim();
    final exact = mimeTypes[mime];
    if (exact != null) return exact;
    final semicolon = mime.indexOf(';');
    if (semicolon != -1) {
      final plain = mimeTypes[mime.substring(0, semicolon).trim()];
      if (plain != null) return plain;
    }
    final slash = mime.indexOf('/');
    if (slash > 0) {
      final general = mimeTypes['${mime.substring(0, slash)}/*'];
      if (general != null) return general;
    }
    return mimeTypes['*/*'] ?? CapabilityLevel.rejected;
  }

  /// Mime types listed at a usable level, for telling the user what the
  /// chat takes.
  List<String> get usableMimeTypes => [
    for (final entry in mimeTypes.entries)
      if (CapabilityLevel.usable(entry.value)) entry.key,
  ];
}

/// The parts of a room's `com.beeper.room_features` state event this app
/// reads, which mautrix bridges publish to say what the remote network
/// accepts: media (`file`), state changes (`state`), membership changes
/// (`member_actions`), and what can be done to messages and the chat
/// (replies, threads, edits, deletes, reactions, polls, locations,
/// formatting and the rest below).
///
/// The JSON names and meanings are mautrix-go's `RoomFeatures` struct in
/// `event/capabilities.go`, as of commit ef9b6a2833c4 (2026-11-24, after
/// v0.33.0). Every member there is `omitzero` or `omitempty`, so a bridge
/// leaves out whatever is at Go's zero value, and a member missing from an
/// event means that zero value: level 0 ([CapabilityLevel.unsupported]),
/// false, or no limit for the `max_*` bounds and `reaction_count`, which
/// bridgev2 enforces only when above zero (`bridgev2/portal.go`,
/// `handleMatrixEdit`). Members this class does not know are ignored.
///
/// A room without the event, or whose event has no content (as a cleared
/// state event has), is [declared] false: it has no restrictions, so plain
/// Matrix rooms and bridges that publish no features (legacy mautrix
/// bridges) offer everything, as if this class did not exist.
///
/// For media the rule is looser: a declared room whose `file` member is
/// missing or not an object still accepts everything. State and membership
/// changes the event does not list count as refused, declared or not;
/// callers ask about those only for bridged rooms.
class RoomFeatures {
  static const String eventType = 'com.beeper.room_features';

  /// Whether the room publishes the event with any content. When false, the
  /// checks from [allowsReply] to [allowsFormatting] all hold.
  final bool declared;

  /// Features per message type, or null when the room states none.
  final Map<String, FileFeatures>? file;

  /// Support level per state event type the user may change, such as
  /// `m.room.name`, from the event's `state` member (mautrix-go's
  /// `StateFeatureMap`). Null when the room states none.
  final Map<String, int>? state;

  /// Support level per membership change, such as [MemberAction.invite],
  /// from the event's `member_actions` member (mautrix-go's
  /// `MemberFeatureMap`). Null when the room states none.
  final Map<String, int>? memberActions;

  /// Support level per [FormattingFeature] key (`formatting`, mautrix-go's
  /// `FormattingFeatureMap`), such as `bold`. Null when the room states
  /// none, which for a declared room makes every feature level 0.
  final Map<String, int>? formatting;

  /// Longest text message in characters as the network counts them
  /// (`max_text_length`), or null for no limit.
  final int? maxTextLength;

  /// Support level for `m.location` messages (`location_message`).
  final int locationMessage;

  /// Support level for starting a poll (`poll`).
  final int poll;

  /// Support level for Matrix threads (`thread`).
  final int thread;

  /// Support level for replies (`reply`).
  final int reply;

  /// Support level for edits (`edit`).
  final int edit;

  /// How many times a message may be edited (`edit_max_count`), or null for
  /// no limit.
  final int? editMaxCount;

  /// How old a message may be and still be edited (`edit_max_age`, in
  /// seconds), or null for no limit.
  final Duration? editMaxAge;

  /// Support level for deleting a message for everyone (`delete`), which a
  /// Matrix redaction asks for.
  final int delete;

  /// Whether the network deletes a message for the user alone
  /// (`delete_for_me`); see [allowsDeleteForMe].
  final bool deleteForMe;

  /// How old a message may be and still be deleted (`delete_max_age`, in
  /// seconds), or null for no limit.
  final Duration? deleteMaxAge;

  /// Whether the bridge deletes the chat on the network when asked with
  /// `com.beeper.delete_chat` (`delete_chat`).
  final bool deleteChat;

  /// Support level for reactions (`reaction`).
  final int reaction;

  /// How many reactions one person keeps on a message (`reaction_count`),
  /// or null for no limit. Past it, bridgev2 removes the oldest.
  final int? reactionCount;

  /// The only emoji allowed as reactions (`allowed_reactions`), or null when
  /// any is.
  final List<String>? allowedReactions;

  /// Whether custom emoji (an image pack's `mxc://` emoticons) work as
  /// reactions (`custom_emoji_reactions`).
  final bool customEmojiReactions;

  /// Whether the bridge carries read receipts to the network
  /// (`read_receipts`).
  final bool readReceipts;

  /// Whether the bridge carries typing notifications to the network
  /// (`typing_notifications`).
  final bool typingNotifications;

  /// Whether the bridge carries archiving a chat to the network
  /// (`archive`).
  final bool archive;

  /// Whether the bridge carries `m.marked_unread` to the network
  /// (`mark_as_unread`).
  final bool markAsUnread;

  const RoomFeatures({
    this.declared = false,
    this.file,
    this.state,
    this.memberActions,
    this.formatting,
    this.maxTextLength,
    this.locationMessage = CapabilityLevel.unsupported,
    this.poll = CapabilityLevel.unsupported,
    this.thread = CapabilityLevel.unsupported,
    this.reply = CapabilityLevel.unsupported,
    this.edit = CapabilityLevel.unsupported,
    this.editMaxCount,
    this.editMaxAge,
    this.delete = CapabilityLevel.unsupported,
    this.deleteForMe = false,
    this.deleteMaxAge,
    this.deleteChat = false,
    this.reaction = CapabilityLevel.unsupported,
    this.reactionCount,
    this.allowedReactions,
    this.customEmojiReactions = false,
    this.readReceipts = false,
    this.typingNotifications = false,
    this.archive = false,
    this.markAsUnread = false,
  });

  static const RoomFeatures unrestricted = RoomFeatures();

  /// Whether the room puts no limit on media: it has no `file` member.
  bool get isUnrestricted => file == null;

  /// Parses the content of a `com.beeper.room_features` event.
  factory RoomFeatures.fromJson(Object? content) {
    if (content is! Map || content.isEmpty) return unrestricted;
    int level(String key) => switch (content[key]) {
      final int level => level,
      _ => CapabilityLevel.unsupported,
    };
    bool flag(String key) => content[key] == true;
    int? bound(String key) => switch (content[key]) {
      final int value when value > 0 => value,
      _ => null,
    };
    Duration? seconds(String key) => switch (content[key]) {
      final num value when value > 0 => Duration(
        milliseconds: (value * 1000).round(),
      ),
      _ => null,
    };
    final rawFormatting = content['formatting'];
    Map<String, int>? formatting;
    if (rawFormatting is Map) {
      formatting = {
        for (final entry in rawFormatting.entries)
          if (entry.key case final String feature)
            if (entry.value case final int level) feature: level,
      };
    }
    final rawAllowed = content['allowed_reactions'];
    final allowedReactions = rawAllowed is List
        ? rawAllowed.whereType<String>().toList()
        : null;
    final rawState = content['state'];
    Map<String, int>? state;
    if (rawState is Map) {
      state = {
        for (final entry in rawState.entries)
          if (entry.key case final String type)
            if (entry.value case {'level': final int level}) type: level,
      };
    }
    final rawMembers = content['member_actions'];
    Map<String, int>? memberActions;
    if (rawMembers is Map) {
      memberActions = {
        for (final entry in rawMembers.entries)
          if (entry.key case final String action)
            if (entry.value case final int level) action: level,
      };
    }
    final rawFile = content['file'];
    Map<String, FileFeatures>? file;
    if (rawFile is Map) {
      file = {};
      for (final entry in rawFile.entries) {
        final key = entry.key;
        final features = FileFeatures.fromJson(entry.value);
        if (key is String && features != null) file[key] = features;
      }
    }
    return RoomFeatures(
      declared: true,
      file: file,
      state: state,
      memberActions: memberActions,
      formatting: formatting,
      maxTextLength: bound('max_text_length'),
      locationMessage: level('location_message'),
      poll: level('poll'),
      thread: level('thread'),
      reply: level('reply'),
      edit: level('edit'),
      editMaxCount: bound('edit_max_count'),
      editMaxAge: seconds('edit_max_age'),
      delete: level('delete'),
      deleteForMe: flag('delete_for_me'),
      deleteMaxAge: seconds('delete_max_age'),
      deleteChat: flag('delete_chat'),
      reaction: level('reaction'),
      reactionCount: bound('reaction_count'),
      // mautrix-go leaves an empty list out (omitempty), so an empty one
      // limits nothing either.
      allowedReactions: allowedReactions == null || allowedReactions.isEmpty
          ? null
          : allowedReactions,
      customEmojiReactions: flag('custom_emoji_reactions'),
      readReceipts: flag('read_receipts'),
      typingNotifications: flag('typing_notifications'),
      archive: flag('archive'),
      markAsUnread: flag('mark_as_unread'),
    );
  }

  /// The features of [room], from its newest `com.beeper.room_features`
  /// event. Each bridge sends the event under its own state key, so the one
  /// with the latest timestamp wins. Reads only state already in memory;
  /// see [load].
  factory RoomFeatures.of(Room room) {
    final events = room.states[eventType]?.values;
    if (events == null || events.isEmpty) return unrestricted;
    StrippedStateEvent? newest;
    var newestTs = -1;
    for (final event in events) {
      final ts = event is Event
          ? event.originServerTs.millisecondsSinceEpoch
          : 0;
      if (newest == null || ts > newestTs) {
        newest = event;
        newestTs = ts;
      }
    }
    return RoomFeatures.fromJson(newest?.content);
  }

  /// Like [RoomFeatures.of], after loading the room's remaining state from
  /// the database. The SDK keeps only a few state types in memory until a
  /// room's timeline is opened, and a merged contact can send to a room that
  /// was never opened.
  static Future<RoomFeatures> load(Room room) async {
    try {
      await room.postLoad();
    } catch (e, s) {
      Logs().w('Unable to load room state for room features', e, s);
    }
    return RoomFeatures.of(room);
  }

  /// The entry for [msgType], or null when the room has none (a restricted
  /// room then refuses that message type).
  FileFeatures? featuresFor(String msgType) => file?[msgType];

  /// The support level of [mimeType] sent as [msgType].
  int mimeSupport(String msgType, String mimeType) {
    final file = this.file;
    if (file == null) return CapabilityLevel.full;
    final features = file[msgType];
    if (features == null) return CapabilityLevel.rejected;
    return features.mimeSupport(mimeType);
  }

  /// Whether [mimeType] sent as [msgType] arrives intact.
  bool acceptsMime(String msgType, String mimeType) =>
      CapabilityLevel.usable(mimeSupport(msgType, mimeType));

  /// Whether the bridge refuses [mimeType] sent as [msgType].
  bool rejectsMime(String msgType, String mimeType) =>
      CapabilityLevel.rejects(mimeSupport(msgType, mimeType));

  /// Whether a caption on [msgType] arrives intact. A message type the room
  /// has no entry for is refused whole, so its caption level does not
  /// matter and this returns true.
  bool acceptsCaption(String msgType) {
    final features = featuresFor(msgType);
    if (features == null) return true;
    return CapabilityLevel.usable(features.caption);
  }

  /// Whether the remote network takes a change of the state event [type],
  /// such as a new group name or photo. False when the room does not say:
  /// for a bridged chat, a change the network ignores would only show on
  /// Matrix.
  bool allowsState(String type) =>
      (state?[type] ?? CapabilityLevel.rejected) > CapabilityLevel.unsupported;

  /// Whether the remote network takes the membership change [action], such
  /// as [MemberAction.invite]. False when the room does not say: a bridge
  /// that lists no member actions makes none on the network.
  bool allowsMemberAction(String action) =>
      (memberActions?[action] ?? CapabilityLevel.rejected) >
      CapabilityLevel.unsupported;

  /// Largest accepted [msgType] file in bytes, or null for no limit.
  int? maxSize(String msgType) => featuresFor(msgType)?.maxSize;

  // What the app offers for messages and the chat. A room that is not
  // [declared] offers everything; a declared one offers what is at least
  // partly supported (CapabilityLevel.offered). The app hides what is not
  // offered rather than showing it disabled, and asks again on every build
  // or menu, so a changed declaration shows without reopening the chat.

  bool _offers(int level) => !declared || CapabilityLevel.offered(level);

  /// Whether Reply is offered.
  bool get allowsReply => _offers(reply);

  /// Whether Reply in thread is offered.
  bool get allowsThread => _offers(thread);

  /// Whether the room takes edits at all; see [allowsEditOf] for one
  /// message.
  bool get allowsEdit => _offers(edit);

  /// Whether a message sent at [sentAt] and edited [editCount] times so far
  /// may be edited at [now] (the current time when null): edits are
  /// [allowsEdit], [editCount] is under [editMaxCount] and the message is
  /// no older than [editMaxAge], as bridgev2 checks them.
  bool allowsEditOf(DateTime sentAt, {int editCount = 0, DateTime? now}) {
    if (!allowsEdit) return false;
    final maxCount = editMaxCount;
    if (maxCount != null && editCount >= maxCount) return false;
    final maxAge = editMaxAge;
    return maxAge == null ||
        !(now ?? DateTime.now()).isAfter(sentAt.add(maxAge));
  }

  /// Whether the room takes deleting a message for everyone at all; see
  /// [allowsDeleteOf] for one message.
  bool get allowsDelete => _offers(delete);

  /// Whether a message sent at [sentAt] may be deleted for everyone at
  /// [now] (the current time when null): deletes are [allowsDelete] and
  /// the message is no older than [deleteMaxAge].
  bool allowsDeleteOf(DateTime sentAt, {DateTime? now}) {
    if (!allowsDelete) return false;
    final maxAge = deleteMaxAge;
    return maxAge == null ||
        !(now ?? DateTime.now()).isAfter(sentAt.add(maxAge));
  }

  /// Whether deleting a message for the user alone is offered: the room
  /// says its network deletes a message for the user alone ([deleteForMe])
  /// and does not delete for everyone ([allowsDelete]). A Matrix redaction
  /// is all a bridge is sent (bridgev2's `MatrixMessageRemove` has no "for
  /// me" flag), and the bridge does with it what its network does, so
  /// where the room deletes for everyone a redaction does that, and only
  /// deleting for everyone is offered. A room that is not [declared]
  /// offers deleting for everyone alone.
  bool get allowsDeleteForMe => declared && deleteForMe && !allowsDelete;

  /// Whether reacting is offered.
  bool get allowsReactions => _offers(reaction);

  /// Whether [emoji] may be sent as a reaction: reactions are offered and
  /// [emoji] is among the [allowedReactions], if the room lists any.
  /// Variation selectors are ignored in the comparison, as bridges list
  /// emoji fully qualified while pickers do not always send them so.
  bool allowsReaction(String emoji) {
    if (!allowsReactions) return false;
    final allowed = allowedReactions;
    if (allowed == null) return true;
    final key = _withoutVariationSelectors(emoji);
    return allowed.any((a) => _withoutVariationSelectors(a) == key);
  }

  /// Whether any emoji may be picked as a reaction, not only the
  /// [allowedReactions].
  bool get allowsAnyReaction => allowsReactions && allowedReactions == null;

  /// Whether an image pack's custom emoji may be sent as a reaction.
  bool get allowsCustomEmojiReactions =>
      allowsReactions && (!declared || customEmojiReactions);

  /// The emoji a row of quick reactions offers: the [allowedReactions] when
  /// the room lists them, else [defaults].
  List<String> quickReactions(Iterable<String> defaults) =>
      allowedReactions ?? defaults.toList();

  /// Whether starting a poll is offered.
  bool get allowsPolls => _offers(poll);

  /// Whether sending a location is offered.
  bool get allowsLocation => _offers(locationMessage);

  /// Whether the composer's control for [feature], a [FormattingFeature],
  /// is offered.
  bool allowsFormatting(String feature) =>
      _offers(formatting?[feature] ?? CapabilityLevel.unsupported);

  static String _withoutVariationSelectors(String emoji) =>
      emoji.replaceAll('\u{FE0F}', '').replaceAll('\u{FE0E}', '');
}
