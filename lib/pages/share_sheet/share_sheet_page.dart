// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/incoming_media.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/utils/shared_media_intake.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// What the share sheet's window shows on Android: nothing of its own, so
/// the app that shared stays visible, and over it the sheet with New chat
/// for what was shared. Closing the sheet unsent goes back to that app;
/// sending folds it away and leaves a confirmation a moment, whose View
/// opens the chat in the main window.
///
/// Where the main window shows the sheet itself ([opensInApp]), it does so
/// with [presentInApp].
class ShareSheetPage extends StatefulWidget {
  final NewChatDelivery delivery;

  const ShareSheetPage({super.key, this.delivery = const NewChatDelivery()});

  /// The confirmation's strip above the navigation bar, for a snack bar and
  /// its margin.
  static const double confirmationHeight = 96;

  /// How much of the app that shared shows above the sheet, under the
  /// status bar.
  static const double hostPeek = 48;

  /// The sheet's one height: from [hostPeek] under the status bar to the
  /// bottom of the screen, whoever is picked. The keyboard covers its
  /// lower part, and what is between the To field and the composer gives
  /// way to it.
  static double sheetHeight(BuildContext context) =>
      MediaQuery.sizeOf(context).height -
      MediaQuery.paddingOf(context).top -
      hostPeek;

  /// The widest the sheet gets on a desktop, where it is a dialog: Material
  /// 3's maximum dialog width.
  static const double dialogMaxWidth = 560;

  /// How far the dialog keeps from the window's edges: Material 3's margin
  /// for placing a dialog.
  static const double dialogMargin = 56;

  /// Whether the sheet shows as a dialog in the middle of the window, on
  /// the desktops, rather than from the bottom of a phone's screen. Read
  /// from [defaultTargetPlatform] so that a test can pick the platform.
  static bool get _asDialog =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        _ => false,
      };

  /// Shows the sheet with New chat for [share] over [context]'s page, with
  /// the conversation [target] in the To field when given, until it is
  /// closed. Returns the chat the share went to, as its route and name, or
  /// null when the sheet was closed unsent.
  ///
  /// It has one height, so it does not jump as a chat's history comes in,
  /// and no drag handle: there are no other heights to drag it to. A swipe
  /// down still closes it, as do the close button and the scrim. On a
  /// desktop it is a dialog in the middle of the window instead, as wide
  /// as a dialog gets and as tall as the window less [dialogMargin] above
  /// and below; the close button, Escape and the scrim close it.
  static Future<({String route, String name})?> present(
    BuildContext context,
    SharedDraft share, {
    NewChatDelivery delivery = const NewChatDelivery(),
    String? target,
  }) {
    Widget newChat(BuildContext context) => NewPrivateChat(
      deeplink: null,
      asSheet: true,
      share: share,
      shareTarget: target,
      delivery: delivery,
      onSent: (route, name) =>
          Navigator.of(context).pop((route: route, name: name)),
    );
    if (_asDialog) {
      return showDialog<({String route, String name})>(
        context: context,
        useRootNavigator: true,
        builder: (context) => Dialog(
          insetPadding: const EdgeInsets.all(dialogMargin),
          constraints: const BoxConstraints(maxWidth: dialogMaxWidth),
          clipBehavior: Clip.hardEdge,
          child: SizedBox.expand(child: newChat(context)),
        ),
      );
    }
    final height = sheetHeight(context);
    return showModalBottomSheet<({String route, String name})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      clipBehavior: Clip.hardEdge,
      builder: (context) => SizedBox(height: height, child: newChat(context)),
    );
  }

  /// Whether the main window shows the sheet for what another app shares:
  /// on iOS and macOS, where the share extension hands the share to the app
  /// ([receivesFromExtension]), and on Windows, where the share sheet starts
  /// Seam's packaged build with it or forwards it to the running one
  /// (WindowsActivation). On Android the sheet has a window of its own, over
  /// the app that shared.
  static bool get opensInApp =>
      receivesFromExtension || PlatformInfos.isWindows;

  /// Whether shares reach the app from its share extension, through the
  /// receive_sharing_intent plugin's channels: on iOS, and on macOS, where
  /// the app answers those channels itself (macos/Runner/ShareIntake.swift).
  static bool get receivesFromExtension =>
      debugReceivesFromExtension ??
      (PlatformInfos.isIOS || PlatformInfos.isMacOS);

  /// Set by tests to choose [receivesFromExtension] on any host; null asks
  /// the platform.
  @visibleForTesting
  static bool? debugReceivesFromExtension;

  /// Shows the sheet for [share] over [context]'s page, as [present] does,
  /// and once the share is sent a confirmation whose View calls [openChat]
  /// with the route of the chat it went to.
  static Future<void> presentInApp(
    BuildContext context,
    SharedDraft share, {
    NewChatDelivery delivery = const NewChatDelivery(),
    String? target,
    required void Function(String route) openChat,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = L10n.of(context);
    final sent = await present(
      context,
      share,
      delivery: delivery,
      target: target,
    );
    if (sent == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.sentToName(sent.name)),
        // A snack bar with an action stays until dismissed unless told.
        persist: false,
        action: SnackBarAction(
          label: l10n.shareSheetView,
          onPressed: () => openChat(sent.route),
        ),
      ),
    );
  }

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
    final sent = await ShareSheetPage.present(
      context,
      share,
      delivery: widget.delivery,
      target: ShareSheet.target,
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
        // A snack bar with an action stays until dismissed unless told,
        // and the window stays open as long as it shows.
        persist: false,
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
