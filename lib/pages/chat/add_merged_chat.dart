// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/merged_contact_actions.dart';
import 'package:fluffychat/utils/merged_contacts/join_rules.dart';
import 'package:fluffychat/widgets/merged_contacts/add_chat_sheet.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// "Add network" in the network menu of the chat [controller] shows: opens
/// the sheet to join another chat to it (see [showAddChatSheet]) and joins
/// the one picked. [context] is the menu's anchor, still mounted after the
/// menu closes.
Future<void> openAddMergedChat(
  BuildContext context,
  ChatController controller,
) async {
  final room = controller.room;
  final plan = await showAddChatSheet(context, room);
  if (plan == null || !context.mounted) return;
  final l10n = L10n.of(context);
  final scaffoldMessenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  try {
    final (result, id) = await joinChat(room, plan);
    if (result == JoinResult.changed) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.joinChatsChanged)),
      );
      return;
    }
    // An unmerged chat becomes a merged conversation with a route of its
    // own, and so does one the app merged by itself (same-people groups),
    // which is stored anew; a stored one picks the new room up by itself.
    // A room of a contact shown on its own stays that way, as its next
    // message goes to that room.
    if (id != null && id != plan.into?.id) {
      router.go(mergedContactRoute(id));
    }
  } catch (e) {
    scaffoldMessenger.showSnackBar(SnackBar(content: Text(e.toString())));
  }
}

/// A dashed rounded outline, to set an action apart from the networks
/// beside it, as "Add network" in the network menu is drawn.
class DashedBorderPainter extends CustomPainter {
  final Color color;
  final BorderRadius radius;

  const DashedBorderPainter({required this.color, required this.radius});

  static const double _dash = 4;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final outline = Path()
      ..addRRect(radius.toRRect((Offset.zero & size).deflate(0.6)));
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += _dash + _gap) {
        canvas.drawPath(metric.extractPath(at, at + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorderPainter old) =>
      old.color != color || old.radius != radius;
}
