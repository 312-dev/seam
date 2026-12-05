// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/embedded_photo_picker.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:material_ui/material_ui.dart';

/// One action of the composer's add button, shown in the [AttachmentPanel]
/// on phones and in the [AttachmentMenu] on desktop.
class AttachmentAction {
  final IconData icon;
  final String label;

  /// A shorter [label] for the panel's narrow cells, when [label] is long.
  final String? shortLabel;
  final VoidCallback onTap;

  /// Why the action cannot be used right now, or null when it can. An
  /// unavailable action is drawn dimmed and still answers a tap, with this
  /// reason in a snackbar (see [ChatController.scheduleFromAttach]).
  final String? unavailableReason;

  const AttachmentAction({
    required this.icon,
    required this.label,
    this.shortLabel,
    required this.onTap,
    this.unavailableReason,
  });
}

/// The add button's actions: gallery, camera, files, location, poll and
/// Schedule message. Camera, for a photo or a video
/// ([ChatController.openCameraChooserAction]), and location show only on
/// phones. Location and poll show only where the composer's room takes
/// them: in a bridged chat, where its `com.beeper.room_features` supports
/// them (see [RoomFeatures]), read on every build. Schedule message shows
/// only where the homeserver can hold a message
/// ([ChatController.canSchedule]); it schedules the typed text, so it is
/// unavailable while the composer is empty or holds staged files.
List<AttachmentAction> attachmentActions(
  BuildContext context,
  ChatController controller,
) {
  final l10n = L10n.of(context);
  final features = RoomFeatures.of(controller.composerRoom);
  return [
    AttachmentAction(
      icon: Icons.photo_outlined,
      label: l10n.gallery,
      onTap: () =>
          controller.attachFromPanel(controller.openGalleryAction, media: true),
    ),
    if (PlatformInfos.isMobile)
      AttachmentAction(
        icon: Icons.photo_camera_outlined,
        label: l10n.camera,
        onTap: () => controller.attachFromPanel(
          controller.openCameraChooserAction,
          media: true,
        ),
      ),
    AttachmentAction(
      icon: Icons.attach_file,
      label: l10n.files,
      onTap: () => controller.attachFromPanel(
        controller.pickFilesToComposer,
        media: true,
      ),
    ),
    if (PlatformInfos.isMobile && features.allowsLocation)
      AttachmentAction(
        icon: Icons.location_on_outlined,
        label: l10n.location,
        onTap: () => controller.attachFromPanel(controller.sendLocationAction),
      ),
    if (features.allowsPolls)
      AttachmentAction(
        icon: Icons.poll_outlined,
        label: l10n.poll,
        onTap: () => controller.attachFromPanel(controller.startPollAction),
      ),
    if (controller.canSchedule)
      AttachmentAction(
        icon: Icons.schedule_send_outlined,
        label: l10n.scheduleMessage,
        shortLabel: l10n.schedule,
        unavailableReason: controller.scheduleUnavailableReason(l10n),
        onTap: () => controller.attachFromPanel(controller.scheduleFromAttach),
      ),
  ];
}

/// The panel the composer's add button opens on phones, in place of the
/// keyboard: the [attachmentActions] as an [AttachmentActionRow], and the
/// panel only as tall as that row.
///
/// Every action here opens a full-screen route, a sheet or a system picker
/// that covers the panel, so the panel stays open underneath. That keeps the
/// composer layout steady while attaching files, which then show up as chips
/// above the input.
///
/// Where the device has the embedded system photo picker
/// ([ChatController.embeddedPickerSupported]) the panel shows it as well:
/// the same row over the newest photos and videos, which are staged as they
/// are picked while the panel stays open for more.
///
/// Where the add button opens the [AttachmentMenu] instead
/// ([ChatController.usesAttachMenu]) the panel stays closed.
class AttachmentPanel extends StatelessWidget {
  final ChatController controller;

  const AttachmentPanel(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOpen =
        controller.showAttachmentPanel && !controller.usesAttachMenu(context);

    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.topCenter,
      child: !isOpen
          ? const SizedBox(width: double.infinity)
          : controller.embeddedPickerSupported
          ? _PickerPanel(controller)
          : Container(
              key: const ValueKey('attachment-panel'),
              clipBehavior: Clip.hardEdge,
              // Keeps the panel clear of the composer above it.
              margin: const EdgeInsets.only(top: 8),
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              width: double.infinity,
              // A Material is needed so the buttons' ink ripples paint above
              // the panel's fill instead of underneath it.
              child: Material(
                color: theme.colorScheme.surfaceContainer,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: AttachmentActionRow(
                      actions: attachmentActions(context, controller),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

/// The [actions] in one row that scrolls sideways, as the plus panel of
/// Google Messages lays them out: a stadium button over a one-line label in
/// each cell. The cells share the row's width so that four and a half of
/// them show, leaving the fifth to peek past the edge as a sign that the row
/// scrolls, within [minCellWidth] and [maxCellWidth].
class AttachmentActionRow extends StatelessWidget {
  final List<AttachmentAction> actions;

  const AttachmentActionRow({required this.actions, super.key});

  /// The narrowest a cell gets, its label included.
  static const double minCellWidth = 80;

  /// The widest a cell gets, on a wide screen where they all fit.
  static const double maxCellWidth = 100;

  /// The cells that show across the row, the last one in part.
  static const double _cellsShown = 4.4;

  static const double _inset = 16;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cellWidth = ((constraints.maxWidth - _inset) / _cellsShown).clamp(
        minCellWidth,
        maxCellWidth,
      );
      return SingleChildScrollView(
        key: const ValueKey('attachment-action-row'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(_inset, 0, _inset, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final action in actions)
              SizedBox(
                width: cellWidth,
                child: _AttachmentButton(action: action),
              ),
          ],
        ),
      );
    },
  );
}

/// One action of the [AttachmentActionRow]: a 72 by 56 tonal stadium
/// holding its icon, over its label on one line.
class _AttachmentButton extends StatelessWidget {
  final AttachmentAction action;

  const _AttachmentButton({required this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = action.unavailableReason == null;
    // md.comp.*.disabled: content at 38% of on-surface.
    final dim = theme.colorScheme.onSurface.withAlpha(97);
    return Semantics(
      button: true,
      label: action.label,
      hint: action.unavailableReason,
      excludeSemantics: true,
      onTap: action.onTap,
      child: Tooltip(
        message: action.unavailableReason ?? action.label,
        child: InkWell(
          onTap: action.onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Ink(
                  width: 72,
                  height: 56,
                  decoration: ShapeDecoration(
                    color: available
                        ? theme.colorScheme.surfaceContainerHighest
                        : theme.colorScheme.onSurface.withAlpha(20),
                    shape: const StadiumBorder(),
                  ),
                  child: Icon(
                    action.icon,
                    size: 24,
                    color: available ? theme.colorScheme.onSurface : dim,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  action.shortLabel ?? action.label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: available ? theme.colorScheme.onSurfaceVariant : dim,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The add button where [ChatController.usesAttachMenu]: a menu of the
/// [attachmentActions] anchored to the button, in place of the panel.
class AttachmentMenu extends StatelessWidget {
  final ChatController controller;

  /// Builds the add button, given what a press does.
  final Widget Function(BuildContext context, VoidCallback onPressed) button;

  const AttachmentMenu({
    required this.controller,
    required this.button,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dim = theme.colorScheme.onSurface.withAlpha(97);
    return MenuAnchor(
      menuChildren: [
        for (final action in attachmentActions(context, controller))
          Semantics(
            hint: action.unavailableReason,
            child: MenuItemButton(
              leadingIcon: Icon(action.icon),
              onPressed: action.onTap,
              style: action.unavailableReason == null
                  ? null
                  : MenuItemButton.styleFrom(
                      foregroundColor: dim,
                      iconColor: dim,
                    ),
              child: Text(action.label),
            ),
          ),
      ],
      builder: (context, menu, _) =>
          button(context, () => menu.isOpen ? menu.close() : menu.open()),
    );
  }
}

/// The panel with the embedded system photo picker: a drag handle, the
/// [AttachmentActionRow], and the picker, the keyboard's height or most of
/// the screen when expanded.
///
/// A tap on the handle expands the panel or brings it back. A swipe up on
/// the handle or the row expands it; a swipe down brings an expanded panel
/// back to its height and closes one at its height. On Android a swipe on
/// the picker does the same once the picker hands it over: collapsed, it
/// hands over every vertical drag, as its grid scrolls only when expanded;
/// expanded, a drag down from the top of its grid.
class _PickerPanel extends StatefulWidget {
  final ChatController controller;

  const _PickerPanel(this.controller);

  /// The panel's height at rest, about the on-screen keyboard's.
  static const double height = 360;

  /// The share of the screen the expanded panel takes at most.
  static const double expandedShare = 0.8;

  /// What the expanded panel leaves under the chat's header: the composer
  /// with a row of staged tiles over it, 200 as laid out with their margins.
  static const double composerRoom = 200;

  /// How far a slow swipe travels to count, in logical pixels.
  static const double swipeDistance = 48;

  /// How fast a short swipe moves to count, in logical pixels a second.
  static const double swipeVelocity = 300;

  @override
  State<_PickerPanel> createState() => _PickerPanelState();
}

class _PickerPanelState extends State<_PickerPanel> {
  double _swipeStart = 0;

  ChatController get controller => widget.controller;

  void _onSwipeStart(DragStartDetails details) =>
      _swipeStart = details.globalPosition.dy;

  void _onSwipeEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final distance = details.globalPosition.dy - _swipeStart;
    final double direction;
    if (velocity.abs() >= _PickerPanel.swipeVelocity) {
      direction = velocity.sign;
    } else if (distance.abs() >= _PickerPanel.swipeDistance) {
      direction = distance.sign;
    } else {
      return;
    }
    final expanded = controller.attachmentPanelExpanded;
    if (direction < 0) {
      if (!expanded) controller.toggleAttachmentPanelExpanded();
    } else if (expanded) {
      controller.toggleAttachmentPanelExpanded();
    } else {
      controller.closeAttachmentPanel();
    }
  }

  Widget _swipeable(Widget child) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onVerticalDragStart: _onSwipeStart,
    onVerticalDragEnd: _onSwipeEnd,
    child: child,
  );

  /// The swipes the picker hands over, on Android. iOS's inline picker
  /// scrolls with the drags the app passes it, so there the panel takes
  /// none from it.
  Widget _pickerSwipes(Widget picker) =>
      PlatformInfos.isAndroid ? _swipeable(picker) : picker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final expanded = controller.attachmentPanelExpanded;
    // The view's own insets: the chat's header and safe area have already
    // taken the top and side ones out of the MediaQuery this far down.
    final media = MediaQueryData.fromView(View.of(context));
    final expandedHeight = min(
      media.size.height * _PickerPanel.expandedShare,
      media.size.height -
          media.viewPadding.vertical -
          kToolbarHeight -
          _PickerPanel.composerRoom,
    );
    return Container(
      key: const ValueKey('attachment-picker-panel'),
      clipBehavior: Clip.hardEdge,
      margin: const EdgeInsets.only(top: 8),
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      width: double.infinity,
      // Runs on behind the gesture bar or navigation buttons, and the photos
      // with it, as under a keyboard: the system draws its handle or buttons
      // over them and keeps the swipe up for itself.
      height:
          (expanded
              ? max(expandedHeight, _PickerPanel.height)
              : _PickerPanel.height) +
          MediaQuery.paddingOf(context).bottom,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              _swipeable(
                Column(
                  children: [
                    // md.comp.sheet.bottom.docked.drag-handle: 32 by 4. It
                    // takes a tap with no ink, which would light up the
                    // whole strip across the panel while pressed.
                    Semantics(
                      button: true,
                      label: expanded ? l10n.showLess : l10n.showMore,
                      excludeSemantics: true,
                      onTap: controller.toggleAttachmentPanelExpanded,
                      child: GestureDetector(
                        key: const ValueKey('attachment-panel-handle'),
                        behavior: HitTestBehavior.opaque,
                        onTap: controller.toggleAttachmentPanelExpanded,
                        child: SizedBox(
                          height: 24,
                          width: double.infinity,
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 4,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.onSurfaceVariant
                                    .withAlpha(102),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    AttachmentActionRow(
                      actions: attachmentActions(context, controller),
                    ),
                  ],
                ),
              ),
              Expanded(
                // The picker draws, and takes touches, above the whole app
                // window: under a dialog or sheet over the chat it would
                // cover them. It is taken down meanwhile, and opens again
                // with its picks once the chat is on top.
                child: ModalRoute.of(context)?.isCurrent ?? true
                    ? _pickerSwipes(
                        EmbeddedPhotoPickerView(
                          controller: controller.embeddedPicker,
                          preselected: controller.embeddedPickKeys,
                          dark: theme.brightness == Brightness.dark,
                          accent: theme.colorScheme.primary,
                        ),
                      )
                    : const SizedBox.expand(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
