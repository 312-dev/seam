// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:matrix/matrix.dart';

/// A mention picked into the composer: the text from [start] to [end]
/// stands for the member [userId], whatever it says, so a mention shortened
/// to a first name still mentions the right person.
class ComposerMention {
  final int start;
  final int end;
  final String userId;

  const ComposerMention(this.start, this.end, this.userId);

  /// The same mention [by] characters further on.
  ComposerMention shifted(int by) =>
      ComposerMention(start + by, end + by, userId);

  Map<String, Object> toJson() => {
    'start': start,
    'end': end,
    'user_id': userId,
  };

  /// A mention kept with a draft, or null for anything else.
  static ComposerMention? fromJson(Object? json) {
    if (json is! Map) return null;
    final start = json['start'];
    final end = json['end'];
    final userId = json['user_id'];
    if (start is! int || end is! int || userId is! String) return null;
    return ComposerMention(start, end, userId);
  }

  /// The mentions kept with a draft as JSON, or none for anything else.
  static List<ComposerMention> listFromJson(String? json) {
    if (json == null) return const [];
    try {
      final list = jsonDecode(json);
      if (list is! List) return const [];
      return [for (final item in list) ?fromJson(item)];
    } on FormatException {
      return const [];
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ComposerMention &&
      other.start == start &&
      other.end == end &&
      other.userId == userId;

  @override
  int get hashCode => Object.hash(start, end, userId);

  @override
  String toString() => 'ComposerMention($start, $end, $userId)';
}

/// [mentions] that fit in [text], in order, leaving out any that is empty,
/// runs past the text or overlaps one before it.
List<ComposerMention> validMentions(
  String text,
  Iterable<ComposerMention> mentions,
) {
  final sorted = [...mentions]..sort((a, b) => a.start.compareTo(b.start));
  final valid = <ComposerMention>[];
  for (final m in sorted) {
    if (m.start < 0 || m.end > text.length || m.start >= m.end) continue;
    if (valid.isNotEmpty && m.start < valid.last.end) continue;
    valid.add(m);
  }
  return valid;
}

/// Private-use characters around the index of a mention in [markMentions]'
/// text, which no Markdown, emote or mention syntax touches.
const _open = '';
const _close = '';
final _marker = RegExp('$_open(\\d+)$_close');

/// [text] with each of [mentions] (valid for it, see [validMentions])
/// replaced by a placeholder holding its index, for [unmarkMentions] to
/// put something in its place once the text is formatted.
String markMentions(String text, List<ComposerMention> mentions) {
  final out = StringBuffer();
  var at = 0;
  for (final (i, m) in mentions.indexed) {
    out
      ..write(text.substring(at, m.start))
      ..write('$_open$i$_close');
    at = m.end;
  }
  out.write(text.substring(at));
  return out.toString();
}

/// [marked] with each placeholder of [markMentions] replaced by [each] of
/// its index.
String unmarkMentions(String marked, String Function(int index) each) =>
    marked.replaceAllMapped(_marker, (match) => each(int.parse(match[1]!)));

/// The link a formatted body mentions [userId] with, saying [name].
String mentionLink(String userId, String name) =>
    '<a href="https://matrix.to/#/${const HtmlEscape(HtmlEscapeMode.attribute).convert(userId)}">'
    '${const HtmlEscape(HtmlEscapeMode.element).convert(name)}</a>';

/// The mentions of [event] as the composer holds them to edit it: its
/// plain [body] with each mention its formatted body links to a user
/// written as the name alone ("Drew" for "@Drew" or "@[Drew]"), bound to
/// that user.
({String text, List<ComposerMention> mentions}) mentionsToEdit(
  Event event,
  String body,
) {
  final links = _userLink.allMatches(event.formattedText);
  final mentions = <ComposerMention>[];
  final out = StringBuffer();
  var at = 0;
  for (final link in links) {
    final userId = Uri.decodeComponent(link[1]!);
    final shown = _unescape(link[2]!).trim();
    final name = shown
        .replaceFirst(RegExp(r'^@'), '')
        .replaceFirst(RegExp(r'^\[([^\]]*)\](?:#\w+)?$'), r'$1');
    if (name.isEmpty) continue;
    // The mention as the body says it, from the most to the least written.
    final found = [
      for (final form in ['@[$name]', '@$name', name])
        (form, body.indexOf(form, at)),
    ].where((f) => f.$2 >= 0).firstOrNull;
    if (found == null) continue;
    final (form, index) = found;
    // A hash after "@[Name]" belongs to it.
    var end = index + form.length;
    final hash = RegExp(r'^#\w+').firstMatch(body.substring(end));
    if (form.startsWith('@[') && hash != null) end += hash.end;
    out.write(body.substring(at, index));
    final start = out.length;
    out.write(name);
    mentions.add(ComposerMention(start, start + name.length, userId));
    at = end;
  }
  out.write(body.substring(at));
  return (text: out.toString(), mentions: mentions);
}

/// A link to a user in a formatted body: its user ID and text.
final _userLink = RegExp(
  r'''<a\s[^>]*href=["']https://matrix\.to/#/(@[^"'?]*)[^"']*["'][^>]*>([^<]*)</a>''',
);

String _unescape(String html) => html
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');
