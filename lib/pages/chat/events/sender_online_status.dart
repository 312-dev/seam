// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/widgets/group_online_status_scope.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:material_ui/material_ui.dart';

/// [child], the avatar beside a group's message, with the online dot of its
/// sender [userId] and, under a mouse, their status as a tooltip.
class SenderOnlineStatus extends StatefulWidget {
  final String userId;
  final Widget child;

  const SenderOnlineStatus({
    required this.userId,
    required this.child,
    super.key,
  });

  @override
  State<SenderOnlineStatus> createState() => _SenderOnlineStatusState();
}

class _SenderOnlineStatusState extends State<SenderOnlineStatus> {
  /// A tooltip without a message leaves the tree, so the avatar is carried
  /// over rather than loaded again.
  final _avatarKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final status = GroupOnlineStatusScope.ofMember(context, widget.userId);
    return Tooltip(
      message: status?.line ?? '',
      // Hover only. A touch is the avatar's and the row's.
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: KeyedSubtree(
        key: _avatarKey,
        child: PresenceDot(
          color: status?.color,
          // The avatar is small and the bubble 8 past it.
          dotSize: 8,
          ringWidth: 2,
          overhang: 1,
          child: widget.child,
        ),
      ),
    );
  }
}
