// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Seam's release notes: the user-facing CHANGELOG.md at the root of the
/// repository, parsed into one [ReleaseNote] per version.
///
/// Plain Dart, with no Flutter import, so that scripts/release_notes.dart
/// reads the file with the same parser the app does.
///
/// The file follows Keep a Changelog (https://keepachangelog.com/en/1.1.0/),
/// held to a strict subset:
///
///     ## [Unreleased]                  skipped until it gets a version
///     ## [2.12.0] - 2026-12-04         a version and its ISO date
///     One summary paragraph.           what the release is about
///     ### Added                        Added, Improved or Fixed
///     - One item per line,             a "- " bullet; an indented line
///       continued when indented.       continues it
///
/// An HTML comment (the licence header) and link reference lines
/// (`[2.12.0]: https://...`) are ignored, and so is anything above the
/// first version heading.
library;

/// One version's notes.
class ReleaseNote {
  /// The version, without a leading `v`, such as `2.12.0`.
  final String version;

  /// The release date, or null when the heading gives none.
  final DateTime? date;

  /// The one paragraph that says what the release is about.
  final String summary;

  /// The sections in the order the file gives them.
  final List<ReleaseNoteSection> sections;

  const ReleaseNote({
    required this.version,
    required this.date,
    required this.summary,
    required this.sections,
  });

  /// Every item, section after section.
  Iterable<String> get items => sections.expand((section) => section.items);
}

/// A section of a version's notes: its heading and its bullets.
class ReleaseNoteSection {
  /// Added, Improved or Fixed.
  final String title;
  final List<String> items;

  const ReleaseNoteSection(this.title, this.items);
}

/// The section headings a version may use, in the order they are written.
const releaseNoteSectionTitles = ['Added', 'Improved', 'Fixed'];

final _versionHeading = RegExp(
  r'^##\s+\[?v?([0-9]+\.[0-9]+\.[0-9]+[^\]\s]*)\]?(?:\s+-\s+(\d{4}-\d{2}-\d{2}))?\s*$',
);
final _sectionHeading = RegExp(r'^###\s+(.+?)\s*$');
final _bullet = RegExp(r'^[-*]\s+(.*)$');
final _linkReference = RegExp(r'^\[[^\]]+\]:\s');

/// Parses [markdown] into its versions, newest first as the file lists
/// them. Throws a [FormatException] naming the line when a version breaks
/// the subset described above, so a bad entry fails the release script and
/// the tests rather than showing half its notes.
List<ReleaseNote> parseReleaseNotes(String markdown) {
  final notes = <ReleaseNote>[];
  final text = markdown
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

  String? version;
  DateTime? date;
  var summary = <String>[];
  var sections = <ReleaseNoteSection>[];
  List<String>? items;
  var skipping = true;
  var lineNumber = 0;

  void finish() {
    final current = version;
    if (current == null) return;
    if (summary.isEmpty) {
      throw FormatException('Version $current has no summary paragraph');
    }
    notes.add(
      ReleaseNote(
        version: current,
        date: date,
        summary: summary.join(' '),
        sections: sections,
      ),
    );
    version = null;
  }

  for (final raw in text.split('\n')) {
    lineNumber++;
    final line = raw.trimRight();
    if (line.startsWith('## ')) {
      finish();
      final match = _versionHeading.firstMatch(line);
      // [Unreleased], or any heading that names no version, is skipped
      // with everything under it.
      skipping = match == null;
      if (match == null) continue;
      version = match.group(1);
      final day = match.group(2);
      date = day == null ? null : DateTime.parse(day);
      summary = [];
      sections = [];
      items = null;
      continue;
    }
    if (skipping || line.isEmpty || _linkReference.hasMatch(line)) continue;

    final section = _sectionHeading.firstMatch(line);
    if (section != null) {
      final title = section.group(1)!;
      if (!releaseNoteSectionTitles.contains(title)) {
        throw FormatException(
          'Line $lineNumber: "$title" is not one of '
          '${releaseNoteSectionTitles.join(', ')}',
        );
      }
      final sectionItems = <String>[];
      items = sectionItems;
      sections.add(ReleaseNoteSection(title, sectionItems));
      continue;
    }

    final bullet = _bullet.firstMatch(line);
    final currentItems = items;
    if (currentItems == null) {
      if (bullet != null) {
        throw FormatException(
          'Line $lineNumber: a bullet before any Added, Improved or Fixed '
          'heading',
        );
      }
      summary.add(line.trim());
    } else if (bullet != null) {
      currentItems.add(bullet.group(1)!.trim());
    } else if (raw.startsWith(' ') && currentItems.isNotEmpty) {
      currentItems.last = '${currentItems.last} ${line.trim()}';
    } else {
      throw FormatException(
        'Line $lineNumber: text under a section must be a "- " bullet',
      );
    }
  }
  finish();
  return notes;
}

/// Compares two versions by their numbers: negative when [a] is older than
/// [b], zero when they are the same release, positive when [a] is newer.
/// A build number (`+3581`) is ignored; a pre-release (`-beta.1`) is older
/// than the release it leads to. A version that does not start with three
/// numbers, such as `Unknown`, counts as 0.0.0.
int compareVersions(String a, String b) {
  List<int> numbers(String version) {
    final core = version.split('+').first.split('-').first;
    final parts = core.split('.').map(int.tryParse).toList();
    if (parts.length < 3 || parts.take(3).any((part) => part == null)) {
      return [0, 0, 0];
    }
    return parts.take(3).cast<int>().toList();
  }

  final left = numbers(a);
  final right = numbers(b);
  for (var i = 0; i < 3; i++) {
    final order = left[i].compareTo(right[i]);
    if (order != 0) return order;
  }
  final leftPre = a.split('+').first.contains('-');
  final rightPre = b.split('+').first.contains('-');
  if (leftPre == rightPre) return 0;
  return leftPre ? -1 : 1;
}

/// The notes of the versions after [after], up to and including [upTo],
/// newest first: what a user who had [after] gets by moving to [upTo].
List<ReleaseNote> releaseNotesBetween(
  List<ReleaseNote> notes, {
  required String after,
  required String upTo,
}) => [
  for (final note in notes)
    if (compareVersions(note.version, after) > 0 &&
        compareVersions(note.version, upTo) <= 0)
      note,
]..sort((a, b) => compareVersions(b.version, a.version));
