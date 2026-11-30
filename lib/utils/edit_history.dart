// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/file_description.dart';
import 'package:matrix/matrix.dart';

/// Whether a version is the message as first sent or one of its edits.
enum EditVersionKind { original, edited }

/// One earlier version of an edited message.
class EditVersion {
  final EditVersionKind kind;

  /// When the version was sent: the message's own time for the original, the
  /// edit's for an edit.
  final DateTime time;

  /// The version as a message of its own, with the content it had, so that
  /// it draws in the same bubble as any other message. Its event ID is made
  /// up and nothing in the timeline relates to it.
  final Event event;

  const EditVersion({
    required this.kind,
    required this.time,
    required this.event,
  });
}

/// The versions an edited message has had, from the original and each
/// `m.replace` edit that followed.
class EditHistory {
  /// The versions before the current one, oldest first. Empty when the
  /// message has no earlier version that reads differently.
  final List<EditVersion> earlier;

  /// When the current version was sent.
  final DateTime currentTime;

  const EditHistory._(this.earlier, this.currentTime);

  bool get isEmpty => earlier.isEmpty;

  /// The history of [original] from [edits], the events relating to it with
  /// `m.replace`. An edit counts only when its sender is the original's and
  /// it has not been redacted. Edits that leave what the message says as it
  /// was, such as one that only swaps in new media, make no version of their
  /// own; a caption is what a photo or video says.
  factory EditHistory.of(Event original, Iterable<Event> edits) {
    final valid = validEdits(original, edits);
    if (valid.isEmpty) {
      return EditHistory._(const [], original.originServerTs);
    }
    final all = <EditVersion>[
      _version(original, null, 0),
      for (var i = 0; i < valid.length; i++)
        _version(original, valid[i], i + 1),
    ];
    final current = all.last;
    final earlier = <EditVersion>[];
    for (final version in all.take(all.length - 1)) {
      if (earlier.isNotEmpty && _sameText(earlier.last.event, version.event)) {
        continue;
      }
      earlier.add(version);
    }
    // The current version stands for the run of edits that read the same.
    while (earlier.isNotEmpty && _sameText(earlier.last.event, current.event)) {
      earlier.removeLast();
    }
    return EditHistory._(earlier, current.time);
  }

  static EditVersion _version(Event original, Event? edit, int index) {
    final content = edit == null
        ? _baseContent(original)
        : editedContent(original, edit);
    return EditVersion(
      kind: edit == null ? EditVersionKind.original : EditVersionKind.edited,
      time: (edit ?? original).originServerTs,
      event: Event(
        content: content,
        type: EventTypes.Message,
        eventId: '${original.eventId}#version$index',
        senderId: original.senderId,
        originServerTs: (edit ?? original).originServerTs,
        room: original.room,
        status: EventStatus.synced,
      ),
    );
  }

  static bool _sameText(Event a, Event b) {
    if (_isMedia(a) || _isMedia(b)) {
      return a.fileDescription == b.fileDescription;
    }
    return a.content['body'] == b.content['body'] &&
        a.content['formatted_body'] == b.content['formatted_body'];
  }
}

bool _isMedia(Event event) =>
    const {MessageTypes.Image, MessageTypes.Video}.contains(event.messageType);

/// What a version shows of [original]: its content without the relation, so
/// that a reply's quote does not repeat on every version.
Map<String, Object?> _baseContent(Event original) =>
    {...original.content}..remove('m.relates_to');

/// The edits among [edits] that count as versions of [original], oldest
/// first: relating to it with `m.replace`, sent by the original's sender, a
/// message, and not redacted.
List<Event> validEdits(Event original, Iterable<Event> edits) {
  final valid = edits
      .where(
        (edit) =>
            edit.type == EventTypes.Message &&
            edit.senderId == original.senderId &&
            edit.relationshipType == RelationshipTypes.edit &&
            edit.relationshipEventId == original.eventId &&
            !edit.redacted,
      )
      .toList();
  valid.sort((a, b) {
    final byTime = a.originServerTs.compareTo(b.originServerTs);
    return byTime != 0 ? byTime : a.eventId.compareTo(b.eventId);
  });
  return valid;
}

/// The content [edit] gives [original]: its `m.new_content`, or, for an edit
/// without one, its own content with the "* " the fallback body starts with
/// taken off. A photo or video edit keeps the media of the version before
/// unless it brings its own.
Map<String, Object?> editedContent(Event original, Event edit) {
  final raw = edit.content['m.new_content'];
  final Map<String, Object?> content;
  if (raw is Map) {
    content = Map<String, Object?>.from(raw);
  } else {
    content = {...edit.content}
      ..remove('m.new_content')
      ..remove('m.relates_to');
    final body = content['body'];
    if (body is String && body.startsWith('* ')) {
      content['body'] = body.substring(2);
    }
  }
  content.remove('m.relates_to');
  content['msgtype'] ??= original.content['msgtype'] ?? MessageTypes.Text;
  if (const {
    MessageTypes.Image,
    MessageTypes.Video,
  }.contains(content['msgtype'])) {
    final base = _baseContent(original)
      ..remove('formatted_body')
      ..remove('format');
    return {...base, ...content};
  }
  return content;
}

/// The history of [original] in [timeline]: the edits the timeline has, and
/// those it lacks, asked of the server through the relations endpoint (the
/// SDK decrypts them and adds them to the timeline). When the server cannot
/// be reached the history is what the timeline has.
Future<EditHistory> loadEditHistory(Event original, Timeline timeline) async {
  try {
    await timeline.fetchAggregatedEvents(
      original.eventId,
      RelationshipTypes.edit,
    );
  } catch (e, s) {
    Logs().w('Could not fetch the edits of ${original.eventId}', e, s);
  }
  return cachedEditHistory(original, timeline);
}

/// The edits of [original] the timeline already holds, for the first draw
/// before [loadEditHistory] has heard from the server.
EditHistory cachedEditHistory(Event original, Timeline timeline) =>
    EditHistory.of(
      original,
      original.aggregatedEvents(timeline, RelationshipTypes.edit),
    );
