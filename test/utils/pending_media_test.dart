// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';
import 'pending_media_fixtures.dart';

void main() {
  late Room room;

  setUpAll(() async {
    final client = await createSearchTestClient();
    room = client.getRoomById('!726s6s6q:example.com')!;
  });

  Event notice(
    String body, {
    String sender = '@gmessages_15551234567:example.com',
    Map<String, Object?> extra = const {},
    String msgtype = MessageTypes.Notice,
    DateTime? sentAt,
  }) => Event(
    content: {'msgtype': msgtype, 'body': body, ...extra},
    type: EventTypes.Message,
    eventId: r'$placeholder',
    senderId: sender,
    originServerTs: sentAt ?? DateTime.fromMillisecondsSinceEpoch(1000),
    room: room,
  );

  final debugData = rawDebugData([
    mediaContent(name: 'PXL_1.jpg', width: 3024, height: 4032),
  ]);

  group('detection', () {
    test('the media_pending flag marks a placeholder from any sender', () {
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment PXL_1.jpg',
          sender: '@gray:example.com',
          extra: {PendingMedia.pendingKey: true},
        ),
      )!;
      expect(media.state, PendingMediaState.pending);
      expect(media.fileName, 'PXL_1.jpg');
      expect(media.kind, PendingMediaKind.image);
    });

    test('without the flag, a gmessages notice with debug data counts', () {
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment clip.mp4',
          extra: {PendingMedia.rawDebugDataKey: debugData},
        ),
      )!;
      expect(media.state, PendingMediaState.pending);
      expect(media.kind, PendingMediaKind.video);
    });

    test('a placeholder the bridge sent as the user is one too', () {
      // What a video the user sent from the Google Messages app came back
      // as on 2026-11-29: sent by the user's own account, through the
      // double puppet, with the debug data and no media_pending flag.
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment 640015918218902900',
          sender: '@gray:example.com',
          extra: {
            PendingMedia.doublePuppetSourceKey: 'mautrix-gmessages',
            PendingMedia.rawDebugDataKey: debugData,
          },
        ),
      )!;
      expect(media.state, PendingMediaState.pending);
      expect(media.fileName, '640015918218902900');
    });

    test('the user\'s own notice without the bridge\'s mark stays a notice', () {
      expect(
        PendingMedia.of(
          notice(
            'Waiting for attachment PXL_1.jpg',
            sender: '@gray:example.com',
            extra: {PendingMedia.rawDebugDataKey: debugData},
          ),
        ),
        isNull,
      );
      expect(
        PendingMedia.of(
          notice(
            'Waiting for attachment PXL_1.jpg',
            sender: '@gray:example.com',
            extra: {PendingMedia.doublePuppetSourceKey: 'mautrix-whatsapp'},
          ),
        ),
        isNull,
      );
    });

    test('the same text from anyone else stays a notice', () {
      expect(
        PendingMedia.of(
          notice(
            'Waiting for attachment PXL_1.jpg',
            sender: '@whatsappbot:example.com',
            extra: {PendingMedia.rawDebugDataKey: debugData},
          ),
        ),
        isNull,
      );
      expect(
        PendingMedia.of(notice('Waiting for attachment PXL_1.jpg')),
        isNull,
        reason: 'a gmessages notice needs the debug data or the flag',
      );
      expect(
        PendingMedia.of(
          notice(
            'Waiting for attachment PXL_1.jpg',
            msgtype: MessageTypes.Text,
            extra: {PendingMedia.rawDebugDataKey: debugData},
          ),
        ),
        isNull,
        reason: 'only a notice is a placeholder',
      );
      expect(PendingMedia.of(notice('Hello there')), isNull);
    });

    test('a failed transfer is the failed state', () {
      final media = PendingMedia.of(
        notice('Failed to transfer attachment IMG_2.png'),
      )!;
      expect(media.state, PendingMediaState.failed);
      expect(media.fileName, 'IMG_2.png');
      expect(media.kind, PendingMediaKind.image);
      expect(
        PendingMedia.of(
          notice(
            'Failed to transfer attachment IMG_2.png',
            sender: '@someone:example.com',
          ),
        ),
        isNull,
      );
    });

    test('a name without a media extension is a file', () {
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment contact.vcf',
          extra: {PendingMedia.pendingKey: true},
        ),
      )!;
      expect(media.kind, PendingMediaKind.file);
    });
  });

  group('timing out', () {
    final now = DateTime.utc(2026, 11, 29, 12);
    Event waiting(
      Duration age, {
      String body = 'Waiting for attachment PXL_1.jpg',
      Map<String, Object?> extra = const {PendingMedia.pendingKey: true},
    }) => notice(body, sentAt: now.subtract(age), extra: extra);

    test('a placeholder under ten minutes old is still pending', () {
      final media = PendingMedia.of(waiting(const Duration(minutes: 5)))!;
      expect(media.isTimedOut(now), isFalse);
      expect(
        PendingMedia.of(
          waiting(const Duration(minutes: 9, seconds: 59)),
        )!.isTimedOut(now),
        isFalse,
      );
      expect(
        media.timeLeft(now),
        const Duration(minutes: 5),
        reason: 'the time a screen has to wait before it switches',
      );
    });

    test('a placeholder ten minutes old or older has timed out', () {
      expect(
        PendingMedia.of(waiting(const Duration(minutes: 10)))!.isTimedOut(now),
        isTrue,
      );
      final old = PendingMedia.of(waiting(const Duration(days: 1)))!;
      expect(old.isTimedOut(now), isTrue);
      expect(old.timeLeft(now), Duration.zero);
      expect(old.state, PendingMediaState.pending);
    });

    test('an edited placeholder is no placeholder, however old', () {
      // The timeline shows the edit's content in the placeholder's place.
      final replaced = waiting(
        const Duration(hours: 2),
        body: 'PXL_1.jpg',
        extra: {'msgtype': MessageTypes.Image, PendingMedia.pendingKey: true},
      );
      expect(PendingMedia.of(replaced), isNull);
    });

    test('a failed transfer never times out into the pending look', () {
      final failed = PendingMedia.of(
        notice(
          'Failed to transfer attachment IMG_2.png',
          sentAt: now.subtract(const Duration(hours: 1)),
        ),
      )!;
      expect(failed.state, PendingMediaState.failed);
      expect(failed.isTimedOut(now), isFalse);
    });

    test('the lines after the first are the message text', () {
      final media = PendingMedia.of(
        waiting(
          const Duration(hours: 1),
          body:
              'Waiting for attachment \nUnited: Your flight is ready.\n'
              'Check in now.',
        ),
      )!;
      expect(media.text, 'United: Your flight is ready.\nCheck in now.');
      expect(media.fileName, isEmpty);
      expect(media.kind, PendingMediaKind.file);
    });

    test('a placeholder with only a first line has no text', () {
      expect(PendingMedia.of(waiting(const Duration(hours: 1)))!.text, isEmpty);
      expect(
        PendingMedia.of(
          waiting(const Duration(hours: 1), body: 'Waiting for attachment \n'),
        )!.text,
        isEmpty,
      );
    });

    test('the file name and text split at the first line', () {
      final media = PendingMedia.of(
        waiting(
          const Duration(hours: 1),
          body: 'Waiting for attachment clip.mp4\nLook at this',
        ),
      )!;
      expect(media.fileName, 'clip.mp4');
      expect(media.kind, PendingMediaKind.video);
      expect(media.text, 'Look at this');
    });

    test('the flag finds a placeholder whose first line has no name', () {
      final media = PendingMedia.of(
        waiting(
          const Duration(hours: 1),
          body: 'Waiting for attachment\nHello',
        ),
      )!;
      expect(media.text, 'Hello');
    });

    test('a body that only contains the words is no placeholder', () {
      final extra = {PendingMedia.rawDebugDataKey: debugData};
      for (final body in [
        'Still Waiting for attachment PXL_1.jpg',
        'Waiting for attachments to load',
        'Hello\nWaiting for attachment PXL_1.jpg',
      ]) {
        expect(
          PendingMedia.of(notice(body, extra: extra)),
          isNull,
          reason: body,
        );
      }
    });
  });

  group('a name without an extension', () {
    // Google Messages often names an attachment by a number.
    const name = '4308013893108320279';

    test('takes its kind from the debug data\'s MIME type', () {
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment $name',
          extra: {
            PendingMedia.pendingKey: true,
            PendingMedia.rawDebugDataKey: rawDebugData([
              mediaContent(name: name, mimeType: 'video/mp4'),
            ]),
          },
        ),
      )!;
      expect(media.kind, PendingMediaKind.video);
    });

    test('reads Attachment without it, never the number', () async {
      final l10n = await L10n.delegate.load(const Locale('en'));
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment $name',
          extra: {PendingMedia.pendingKey: true},
        ),
      )!;
      expect(media.kind, PendingMediaKind.file);
      expect(media.previewText(l10n), 'Attachment');
    });

    test('a file with an extension still reads by its name', () async {
      final l10n = await L10n.delegate.load(const Locale('en'));
      final media = PendingMedia.of(
        notice(
          'Waiting for attachment contact.vcf',
          extra: {PendingMedia.pendingKey: true},
        ),
      )!;
      expect(media.previewText(l10n), 'contact.vcf');
    });
  });

  group('aspect hint', () {
    Event withData(String data, {String name = 'PXL_1.jpg'}) => notice(
      'Waiting for attachment $name',
      extra: {
        PendingMedia.pendingKey: true,
        PendingMedia.rawDebugDataKey: data,
      },
    );

    test('comes from the named part of the debug data', () {
      final data = rawDebugData([
        mediaContent(name: 'other.jpg', width: 4032, height: 3024),
        mediaContent(name: 'PXL_1.jpg', width: 3024, height: 4032),
      ]);
      expect(PendingMedia.of(withData(data))!.aspectRatio, 3024 / 4032);
    });

    test('a video gives its shape too', () {
      final data = rawDebugData([
        mediaContent(
          name: 'clip.mp4',
          mimeType: 'video/mp4',
          width: 2160,
          height: 3840,
        ),
      ]);
      final media = PendingMedia.of(withData(data, name: 'clip.mp4'))!;
      expect(media.kind, PendingMediaKind.video);
      expect(media.aspectRatio, 2160 / 3840);
    });

    test('is left out when missing, implausible or unreadable', () {
      expect(
        PendingMedia.of(
          withData(rawDebugData([mediaContent(name: 'PXL_1.jpg')])),
        )!.aspectRatio,
        isNull,
      );
      expect(
        PendingMedia.of(
          withData(
            rawDebugData([
              mediaContent(name: 'PXL_1.jpg', width: 4000, height: 10),
            ]),
          ),
        )!.aspectRatio,
        isNull,
      );
      final truncated = base64.encode(base64.decode(debugData).sublist(0, 12));
      final media = PendingMedia.of(withData(truncated))!;
      expect(media.state, PendingMediaState.pending);
      expect(media.aspectRatio, isNull);
      expect(PendingMedia.of(withData('not base64!'))!.aspectRatio, isNull);
    });
  });

  group('preview', () {
    Event withPreview(List<int> preview) => notice(
      'Waiting for attachment PXL_1.jpg',
      extra: {
        PendingMedia.pendingKey: true,
        PendingMedia.rawDebugDataKey: rawDebugData([
          mediaContent(
            name: 'PXL_1.jpg',
            width: 3024,
            height: 4032,
            preview: preview,
          ),
        ]),
      },
    );

    test('a JPEG preview is kept', () {
      final jpeg = previewJpeg();
      expect(PendingMedia.of(withPreview(jpeg))!.preview, jpeg);
    });

    test('anything else, or one too large, is dropped', () {
      expect(
        PendingMedia.of(withPreview(utf8.encode('not a picture')))!.preview,
        isNull,
      );
      final huge = [0xFF, 0xD8, 0xFF, ...List.filled(20 * 1024, 0)];
      expect(PendingMedia.of(withPreview(huge))!.preview, isNull);
    });

    test('a failed transfer shows no preview', () {
      final media = PendingMedia.of(
        notice(
          'Failed to transfer attachment PXL_1.jpg',
          extra: {
            PendingMedia.rawDebugDataKey: rawDebugData([
              mediaContent(name: 'PXL_1.jpg', preview: previewJpeg()),
            ]),
          },
        ),
      )!;
      expect(media.state, PendingMediaState.failed);
      expect(media.preview, isNull);
    });
  });
}
