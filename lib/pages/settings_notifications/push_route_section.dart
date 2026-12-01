// SPDX-FileCopyrightText: 2026 Grayson Adams
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/background_push.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the page offers the "Delivered by" choice: only when both routes
/// exist, that is a build that links Firebase and at least one installed
/// UnifiedPush distributor. Otherwise there is nothing to choose.
bool showsPushRouteChoice({
  required bool firebaseLinked,
  required List<String>? distributors,
}) => firebaseLinked && (distributors?.isNotEmpty ?? false);

/// A readable name for a UnifiedPush distributor's [package], or the package
/// id itself when it is not a well-known one.
String distributorName(String package) => switch (package) {
  'io.heckel.ntfy' => 'ntfy',
  'org.unifiedpush.distributor.nextpush' => 'NextPush',
  'org.unifiedpush.distributor.sunup' => 'Sunup',
  'org.unifiedpush.distributor.gcm' => 'Google Play Services bridge',
  'im.conversations.android.up.distributor' => 'Conversations',
  _ => package,
};

/// The "Delivered by" section: Seam's Firebase route or the UnifiedPush
/// [distributor] the user installed. [onChanged] is null while a switch is
/// under way.
class PushRouteSection extends StatelessWidget {
  final String distributor;
  final AndroidPushPreference preference;
  final ValueChanged<AndroidPushPreference>? onChanged;

  const PushRouteSection({
    required this.distributor,
    required this.preference,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final onChanged = this.onChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionHeader(l10n.pushDeliveredBy),
        SettingsGroup(
          children: [
            RadioGroup<AndroidPushPreference>(
              groupValue: preference,
              onChanged: (value) {
                if (value != null && onChanged != null) onChanged(value);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SettingsGroupItem(
                    child: RadioListTile<AndroidPushPreference>(
                      value: AndroidPushPreference.firebase,
                      enabled: onChanged != null,
                      title: Text(l10n.pushDeliveredBySeam),
                      subtitle: Text(l10n.pushDeliveredBySeamDescription),
                    ),
                  ),
                  SettingsGroupItem(
                    child: RadioListTile<AndroidPushPreference>(
                      value: AndroidPushPreference.unifiedPush,
                      enabled: onChanged != null,
                      title: Text(distributorName(distributor)),
                      subtitle: Text(
                        l10n.pushDeliveredByUnifiedPushDescription,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
