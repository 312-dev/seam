// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/android_bubble.dart';
import 'package:fluffychat/widgets/chat_windows_host.dart';
import 'package:material_ui/material_ui.dart';

/// The edges the chat's timeline keeps, in from the left and right of the
/// chat: in line with what its header draws at either end. On the left that
/// is the back arrow, or the title where there is no back button; on the
/// right, the three dots of the chat's menu.
///
/// Worked out from the header's own layout (the AppBar's leading slot,
/// title spacing and actions padding, an icon button's size) and from where
/// the icons draw inside their boxes, so the timeline is in line from its
/// first frame on.
class ChatKeyline {
  final double left;
  final double right;

  const ChatKeyline({required this.left, required this.right});

  /// The title's spacing where the header has no back button: 24dp in the
  /// two-pane layout, as its other panes' headers, and the AppBar's usual
  /// 16dp in a chat bubble or chat window.
  static const double columnTitleSpacing = 24;
  static const double titleSpacing = NavigationToolbar.kMiddleSpacing;

  /// How far in from the left of its square Material's arrow_back is drawn
  /// (x 4 of 24), and arrow_back_ios_new_rounded, the back arrow on iOS and
  /// macOS (x 6.4 of 24).
  static const double _backArrowInset = 4 / 24;
  static const double _iosBackArrowInset = 6.4 / 24;

  /// How far in from the right of its square the menu button's icon draws
  /// its dots: more_vert's end at x 14 of 24, and more_horiz's, the icon on
  /// iOS and macOS (Icons.adaptive.more), at x 20.
  static const double _menuDotsInset = 10 / 24;
  static const double _iosMenuDotsInset = 4 / 24;

  /// The side of a Material 3 icon button without the room a touch target
  /// adds (m3.material.io/components/icon-buttons/specs: 40dp).
  static const double _iconButtonSize = 40;

  /// Whether the chat's header starts with a back button: not in the
  /// two-pane layout, a chat bubble or a chat window, which show only this
  /// chat.
  static bool hasBackButton(BuildContext context) =>
      !FluffyThemes.isColumnMode(context) &&
      !AndroidBubble.isActive.value &&
      !ChatWindowScope.isChatWindow(context);

  static ChatKeyline of(BuildContext context) {
    final theme = Theme.of(context);
    final iconSize = IconTheme.of(context).size ?? 24;
    final apple = switch (theme.platform) {
      TargetPlatform.iOS || TargetPlatform.macOS => true,
      _ => false,
    };
    final double left;
    if (hasBackButton(context)) {
      // The back button is centred in the AppBar's leading slot, as wide as
      // the toolbar is tall by default.
      final inset = apple ? _iosBackArrowInset : _backArrowInset;
      left = (kToolbarHeight - iconSize) / 2 + inset * iconSize;
    } else {
      left = FluffyThemes.isColumnMode(context)
          ? columnTitleSpacing
          : titleSpacing;
    }
    // The menu is the last of the actions: an icon button with its icon
    // centred, as wide as a touch target where the theme pads them.
    final buttonSize =
        theme.materialTapTargetSize == MaterialTapTargetSize.padded
        ? kMinInteractiveDimension
        : _iconButtonSize;
    final actionsPadding =
        theme.appBarTheme.actionsPadding?.resolve(TextDirection.ltr).right ?? 0;
    final right =
        actionsPadding +
        (buttonSize - iconSize) / 2 +
        (apple ? _iosMenuDotsInset : _menuDotsInset) * iconSize;
    return ChatKeyline(left: left, right: right);
  }
}
