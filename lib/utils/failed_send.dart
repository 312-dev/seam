// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// What can be done with an own message that failed to send. Each is for a
/// message the user asked about, never something the app does by itself.
abstract final class FailedSend {
  /// The edits of [event] that failed to send too.
  static List<Event> failedEdits(Event event, Timeline timeline) => event
      .aggregatedEvents(timeline, RelationshipTypes.edit)
      .where((edit) => edit.status.isError)
      .toList();

  /// Sends [event] again through the room it failed in, and its failed
  /// edits with it.
  static void retry(Event event, Timeline timeline) {
    if (event.status.isError) event.sendAgain();
    for (final edit in failedEdits(event, timeline)) {
      edit.sendAgain();
    }
  }

  /// Removes [event] and its failed edits without sending them.
  static Future<void> cancel(Event event, Timeline timeline) async {
    for (final edit in failedEdits(event, timeline)) {
      await edit.cancelSend();
    }
    await event.cancelSend();
  }

  /// Sends the content of [event] through [target] and removes the failed
  /// copy, with its failed edits.
  static Future<void> resendVia(
    Event event,
    Room target,
    Timeline timeline,
  ) async {
    await target.sendEvent(event.content.copy(), type: event.type);
    await cancel(event, timeline);
  }
}
