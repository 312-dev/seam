// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/edit_history.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The label under an earlier version of an edited message: "Original" or
/// "Edited", and the time it was sent.
String editVersionLabel(BuildContext context, EditVersion version) {
  final l10n = L10n.of(context);
  final name = switch (version.kind) {
    EditVersionKind.original => l10n.editHistoryOriginal,
    EditVersionKind.edited => l10n.editHistoryEdited,
  };
  return '$name · ${version.time.localizedTimeOfDay(context)}';
}

/// The earlier versions of the edited message [event], unfolded above its
/// bubble while [open]: oldest first, each drawn by [versionBuilder] as a
/// message row of its own with its label, so they space like separate
/// messages. They open and fold with a size and fade animation.
///
/// The versions come from the edits the [timeline] holds at first; those it
/// lacks are fetched once the stack opens and added when they arrive.
class EditHistoryStack extends StatefulWidget {
  final Event event;
  final Timeline timeline;
  final bool open;

  /// Draws [version] as a faded message row under [label].
  final Widget Function(BuildContext context, EditVersion version, String label)
  versionBuilder;

  const EditHistoryStack({
    required this.event,
    required this.timeline,
    required this.open,
    required this.versionBuilder,
    super.key,
  });

  @override
  State<EditHistoryStack> createState() => _EditHistoryStackState();
}

class _EditHistoryStackState extends State<EditHistoryStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: FluffyThemes.animationDuration,
    value: widget.open ? 1 : 0,
  )..addStatusListener((_) => mounted ? setState(() {}) : null);
  late final CurvedAnimation _animation = CurvedAnimation(
    parent: _controller,
    curve: FluffyThemes.animationCurve,
  );
  EditHistory? _history;

  @override
  void initState() {
    super.initState();
    if (widget.open) _load();
  }

  @override
  void didUpdateWidget(covariant EditHistoryStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open == oldWidget.open) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (widget.open) {
      _load();
      reduceMotion ? _controller.value = 1 : _controller.forward();
    } else {
      reduceMotion ? _controller.value = 0 : _controller.reverse();
    }
  }

  void _load() {
    _history = cachedEditHistory(widget.event, widget.timeline);
    loadEditHistory(widget.event, widget.timeline).then((history) {
      if (mounted) setState(() => _history = history);
    });
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = _history;
    if (history == null || history.isEmpty || _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    return SizeTransition(
      sizeFactor: _animation,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: _animation,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final version in history.earlier)
              widget.versionBuilder(
                context,
                version,
                editVersionLabel(context, version),
              ),
          ],
        ),
      ),
    );
  }
}
