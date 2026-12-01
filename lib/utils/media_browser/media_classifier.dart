// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/link_preview.dart';
import 'package:flutter/foundation.dart';

import 'media_browser_source.dart';

/// What the media browser reads of a message event: enough to list it and
/// to build the event again when it is opened. It is plain data, so a page
/// of them can come from the database, the server or a test alike.
@immutable
class RawMediaEvent {
  final String eventId;
  final String senderId;

  /// `origin_server_ts`, in milliseconds.
  final int timestamp;

  /// The content of the `m.room.message` event, decrypted.
  final Map<String, Object?> content;

  const RawMediaEvent({
    required this.eventId,
    required this.senderId,
    required this.timestamp,
    required this.content,
  });
}

const _attachmentKinds = {
  'm.image': MediaKind.image,
  'm.video': MediaKind.video,
  'm.audio': MediaKind.audio,
  'm.file': MediaKind.file,
};

const _textTypes = {'m.text', 'm.notice', 'm.emote'};

/// The message types that hold an attachment.
const attachmentMessageTypes = ['m.image', 'm.video', 'm.audio', 'm.file'];

/// The message types whose text can hold a link.
const textMessageTypes = ['m.text', 'm.notice', 'm.emote'];

/// The text of [event] links are looked for in, or null when it is not a
/// text message or cannot hold a link.
String? linkTextOf(RawMediaEvent event) {
  final content = event.content;
  if (!_textTypes.contains(content['msgtype'])) return null;
  if (_isEdit(content)) return null;
  final body = content['body'];
  return body is String && body.contains('://') ? body : null;
}

bool _isEdit(Map<String, Object?> content) {
  final relation = content['m.relates_to'];
  return relation is Map && relation['rel_type'] == 'm.replace';
}

/// The media browser's entries for [event]: one for an attachment or a
/// location, one per link for a text message, none for anything else.
///
/// An edit lists nothing, because the message it replaces is listed.
/// [links] are the links of the text when they were extracted already (see
/// [extractLinks]); without them they are extracted here.
List<MediaItem> classifyMediaEvent(
  RawMediaEvent event, {
  required String roomId,
  String? networkId,
  List<String>? links,
}) {
  final content = event.content;
  if (_isEdit(content)) return const [];
  final msgtype = content['msgtype'];
  final sentAt = DateTime.fromMillisecondsSinceEpoch(event.timestamp);

  final kind = _attachmentKinds[msgtype];
  if (kind != null) {
    final file = content['file'];
    final encrypted = file is Map;
    final mxc = _mxc(encrypted ? file['url'] : content['url']);
    if (mxc == null) return const [];
    final info = content['info'];
    final infoMap = info is Map ? info : const <Object?, Object?>{};
    final thumbnailFile = infoMap['thumbnail_file'];
    final body = _text(content['body']);
    final fileName = _text(content['filename']) ?? body;
    final durationMs = _int(infoMap['duration']);
    return [
      MediaItem(
        eventId: event.eventId,
        roomId: roomId,
        networkId: networkId,
        kind: kind,
        sentAt: sentAt,
        senderId: event.senderId,
        mxc: mxc,
        thumbnailMxc: _mxc(
          thumbnailFile is Map
              ? thumbnailFile['url']
              : infoMap['thumbnail_url'],
        ),
        width: _int(infoMap['w']),
        height: _int(infoMap['h']),
        duration: durationMs == null
            ? null
            : Duration(milliseconds: durationMs),
        fileName: fileName,
        sizeBytes: _int(infoMap['size']),
        mimeType: _text(infoMap['mimetype']),
        caption: body != null && body != fileName ? body : null,
        encrypted: encrypted,
      ),
    ];
  }

  if (msgtype == 'm.location') {
    final geo = Uri.tryParse(_text(content['geo_uri']) ?? '');
    if (geo == null || geo.scheme != 'geo') return const [];
    return [
      MediaItem(
        eventId: event.eventId,
        roomId: roomId,
        networkId: networkId,
        kind: MediaKind.location,
        sentAt: sentAt,
        senderId: event.senderId,
        url: geo,
        title: _text(content['body']),
      ),
    ];
  }

  final body = linkTextOf(event);
  if (body == null) return const [];
  final found = links ?? extractLinks(body);
  if (found.isEmpty) return const [];
  final previews = _previewsByLink(content[beeperLinkPreviewsKey]);
  return [
    for (final link in found)
      MediaItem(
        eventId: event.eventId,
        roomId: roomId,
        networkId: networkId,
        kind: MediaKind.link,
        sentAt: sentAt,
        senderId: event.senderId,
        url: Uri.parse(link),
        title: previews[link]?.title,
        thumbnailMxc: previews[link]?.image,
        thumbnailIsIcon: previews[link]?.imageIsIcon ?? false,
        caption: body == link ? null : body,
      ),
  ];
}

/// The previews a bridge attached to the message, by the link in the text
/// each one is for.
Map<String, LinkPreviewData> _previewsByLink(Object? raw) {
  if (raw is! List || raw.isEmpty) return const {};
  final previews = <String, LinkPreviewData>{};
  for (final entry in raw) {
    if (entry is! Map) continue;
    final og = Map<String, Object?>.from(entry);
    final preview = LinkPreviewData.fromOpenGraph(og);
    if (preview == null) continue;
    final matched = og['matched_url'];
    previews[matched is String ? matched : preview.url.toString()] = preview;
  }
  return previews;
}

final _linkPattern = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);

/// Every http(s) link in [body], in order and once each, without the
/// punctuation a sentence puts after a link.
List<String> extractLinks(String body) {
  if (!body.contains('://')) return const [];
  final links = <String>[];
  for (final match in _linkPattern.allMatches(body)) {
    var link = match.group(0)!;
    while (link.isNotEmpty && '.,;:!?)]}'.contains(link[link.length - 1])) {
      // A closing bracket that pairs with one inside the link stays, as in
      // Wikipedia's `..._(disambiguation)`.
      if (link.endsWith(')') &&
          '('.allMatches(link).length >= ')'.allMatches(link).length) {
        break;
      }
      link = link.substring(0, link.length - 1);
    }
    final uri = Uri.tryParse(link);
    if (uri == null || uri.host.isEmpty) continue;
    if (!links.contains(link)) links.add(link);
  }
  return links;
}

List<List<String>> _extractAll(List<String> bodies) => [
  for (final body in bodies) extractLinks(body),
];

/// Text above this many characters in one page is searched for links on a
/// background isolate. Below it the search takes less time than starting
/// the isolate and copying the text there (see docs/media-browser.md for
/// the measured cost).
const linkExtractionIsolateThreshold = 400000;

/// The links of each of [bodies], extracted on a background isolate when
/// there is enough text to make that worth it.
Future<List<List<String>>> extractLinksOfAll(List<String> bodies) {
  var length = 0;
  for (final body in bodies) {
    length += body.length;
  }
  if (length < linkExtractionIsolateThreshold) {
    return SynchronousFuture(_extractAll(bodies));
  }
  return compute(_extractAll, bodies);
}

Uri? _mxc(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'mxc' ? uri : null;
}

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

int? _int(Object? value) => switch (value) {
  final int number => number,
  final double number when number.isFinite => number.round(),
  _ => null,
};
