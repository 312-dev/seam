// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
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
          : Container(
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
