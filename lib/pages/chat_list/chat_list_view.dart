// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/navigation_rail.dart';
import 'package:fluffychat/pages/chat_list/room_updates_builder.dart';
import 'package:fluffychat/pages/chat_list/start_chat_fab.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_body.dart';

class ChatListView extends StatelessWidget {
  final ChatListController controller;

  const ChatListView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final selectionToolbar =
        controller.selectionMode && controller.titleBarSearch != null;
    return PopScope(
      canPop:
          !controller.selectionMode &&
          !controller.isSearchMode &&
          controller.activeSpaceId == null,
      onPopInvokedWithResult: (pop, _) {
        if (pop) return;
        if (controller.selectionMode) {
          controller.clearSelection();
          return;
        }
        if (controller.activeSpaceId != null) {
          controller.clearActiveSpace();
          return;
        }
        if (controller.isSearchMode) {
          controller.cancelSearch();
          return;
        }
      },
      child: Row(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surface,
            child: AnimatedSize(
              duration: FluffyThemes.animationDuration,
              curve: FluffyThemes.animationCurve,
              child: FluffyThemes.isColumnMode(context)
                  // Under the app-drawn title bar, which starts after the
                  // rail, the rail runs from the top of the window, unless
                  // the bar's window buttons sit at its start, over the
                  // rail's column: then its tiles start below the bar.
                  ? ListenableBuilder(
                      listenable: WindowsChrome.buttonsChanged,
                      builder: (context, _) => MediaQuery.removePadding(
                        context: context,
                        removeTop:
                            controller.titleBarSearch != null &&
                            WindowsChrome.startButtonsWidth == 0,
                        child: SpacesNavigationRail(
                          controller: controller,
                          activeSpaceId: controller.activeSpaceId,
                          onGoToChats: controller.clearActiveSpace,
                          onGoToSpaceId: controller.setActiveSpace,
                        ),
                      ),
                    )
                  : SizedBox(
                      width: 0,
                      height: MediaQuery.sizeOf(context).height,
                    ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: FocusManager.instance.primaryFocus?.unfocus,
              excludeFromSemantics: true,
              behavior: HitTestBehavior.translucent,
              child: _BelowBanner(
                body: Material(child: ChatListViewBody(controller)),
                builder: (body) => Scaffold(
                  body: body,
                  // Under the app-drawn title bar a selection's controls float
                  // at the bottom middle of the list, in New chat's place.
                  floatingActionButtonLocation: selectionToolbar
                      ? FloatingActionButtonLocation.centerFloat
                      : null,
                  // Floats at the bottom right of the chat list in every
                  // layout.
                  floatingActionButton: selectionToolbar
                      ? RoomUpdatesBuilder(
                          client: Matrix.of(context).client,
                          builder: (context) =>
                              ChatListSelectionToolbar(controller: controller),
                        )
                      : !controller.isSearchMode &&
                            controller.activeSpaceId == null
                      // Always the compact button, so it stays clear of the
                      // unread chip in the middle of the bottom edge.
                      ? const StartChatFab()
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The chat list's [Scaffold], built by [builder] around [body], with the
/// body's top padding cut by however far the body starts below the top of
/// the scaffold.
///
/// A [MaterialBanner] shown through the [ScaffoldMessenger] (What's new
/// after an update, or an update to install) runs from the top of a
/// scaffold with no app bar and keeps its content clear of the status bar
/// itself, and the scaffold lays the body out below it, but leaves the
/// body's top padding at the status bar's height. The list's header would
/// then leave the status bar's height again, empty, below the banner.
/// While the banner slides in, only the part of the status bar it does not
/// cover yet stays padded, so the header follows its bottom edge.
class _BelowBanner extends StatelessWidget {
  final Widget body;
  final Widget Function(Widget body) builder;

  const _BelowBanner({required this.body, required this.builder});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, scaffold) {
      // A scaffold with no app bar or bottom widgets ends its body at its
      // own bottom less the keyboard, so what the body's height falls
      // short of that is what sits above it: the banner.
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return builder(
        LayoutBuilder(
          builder: (context, constraints) {
            final above = scaffold.maxHeight.isFinite
                ? (scaffold.maxHeight - keyboard - constraints.maxHeight).clamp(
                    0.0,
                    double.infinity,
                  )
                : 0.0;
            // Always wrapped, so the list keeps its state and scroll offset
            // as a banner comes and goes.
            final metrics = MediaQuery.of(context);
            double cut(double top) => (top - above).clamp(0.0, top);
            return MediaQuery(
              data: metrics.copyWith(
                padding: metrics.padding.copyWith(
                  top: cut(metrics.padding.top),
                ),
                viewPadding: metrics.viewPadding.copyWith(
                  top: cut(metrics.viewPadding.top),
                ),
              ),
              child: body,
            );
          },
        ),
      );
    },
  );
}
