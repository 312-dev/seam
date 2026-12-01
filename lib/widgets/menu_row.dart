// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The sizes of a popup menu's rows, from Material 3's menu specs
/// (https://m3.material.io/components/menus/specs).
///
/// On a phone a row is the baseline menu's 48 dp touch row with a 24 dp
/// leading icon. On Windows, macOS and Linux, used with a mouse, it is the
/// 44 dp row of Material's current menu tokens, also its smallest pointer
/// target, with their 20 dp leading icon. Both keep the baseline's 12 dp
/// side padding and 12 dp between the icon and the label, and showMenu
/// keeps 8 dp above the first row and below the last.
abstract final class MenuRows {
  /// Whether rows are sized for a mouse: on the platforms
  /// `PlatformInfos.isDesktop` names, read from [defaultTargetPlatform] so
  /// that a test can pick the platform.
  static bool get forPointer =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        _ => false,
      };

  static double get height => forPointer ? 44 : 48;

  static double get iconSize => forPointer ? 20 : 24;

  static const EdgeInsets padding = EdgeInsets.symmetric(horizontal: 12);

  /// Between the leading icon and the label.
  static const double gap = 12;

  /// The menu's space above its first row and below its last.
  static const double menuPadding = 8;

  /// The height of a [PopupMenuDivider].
  static const double dividerHeight = 16;

  /// The height showMenu gives a menu of [rows] rows and [dividers]
  /// dividers.
  static double menuHeight(int rows, {int dividers = 0}) =>
      2 * menuPadding + rows * height + dividers * dividerHeight;
}

/// A popup menu row on [MenuRows]: a leading [icon] (or [leading], drawn in
/// the icon's square), then [label], then [trailing] at the end. A
/// [destructive] row, one that leaves, deletes, removes someone or
/// something, reports, blocks or bans, draws its icon and label in the
/// error colour.
PopupMenuItem<T> menuRow<T>({
  required String label,
  IconData? icon,
  Widget? leading,
  T? value,
  VoidCallback? onTap,
  bool enabled = true,
  bool destructive = false,
  Widget? trailing,
}) => PopupMenuItem<T>(
  value: value,
  onTap: onTap,
  enabled: enabled,
  height: MenuRows.height,
  padding: MenuRows.padding,
  child: MenuRowContent(
    label: label,
    icon: icon,
    leading: leading,
    destructive: destructive,
    trailing: trailing,
  ),
);

/// What a [menuRow] shows, for a row built as its own [PopupMenuItem].
class MenuRowContent extends StatelessWidget {
  final String label;
  final IconData? icon;

  /// Shown in place of [icon], in a square of [MenuRows.iconSize], under an
  /// icon theme of that size and the leading icon's colour.
  final Widget? leading;
  final bool destructive;
  final Widget? trailing;

  const MenuRowContent({
    required this.label,
    this.icon,
    this.leading,
    this.destructive = false,
    this.trailing,
    super.key,
  }) : assert(icon != null || leading != null);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = destructive ? colors.error : null;
    final size = MenuRows.iconSize;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: color == null ? null : TextStyle(color: color),
    );
    return Row(
      mainAxisSize: trailing == null ? MainAxisSize.min : MainAxisSize.max,
      children: [
        IconTheme.merge(
          data: IconThemeData(
            size: size,
            color: color ?? colors.onSurfaceVariant,
          ),
          child: SizedBox.square(
            dimension: size,
            child: Center(child: leading ?? Icon(icon)),
          ),
        ),
        const SizedBox(width: MenuRows.gap),
        if (trailing case final trailing?) ...[
          Expanded(child: text),
          const SizedBox(width: MenuRows.gap),
          trailing,
        ] else
          Flexible(child: text),
      ],
    );
  }
}
