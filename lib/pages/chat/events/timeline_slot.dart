// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/state_event_summary.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// How one event of a timeline is laid out among its neighbours: whether it
/// folds into a run of system events and whether a date separator goes
/// above it. The chat and the read-only histories (the compose screen's
/// and the chat list's peek) all lay their events out with this, so they
/// fold and separate them alike.
class TimelineSlot {
  /// The run of two or more system events this event belongs to, oldest
  /// first, or null for an event drawn on its own.
  final List<Event>? stateRun;

  /// Whether anything is drawn here. A run is drawn once, as a
  /// `StateEventGroup` at its newest event; its other events draw nothing.
  final bool drawn;

  /// Whether a separator naming [separatorTime] goes above what is drawn.
  final bool displayDate;

  /// Whether a pause names its time above what is drawn: a message more
  /// than [pauseGap] after the message before it, with no [displayDate]
  /// separator there already. Messages closer than that join as one run
  /// (see [DateTimeExtension.sameEnvironment]), so a pause is what keeps
  /// two bubbles apart without a line of its own.
  final bool displayPause;

  /// The time the separator names: a run's oldest event's.
  final DateTime separatorTime;

  const TimelineSlot._({
    required this.stateRun,
    required this.drawn,
    required this.displayDate,
    required this.displayPause,
    required this.separatorTime,
  });

  static const _messageTypes = {EventTypes.Message, EventTypes.Sticker};

  /// The slot of the event at [index] in [events], newest first as a
  /// timeline lists them.
  factory TimelineSlot.at(List<Event> events, int index) {
    final event = events[index];
    final stateRun = StateEventSummary.runAt(events, index);
    // A group's separator compares its oldest event with the event before
    // the group.
    final separatorEvent = stateRun?.first ?? event;
    final olderIndex = index + (stateRun?.length ?? 1);
    final olderEvent = olderIndex < events.length ? events[olderIndex] : null;
    // A separator names the time wherever the conversation paused for an
    // hour or crossed midnight.
    final displayDate =
        separatorEvent.type == EventTypes.RoomCreate ||
        olderEvent == null ||
        !separatorEvent.originServerTs.sameDay(olderEvent.originServerTs) ||
        separatorEvent.originServerTs
                .difference(olderEvent.originServerTs)
                .abs() >=
            const Duration(hours: 1);
    final displayPause =
        !displayDate &&
        stateRun == null &&
        olderEvent != null &&
        _messageTypes.contains(event.type) &&
        _messageTypes.contains(olderEvent.type) &&
        !event.originServerTs.sameEnvironment(olderEvent.originServerTs);
    return TimelineSlot._(
      stateRun: stateRun,
      drawn: stateRun == null || identical(stateRun.last, event),
      displayDate: displayDate,
      displayPause: displayPause,
      separatorTime: separatorEvent.originServerTs,
    );
  }
}

/// The small grey line naming when a stretch of the conversation starts:
/// the time alone today, else the date and time.
class TimelineDateSeparator extends StatelessWidget {
  final DateTime time;

  const TimelineDateSeparator(this.time, {super.key});

  @override
  Widget build(BuildContext context) {
    final text = time.sameDay(DateTime.now())
        ? time.localizedTimeOfDay(context)
        : '${time.localizedDate(context)} • '
              '${time.localizedTimeOfDay(context)}';
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// The time of a message that follows a pause, in the line a date
/// separator has ([TimelineDateSeparator]). While the message's own time is
/// shown under it the line folds away, so the time is not on screen twice.
class PauseTimeSeparator extends StatelessWidget {
  final DateTime time;

  /// Whether the message's own time is shown under its bubble.
  final bool timeShownBelow;

  const PauseTimeSeparator(
    this.time, {
    required this.timeShownBelow,
    super.key,
  });

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : FluffyThemes.animationDuration,
    curve: FluffyThemes.animationCurve,
    alignment: Alignment.topCenter,
    child: timeShownBelow
        ? const SizedBox(width: double.infinity)
        : TimelineDateSeparator(time),
  );
}
