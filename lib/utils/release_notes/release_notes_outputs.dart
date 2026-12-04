// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The texts scripts/release_notes.dart writes from CHANGELOG.md for each
/// store and update feed, and the rules every version's notes keep. Plain
/// Dart, like the parser, so the script and the tests share it.
library;

import 'package:fluffychat/utils/release_notes/release_notes.dart';

/// The character caps of the store fields, counted in Unicode code points
/// as the consoles count them.
abstract class ReleaseNotesLimits {
  /// Google Play's release notes, per language. F-Droid's changelogs have
  /// the same cap.
  static const int play = 500;

  /// The Microsoft Store's "What's new in this version".
  static const int microsoftStore = 1500;

  /// App Store Connect's "What's New in This Version". TestFlight's "What
  /// to Test" gets the same text; Apple publishes no cap for it.
  static const int appStore = 4000;
}

int _length(String text) => text.runes.length;

/// [note] as plain text of at most [limit] characters: the summary, then
/// each section's heading and its items as "• " lines. When everything
/// does not fit, items are dropped from the end, whole: the first item that
/// would cross [limit] ends the text, with its section's heading left out
/// when none of its items made it. Null when even the summary does not fit.
String? plainReleaseNotes(ReleaseNote note, {required int limit}) {
  final buffer = StringBuffer(note.summary);
  if (_length(note.summary) > limit) return null;
  for (final section in note.sections) {
    var heading = '\n\n${section.title}';
    for (final item in section.items) {
      final line = '$heading\n• $item';
      if (_length(buffer.toString()) + _length(line) > limit) {
        return buffer.toString();
      }
      buffer.write(line);
      heading = '';
    }
  }
  return buffer.toString();
}

/// [note] as the Markdown of a GitHub release: the summary, the sections,
/// and a link to every commit since [previousTag] when one is given.
String githubReleaseNotes(
  ReleaseNote note, {
  String? previousTag,
  String repository = 'https://github.com/312-dev/seam',
}) {
  final buffer = StringBuffer(note.summary);
  for (final section in note.sections) {
    buffer.write('\n\n### ${section.title}\n');
    for (final item in section.items) {
      buffer.write('\n- $item');
    }
  }
  if (previousTag != null) {
    buffer.write(
      '\n\n**Every change:** $repository/compare/$previousTag...v${note.version}',
    );
  }
  buffer.write('\n');
  return buffer.toString();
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
        buffer.write('<li>${_escapeHtml(item)}</li>\n');
      }
      buffer.write('</ul>\n');
    }
    buffer.write('</div>\n');
  }
  return buffer.toString();
}

/// The `<releases>` element of the AppStream metainfo
/// (dev._312.seam.Seam.metainfo.xml) for [notes]: each version with its
/// date, the summary and the items, which software centres such as GNOME
/// Software and Discover show.
String appStreamReleases(List<ReleaseNote> notes) {
  final buffer = StringBuffer('<releases>\n');
  for (final note in notes) {
    final date = note.date;
    final day = date == null
        ? ''
        : ' date="${date.toIso8601String().substring(0, 10)}"';
    buffer.write(
      '  <release version="${_escapeHtml(note.version)}"$day>\n'
      '    <description>\n'
      '      <p>${_escapeHtml(note.summary)}</p>\n',
    );
    final items = note.items.toList();
    if (items.isNotEmpty) {
      buffer.write('      <ul>\n');
      for (final item in items) {
        buffer.write('        <li>${_escapeHtml(item)}</li>\n');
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

/// House style, as android/store/check.js has it.
final _bannedCharacters = {
  RegExp('[—–]'): 'an em or en dash',
  RegExp('[‘’“”]'): 'a smart quote',
  RegExp('\t'): 'a tab',
};

/// Google Play's metadata policy bars price and ranking claims.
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

/// Every way [notes] break the rules the stores' notes keep, one line
/// each; empty when they keep them. Every version is checked, since the app
/// shows them all: the characters, the words, versions newest first with
/// dates that do not go forward, and a summary that fits Google Play's
/// cap with room for at least one item.
List<String> releaseNotesProblems(List<ReleaseNote> notes) {
  final problems = <String>[];
  for (final (index, note) in notes.indexed) {
    final where = 'Version ${note.version}';
    for (final text in [note.summary, ...note.items]) {
      for (final entry in _bannedCharacters.entries) {
        if (entry.key.hasMatch(text)) {
          problems.add('$where contains ${entry.value}: "$text"');
        }
      }
      for (final (pattern, why) in [
        (_ranking, 'a price or ranking word Play bars'),
        (_networks, 'another network, which store notes never name'),
        (_never, 'a name the listing never uses'),
      ]) {
        final hit = pattern.firstMatch(text);
        if (hit != null) {
          problems.add('$where names "${hit[0]}", $why: "$text"');
        }
      }
    }
    if (note.date == null) problems.add('$where has no date');
    if (note.sections.every((section) => section.items.isEmpty)) {
      problems.add('$where has no items');
    }
    final play = plainReleaseNotes(note, limit: ReleaseNotesLimits.play);
    if (play == null) {
      problems.add(
        "$where's summary is over the ${ReleaseNotesLimits.play} "
        'characters Google Play allows',
      );
    } else if (play == note.summary && note.items.isNotEmpty) {
      problems.add(
        "$where's summary leaves no room for an item in Google Play's "
        '${ReleaseNotesLimits.play} characters',
      );
    }
    if (index > 0) {
      final newer = notes[index - 1];
      if (compareVersions(newer.version, note.version) <= 0) {
        problems.add(
          'Version ${newer.version} is listed above ${note.version}, which '
          'is not older',
        );
      }
      final newerDate = newer.date;
      final date = note.date;
      if (newerDate != null && date != null && newerDate.isBefore(date)) {
        problems.add(
          'Version ${newer.version} is dated before ${note.version}',
        );
      }
    }
  }
  return problems;
}
