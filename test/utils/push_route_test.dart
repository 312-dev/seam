// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/background_push.dart';
import 'package:flutter_test/flutter_test.dart';

/// Which way an Android phone gets its pushes, and when the user hears that
/// it gets none: the preferred route (FCM through Seam's gateway by default)
/// when it is available, the other one when not, and a notice only in a
/// build without FCM.
void main() {
  const gateway = 'https://seam-push.312.dev/_matrix/push/v1/notify';

  group('push route', () {
    // preference, hasDistributor, firebaseLinked, gateway -> route.
    const fb = AndroidPushRoute.firebase;
    const up = AndroidPushRoute.unifiedPush;
    const none = AndroidPushRoute.none;
    const firebasePref = AndroidPushPreference.firebase;
    const upPref = AndroidPushPreference.unifiedPush;
    final table =
        <(AndroidPushPreference, bool, bool, String, AndroidPushRoute)>[
          // Firebase preferred.
          (firebasePref, true, true, gateway, fb),
          (firebasePref, false, true, gateway, fb),
          (firebasePref, true, false, gateway, up),
          (firebasePref, false, false, gateway, none),
          (firebasePref, true, true, '', up),
          (firebasePref, false, true, '', none),
          (firebasePref, true, false, '', up),
          (firebasePref, false, false, '', none),
          // UnifiedPush preferred.
          (upPref, true, true, gateway, up),
          (upPref, false, true, gateway, fb),
          (upPref, true, false, gateway, up),
          (upPref, false, false, gateway, none),
          (upPref, true, true, '', up),
          (upPref, false, true, '', none),
          (upPref, true, false, '', up),
          (upPref, false, false, '', none),
        ];
    for (final (pref, distributor, linked, url, route) in table) {
      test(
        '${pref.name} preferred, distributor $distributor, firebase $linked, '
        'gateway ${url.isEmpty ? 'empty' : 'set'} -> ${route.name}',
        () => expect(
          BackgroundPush.androidPushRoute(
            hasDistributor: distributor,
            firebaseLinked: linked,
            gatewayUrl: url,
            preference: pref,
          ),
          route,
        ),
      );
    }

    test('the default preference is Firebase', () {
      expect(
        BackgroundPush.androidPushRoute(
          hasDistributor: true,
          firebaseLinked: true,
          gatewayUrl: gateway,
        ),
        AndroidPushRoute.firebase,
      );
      expect(
        AndroidPushPreference.parse(
          AppSettings.androidPushPreference.defaultValue,
        ),
        AndroidPushPreference.firebase,
      );
    });

    test('a stored preference parses, and anything else is Firebase', () {
      expect(
        AndroidPushPreference.parse('unifiedPush'),
        AndroidPushPreference.unifiedPush,
      );
      expect(AndroidPushPreference.parse('firebase'), firebasePref);
      expect(AndroidPushPreference.parse('nonsense'), firebasePref);
    });
  });

  group('no push notice', () {
    test('the FCM build never shows it', () {
      for (final dismissed in [true, false]) {
        expect(
          BackgroundPush.warnsNoPush(
            firebaseLinked: true,
            dismissed: dismissed,
          ),
          isFalse,
        );
      }
    });

    test('the build without FCM shows it until dismissed', () {
      expect(
        BackgroundPush.warnsNoPush(firebaseLinked: false, dismissed: false),
        isTrue,
      );
      expect(
        BackgroundPush.warnsNoPush(firebaseLinked: false, dismissed: true),
        isFalse,
      );
    });
  });
}
