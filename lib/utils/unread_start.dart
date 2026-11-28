// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// The events that count as a message someone has to read.
const _messageTypes = {
  EventTypes.Message,
  EventTypes.Encrypted,
  EventTypes.Sticker,
  PollEventContent.startType,
};

/// The index in [events] (newest first, as the timeline shows them) of the
/// event the "Read up to here" divider goes under, given the read marker
/// at [markerIndex]. A message the user ([userId]) sent after the marker
/// means they read the chat up to there, as when the marker lags behind a
/// reply sent from another device, so the divider moves down to their
/// newest message. Null when nothing newer than that from anyone else is
/// a message: the chat then opens at the bottom without a divider.
int? unreadStartIndex(List<Event> events, int markerIndex, String? userId) {
  var start = markerIndex;
  for (var i = 0; i < markerIndex; i++) {
    final event = events[i];
    if (event.senderId == userId && _messageTypes.contains(event.type)) {
      start = i;
      break;
    }
  }
  for (var i = 0; i < start; i++) {
    final event = events[i];
    if (event.senderId != userId && _messageTypes.contains(event.type)) {
      return start;
    }
  }
  return null;
}
