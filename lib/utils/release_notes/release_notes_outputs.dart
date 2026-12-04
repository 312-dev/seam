// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The texts scripts/release_notes.dart writes from CHANGELOG.md for each
/// store and update feed, and the rules every version's notes keep
/// (docs/release-notes-style.md). Plain Dart, like the parser, so the
/// script and the tests share it.
library;

import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:html/parser.dart' as html_parser;

/// The character caps, counted in Unicode code points as the consoles
/// count them.
abstract class ReleaseNotesLimits {
  /// Google Play's release notes, per language; F-Droid's changelogs have
  /// the same cap. The one cap notes may be cut to, by whole items.
  static const int play = 500;

  /// The Microsoft Store's "What's new in this version". A version's notes
  /// fit it whole.
  static const int microsoftStore = 1500;

  /// App Store Connect's "What's New in This Version". TestFlight's "What
  /// to Test" gets the same text; Apple publishes no cap for it.
  static const int appStore = 4000;

  /// The summary: one sentence, which the banner after an update shows.
  static const int summary = 160;

  /// A bold lead-in: a few words.
  static const int lead = 40;

  /// An item, lead-in and sentence together.
  static const int item = 200;
}

int _length(String text) => text.runes.length;

/// [note] as plain text of at most [limit] characters: the summary, then
/// each section's heading and its items as "• " lines, a lead-in followed
/// by its sentence. When everything does not fit, items are dropped from
/// the end, whole: the first item that would cross [limit] ends the text,
/// with its section's heading left out when none of its items made it.
/// Null when even the summary does not fit.
String? plainReleaseNotes(ReleaseNote note, {required int limit}) {
  final buffer = StringBuffer(note.summary);
  if (_length(note.summary) > limit) return null;
  for (final section in note.sections) {
    var heading = '\n\n${section.title}';
    for (final item in section.items) {
      final line = '$heading\n• ${item.plain}';
      if (_length(buffer.toString()) + _length(line) > limit) {
        return buffer.toString();
      }
      buffer.write(line);
      heading = '';
    }
  }
  return buffer.toString();
}

/// [note] as Markdown: the summary, then each section's heading and its
/// items, lead-ins in bold. The notes part of the GitHub release body and
/// of a release post (`docs/releases/<version>.md`).
String markdownReleaseNotes(ReleaseNote note) {
  final buffer = StringBuffer(note.summary);
  for (final section in note.sections) {
    buffer.write('\n\n### ${section.title}\n');
    for (final item in section.items) {
      final lead = item.lead;
      buffer.write(
        lead == null ? '\n- ${item.text}' : '\n- **$lead** ${item.text}',
      );
    }
  }
  buffer.write('\n');
  return buffer.toString();
}

/// The mark in a release post template (`docs/releases/<version>.md`) where
/// the version's notes go.
const releasePostNotesMark = '<!-- release-notes -->';

/// The body of [note]'s GitHub release. With a [post] template, the
/// template, without its leading licence comment, with [note]'s notes in
/// place of [releasePostNotesMark];
/// without one, the notes and a link to every commit since [previousTag].
String githubReleaseNotes(
  ReleaseNote note, {
  String? previousTag,
  String? post,
  String repository = 'https://github.com/312-dev/seam',
}) {
  final notes = markdownReleaseNotes(note);
  if (post != null) {
    if (!post.contains(releasePostNotesMark)) {
      throw FormatException(
        'The release post has no $releasePostNotesMark where the notes go',
      );
    }
    // The licence comment at the top of the file stays out of the body.
    final body = post.replaceFirst(
      RegExp(r'^\s*<!--.*?-->\s*', dotAll: true),
      '',
    );
    return body.replaceFirst(releasePostNotesMark, notes.trimRight());
  }
  if (previousTag == null) return notes;
  return '$notes\n**Every change:** '
      '$repository/compare/$previousTag...v${note.version}\n';
}

String _escapeHtml(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// The HTML fragment for the Mac appcast's one item's `<description>`: the
/// file seam-apple's scripts/sign-macos-update.sh takes as `--notes-html`,
/// puts in CDATA and signs, so nothing edits it afterwards. The feed holds
/// only the newest item, so [notes] are every recent version, newest first,
/// and a user who skipped versions reads them all in Sparkle's window.
///
/// Each version is a `<div>` whose `data-sparkle-version` is its build
/// number (CFBundleVersion) from [buildNumbers]. Sparkle 2.5 and later
/// gives the installed build's div the `sparkle-installed-version` class;
/// the fragment's own `<style>` dims it and hides the older ones, as
/// Sparkle's documentation does. A fragment only: no `<html>` or `<body>`,
/// no external stylesheet, script or image.
String sparkleReleaseNotes(
  List<ReleaseNote> notes, {
  Map<String, int> buildNumbers = const {},
}) {
  final buffer = StringBuffer(
    '<style>\n'
    'h2 { font-size: 1.1em; margin-bottom: 0; }\n'
    'h3 { font-size: 1em; margin-bottom: 0.25em; }\n'
    'div.sparkle-installed-version { opacity: 0.5; }\n'
    'div.sparkle-installed-version ~ div { display: none; }\n'
    '</style>\n',
  );
  for (final note in notes) {
    final build = buildNumbers[note.version];
    buffer.write(
      build == null ? '<div>\n' : '<div data-sparkle-version="$build">\n',
    );
    buffer.write('<h2>Version ${_escapeHtml(note.version)}</h2>\n');
    buffer.write('<p>${_escapeHtml(note.summary)}</p>\n');
    for (final section in note.sections) {
      buffer.write('<h3>${_escapeHtml(section.title)}</h3>\n<ul>\n');
      for (final item in section.items) {
        final lead = item.lead;
        buffer.write(
          lead == null
              ? '<li>${_escapeHtml(item.text)}</li>\n'
              : '<li><b>${_escapeHtml(lead)}</b> ${_escapeHtml(item.text)}</li>\n',
        );
      }
      buffer.write('</ul>\n');
    }
    buffer.write('</div>\n');
  }
  return buffer.toString();
}

/// The `<releases>` element of the AppStream metainfo
/// (dev._312.seam.Seam.metainfo.xml) for [notes]: each version with its
/// date, the summary and the items as plain text, which software centres
/// such as GNOME Software and Discover show.
String appStreamReleases(List<ReleaseNote> notes) {
  final buffer = StringBuffer('<releases>\n');
  for (final note in notes) {
    final day = note.date.toIso8601String().substring(0, 10);
    buffer.write(
      '  <release version="${_escapeHtml(note.version)}" date="$day">\n'
      '    <description>\n'
      '      <p>${_escapeHtml(note.summary)}</p>\n',
    );
    final items = note.items.toList();
    if (items.isNotEmpty) {
      buffer.write('      <ul>\n');
      for (final item in items) {
        buffer.write('        <li>${_escapeHtml(item.plain)}</li>\n');
      }
      buffer.write('      </ul>\n');
    }
    buffer.write(
      '    </description>\n'
      '    <url type="details">https://github.com/312-dev/seam/releases/tag/v${note.version}</url>\n'
      '  </release>\n',
    );
  }
  buffer.write('</releases>\n');
  return buffer.toString();
}

/// Google Play's metadata policy bars price and ranking claims
/// (android/store/check.js).
final _ranking = RegExp(
  r'\b(free|best|top|new|#1|number one)\b',
  caseSensitive: false,
);

/// No other company's product or network by name: the stores' notes are
/// held to the rules of the listing's name and short description.
final _networks = RegExp(
  r'\b(imessage|google messages|whatsapp|telegram|signal|discord|linkedin|'
  r'xbox|instagram|messenger|facebook|slack|sms)\b',
  caseSensitive: false,
);

/// Never named in a listing: Apple's and Google's messaging products, the
/// legal review's first concern, and a server as a recommendation.
final _never = RegExp(
  r'\b(imessage|apple|google messages|fluffychat\.im|matrix\.org)\b',
  caseSensitive: false,
);

/// A version number in prose: the heading already says which version.
final _versionInProse = RegExp(r'\b\d+\.\d+(\.\d+)?\b');

/// Every way [notes] break the rules beyond the grammar, one line each;
/// empty when they keep them. Every version is checked, since the app
/// shows them all: the words the stores bar, the lengths, the shape of a
/// headline (Added and Improved items have a lead-in, Fixed items do not),
/// the order of versions and dates, and that every output renders.
List<String> releaseNotesProblems(List<ReleaseNote> notes) {
  final problems = <String>[];
  for (final (index, note) in notes.indexed) {
    final where = 'Version ${note.version}';
    for (final text in [
      note.summary,
      for (final item in note.items) ...[?item.lead, item.text],
    ]) {
      for (final (pattern, why) in [
        (_ranking, 'a price or ranking word Play bars'),
        (_networks, 'another network, which store notes never name'),
        (_never, 'a name the listing never uses'),
        (_versionInProse, 'a version number; the heading says which version'),
      ]) {
        final hit = pattern.firstMatch(text);
        if (hit != null) {
          problems.add('$where names "${hit[0]}", $why: "$text"');
        }
      }
    }

    if (_length(note.summary) > ReleaseNotesLimits.summary) {
      problems.add(
        "$where's summary is ${_length(note.summary)} characters, over "
        '${ReleaseNotesLimits.summary}',
      );
    }
    for (final section in note.sections) {
      for (final item in section.items) {
        final lead = item.lead;
        final headline = section.title != 'Fixed';
        if (headline && lead == null) {
          problems.add(
            '$where: an item under ${section.title} needs a bold lead-in: '
            '"${item.text}"',
          );
        }
        if (!headline && lead != null) {
          problems.add('$where: a fix takes no lead-in: "$lead"');
        }
        if (lead != null && !RegExp(r'[.?!]$').hasMatch(lead)) {
          problems.add('$where: the lead-in "$lead" ends without a full stop');
        }
        if (lead != null && _length(lead) > ReleaseNotesLimits.lead) {
          problems.add(
            '$where: the lead-in "$lead" is over '
            '${ReleaseNotesLimits.lead} characters',
          );
        }
        if (_length(item.plain) > ReleaseNotesLimits.item) {
          problems.add(
            '$where: an item is over ${ReleaseNotesLimits.item} characters: '
            '"${item.plain}"',
          );
        }
        if (!RegExp(r'[.?!]$').hasMatch(item.text)) {
          problems.add(
            '$where: an item ends without a full stop: "${item.text}"',
          );
        }
      }
    }
    if (!RegExp(r'[.?!]$').hasMatch(note.summary)) {
      problems.add("$where's summary ends without a full stop");
    }

    problems.addAll(_renderProblems(note, where));

    if (index > 0) {
      final newer = notes[index - 1];
      if (compareVersions(newer.version, note.version) <= 0) {
        problems.add(
          'Version ${newer.version} is listed above ${note.version}, which '
          'is not older',
        );
      }
      if (newer.date.isBefore(note.date)) {
        problems.add(
          'Version ${newer.version} is dated before ${note.version}',
        );
      }
    }
  }
  return problems;
}

/// Renders every output of [note] and says what does not come out whole:
/// Play's text must hold the summary and at least one item, the Microsoft
/// and App Store texts every item, and the Sparkle fragment and AppStream
/// element must parse with one block per version and one list entry per
/// item.
List<String> _renderProblems(ReleaseNote note, String where) {
  final problems = <String>[];
  final itemCount = note.items.length;
  final play = plainReleaseNotes(note, limit: ReleaseNotesLimits.play);
  if (play == null) {
    problems.add("$where's summary is over Google Play's 500 characters");
  } else if (itemCount > 0 && !play.contains('•')) {
    problems.add(
      "$where's summary leaves no room for an item in Google Play's 500 "
      'characters',
    );
  }
  for (final (limit, store) in [
    (ReleaseNotesLimits.microsoftStore, 'the Microsoft Store'),
    (ReleaseNotesLimits.appStore, 'the App Store'),
  ]) {
    final text = plainReleaseNotes(note, limit: limit);
    if (text == null || '•'.allMatches(text).length != itemCount) {
      problems.add("$where's notes do not fit $store's $limit characters");
    }
  }

  final sparkle = html_parser.parseFragment(
    sparkleReleaseNotes([note], buildNumbers: {note.version: 1}),
  );
  if (sparkle.querySelectorAll('div[data-sparkle-version]').length != 1 ||
      sparkle.querySelectorAll('li').length != itemCount) {
    problems.add("$where's Sparkle notes do not render one block per version");
  }
  final appStream = html_parser.parseFragment(appStreamReleases([note]));
  if (appStream.querySelectorAll('release').length != 1 ||
      appStream.querySelectorAll('li').length != itemCount) {
    problems.add("$where's AppStream release does not render");
  }
  final markdown = markdownReleaseNotes(note);
  try {
    final reparsed = parseReleaseNotes(
      '## [${note.version}] - ${note.date.toIso8601String().substring(0, 10)}'
      '\n\n$markdown',
    );
    if (reparsed.single.items.length != itemCount) {
      problems.add("$where's Markdown notes lose items");
    }
  } on FormatException catch (e) {
    problems.add("$where's Markdown notes do not parse back: ${e.message}");
  }
  return problems;
}
