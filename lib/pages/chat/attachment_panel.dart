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
import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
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
class AttachmentPanel extends StatefulWidget {
  final ChatController controller;

  const AttachmentPanel(this.controller, {super.key});

  @override
  State<AttachmentPanel> createState() => _AttachmentPanelState();
}

class _AttachmentPanelState extends State<AttachmentPanel> {
  /// Whether the picker panel is up: open, or still closing.
  bool _pickerUp = false;

  ChatController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOpen =
        controller.showAttachmentPanel && !controller.usesAttachMenu(context);

    // The picker panel opens, moves and closes itself, as it follows the
    // finger frame by frame; the button panel opens and closes here.
    if (controller.embeddedPickerSupported &&
        !controller.usesAttachMenu(context) &&
        (isOpen || _pickerUp)) {
      _pickerUp = true;
      return _PickerPanel(
        controller,
        open: isOpen,
        onClosed: () {
          if (mounted) setState(() => _pickerUp = false);
        },
      );
    }
    _pickerUp = false;
    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.topCenter,
      child: !isOpen
          ? const SizedBox(width: double.infinity)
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
/// The panel follows a vertical drag on the handle or the row while it
/// lasts, as a bottom sheet does, between closed and expanded. Let go, it
/// settles with a spring: on the height nearest where it was let go, or,
/// flung, expanded when flung up, and when flung down back to its height
/// from expanded or closed from its height. A tap on the handle expands it
/// or brings it back. On Android a drag on the picker does the same once
/// the picker hands it over: collapsed, it hands over every vertical drag,
/// as its grid scrolls only when expanded; expanded, a drag down from the
/// top of its grid.
class _PickerPanel extends StatefulWidget {
  final ChatController controller;

  /// Whether the panel is open; set false, it closes and calls [onClosed].
  final bool open;
  final VoidCallback onClosed;

  const _PickerPanel(
    this.controller, {
    required this.open,
    required this.onClosed,
  });

  /// The panel's height at rest, about the on-screen keyboard's.
  static const double height = 360;

  /// The share of the screen the expanded panel takes at most.
  static const double expandedShare = 0.8;

  /// What the expanded panel leaves under the chat's header: the composer
  /// with a row of staged tiles over it, 200 as laid out with their margins.
  static const double composerRoom = 200;

  /// How fast a drag must be moving when let go to count as a fling, in
  /// logical pixels a second.
  static const double flingVelocity = 300;

  /// The spring the panel settles with once let go: critically damped, so
  /// it comes to rest without overshooting, in about a quarter second.
  static final SpringDescription settleSpring =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 600);

  @override
  State<_PickerPanel> createState() => _PickerPanelState();
}

class _PickerPanelState extends State<_PickerPanel>
    with TickerProviderStateMixin {
  /// Opens and closes the panel: it is revealed from its top down, laid out
  /// at its full height all along so the picker opens at its size.
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: FluffyThemes.animationDuration,
  )..forward();

  late final Animation<double> _revealed = CurvedAnimation(
    parent: _reveal,
    curve: FluffyThemes.animationCurve,
  );

  /// The panel's height above the bottom inset while it is dragged or
  /// settling; at rest it is [_anchor] of [_expandedShown].
  late final AnimationController _height = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => setState(() {}));

  bool _dragging = false;

  /// Whether the height comes from [_height]: from a drag until it has
  /// settled, and while a panel let go to close closes from there.
  bool _tracking = false;

  /// Whether the panel shows, or is settling on, its expanded height.
  late bool _expandedShown = controller.attachmentPanelExpanded;

  /// Whether the drag being followed started on the expanded height.
  bool _dragFromExpanded = false;

  double _rest = _PickerPanel.height;
  double _expanded = _PickerPanel.height;

  ChatController get controller => widget.controller;

  double _anchor(bool expanded) => expanded ? _expanded : _rest;

  @override
  void didUpdateWidget(_PickerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    if (widget.open) {
      _reveal.forward();
    } else {
      _dragging = false;
      _height.stop();
      _reveal.reverse().then((_) => widget.onClosed());
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    _height.dispose();
    super.dispose();
  }

  void _onDragStart(DragStartDetails details) {
    if (!widget.open) return;
    if (!_tracking) _height.value = _anchor(_expandedShown);
    _height.stop();
    _tracking = true;
    _dragging = true;
    _dragFromExpanded = _expandedShown;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    _height.value = (_height.value - details.delta.dy).clamp(0.0, _expanded);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    // Positive is down, the panel shrinking.
    final velocity = details.primaryVelocity ?? 0;
    final height = _height.value;
    // Where the panel goes: expanded, its height, or closed (null).
    final bool? expand;
    if (velocity.abs() >= _PickerPanel.flingVelocity) {
      expand = velocity < 0 ? true : (_dragFromExpanded ? false : null);
    } else {
      final toClosed = height;
      final toRest = (height - _rest).abs();
      final toExpanded = (height - _expanded).abs();
      expand = toClosed < toRest && toClosed < toExpanded
          ? null
          : toExpanded < toRest;
    }
    if (expand == null) {
      // Closes from where it was let go: the height stays on [_height].
      controller.closeAttachmentPanel();
      return;
    }
    _settle(expand, velocity: -velocity);
  }

  void _onDragCancel() {
    if (_dragging) _settle(_expandedShown);
  }

  /// Settles the panel on its expanded height or its height at rest, from
  /// where it is, moving at [velocity] (positive is up).
  void _settle(bool expand, {double velocity = 0}) {
    _dragging = false;
    if (!_tracking) _height.value = _anchor(_expandedShown);
    _expandedShown = expand;
    if (controller.attachmentPanelExpanded != expand) {
      controller.toggleAttachmentPanelExpanded();
    }
    _tracking = true;
    _height
        .animateWith(
          SpringSimulation(
            _PickerPanel.settleSpring,
            _height.value,
            _anchor(expand),
            velocity,
            tolerance: const Tolerance(distance: 0.5, velocity: 10),
          ),
        )
        .then((_) {
          if (mounted && !_dragging) setState(() => _tracking = false);
        });
  }

  Widget _swipeable(Widget child) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    // From where the finger went down, so the panel takes in the distance
    // the drag travels before it counts and stays under the finger.
    dragStartBehavior: DragStartBehavior.down,
    onVerticalDragStart: _onDragStart,
    onVerticalDragUpdate: _onDragUpdate,
    onVerticalDragEnd: _onDragEnd,
    onVerticalDragCancel: _onDragCancel,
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
    _rest = _PickerPanel.height;
    _expanded = max(expandedHeight, _rest);
    // Expanded or brought back from outside a drag (a tap on the handle):
    // the panel settles on the new height.
    if (widget.open && !_dragging && expanded != _expandedShown) {
      final target = expanded;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.open && !_dragging && _expandedShown != target) {
          _settle(target);
        }
      });
    }
    final body = _tracking ? _height.value : _anchor(_expandedShown);
    final inset = MediaQuery.paddingOf(context).bottom;
    // Laid out no shorter than at rest, so a panel dragged down slides
    // down whole, and shown from its top down to [body].
    final laidOut = max(body, _rest) + inset;
    final panel = Container(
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
      height: laidOut,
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
                // with its picks once the chat is on top. It is taken down
                // too while the panel closes, which leaves it empty, as the
                // picker would draw over what the closing panel uncovers.
                child:
                    widget.open && (ModalRoute.of(context)?.isCurrent ?? true)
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
    return AnimatedBuilder(
      animation: _revealed,
      // The 8 above the panel is its margin, shown with it.
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: ((body + inset + 8) * _revealed.value / (laidOut + 8))
              .clamp(0.0, 1.0),
          child: child,
        ),
      ),
      child: panel,
    );
  }
}
