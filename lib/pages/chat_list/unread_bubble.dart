// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/room_unread.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

const double _fontSize = 13;

/// How far to lift the count's digits so they sit in the middle of the badge.
///
/// With evenly split leading, the bundled Google Sans Flex leaves the digits
/// 0.015 of the font size high, so this lowers them by that much (a negative
/// lift). Measured in test/pages/chat_list/unread_bubble_font_test.dart; the
/// font is bundled, so the same value holds on every platform.
double unreadDigitNudge(double fontSize) => fontSize * -0.015;

class UnreadBubble extends StatelessWidget {
  final Room room;

  /// When set, the bubble counts across every room of this merged contact.
  final MergedContact? contact;

  const UnreadBubble({required this.room, this.contact, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contact = this.contact;
    final unread = contact?.isUnread ?? room.countsAsUnread;
    final notificationCount =
        contact?.notificationCount ?? room.notificationCount;
    final highlightCount = contact?.highlightCount ?? room.highlightCount;
    final hasNewMessages = contact?.hasNewMessages ?? room.hasNewMessages;
    final markedUnread = contact?.markedUnread ?? room.markedUnread;
    final hasNotifications = notificationCount > 0;
    // A chat marked unread by hand has no count: it shows a full dot the
    // size and colour of a one-digit badge, so it lines up with them.
    final dot = markedUnread && !hasNotifications;
    final unreadBubbleSize = unread || hasNewMessages
        ? hasNotifications || dot
              ? 20.0
              : 14.0
        : 0.0;
    // Chat list tiles read as one screen reader node, where a bare number
    // would not say what it counts.
    final semanticsLabel = hasNotifications
        ? '${L10n.of(context).unread}: $notificationCount'
        : unreadBubbleSize > 0
        ? L10n.of(context).unread
        : null;
    final bubble = AnimatedContainer(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.center,
      padding: hasNotifications
          ? const EdgeInsets.symmetric(horizontal: 7)
          : EdgeInsets.zero,
      height: unreadBubbleSize,
      width: unreadBubbleSize == 0
          ? 0
          : hasNotifications
          ? (unreadBubbleSize - 9) * notificationCount.toString().length + 9
          : unreadBubbleSize,
      decoration: BoxDecoration(
        color: highlightCount > 0
            ? theme.colorScheme.error
            : hasNotifications || markedUnread || room.membership == .invite
            ? theme.colorScheme.primary
            : theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(unreadBubbleSize),
      ),
      child: hasNotifications
          ? Transform.translate(
              offset: Offset(0, -unreadDigitNudge(_fontSize)),
              child: Text(
                notificationCount.toString(),
                style: TextStyle(
                  color: highlightCount > 0
                      ? theme.colorScheme.onError
                      : theme.colorScheme.onPrimary,
                  fontSize: _fontSize,
                  fontWeight: FontWeight.w500,
                  // The line box is the font size with its spare leading split
                  // evenly above and below; unreadDigitNudge trims what is
                  // left.
                  height: 1,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
                textHeightBehavior: const TextHeightBehavior(
                  leadingDistribution: TextLeadingDistribution.even,
                ),
                textAlign: .center,
              ),
            )
          : const SizedBox.shrink(),
    );
    if (semanticsLabel == null) return bubble;
    return Semantics(
      label: semanticsLabel,
      excludeSemantics: true,
      child: bubble,
    );
  }
}
