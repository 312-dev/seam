// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Writes every store's and update feed's release notes from CHANGELOG.md,
// or checks the file keeps the stores' rules. From the repository root:
//
//   dart run scripts/release_notes.dart --check
//       Exits 1, naming each problem, when any version breaks the rules
//       (lib/utils/release_notes/release_notes_outputs.dart). CI runs it.
//
//   dart run scripts/release_notes.dart [--version 2.12.0] [--out DIR]
//       Writes the notes of one version (the newest by default) to
//       DIR (build/release-notes/<version> by default):
//
//         play-release-notes.txt         Google Play, Release notes (500)
//         fdroid/<versionCode>.txt       F-Droid and fastlane supply,
//                                        fastlane/metadata/android/en-US/
//                                        changelogs/ (500)
//         app-store-whats-new.txt        App Store Connect, What's New (4000)
//         testflight-what-to-test.txt    TestFlight, What to Test
//         microsoft-store-whats-new.txt  Partner Center, What's new in this
//                                        version (1500)
//         github-release.md              The GitHub release's body
//         sparkle-notes.html             The Mac appcast item's
//                                        <description>, with the five
//                                        versions before it: the fragment
//                                        seam-apple's sign-macos-update.sh
//                                        takes as --notes-html
//         appstream-releases.xml         The metainfo's <releases>
//
// The build number of a version, which F-Droid's file name and Sparkle's
// data-sparkle-version need, is read from pubspec.yaml when it has that
// version, else from pubspec.yaml at the version's tag (v<version>).
// Without one, F-Droid's file is default.txt and the div has no number.

import 'dart:io';

import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/release_notes_outputs.dart';

final _pubspecVersion = RegExp(
  r'^version:\s*([0-9.]+)\+(\d+)',
  multiLine: true,
);

/// The build number of [version] from the pubspec text [pubspec], or null.
int? _buildIn(String pubspec, String version) {
  final match = _pubspecVersion.firstMatch(pubspec);
  if (match == null || match.group(1) != version) return null;
  return int.parse(match.group(2)!);
}

Future<int?> _buildNumber(String version) async {
  final current = _buildIn(File('pubspec.yaml').readAsStringSync(), version);
  if (current != null) return current;
  final tagged = await Process.run('git', ['show', 'v$version:pubspec.yaml']);
  if (tagged.exitCode != 0) return null;
  return _buildIn(tagged.stdout as String, version);
}

Future<void> main(List<String> args) async {
  String? option(String name) {
    final index = args.indexOf(name);
    return index < 0 || index + 1 >= args.length ? null : args[index + 1];
  }

  final notes = parseReleaseNotes(File('CHANGELOG.md').readAsStringSync());
  if (notes.isEmpty) {
    stderr.writeln('CHANGELOG.md has no version');
    exit(1);
  }

  final problems = releaseNotesProblems(notes);
  if (problems.isNotEmpty) {
    for (final problem in problems) {
      stderr.writeln('CHANGELOG.md: $problem');
    }
    exit(1);
  }
  if (args.contains('--check')) {
    stdout.writeln(
      'CHANGELOG.md: ${notes.length} version(s) keep the store rules',
    );
    return;
  }

  final wanted = option('--version') ?? notes.first.version;
  final index = notes.indexWhere((note) => note.version == wanted);
  if (index < 0) {
    stderr.writeln('CHANGELOG.md has no version $wanted');
    exit(1);
  }
  final note = notes[index];
  final out = Directory(option('--out') ?? 'build/release-notes/$wanted')
    ..createSync(recursive: true);
  void write(String name, String text) {
    final file = File('${out.path}/$name')..createSync(recursive: true);
    file.writeAsStringSync(text.endsWith('\n') ? text : '$text\n');
    stdout.writeln('${file.path} (${text.trimRight().runes.length} chars)');
  }

  final play = plainReleaseNotes(note, limit: ReleaseNotesLimits.play)!;
  write('play-release-notes.txt', play);
  final build = await _buildNumber(wanted);
  write('fdroid/${build ?? 'default'}.txt', play);
  final apple = plainReleaseNotes(note, limit: ReleaseNotesLimits.appStore)!;
  write('app-store-whats-new.txt', apple);
  write('testflight-what-to-test.txt', apple);
  write(
    'microsoft-store-whats-new.txt',
    plainReleaseNotes(note, limit: ReleaseNotesLimits.microsoftStore)!,
  );
  final previous = index + 1 < notes.length ? notes[index + 1] : null;
  write(
    'github-release.md',
    githubReleaseNotes(
      note,
      previousTag: previous == null ? null : 'v${previous.version}',
    ),
  );
  final recent = notes.skip(index).take(6).toList();
  final builds = <String, int>{};
  for (final release in recent) {
    final number = await _buildNumber(release.version);
    if (number == null) {
      stdout.writeln(
        'No build number for ${release.version}: its notes in '
        'sparkle-notes.html have no data-sparkle-version.',
      );
    } else {
      builds[release.version] = number;
    }
  }
  write(
    'sparkle-notes.html',
    sparkleReleaseNotes(recent, buildNumbers: builds),
  );
  write(
    'appstream-releases.xml',
    appStreamReleases(notes.skip(index).toList()),
  );
  if (build == null) {
    stdout.writeln(
      'No build number for $wanted (pubspec.yaml has another version and '
      'there is no tag v$wanted): F-Droid needs fdroid/default.txt renamed '
      'to <versionCode>.txt.',
    );
  }
}
