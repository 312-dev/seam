// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:matrix/matrix.dart';

// The Matrix SDK writes a mention of a member whose display name is more
// than one word as "@[Name]" (`User.mention`), with "#" and a short hash
// after it when two members share the name, and sends that text as it is:
// in the message's plain body and as the text of the mention's link. Seam's
// composer binds a picked mention to its member instead (see
// MentionController), but "@[Name]" still comes in typed by hand and in
// messages sent before. Everything here keeps the brackets out of what is
// sent and shown.

/// A mention as the SDK writes it: "@[Name]", maybe with "#hash".
final _bracketed = RegExp(r'@\[([^\]:]+)\](?:#\w+)?');

/// [text] with each "@[Name]" for which [isMention] holds written "@Name".
String unbracketMentions(
  String text,
  bool Function(String mention) isMention,
) => text.contains('@[')
    ? text.replaceAllMapped(
        _bracketed,
        (match) => isMention(match[0]!) ? '@${match[1]}' : match[0]!,
      )
    : text;

/// A link to a user in a formatted body, with its text.
final _userLink = RegExp(
  r'''<a\s[^>]*href=["']https://matrix\.to/#/@[^"']*["'][^>]*>([^<]*)</a>''',
);

/// [html] with the text of each link to a user written as the name alone,
/// "Name" where it says "@[Name]" or "@Name": the bridges send a mention on
/// with its link's text, and iMessage shows a mention without an "@".
String unbracketMentionLinks(String html) =>
    html.replaceAllMapped(_userLink, (match) {
      final text = match[1]!;
      final plain = unbracketMentions(
        text,
        (_) => true,
      ).replaceFirst(RegExp(r'^@'), '');
      return plain == text
          ? match[0]!
          : match[0]!.replaceRange(
              match[0]!.length - '</a>'.length - text.length,
              match[0]!.length - '</a>'.length,
              plain,
            );
    });

/// [text], a plain rendering of [event], with each "@[Name]" the event's
/// formatted body links to a user written "@Name". Text that only looks
/// like such a mention stays as written.
String withPlainMentions(Event event, String text) {
  if (!text.contains('@[')) return text;
  final linked = {
    for (final match in _userLink.allMatches(event.formattedText))
      match[1]!.trim(),
  };
  return linked.isEmpty ? text : unbracketMentions(text, linked.contains);
}

extension MentionContent on Room {
  /// The content of a text message saying [text], with [mentions] picked
  /// into it: see [formattedContent].
  Map<String, Object?> textContentWithMentions(
    String text, {
    List<ComposerMention> mentions = const [],
    Event? inReplyTo,
  }) => Map<String, Object?>.of(
    formattedContent(text, mentions: mentions, inReplyTo: inReplyTo),
  );

  /// Sends [text] as a message of [msgtype], or as an edit of the message
  /// [editEventId], built with [formattedContent]: with [mentions]
  /// picked into it, and any "@[Name]" of a member written "@Name". Every
  /// text message the app sends goes out here. With [parseCommands], a
  /// command goes to [Room.sendTextEvent], which runs it; its "send" and
  /// "me" come back here (see [useAppTextCommands]).
  Future<String?> sendTextWithMentions(
    String text, {
    List<ComposerMention> mentions = const [],
    Event? inReplyTo,
    String? editEventId,
    bool parseCommands = true,
    String msgtype = MessageTypes.Text,
    String? txid,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) {
    if (parseCommands && text.startsWith('/')) {
      return sendTextEvent(
        text,
        txid: txid,
        inReplyTo: inReplyTo,
        editEventId: editEventId,
        threadRootEventId: threadRootEventId,
        threadLastEventId: threadLastEventId,
        displayPendingEvent: displayPendingEvent,
      );
    }
    return sendEvent(
      formattedContent(
        text,
        mentions: mentions,
        inReplyTo: inReplyTo,
        msgtype: msgtype,
      ),
      txid: txid,
      inReplyTo: inReplyTo,
      editEventId: editEventId,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
      displayPendingEvent: displayPendingEvent,
    );
  }

  /// The `m.mentions` of a message saying [text], as [Room.sendTextEvent]
  /// works them out, with [userIds] mentioned too, or null for none.
  Map<String, Object?>? mentionsIn(
    String text, {
    Iterable<String> userIds = const [],
    Event? inReplyTo,
  }) {
    var mentioned =
        text
            .split('@')
            .map(
              (part) => part.startsWith('[')
                  ? '@${part.split(']').first}]'
                  : '@${part.split(RegExp(r'\s+')).first}',
            )
            .toList()
          ..removeAt(0);
    final everyone = mentioned.remove('@room');
    mentioned =
        mentioned
            .map(
              (mention) =>
                  mention.isValidMatrixIdStrict(strictDomainCheck: true)
                  ? mention
                  : getMention(mention),
            )
            .nonNulls
            .followedBy(userIds)
            .toSet()
            .toList()
          ..remove(client.userID);
    if (inReplyTo != null) mentioned.add(inReplyTo.senderId);
    if (!everyone && mentioned.isEmpty) return null;
    return {
      if (everyone) 'room': true,
      if (mentioned.isNotEmpty) 'user_ids': mentioned,
    };
  }
}

/// Makes [client]'s "send" and "me" commands, which [Room.sendTextEvent]
/// runs for any text that is not another command, send their text with
/// [MentionContent.sendTextWithMentions]. The SDK's own would format it
/// from Markdown themselves, where an indented line becomes code (see
/// messageMarkdown).
void useAppTextCommands(Client client) {
  for (final (command, msgtype) in [
    ('send', MessageTypes.Text),
    ('me', MessageTypes.Emote),
  ]) {
    client.addCommand(command, (args, stdout) async {
      final room = args.room;
      if (room == null) throw RoomCommandException();
      return room.sendTextWithMentions(
        args.msg,
        parseCommands: false,
        msgtype: msgtype,
        txid: args.txid,
        inReplyTo: args.inReplyTo,
        editEventId: args.editEventId,
        threadRootEventId: args.threadRootEventId,
        threadLastEventId: args.threadLastEventId,
      );
    });
  }
}
