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

/// The add button's actions: gallery, camera, video camera, files,
/// location, poll and Schedule message. The cameras and location show only
/// on phones. Location and poll show only where the composer's room takes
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
          controller.openCameraAction,
          media: true,
        ),
      ),
    if (PlatformInfos.isMobile)
      AttachmentAction(
        icon: Icons.videocam_outlined,
        label: l10n.videoCamera,
        onTap: () => controller.attachFromPanel(
          controller.openVideoCameraAction,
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
/// keyboard: a grid of round tonal buttons for the [attachmentActions],
/// as tall as its rows of buttons.
///
/// Every action here opens a full-screen route, a sheet or a system picker
/// that covers the panel, so the panel stays open underneath. That keeps the
/// composer layout steady while attaching files, which then show up as chips
/// above the input.
///
/// Where the device has the embedded system photo picker
/// ([ChatController.embeddedPickerSupported]) the panel shows it instead:
/// the actions as a compact row over the newest photos and videos, which
/// are staged as they are picked while the panel stays open for more.
///
/// Where the add button opens the [AttachmentMenu] instead
/// ([ChatController.usesAttachMenu]) the panel stays closed.
class AttachmentPanel extends StatelessWidget {
  final ChatController controller;

  const AttachmentPanel(this.controller, {super.key});

  static const int _columns = 4;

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
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final cellWidth = constraints.maxWidth / _columns;
                        return Wrap(
                          runSpacing: 24,
                          children: [
                            for (final action in attachmentActions(
                              context,
                              controller,
                            ))
                              SizedBox(
                                width: cellWidth,
                                child: _AttachmentButton(action: action),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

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
                    size: 26,
                    color: available ? theme.colorScheme.onSurface : dim,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  action.shortLabel ?? action.label,
                  maxLines: 2,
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

/// The panel with the embedded system photo picker: a drag handle that
/// expands it, the [attachmentActions] as a compact row, and the picker,
/// the keyboard's height or most of the screen when expanded.
class _PickerPanel extends StatelessWidget {
  final ChatController controller;

  const _PickerPanel(this.controller);

  /// The panel's height at rest, about the on-screen keyboard's.
  static const double height = 360;

  /// The share of the screen the expanded panel takes at most.
  static const double expandedShare = 0.8;

  /// What the expanded panel leaves under the chat's header: the composer
  /// with a row of staged tiles over it, 200 as laid out with their margins.
  static const double composerRoom = 200;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final expanded = controller.attachmentPanelExpanded;
    // The view's own insets: the chat's header and safe area have already
    // taken the top and side ones out of the MediaQuery this far down.
    final media = MediaQueryData.fromView(View.of(context));
    final expandedHeight = min(
      media.size.height * expandedShare,
      media.size.height -
          media.viewPadding.vertical -
          kToolbarHeight -
          composerRoom,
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
          (expanded ? max(expandedHeight, height) : height) +
          MediaQuery.paddingOf(context).bottom,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        child: SafeArea(
          top: false,
          bottom: false,
          child: Column(
            children: [
              // md.comp.sheet.bottom.docked.drag-handle: 32 by 4.
              Semantics(
                button: true,
                label: expanded ? l10n.showLess : l10n.showMore,
                excludeSemantics: true,
                onTap: controller.toggleAttachmentPanelExpanded,
                child: InkWell(
                  key: const ValueKey('attachment-panel-handle'),
                  onTap: controller.toggleAttachmentPanelExpanded,
                  child: SizedBox(
                    height: 24,
                    width: double.infinity,
                    child: Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.onSurfaceVariant.withAlpha(
                            102,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final action in attachmentActions(context, controller))
                      Expanded(child: _CompactAction(action: action)),
                  ],
                ),
              ),
              Expanded(
                // The picker draws, and takes touches, above the whole app
                // window: under a dialog or sheet over the chat it would
                // cover them. It is taken down meanwhile, and opens again
                // with its picks once the chat is on top.
                child: ModalRoute.of(context)?.isCurrent ?? true
                    ? EmbeddedPhotoPickerView(
                        controller: controller.embeddedPicker,
                        preselected: controller.embeddedPickKeys,
                        dark: theme.brightness == Brightness.dark,
                        accent: theme.colorScheme.primary,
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

/// An action in the picker panel's compact row: a small tonal button over
/// its label.
class _CompactAction extends StatelessWidget {
  final AttachmentAction action;

  const _CompactAction({required this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final available = action.unavailableReason == null;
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
          borderRadius: BorderRadius.circular(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                onPressed: action.onTap,
                icon: Icon(
                  action.icon,
                  size: 22,
                  color: available ? null : dim,
                ),
              ),
              Text(
                action.shortLabel ?? action.label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: available ? theme.colorScheme.onSurfaceVariant : dim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
