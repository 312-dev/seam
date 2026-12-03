// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// A timeline's interaction that keeps the one unfolded message the way the
/// chat controller does: [open] reads it, [setOpen] sets it and rebuilds.
class EditHistoryInteraction implements TimelineInteraction {
  final String? Function() open;
  final void Function(String? eventId) setOpen;

  EditHistoryInteraction({required this.open, required this.setOpen});

  @override
  String? get editHistoryEventId => open();

  @override
  void onEditHistory(Event? event) => setOpen(event?.eventId);

  @override
  Set<String> get bigEmojis => const {};
  @override
  bool animatesIn(Event event) => false;
  @override
  bool highlights(Event event) => false;
  @override
  bool timeRevealed(Event event) => false;
  @override
  bool showsReadMarker(Event event) => false;
  @override
  bool isSelected(Event event) => false;
  @override
  bool isSingleSelected(Event event) => false;
  @override
  Key? get readMarkerKey => null;
  @override
  bool get selecting => false;
  @override
  bool get hideReactionPicker => true;
  @override
  void onSelect(Event event) {}
  @override
  void onToggleTime(Event event) {}
  @override
  void onFailedOptions(Event event) {}
  @override
  String? failedNetworkName(Event event) => null;
  @override
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  }) {}
  @override
  void onInfo(Event event) {}
  @override
  void onSwipe(Event event) {}
  @override
  void onMention(Event event) {}
  @override
  void onEdit() {}
  @override
  void scrollToEventId(String eventId) {}
  @override
  void Function(String eventId)? get enterThread => null;
}
