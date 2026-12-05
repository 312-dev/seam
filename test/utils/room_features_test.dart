// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/room_features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'merged_contacts/fake_rooms.dart';
import 'room_features_fixtures.dart';

void main() {
  group('FileFeatures.mimeSupport', () {
    const features = FileFeatures(
      mimeTypes: {
        'image/png': 2,
        'image/*': 1,
        'video/quicktime': 1,
        'video/webm': 0,
        'video/x-msvideo': -1,
        'video/*': -2,
        'text/*': 2,
      },
    );

    test('an exact key gives its level', () {
      expect(features.mimeSupport('image/png'), 2);
      expect(features.mimeSupport('video/quicktime'), 1);
      expect(features.mimeSupport('video/webm'), 0);
      expect(features.mimeSupport('video/x-msvideo'), -1);
    });

    test('matching ignores case and parameters', () {
      expect(features.mimeSupport('IMAGE/PNG'), 2);
      expect(features.mimeSupport('image/png; charset=binary'), 2);
    });

    test('a subtype wildcard covers the rest of its type', () {
      expect(features.mimeSupport('image/bmp'), 1);
      expect(features.mimeSupport('text/plain'), 2);
      expect(features.mimeSupport('video/mp4'), -2);
    });

    test('a type with no matching key is rejected', () {
      expect(features.mimeSupport('application/pdf'), CapabilityLevel.rejected);
    });

    test('*/* covers everything not listed more specifically', () {
      const any = FileFeatures(mimeTypes: {'*/*': 2, 'image/bmp': -2});
      expect(any.mimeSupport('application/zip'), 2);
      expect(any.mimeSupport('image/bmp'), -2);
    });
  });

  group('CapabilityLevel', () {
    test('usable is 0 and up, rejects is -2 and below', () {
      expect([-3, -2, -1, 0, 1, 2].map(CapabilityLevel.usable), [
        false,
        false,
        false,
        true,
        true,
        true,
      ]);
      expect([-3, -2, -1, 0, 1, 2].map(CapabilityLevel.rejects), [
        true,
        true,
        false,
        false,
        false,
        false,
      ]);
    });
  });

  group('RoomFeatures.fromJson', () {
    test('parses the iMessage room', () {
      final features = RoomFeatures.fromJson(iMessageFeatures);
      expect(features.isUnrestricted, isFalse);
      expect(features.maxSize('m.file'), 2097152000);
      expect(features.maxSize('m.image'), isNull);
      expect(features.acceptsMime('m.image', 'image/heic'), isTrue);
      expect(features.acceptsMime('m.image', 'image/bmp'), isFalse);
      expect(features.rejectsMime('m.image', 'image/bmp'), isTrue);
      expect(features.acceptsMime('m.video', 'video/quicktime'), isTrue);
      expect(features.mimeSupport('m.video', 'video/quicktime'), 1);
      expect(features.acceptsMime('m.file', 'image/bmp'), isTrue);
      expect(features.acceptsMime('m.audio', 'audio/ogg'), isTrue);
      expect(features.acceptsCaption('m.image'), isTrue);
    });

    test('parses the Google Messages room', () {
      final features = RoomFeatures.fromJson(googleMessagesFeatures);
      expect(features.maxSize('m.file'), 104857600);
      expect(features.acceptsMime('m.image', 'image/bmp'), isTrue);
      expect(features.acceptsMime('m.video', 'video/quicktime'), isFalse);
      expect(features.acceptsMime('m.video', 'video/mp4'), isTrue);
      expect(features.acceptsMime('m.file', 'application/pdf'), isTrue);
      expect(features.acceptsMime('m.file', 'video/quicktime'), isFalse);
    });

    test('a message type the room does not list is rejected', () {
      final features = RoomFeatures.fromJson(googleMessagesFeatures);
      expect(features.featuresFor('m.audio'), isNull);
      expect(features.rejectsMime('m.audio', 'audio/ogg'), isTrue);
      expect(features.rejectsMime(CapabilityMsgType.voice, 'audio/ogg'), true);
    });

    test('caption levels: absent and 0 to 2 are kept, -1 and -2 are not', () {
      Map<String, Object?> withCaption(Object? level) => {
        'file': {
          'm.image': {
            'mime_types': {'image/png': 2},
            'caption': ?level,
          },
        },
      };
      bool accepts(Object? level) =>
          RoomFeatures.fromJson(withCaption(level)).acceptsCaption('m.image');
      expect(accepts(null), isTrue);
      expect(accepts(0), isTrue);
      expect(accepts(1), isTrue);
      expect(accepts(2), isTrue);
      expect(accepts(-1), isFalse);
      expect(accepts(-2), isFalse);
    });

    test('a non-positive max_size means no limit', () {
      final features = RoomFeatures.fromJson({
        'file': {
          'm.file': {'mime_types': {}, 'max_size': 0},
        },
      });
      expect(features.maxSize('m.file'), isNull);
    });

    test('content without a file object is unrestricted', () {
      for (final content in <Object?>[
        null,
        'not an object',
        42,
        <String, Object?>{},
        {'file': 'nope'},
        {
          'file': ['m.image'],
        },
        {'formatting': <String, Object?>{}},
      ]) {
        final features = RoomFeatures.fromJson(content);
        expect(features.isUnrestricted, isTrue, reason: '$content');
        expect(features.acceptsMime('m.image', 'image/bmp'), isTrue);
        expect(features.acceptsCaption('m.image'), isTrue);
        expect(features.maxSize('m.file'), isNull);
      }
    });

    test('malformed entries and members are skipped', () {
      final features = RoomFeatures.fromJson({
        'file': {
          'm.image': 'not an object',
          'm.video': {
            'mime_types': {'video/mp4': '2', 'video/webm': 2, '*/*': null},
            'caption': 'yes',
            'max_size': '100',
          },
        },
      });
      expect(features.isUnrestricted, isFalse);
      expect(features.featuresFor('m.image'), isNull);
      expect(features.acceptsMime('m.video', 'video/webm'), isTrue);
      expect(features.acceptsMime('m.video', 'video/mp4'), isFalse);
      expect(features.acceptsCaption('m.video'), isTrue);
      expect(features.maxSize('m.video'), isNull);
    });

    test('mime keys are matched without regard to case', () {
      final features = RoomFeatures.fromJson({
        'file': {
          'm.image': {
            'mime_types': {'Image/PNG': 2},
          },
        },
      });
      expect(features.acceptsMime('m.image', 'image/png'), isTrue);
    });

    test('member_actions gives the support level of each action', () {
      // The iMessage bridge's group feature set, cut down.
      final group = RoomFeatures.fromJson({
        'member_actions': {'invite': 2, 'kick': 2, 'leave': 1, 'ban': 0},
      });
      expect(group.allowsMemberAction(MemberAction.invite), isTrue);
      expect(group.allowsMemberAction(MemberAction.leave), isTrue);
      expect(group.allowsMemberAction(MemberAction.ban), isFalse);
      expect(group.allowsMemberAction(MemberAction.revokeInvite), isFalse);
    });

    test('a room without member_actions takes no member action', () {
      for (final content in <Object?>[
        iMessageFeatures,
        {'member_actions': 'invite'},
        {
          'member_actions': {'invite': '2'},
        },
      ]) {
        expect(
          RoomFeatures.fromJson(
            content,
          ).allowsMemberAction(MemberAction.invite),
          isFalse,
          reason: '$content',
        );
      }
    });

    test('usableMimeTypes lists only usable levels', () {
      const features = FileFeatures(
        mimeTypes: {'video/mp4': 2, 'video/3gpp': 0, 'video/avi': -1},
      );
      expect(features.usableMimeTypes, ['video/mp4', 'video/3gpp']);
    });
  });

  group('RoomFeatures.of', () {
    late Client client;
    setUp(() async => client = await fakeMergedClient());
    tearDown(() async => client.dispose(closeDatabase: true));

    Event featuresEvent(Room room, String stateKey, Object content, int ts) =>
        Event(
          type: RoomFeatures.eventType,
          content: content as Map<String, Object?>,
          eventId: '\$$stateKey-$ts',
          senderId: '@bridge:example.org',
          originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
          stateKey: stateKey,
          room: room,
        );

    test('a room without the event is unrestricted', () {
      final room = Room(id: '!plain:example.org', client: client);
      expect(RoomFeatures.of(room).isUnrestricted, isTrue);
    });

    test('reads the event under a non-empty state key', () {
      final room = Room(id: '!imsg:example.org', client: client);
      room.setState(
        featuresEvent(room, 'fi.mau.imessage://x', iMessageFeatures, 1),
      );
      final features = RoomFeatures.of(room);
      expect(features.isUnrestricted, isFalse);
      expect(features.acceptsMime('m.image', 'image/bmp'), isFalse);
    });

    test('the newest event wins across state keys', () {
      final room = Room(id: '!two:example.org', client: client);
      room.setState(featuresEvent(room, 'old', iMessageFeatures, 1000));
      room.setState(featuresEvent(room, 'new', googleMessagesFeatures, 2000));
      expect(RoomFeatures.of(room).acceptsMime('m.image', 'image/bmp'), isTrue);

      final reversed = Room(id: '!three:example.org', client: client);
      reversed.setState(
        featuresEvent(reversed, 'new', googleMessagesFeatures, 1000),
      );
      reversed.setState(featuresEvent(reversed, 'old', iMessageFeatures, 2000));
      expect(
        RoomFeatures.of(reversed).acceptsMime('m.image', 'image/bmp'),
        isFalse,
      );
    });

    test('load keeps the state already in memory', () {
      final room = Room(id: '!partial:example.org', client: client);
      room.setState(featuresEvent(room, 'bridge', iMessageFeatures, 1));
      return expectLater(
        RoomFeatures.load(room).then((f) => f.isUnrestricted),
        completion(isFalse),
      );
    });
  });

  group('message and chat features', () {
    // The checks the app hides actions by, each with the member it reads.
    final checks = <String, bool Function(RoomFeatures)>{
      'reply': (f) => f.allowsReply,
      'thread': (f) => f.allowsThread,
      'edit': (f) => f.allowsEdit,
      'delete': (f) => f.allowsDelete,
      'reaction': (f) => f.allowsReactions,
      'poll': (f) => f.allowsPolls,
      'location_message': (f) => f.allowsLocation,
    };

    test('a room without the event, or with empty content, offers '
        'everything', () {
      for (final content in <Object?>[null, 'nope', 42, <String, Object?>{}]) {
        final features = RoomFeatures.fromJson(content);
        expect(features.declared, isFalse, reason: '$content');
        for (final MapEntry(:key, :value) in checks.entries) {
          expect(value(features), isTrue, reason: '$key in $content');
        }
        expect(features.allowsReaction('🦆'), isTrue);
        expect(features.allowsAnyReaction, isTrue);
        expect(features.allowsCustomEmojiReactions, isTrue);
        expect(features.allowsFormatting(FormattingFeature.bold), isTrue);
        expect(features.allowsEditOf(DateTime(2000), editCount: 1000), isTrue);
        expect(features.allowsDeleteOf(DateTime(2000)), isTrue);
      }
    });

    test('a declared room offers a member at full or partial support and '
        'hides it unsupported, dropped, rejected or left out', () {
      for (final MapEntry(:key, :value) in checks.entries) {
        for (final level in [2, 1]) {
          expect(
            value(RoomFeatures.fromJson({key: level})),
            isTrue,
            reason: '$key at $level',
          );
        }
        for (final level in [0, -1, -2]) {
          expect(
            value(RoomFeatures.fromJson({key: level})),
            isFalse,
            reason: '$key at $level',
          );
        }
        // Another member alone declares the room, and this one is then at
        // mautrix-go's zero value.
        expect(
          value(RoomFeatures.fromJson({'max_text_length': 10})),
          isFalse,
          reason: '$key left out',
        );
      }
    });

    test('formatting reads each feature, a missing one unsupported', () {
      final features = RoomFeatures.fromJson({
        'formatting': {'bold': 1, 'italic': -1},
      });
      expect(features.allowsFormatting(FormattingFeature.bold), isTrue);
      expect(features.allowsFormatting(FormattingFeature.italic), isFalse);
      expect(features.allowsFormatting('strikethrough'), isFalse);
      expect(
        RoomFeatures.fromJson({
          'reply': 2,
        }).allowsFormatting(FormattingFeature.bold),
        isFalse,
      );
    });

    test('edit_max_age and edit_max_count end edits, as bridgev2 checks '
        'them', () {
      final features = RoomFeatures.fromJson({
        'edit': 2,
        'edit_max_age': 900,
        'edit_max_count': 5,
      });
      final sent = DateTime(2026, 12, 3, 12);
      expect(features.editMaxAge, const Duration(minutes: 15));
      expect(features.editMaxCount, 5);
      expect(
        features.allowsEditOf(sent, now: sent.add(const Duration(minutes: 15))),
        isTrue,
      );
      expect(
        features.allowsEditOf(
          sent,
          now: sent.add(const Duration(minutes: 15, seconds: 1)),
        ),
        isFalse,
      );
      expect(features.allowsEditOf(sent, editCount: 4, now: sent), isTrue);
      expect(features.allowsEditOf(sent, editCount: 5, now: sent), isFalse);
    });

    test('delete_max_age ends deleting for everyone', () {
      final features = RoomFeatures.fromJson({
        'delete': 2,
        'delete_max_age': 120,
      });
      final sent = DateTime(2026, 12, 3, 12);
      expect(
        features.allowsDeleteOf(
          sent,
          now: sent.add(const Duration(minutes: 2)),
        ),
        isTrue,
      );
      expect(
        features.allowsDeleteOf(
          sent,
          now: sent.add(const Duration(minutes: 2, seconds: 1)),
        ),
        isFalse,
      );
    });

    test('zero, negative and malformed bounds mean no limit', () {
      for (final bound in <Object?>[0, -5, 'soon', null]) {
        final features = RoomFeatures.fromJson({
          'edit': 2,
          'delete': 2,
          'edit_max_age': bound,
          'edit_max_count': bound,
          'delete_max_age': bound,
          'max_text_length': bound,
          'reaction_count': bound,
        });
        expect(features.editMaxAge, isNull, reason: '$bound');
        expect(features.editMaxCount, isNull, reason: '$bound');
        expect(features.deleteMaxAge, isNull, reason: '$bound');
        expect(features.maxTextLength, isNull, reason: '$bound');
        expect(features.reactionCount, isNull, reason: '$bound');
        expect(
          features.allowsEditOf(DateTime(2000), editCount: 99),
          isTrue,
          reason: '$bound',
        );
        expect(features.allowsDeleteOf(DateTime(2000)), isTrue);
      }
    });

    test('allowed_reactions limits reactions to its emoji, ignoring '
        'variation selectors, and leaves no free pick', () {
      final features = RoomFeatures.fromJson({
        'reaction': 2,
        'allowed_reactions': ['❤️', '👍', '😂'],
      });
      expect(features.quickReactions(['👍', '🦆']), ['❤️', '👍', '😂']);
      expect(features.allowsReaction('❤️'), isTrue);
      expect(features.allowsReaction('❤'), isTrue);
      expect(features.allowsReaction('🦆'), isFalse);
      expect(features.allowsAnyReaction, isFalse);

      final open = RoomFeatures.fromJson({
        'reaction': 2,
        'allowed_reactions': <String>[],
      });
      expect(open.allowedReactions, isNull);
      expect(open.quickReactions(['👍', '🦆']), ['👍', '🦆']);
      expect(open.allowsAnyReaction, isTrue);
    });

    test('custom emoji reactions need the flag and reactions', () {
      expect(
        RoomFeatures.fromJson({'reaction': 2}).allowsCustomEmojiReactions,
        isFalse,
      );
      expect(
        RoomFeatures.fromJson({
          'reaction': 2,
          'custom_emoji_reactions': true,
        }).allowsCustomEmojiReactions,
        isTrue,
      );
      expect(
        RoomFeatures.fromJson({
          'reaction': -2,
          'custom_emoji_reactions': true,
        }).allowsCustomEmojiReactions,
        isFalse,
      );
    });

    test('flags and bounds parse, and unknown members are ignored', () {
      final features = RoomFeatures.fromJson({
        'id': 'some.bridge.capabilities',
        'delete_for_me': true,
        'delete_chat': true,
        'read_receipts': true,
        'typing_notifications': true,
        'archive': true,
        'mark_as_unread': true,
        'reaction_count': 3,
        'max_text_length': 4096,
        'disappearing_timer': {'types': []},
        'some_future_member': 2,
      });
      expect(features.declared, isTrue);
      expect(features.deleteForMe, isTrue);
      expect(features.deleteChat, isTrue);
      expect(features.readReceipts, isTrue);
      expect(features.typingNotifications, isTrue);
      expect(features.archive, isTrue);
      expect(features.markAsUnread, isTrue);
      expect(features.reactionCount, 3);
      expect(features.maxTextLength, 4096);
      // A flag only counts as true.
      expect(RoomFeatures.fromJson({'archive': 'yes'}).archive, isFalse);
    });

    test('the surveyed bridges offer what they declare', () {
      // reply, thread, edit, delete, reaction, poll, location_message
      final expected = <String, (Map<String, Object?>, List<bool>)>{
        'iMessage': (
          iMessageDmFeatures,
          [true, false, true, true, true, false, false],
        ),
        'Google Messages RCS': (
          googleMessagesRcsFeatures,
          [true, false, false, false, true, false, false],
        ),
        'Google Messages SMS': (
          googleMessagesSmsFeatures,
          [false, false, false, false, true, false, false],
        ),
        'LinkedIn': (
          linkedInFeatures,
          [true, false, true, true, true, false, false],
        ),
        'LinkedIn restricted DM': (
          linkedInRestrictedDmFeatures,
          [false, false, true, true, false, false, false],
        ),
        'Telegram DM': (
          telegramDmFeatures,
          [true, false, true, true, true, false, true],
        ),
        'Telegram group': (
          telegramGroupFeatures,
          [true, false, true, true, true, true, true],
        ),
        'Xbox': (
          xboxFeatures,
          [false, false, false, true, false, false, false],
        ),
      };
      for (final MapEntry(:key, value: (content, offered))
          in expected.entries) {
        final features = RoomFeatures.fromJson(content);
        expect(
          [for (final check in checks.values) check(features)],
          offered,
          reason: key,
        );
      }
      final iMessage = RoomFeatures.fromJson(iMessageDmFeatures);
      expect(iMessage.allowsFormatting(FormattingFeature.bold), isTrue);
      expect(iMessage.editMaxAge, const Duration(minutes: 15));
      expect(iMessage.editMaxCount, 5);
      expect(iMessage.deleteMaxAge, const Duration(minutes: 2));
      expect(
        RoomFeatures.fromJson(telegramDmFeatures).allowsCustomEmojiReactions,
        isTrue,
      );
    });
  });
}
