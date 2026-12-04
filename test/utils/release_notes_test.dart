// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fluffychat/utils/release_notes/incoming_release_notes.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/release_notes_outputs.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Three versions in the subset CHANGELOG.md keeps, with an Unreleased
/// section, a licence comment, a continued item and a link reference.
const _changelog = '''
<!--
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes

Prose above the first version is not notes.

## [Unreleased]

- Something merged and not released.

## [2.13.0] - 2026-12-18

Reply from a notification on every platform.

### Added

- Reply and Mark as read in notifications on desktops.
- Settings > Sounds: turn each sound on or off,
  one at a time.

### Fixed

- Photos shared from another app send once.

## [2.12.1] - 2026-12-10

A fix for sending.

### Fixed

- Sending resumes after the network returns.

## [2.12.0] - 2026-12-04

Voice messages you can read.

### Added

- Transcripts of voice messages.

[2.13.0]: https://github.com/312-dev/seam/compare/v2.12.1...v2.13.0
''';

void main() {
  final notes = parseReleaseNotes(_changelog);

  group('parseReleaseNotes', () {
    test('reads each version newest first and skips Unreleased', () {
      expect(notes.map((note) => note.version), ['2.13.0', '2.12.1', '2.12.0']);
      expect(notes.first.date, DateTime(2026, 12, 18));
      expect(
        notes.first.summary,
        'Reply from a notification on every platform.',
      );
      expect(notes.first.sections.map((section) => section.title), [
        'Added',
        'Fixed',
      ]);
    });

    test('joins an indented line to the item above it', () {
      expect(
        notes.first.sections.first.items.last,
        'Settings > Sounds: turn each sound on or off, one at a time.',
      );
    });

    test('ignores link references below the last version', () {
      expect(notes.last.items, ['Transcripts of voice messages.']);
    });

    test('refuses a section heading outside Added, Improved and Fixed', () {
      expect(
        () => parseReleaseNotes(
          '## [1.0.0] - 2026-01-01\n\nA summary.\n\n### Changed\n\n- x\n',
        ),
        throwsFormatException,
      );
    });

    test('refuses a version with no summary', () {
      expect(
        () =>
            parseReleaseNotes('## [1.0.0] - 2026-01-01\n\n### Added\n\n- x\n'),
        throwsFormatException,
      );
    });
  });

  group('compareVersions', () {
    test('orders by each number, not as text', () {
      expect(compareVersions('2.12.0', '2.9.9'), greaterThan(0));
      expect(compareVersions('2.11.6', '2.12.0'), lessThan(0));
      expect(compareVersions('2.12.0', '2.12.0+3600'), 0);
      expect(compareVersions('2.12.0-beta.1', '2.12.0'), lessThan(0));
      expect(compareVersions('Unknown', '0.0.1'), lessThan(0));
    });
  });

  group('WhatsNew.toAnnounce', () {
    List<String> announced({
      required String current,
      required String? previous,
      String? shownBeforeUpdate,
      bool updaterShowsNotes = false,
    }) => WhatsNew.toAnnounce(
      current: current,
      previous: previous,
      shownBeforeUpdate: shownBeforeUpdate,
      notes: notes,
      updaterShowsNotes: updaterShowsNotes,
    ).map((note) => note.version).toList();

    test('announces nothing on a first install', () {
      expect(announced(current: '2.13.0', previous: null), isEmpty);
    });

    test('announces nothing on the same version or a downgrade', () {
      expect(announced(current: '2.13.0', previous: '2.13.0'), isEmpty);
      expect(announced(current: '2.12.0', previous: '2.13.0'), isEmpty);
    });

    test('announces every version since the one the user had', () {
      expect(announced(current: '2.13.0', previous: '2.11.6'), [
        '2.13.0',
        '2.12.1',
        '2.12.0',
      ]);
      expect(announced(current: '2.12.1', previous: '2.12.0'), ['2.12.1']);
    });

    test('announces nothing when the notes were shown before the update', () {
      expect(
        announced(
          current: '2.13.0',
          previous: '2.11.6',
          shownBeforeUpdate: '2.13.0',
        ),
        isEmpty,
      );
      // Notes shown for another version than the one now running do not
      // count.
      expect(
        announced(
          current: '2.13.0',
          previous: '2.11.6',
          shownBeforeUpdate: '2.12.1',
        ),
        hasLength(3),
      );
    });

    test('announces nothing when the updater shows notes of its own', () {
      expect(
        announced(
          current: '2.13.0',
          previous: '2.11.6',
          updaterShowsNotes: true,
        ),
        isEmpty,
      );
    });

    test('announces nothing for a version with no notes', () {
      expect(announced(current: '2.13.1', previous: '2.13.0'), isEmpty);
    });
  });

  group('WhatsNew.isPlainStart', () {
    test('only the chat list at /rooms with no share sheet', () {
      expect(
        WhatsNew.isPlainStart(location: '/rooms', shareSheetShowing: false),
        isTrue,
      );
      // A notification or link opened a chat, a share the new chat page
      // or the share sheet.
      for (final location in ['/rooms/!a:x', '/rooms/newprivatechat']) {
        expect(
          WhatsNew.isPlainStart(location: location, shareSheetShowing: false),
          isFalse,
        );
      }
      expect(
        WhatsNew.isPlainStart(location: '/rooms', shareSheetShowing: true),
        isFalse,
      );
    });
  });

  group('plainReleaseNotes', () {
    String item(int i, int length) =>
        'Item $i ${'x' * (length - 'Item $i '.length - 1)}.';

    final long = ReleaseNote(
      version: '3.0.0',
      date: DateTime(2027),
      summary: 'A summary of the release.',
      sections: [
        ReleaseNoteSection('Added', [
          for (var i = 1; i <= 4; i++) item(i, 100),
        ]),
        ReleaseNoteSection('Fixed', [item(5, 100), item(6, 20)]),
      ],
    );

    test('keeps everything when it fits', () {
      final text = plainReleaseNotes(notes.first, limit: 500)!;
      expect(
        text,
        'Reply from a notification on every platform.\n\n'
        'Added\n'
        '• Reply and Mark as read in notifications on desktops.\n'
        '• Settings > Sounds: turn each sound on or off, one at a time.\n\n'
        'Fixed\n'
        '• Photos shared from another app send once.',
      );
    });

    test("drops whole items from the end to fit Play's 500", () {
      final text = plainReleaseNotes(long, limit: ReleaseNotesLimits.play)!;
      expect(text.runes.length, lessThanOrEqualTo(500));
      // Four 100-character items fit with the summary and heading; the
      // fifth would cross 500, and it ends the text, though the short sixth
      // would fit after it: items keep their order.
      expect(text, contains(item(4, 100)));
      expect(text, isNot(contains('Item 5')));
      expect(text, isNot(contains('Item 6')));
      expect(text, isNot(contains('Fixed')));
      // No item is cut part way.
      expect(text.endsWith(item(4, 100)), isTrue);
    });

    test('is null when the summary alone is over the limit', () {
      final wordy = ReleaseNote(
        version: '3.0.0',
        date: null,
        summary: 'x' * 501,
        sections: const [],
      );
      expect(plainReleaseNotes(wordy, limit: 500), isNull);
    });
  });

  group('releaseNotesProblems', () {
    test('passes notes that keep the rules', () {
      expect(releaseNotesProblems(notes), isEmpty);
    });

    test('names a ranking word, a network, a dash and a smart quote', () {
      final bad = parseReleaseNotes('''
## [1.0.0] - 2026-01-01

The best release — ever.

### Added

- Chats from WhatsApp and the “new” inbox.
''');
      final problems = releaseNotesProblems(bad).join('\n');
      expect(problems, contains('"best"'));
      expect(problems, contains('"WhatsApp"'));
      expect(problems, contains('em or en dash'));
      expect(problems, contains('smart quote'));
      expect(problems, contains('"new"'));
    });

    test('names versions out of order', () {
      final swapped = parseReleaseNotes('''
## [1.0.0] - 2026-01-01

First.

### Added

- One.

## [1.1.0] - 2026-02-01

Second.

### Added

- Two.
''');
      expect(
        releaseNotesProblems(swapped).join('\n'),
        contains('is listed above'),
      );
    });

    test("CHANGELOG.md parses and keeps the stores' rules", () {
      final real = parseReleaseNotes(File('CHANGELOG.md').readAsStringSync());
      expect(real, isNotEmpty);
      expect(releaseNotesProblems(real), isEmpty);
    });
  });

  group('the feeds', () {
    test("Sparkle's fragment parses, one numbered div per version", () {
      final fragment = sparkleReleaseNotes(
        notes,
        buildNumbers: {'2.13.0': 3700, '2.12.1': 3650, '2.12.0': 3600},
      );
      final parsed = html_parser.parseFragment(fragment);
      // A fragment for the item's CDATA: nothing a document or another
      // file would bring, and no CDATA end that would close it early.
      for (final tag in ['html', 'head', 'body', 'link', 'script', 'img']) {
        expect(parsed.querySelectorAll(tag), isEmpty, reason: tag);
      }
      expect(fragment, isNot(contains(']]>')));
      final blocks = parsed.querySelectorAll('div[data-sparkle-version]');
      expect(blocks.map((div) => div.attributes['data-sparkle-version']), [
        '3700',
        '3650',
        '3600',
      ]);
      expect(blocks.first.querySelector('h2')!.text, 'Version 2.13.0');
      expect(
        blocks.first.querySelectorAll('li').map((li) => li.text),
        contains(
          'Settings > Sounds: turn each sound on or off, one at a time.',
        ),
      );
      // The installed build is dimmed and the older ones hidden.
      expect(fragment, contains('div.sparkle-installed-version {'));
      expect(fragment, contains('div.sparkle-installed-version ~ div'));
    });

    test('AppStream lists every version with its date', () {
      final xml = appStreamReleases(notes);
      expect(xml, contains('<release version="2.13.0" date="2026-12-18">'));
      expect(xml, contains('<release version="2.12.0" date="2026-12-04">'));
    });

    test('the GitHub release links every commit since the last tag', () {
      expect(
        githubReleaseNotes(notes.first, previousTag: 'v2.12.1'),
        contains('compare/v2.12.1...v2.13.0'),
      );
    });
  });

  group('fetchIncomingReleaseNotes', () {
    test(
      'reads CHANGELOG.md at the tag and keeps the skipped versions',
      () async {
        Uri? asked;
        final notesFetched = await fetchIncomingReleaseNotes(
          installed: '2.12.0',
          incoming: '2.13.0',
          client: MockClient((request) async {
            asked = request.url;
            return http.Response.bytes(_changelog.codeUnits, 200);
          }),
        );
        expect(
          asked.toString(),
          'https://raw.githubusercontent.com/312-dev/seam/v2.13.0/CHANGELOG.md',
        );
        expect(notesFetched.map((note) => note.version), ['2.13.0', '2.12.1']);
      },
    );

    test('is empty when the file cannot be fetched', () async {
      final notesFetched = await fetchIncomingReleaseNotes(
        installed: '2.12.0',
        incoming: '2.13.0',
        client: MockClient((_) async => http.Response('', 404)),
      );
      expect(notesFetched, isEmpty);
    });
  });
}
