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

/// Three versions in the grammar of docs/release-notes-style.md, under a
/// licence comment and a header, with an Unreleased section, a continued
/// item and a release that is its summary alone.
const _changelog = '''
<!--
SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes

The header is not notes, and may hold [links](https://example.com).

## [Unreleased]

### Fixed

- Something merged and not released.

## [2.13.0] - 2026-12-18

Reply from a notification, and choose which sounds Seam plays.

### Added

- **Reply from notifications.** Reply or mark a chat as read without
  opening Seam.
- **Your sounds, your way.** Turn send, receive and reaction sounds on or
  off in Settings.

### Fixed

- Photos shared from another app send once.

## [2.12.1] - 2026-12-10

Sending works again after your connection drops and comes back.

## [2.12.0] - 2026-12-04

Voice messages you can read.

### Added

- **Read voice messages.** Show a transcript under any voice message.
''';

/// A version heading and summary to put a fragment under.
String _entry(String body, {String summary = 'A summary.'}) =>
    '## [3.0.0] - 2027-01-01\n\n$summary\n$body';

/// The [FormatException] or the check's problems for [markdown], joined;
/// empty when it parses and keeps every rule.
String _refusal(String markdown) {
  try {
    return releaseNotesProblems(parseReleaseNotes(markdown)).join('\n');
  } on FormatException catch (e) {
    return e.message;
  }
}

void main() {
  final notes = parseReleaseNotes(_changelog);

  group('the grammar', () {
    test('reads each version newest first and skips the rest', () {
      expect(notes.map((note) => note.version), ['2.13.0', '2.12.1', '2.12.0']);
      expect(notes.first.date, DateTime(2026, 12, 18));
      expect(
        notes.first.summary,
        'Reply from a notification, and choose which sounds Seam plays.',
      );
      expect(notes.first.sections.map((section) => section.title), [
        'Added',
        'Fixed',
      ]);
    });

    test('splits a bold lead-in from its sentence', () {
      final item = notes.first.items.first;
      expect(item.lead, 'Reply from notifications.');
      expect(item.text, 'Reply or mark a chat as read without opening Seam.');
      expect(notes.first.items.last.lead, isNull);
    });

    test('joins a two-space continuation to its item', () {
      expect(
        notes.first.items.elementAt(1).text,
        'Turn send, receive and reaction sounds on or off in Settings.',
      );
    });

    test('takes a release that is its summary alone', () {
      expect(notes[1].sections, isEmpty);
      expect(releaseNotesProblems(notes), isEmpty);
    });

    // Each construct outside the grammar, with the words its refusal
    // gives. The line number is always named.
    final offGrammar = <String, (String, String)>{
      'a nested list': (
        _entry('\n### Added\n\n- **A.** One.\n  - Two.\n'),
        'nested list',
      ),
      'a nested list indented four': (
        _entry('\n### Added\n\n- **A.** One.\n    - Two.\n'),
        'nested list',
      ),
      'a raw link': (
        _entry('', summary: 'Details at https://seam.312.dev.'),
        'raw link',
      ),
      'a Markdown link': (
        _entry('', summary: 'Read [the post](https://x.y).'),
        'Markdown link',
      ),
      'a link reference': (_entry('\n[1]: https://x.y\n'), 'link reference'),
      'an em dash': (
        _entry('', summary: 'Reply \u2014 from anywhere.'),
        'em or en dash',
      ),
      'a smart quote': (_entry('', summary: 'It\u2019s here.'), 'smart quote'),
      'an emoji': (_entry('', summary: 'Party time \u{1F389}.'), 'emoji'),
      'a heading level it does not know': (
        _entry('\n#### Under the hood\n\n- Faster.\n'),
        'heading the grammar does not have',
      ),
      'a title heading': (
        _entry('\n# Seam\n'),
        'heading the grammar does not have',
      ),
      'a section it does not know': (
        _entry('\n### Changed\n\n- **A.** One.\n'),
        'is not a section',
      ),
      'sections out of order': (
        _entry('\n### Fixed\n\n- One.\n\n### Added\n\n- **A.** Two.\n'),
        'sections go Added, Improved, Fixed',
      ),
      'an empty section': (_entry('\n### Added\n'), 'has no items'),
      'a star bullet': (_entry('\n### Fixed\n\n* One.\n'), '"*" or "+"'),
      'a numbered list': (_entry('\n### Fixed\n\n1. One.\n'), 'numbered'),
      'code formatting': (
        _entry('', summary: 'Run `seam` now.'),
        'code formatting',
      ),
      'HTML': (_entry('', summary: 'A <b>bold</b> claim.'), 'HTML'),
      'italic text': (_entry('', summary: 'A *real* change.'), 'emphasis'),
      'bold outside a lead-in': (
        _entry('\n### Fixed\n\n- A **bold** fix.\n'),
        'emphasis',
      ),
      'a heading without a date': (
        '## [3.0.0]\n\nA summary.\n',
        'heading the grammar does not have',
      ),
      'a version with no summary': (
        '## [3.0.0] - 2027-01-01\n\n### Fixed\n\n- One.\n',
        'no summary',
      ),
      'a quote': (_entry('\n> Said someone.\n'), 'a quote'),
      'a code block': (_entry('\n```\ncode\n```\n'), 'code block'),
      'trailing spaces': (_entry('', summary: 'A summary.  '), 'trailing'),
    };
    for (final MapEntry(key: name, value: (markdown, reason))
        in offGrammar.entries) {
      test('refuses $name', () {
        expect(
          () => parseReleaseNotes(markdown),
          throwsA(
            isA<ReleaseNotesFormatException>()
                .having((e) => e.message, 'message', contains(reason))
                .having((e) => e.line, 'line', greaterThan(0)),
          ),
        );
      });
    }
  });

  group('the check', () {
    test('passes notes that keep the rules', () {
      expect(releaseNotesProblems(notes), isEmpty);
    });

    final offRules = <String, (String, String)>{
      'a ranking word': (_entry('', summary: 'The best release.'), '"best"'),
      'the word new': (_entry('', summary: 'A new way to reply.'), '"new"'),
      'a network': (
        _entry('', summary: 'Chats from WhatsApp arrive.'),
        '"WhatsApp"',
      ),
      'a version number in prose': (
        _entry('', summary: 'Seam 3.0 is here.'),
        'version number',
      ),
      'a headline without a lead-in': (
        _entry('\n### Added\n\n- Reply from a notification.\n'),
        'needs a bold lead-in',
      ),
      'a fix with a lead-in': (
        _entry('\n### Fixed\n\n- **Sending.** Works again.\n'),
        'takes no lead-in',
      ),
      'a summary over 160 characters': (
        _entry('', summary: '${'Long words ' * 15}end.'),
        'over 160',
      ),
      'a summary without a full stop': (
        _entry('', summary: 'No full stop'),
        'without a full stop',
      ),
      'notes too long for the Microsoft Store': (
        _entry(
          '\n### Fixed\n\n'
          '${List.generate(10, (i) => '- Fix $i ${'is long ' * 22}x.').join('\n')}\n',
        ),
        "fit the Microsoft Store's 1500",
      ),
    };
    for (final MapEntry(key: name, value: (markdown, reason))
        in offRules.entries) {
      test('fails $name', () => expect(_refusal(markdown), contains(reason)));
    }

    test('fails versions out of order', () {
      final swapped = parseReleaseNotes('''
## [1.0.0] - 2026-01-01

First.

## [1.1.0] - 2026-02-01

Second.
''');
      expect(
        releaseNotesProblems(swapped).join('\n'),
        contains('is listed above'),
      );
    });

    test("CHANGELOG.md keeps the grammar and the stores' rules", () {
      final real = parseReleaseNotes(File('CHANGELOG.md').readAsStringSync());
      expect(real, isNotEmpty);
      expect(releaseNotesProblems(real), isEmpty);
    });
  });

  group("the style guide's examples", () {
    // docs/release-notes-style.md marks each example with
    // <!-- example: valid --> or <!-- example: invalid --> above its
    // fenced block.
    final guide = File('docs/release-notes-style.md').readAsStringSync();
    final examples = RegExp(
      r'<!-- example: (valid|invalid) -->\n```markdown\n(.*?)\n```',
      dotAll: true,
    ).allMatches(guide.replaceAll('\r\n', '\n')).toList();

    test('there are valid and invalid examples', () {
      expect(examples.where((m) => m[1] == 'valid'), hasLength(2));
      expect(
        examples.where((m) => m[1] == 'invalid').length,
        greaterThanOrEqualTo(4),
      );
    });
    for (final (index, example) in examples.indexed) {
      test('example ${index + 1} is ${example[1]}', () {
        final refusal = _refusal(example[2]!);
        if (example[1] == 'valid') {
          expect(refusal, isEmpty);
        } else {
          expect(refusal, isNotEmpty);
        }
      });
    }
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
          for (var i = 1; i <= 4; i++) ReleaseNoteItem(item(i, 100)),
        ]),
        ReleaseNoteSection('Fixed', [
          ReleaseNoteItem(item(5, 100)),
          ReleaseNoteItem(item(6, 20)),
        ]),
      ],
    );

    test('keeps everything when it fits, lead-ins first', () {
      expect(
        plainReleaseNotes(notes.first, limit: 500),
        'Reply from a notification, and choose which sounds Seam plays.\n\n'
        'Added\n'
        '\u2022 Reply from notifications. Reply or mark a chat as read '
        'without opening Seam.\n'
        '\u2022 Your sounds, your way. Turn send, receive and reaction '
        'sounds on or off in Settings.\n\n'
        'Fixed\n'
        '\u2022 Photos shared from another app send once.',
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
        date: DateTime(2027),
        summary: 'x' * 501,
        sections: const [],
      );
      expect(plainReleaseNotes(wordy, limit: 500), isNull);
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
        blocks.first.querySelector('li b')!.text,
        'Reply from notifications.',
      );
      // The installed build is dimmed and the older ones hidden.
      expect(fragment, contains('div.sparkle-installed-version {'));
      expect(fragment, contains('div.sparkle-installed-version ~ div'));
    });

    test('AppStream lists every version with its date', () {
      final xml = appStreamReleases(notes);
      expect(xml, contains('<release version="2.13.0" date="2026-12-18">'));
      expect(xml, contains('<release version="2.12.0" date="2026-12-04">'));
      expect(
        xml,
        contains('<li>Reply from notifications. Reply or mark a chat'),
      );
    });

    test('the GitHub release links every commit since the last tag', () {
      final body = githubReleaseNotes(notes.first, previousTag: 'v2.12.1');
      expect(body, contains('- **Reply from notifications.** Reply or mark'));
      expect(body, contains('compare/v2.12.1...v2.13.0'));
    });

    test('a release post puts the notes at its mark and drops its licence '
        'comment', () {
      const post =
          '<!--\nSPDX-License-Identifier: AGPL-3.0-or-later\n-->\n\n'
          'Intro.\n\n## Notes\n\n$releasePostNotesMark\n\n## Credits\n';
      final body = githubReleaseNotes(notes.first, post: post);
      expect(body, startsWith('Intro.'));
      expect(body, contains('## Notes\n\nReply from a notification'));
      expect(body, isNot(contains(releasePostNotesMark)));
      expect(body, isNot(contains('SPDX')));
      expect(
        () => githubReleaseNotes(notes.first, post: 'No mark.'),
        throwsFormatException,
      );
    });

    test('the 2.12.0 release post builds from CHANGELOG.md', () {
      final real = parseReleaseNotes(File('CHANGELOG.md').readAsStringSync());
      final body = githubReleaseNotes(
        real.firstWhere((note) => note.version == '2.12.0'),
        post: File('docs/releases/2.12.0.md').readAsStringSync(),
      );
      expect(body, contains('### Added'));
      expect(body, contains('**One thread per person.**'));
      expect(body, contains('https://github.com/312-dev/seam/tree/v2.12.0'));
    });
  });

  group('scripts/release-notes', () {
    // The CLI the release workflow runs, in a scratch copy of the files it
    // reads, with the repository's packages.
    final packages = File('.dart_tool/package_config.json').absolute.path;
    final script = File('scripts/release_notes.dart').absolute.path;

    Future<ProcessResult> run(String changelog, List<String> args) async {
      final dir = Directory.systemTemp.createTempSync('release-notes');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/CHANGELOG.md').writeAsStringSync(changelog);
      File(
        '${dir.path}/pubspec.yaml',
      ).writeAsStringSync('name: x\nversion: 2.13.0+3700\n');
      return Process.run(Platform.isWindows ? 'dart.bat' : 'dart', [
        '--packages=$packages',
        script,
        ...args,
      ], workingDirectory: dir.path);
    }

    test('check exits 0 on good notes, 1 on bad, 2 on bad arguments', () async {
      expect((await run(_changelog, ['check'])).exitCode, 0);
      final bad = await run(
        _changelog.replaceFirst(
          '### Fixed\n\n- Photos',
          '#### Fixed\n\n- Photos',
        ),
        ['check'],
      );
      expect(bad.exitCode, 1);
      expect(bad.stderr, contains('CHANGELOG.md line'));
      expect((await run(_changelog, ['publish'])).exitCode, 2);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('the forms the release workflow runs still work', () async {
      // .github/workflows/release.yml: `--check`, then `--version X --out
      // DIR` with no command.
      final check = await run(_changelog, ['--check']);
      expect(check.exitCode, 0);
      expect(check.stdout, contains('keep the grammar'));
      final build = await run(_changelog, [
        '--version',
        '2.13.0',
        '--out',
        'build/release-notes',
      ]);
      expect(build.exitCode, 0, reason: '${build.stderr}');
      expect(build.stdout, contains('build/release-notes/sparkle-notes.html'));
      expect(build.stdout, contains('build/release-notes/github-release.md'));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('build writes every output for the newest version', () async {
      final result = await run(_changelog, ['build', '--out', 'out']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final out = (result.stdout as String);
      for (final name in [
        'play-release-notes.txt',
        'fdroid/3700.txt',
        'app-store-whats-new.txt',
        'testflight-what-to-test.txt',
        'microsoft-store-whats-new.txt',
        'github-release.md',
        'sparkle-notes.html',
        'appstream-releases.xml',
      ]) {
        expect(out, contains(name));
      }
      expect(out, isNot(contains('No build number for 2.13.0')));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('fetchIncomingReleaseNotes', () {
    test(
      'reads CHANGELOG.md at the tag and keeps the skipped versions',
      () async {
        Uri? asked;
        final fetched = await fetchIncomingReleaseNotes(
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
        expect(fetched.map((note) => note.version), ['2.13.0', '2.12.1']);
      },
    );

    test('is empty when the file cannot be fetched or read', () async {
      for (final response in [
        http.Response('', 404),
        http.Response('## [9.0.0] - 2027-01-01\n\n- x\n', 200),
      ]) {
        final fetched = await fetchIncomingReleaseNotes(
          installed: '2.12.0',
          incoming: '2.13.0',
          client: MockClient((_) async => response),
        );
        expect(fetched, isEmpty);
      }
    });
  });
}
