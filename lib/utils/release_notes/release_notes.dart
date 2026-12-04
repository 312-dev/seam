// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Seam's release notes: the user-facing CHANGELOG.md at the root of the
/// repository, parsed into one [ReleaseNote] per version.
///
/// The grammar is defined once, in docs/release-notes-style.md ("The
/// grammar"); this parser accepts exactly that and throws a
/// [ReleaseNotesFormatException] naming the line and the reason for
/// anything else, so an entry the app could not show fails the check and
/// the build instead of reaching a release.
///
/// Plain Dart, with no Flutter import, so that scripts/release_notes.dart
/// reads the file with the same parser the app does.
library;

/// One version's notes.
class ReleaseNote {
  /// The version, without a leading `v`, such as `2.12.0`.
  final String version;

  /// The release date.
  final DateTime date;

  /// The one sentence that says what the release is about.
  final String summary;

  /// The sections in the order the file gives them; empty for a release
  /// that is its summary alone.
  final List<ReleaseNoteSection> sections;

  const ReleaseNote({
    required this.version,
    required this.date,
    required this.summary,
    required this.sections,
  });

  /// Every item, section after section.
  Iterable<ReleaseNoteItem> get items =>
      sections.expand((section) => section.items);
}

/// A section of a version's notes: its heading and its items.
class ReleaseNoteSection {
  /// Added, Improved or Fixed.
  final String title;
  final List<ReleaseNoteItem> items;

  const ReleaseNoteSection(this.title, this.items);
}

/// One item: a feature's bold lead-in and its sentence, or a sentence alone.
class ReleaseNoteItem {
  /// The bold lead-in, such as "One thread per person.", or null.
  final String? lead;

  /// The sentence after the lead-in, or the whole item without one.
  final String text;

  const ReleaseNoteItem(this.text, {this.lead});

  /// The item as one line of plain text: the lead-in, a space, the text.
  String get plain => lead == null ? text : '$lead $text';
}

/// The section headings, in the order a version gives them.
const releaseNoteSectionTitles = ['Added', 'Improved', 'Fixed'];

/// A line of CHANGELOG.md outside the grammar.
class ReleaseNotesFormatException extends FormatException {
  /// The line, counted from 1.
  final int line;

  /// Why the line is refused.
  final String reason;

  ReleaseNotesFormatException(this.line, this.reason)
    : super('CHANGELOG.md line $line: $reason');
}

final _versionHeading = RegExp(
  r'^## \[(\d+\.\d+\.\d+)\] - (\d{4}-\d{2}-\d{2})$',
);
final _unreleasedHeading = RegExp(r'^## \[Unreleased\]$');
final _sectionHeading = RegExp(r'^### (\S.*)$');
final _item = RegExp(r'^- (\S.*)$');
final _leadIn = RegExp(r'^\*\*([^*]+)\*\* (\S.*)$');

/// The inline constructs the grammar has no place for, with the reason a
/// line holding one is refused. Text is plain; the only markup is an
/// item's bold lead-in, which is taken off before these are looked for.
final _inlineRefusals = <RegExp, String>{
  RegExp(r'\[[^\]]*\]\([^)]*\)'): 'a Markdown link; notes carry no links',
  RegExp(r'https?://|www\.', caseSensitive: false):
      'a raw link; notes carry no links',
  RegExp(r'<[a-zA-Z/!]'): 'HTML; notes are plain text',
  RegExp('`'): 'code formatting; notes are plain text',
  RegExp(r'\*|(^|\s)_\S|\S_(\s|$)'):
      "emphasis outside a lead-in; the only bold is an item's lead-in",
  RegExp('[\u2014\u2013]'): 'an em or en dash; use a comma, colon or full stop',
  RegExp('[\u2018\u2019\u201c\u201d]'): 'a smart quote; use straight quotes',
  RegExp('\t'): 'a tab',
  RegExp('[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]', unicode: true):
      'an emoji',
};

void _refuseInline(String text, int line) {
  for (final entry in _inlineRefusals.entries) {
    if (entry.key.hasMatch(text)) {
      throw ReleaseNotesFormatException(line, 'it holds ${entry.value}');
    }
  }
}

/// The block constructs the grammar has no place for.
final _blockRefusals = <RegExp, String>{
  RegExp(r'^[*+] '): 'a "*" or "+" bullet; items start with "- "',
  RegExp(r'^\d+[.)] '): 'a numbered list; items start with "- "',
  RegExp(r'^>'): 'a quote',
  RegExp(r'^\|'): 'a table',
  RegExp(r'^(```|~~~)'): 'a code block',
  RegExp(r'^\[[^\]]+\]:'): 'a link reference; notes carry no links',
  RegExp(r'^(---|\*\*\*|___)$'): 'a rule',
  RegExp(r'^<'): 'HTML; notes are plain text',
};

/// Parses [markdown] into its versions, in the order the file lists them
/// (newest first). Throws a [ReleaseNotesFormatException] at the first line
/// outside the grammar.
List<ReleaseNote> parseReleaseNotes(String markdown) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final notes = <ReleaseNote>[];

  // The licence comment and the file's own header, above the first
  // `## ` heading, are not notes and are not parsed.
  var index = 0;
  while (index < lines.length && !lines[index].startsWith('## ')) {
    index++;
  }

  String? version;
  late DateTime date;
  var headingLine = 0;
  var unreleased = false;
  final summary = <String>[];
  var sections = <ReleaseNoteSection>[];
  List<ReleaseNoteItem>? items;
  var lastWasItem = false;

  void refuseEmptySection(int line) {
    if (items?.isEmpty ?? false) {
      throw ReleaseNotesFormatException(
        line,
        'the ${sections.last.title} section above has no items',
      );
    }
  }

  void finish(int line) {
    if (version == null && !unreleased) return;
    refuseEmptySection(line);
    final current = version;
    if (current != null) {
      if (summary.isEmpty) {
        throw ReleaseNotesFormatException(
          headingLine,
          'version $current has no summary sentence under its heading',
        );
      }
      notes.add(
        ReleaseNote(
          version: current,
          date: date,
          summary: summary.join(' '),
          sections: sections,
        ),
      );
    }
    version = null;
    unreleased = false;
  }

  for (; index < lines.length; index++) {
    final lineNumber = index + 1;
    final raw = lines[index];
    if (raw.trim().isEmpty) {
      lastWasItem = false;
      continue;
    }
    if (raw != raw.trimRight()) {
      throw ReleaseNotesFormatException(lineNumber, 'trailing spaces');
    }

    if (raw.startsWith('#')) {
      final versionMatch = _versionHeading.firstMatch(raw);
      if (versionMatch != null || _unreleasedHeading.hasMatch(raw)) {
        finish(lineNumber);
        if (versionMatch != null) {
          final named = versionMatch.group(1)!;
          final day = DateTime.tryParse(versionMatch.group(2)!);
          if (day == null) {
            throw ReleaseNotesFormatException(
              lineNumber,
              '${versionMatch.group(2)} is not a date',
            );
          }
          if (notes.any((note) => note.version == named)) {
            throw ReleaseNotesFormatException(
              lineNumber,
              'version $named is listed twice',
            );
          }
          version = named;
          date = day;
          headingLine = lineNumber;
        } else {
          if (notes.isNotEmpty) {
            throw ReleaseNotesFormatException(
              lineNumber,
              'Unreleased goes above every version',
            );
          }
          unreleased = true;
        }
        summary.clear();
        sections = [];
        items = null;
        lastWasItem = false;
        continue;
      }
      final section = _sectionHeading.firstMatch(raw);
      if (section == null) {
        throw ReleaseNotesFormatException(
          lineNumber,
          'a heading the grammar does not have; a version is '
          '"## [x.y.z] - YYYY-MM-DD" and a section "### Added", '
          '"### Improved" or "### Fixed"',
        );
      }
      final title = section.group(1)!;
      final order = releaseNoteSectionTitles.indexOf(title);
      if (order < 0) {
        throw ReleaseNotesFormatException(
          lineNumber,
          '"$title" is not a section; use Added, Improved or Fixed',
        );
      }
      if (version == null && !unreleased) {
        throw ReleaseNotesFormatException(
          lineNumber,
          'a section outside a version',
        );
      }
      final previous = sections.isEmpty
          ? -1
          : releaseNoteSectionTitles.indexOf(sections.last.title);
      if (order <= previous) {
        throw ReleaseNotesFormatException(
          lineNumber,
          '$title comes after ${sections.last.title}; sections go Added, '
          'Improved, Fixed, each once',
        );
      }
      refuseEmptySection(lineNumber);
      final sectionItems = <ReleaseNoteItem>[];
      items = sectionItems;
      sections.add(ReleaseNoteSection(title, sectionItems));
      lastWasItem = false;
      continue;
    }

    if (version == null && !unreleased) {
      throw ReleaseNotesFormatException(lineNumber, 'text outside a version');
    }

    // A continuation: two spaces, then text, right under an item's line.
    if (raw.startsWith('  ') && !raw.startsWith('   ')) {
      final text = raw.substring(2);
      final currentItems = items;
      if (_item.hasMatch(text) || RegExp(r'^\d+[.)] ').hasMatch(text)) {
        throw ReleaseNotesFormatException(
          lineNumber,
          'a nested list; items are one level',
        );
      }
      if (!lastWasItem || currentItems == null) {
        throw ReleaseNotesFormatException(
          lineNumber,
          'an indented line that does not continue an item',
        );
      }
      _refuseInline(text, lineNumber);
      final last = currentItems.last;
      currentItems.last = ReleaseNoteItem(
        '${last.text} $text',
        lead: last.lead,
      );
      continue;
    }
    if (raw.startsWith(' ')) {
      throw ReleaseNotesFormatException(
        lineNumber,
        raw.trimLeft().startsWith('- ')
            ? 'a nested list; items are one level'
            : 'indentation the grammar does not have; a continued item is '
                  'indented two spaces',
      );
    }

    final item = _item.firstMatch(raw);
    if (item != null) {
      final currentItems = items;
      if (currentItems == null) {
        throw ReleaseNotesFormatException(
          lineNumber,
          'an item before any Added, Improved or Fixed heading',
        );
      }
      final body = item.group(1)!;
      final lead = _leadIn.firstMatch(body);
      if (lead != null) {
        _refuseInline(lead.group(1)!, lineNumber);
        _refuseInline(lead.group(2)!, lineNumber);
        currentItems.add(
          ReleaseNoteItem(lead.group(2)!, lead: lead.group(1)!.trim()),
        );
      } else {
        _refuseInline(body, lineNumber);
        currentItems.add(ReleaseNoteItem(body));
      }
      lastWasItem = true;
      continue;
    }

    for (final entry in _blockRefusals.entries) {
      if (entry.key.hasMatch(raw)) {
        throw ReleaseNotesFormatException(lineNumber, 'it is ${entry.value}');
      }
    }
    if (items != null) {
      throw ReleaseNotesFormatException(
        lineNumber,
        'text under a section must be a "- " item',
      );
    }
    _refuseInline(raw, lineNumber);
    summary.add(raw);
    lastWasItem = false;
  }
  finish(lines.length);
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
