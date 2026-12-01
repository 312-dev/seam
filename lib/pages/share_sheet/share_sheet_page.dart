// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/incoming_media.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/utils/shared_media_intake.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// What the share sheet's window shows: nothing of its own, so the app
/// that shared stays visible, and over it the sheet with New chat for what
/// was shared. Closing the sheet unsent goes back to that app; sending folds
/// it away and leaves a confirmation a moment, whose View opens the chat in
/// the main window.
class ShareSheetPage extends StatefulWidget {
  final NewChatDelivery delivery;

  const ShareSheetPage({super.key, this.delivery = const NewChatDelivery()});

  /// The confirmation's strip above the navigation bar, for a snack bar and
  /// its margin.
  static const double confirmationHeight = 96;

  @override
  State<ShareSheetPage> createState() => _ShareSheetPageState();
}

class _ShareSheetPageState extends State<ShareSheetPage> {
  StreamSubscription<List<SharedMediaFile>>? _shares;

  /// Whether the sheet is up, which a second share leaves as it is.
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _shares = listenForSharedMedia(_receive);
  }

  @override
  void dispose() {
    _shares?.cancel();
    super.dispose();
  }

  Future<void> _receive(List<SharedMediaFile> files) async {
    final incoming = incomingMediaItems(files);
    // A matrix.to link shared from another app goes out as a link.
    final items = [
      ...incoming.items,
      for (final link in incoming.matrixLinks) TextShareItem(link),
    ];
    if (!mounted || _showing) return;
    if (items.isEmpty) {
      await ShareSheet.finish();
      return;
    }
    await _show(SharedDraft(items, fromShareIntent: true));
  }

  Future<void> _show(SharedDraft share) async {
    _showing = true;
    final sent = await showAdaptiveBottomSheet<({String route, String name})>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: NewPrivateChat(
          deeplink: null,
          asSheet: true,
          share: share,
          shareTarget: ShareSheet.target,
          delivery: widget.delivery,
          onSent: (route, name) =>
              Navigator.of(context).pop((route: route, name: name)),
        ),
      ),
    );
    _showing = false;
    if (!mounted) return;
    if (sent == null) {
      await ShareSheet.finish();
      return;
    }
    await _confirm(sent.route, sent.name);
  }

  /// Shows that the share went to [name], over the app that shared.
  Future<void> _confirm(String route, String name) async {
    await ShareSheet.confirm(ShareSheetPage.confirmationHeight);
    if (!mounted) return;
    final l10n = L10n.of(context);
    final snackBar = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.sentToName(name)),
        action: SnackBarAction(
          label: l10n.shareSheetView,
          onPressed: () => ShareSheet.openChat(route),
        ),
      ),
    );
    final reason = await snackBar.closed;
    if (reason != SnackBarClosedReason.action) await ShareSheet.finish();
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(backgroundColor: Colors.transparent);
}
