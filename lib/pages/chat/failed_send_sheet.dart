// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/media_caption.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// What the user picked on the [FailedSendSheet].
sealed class FailedSendChoice {
  const FailedSendChoice();
}

/// Send again through the network it failed on.
class RetryFailedSend extends FailedSendChoice {
  const RetryFailedSend();
}

/// Send through [room] instead, and drop the failed copy.
class ResendFailedVia extends FailedSendChoice {
  final Room room;
  const ResendFailedVia(this.room);
}

/// Send again every failed message of its cluster, in the order they were
/// sent.
class RetryFailedCluster extends FailedSendChoice {
  const RetryFailedCluster();
}

/// Drop the failed copy without sending.
class CancelFailedSend extends FailedSendChoice {
  const CancelFailedSend();
}

/// A network the failed message can go through instead.
class FailedSendTarget {
  final Room room;
  final String name;

  /// The network's own colour, as on its bubbles, or null for the theme's.
  final Color? color;

  const FailedSendTarget({
    required this.room,
    required this.name,
    required this.color,
  });
}

/// What a message that failed to send says about itself in the sheet's
/// header: its text, or for media its caption, else "Photo", "Video" or the
/// file's name.
String failedSendPreview(BuildContext context, Event event) {
  final l10n = L10n.of(context);
  final body = event.body;
  return switch (event.messageType) {
    MessageTypes.Image || MessageTypes.Video =>
      hasMediaCaption(event)
          ? event.fileDescription ?? body
          : event.messageType == MessageTypes.Image
          ? l10n.photo
          : l10n.video,
    _ => body,
  };
}

/// The options for an own message that failed to send, as a bottom sheet
/// (a dialog in a wide layout, see showAdaptiveBottomSheet). The same
/// network comes first, highlighted; then one row for each other network
/// the message can go through, in that network's colour; then Cancel
/// message, in the error colour. A row closes the sheet with its
/// [FailedSendChoice].
///
/// [network] names the network the message failed on, or is null in a chat
/// with one network, which then offers a plain "Try again".
///
/// Where the message failed with others sent close together (its cluster,
/// see SendQueue), [clusterSize] counts them, and "Retry all" under "Try
/// again" sends them all again in the order they were sent.
class FailedSendSheet extends StatelessWidget {
  final String preview;
  final String? network;
  final Color? networkColor;
  final List<FailedSendTarget> others;
  final int clusterSize;

  const FailedSendSheet({
    super.key,
    required this.preview,
    required this.network,
    required this.networkColor,
    this.others = const [],
    this.clusterSize = 1,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final network = this.network;
    Widget badge(Color? color, IconData icon) {
      final fill = color ?? theme.colorScheme.primary;
      return CircleAvatar(
        radius: 16,
        backgroundColor: fill,
        foregroundColor: NetworkColors.foregroundOn(fill),
        child: Icon(icon, size: 18),
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!FluffyThemes.isColumnMode(context))
              Center(
                child: Container(
                  key: const ValueKey('failed-send-handle'),
                  margin: const EdgeInsets.only(top: 12, bottom: 4),
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant.withAlpha(102),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.messageNotSent, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              key: const ValueKey('failed-send-retry'),
              tileColor: theme.colorScheme.surfaceContainerHighest,
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: badge(networkColor, Icons.refresh),
              title: Text(
                network == null ? l10n.tryAgain : l10n.tryAgainVia(network),
              ),
              subtitle: network == null ? null : Text(l10n.sameNetworkAsBefore),
              onTap: () => Navigator.of(context).pop(const RetryFailedSend()),
            ),
            if (clusterSize > 1)
              ListTile(
                key: const ValueKey('failed-send-retry-all'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: badge(networkColor, Icons.replay),
                title: Text(l10n.retryAllCount(clusterSize)),
                subtitle: Text(l10n.inTheOrderSent),
                onTap: () =>
                    Navigator.of(context).pop(const RetryFailedCluster()),
              ),
            for (final target in others)
              ListTile(
                key: ValueKey('failed-send-via-${target.room.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: badge(target.color, Icons.send),
                title: Text(l10n.sendVia(target.name)),
                subtitle: Text(l10n.failedCopyIsRemoved),
                onTap: () =>
                    Navigator.of(context).pop(ResendFailedVia(target.room)),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Divider(height: 1),
            ),
            ListTile(
              key: const ValueKey('failed-send-cancel'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: SizedBox(
                width: 32,
                child: Icon(Icons.close, color: theme.colorScheme.error),
              ),
              title: Text(
                l10n.cancelMessage,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              onTap: () => Navigator.of(context).pop(const CancelFailedSend()),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
