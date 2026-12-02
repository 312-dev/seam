// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/share_sheet/share_sheet_page.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where what another app shares arrives, per platform: from the share
/// extension on iOS and macOS, into a sheet in the main window there and on
/// Windows, and into a window of its own on Android.
void main() {
  tearDown(() => PlatformInfos.debugOperatingSystem = null);

  for (final (os, receivesFromExtension, opensInApp) in [
    ('ios', true, true),
    ('macos', true, true),
    ('windows', false, true),
    ('android', false, false),
    ('linux', false, false),
  ]) {
    test('on $os: from the extension $receivesFromExtension, in the main '
        'window $opensInApp', () {
      PlatformInfos.debugOperatingSystem = os;
      expect(ShareSheetPage.receivesFromExtension, receivesFromExtension);
      expect(ShareSheetPage.opensInApp, opensInApp);
    });
  }
}
