// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// The notes a direct download's update brings: CHANGELOG.md as it stands
/// at the tag of [incoming] (`v<version>`), narrowed to the versions after
/// [installed] up to [incoming], newest first, so a user who skipped a
/// version reads its notes too. Empty when the file cannot be fetched or
/// read: the update is still offered, without notes.
Future<List<ReleaseNote>> fetchIncomingReleaseNotes({
  required String installed,
  required String incoming,
  http.Client? client,
}) async {
  final get = client?.get ?? http.get;
  try {
    final response = await get(AppConfig.changelogAtTag(incoming));
    if (response.statusCode != 200) {
      Logs().w('Release notes of $incoming: HTTP ${response.statusCode}');
      return const [];
    }
    return releaseNotesBetween(
      parseReleaseNotes(utf8.decode(response.bodyBytes)),
      after: installed,
      upTo: incoming,
    );
  } catch (e, s) {
    Logs().w('Unable to fetch the release notes of $incoming', e, s);
    return const [];
  }
}
