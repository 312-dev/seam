// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// `com.beeper.room_features` content from a real iMessage bridge room, cut
/// down to the `file` map.
const Map<String, Object?> iMessageFeatures = {
  'file': {
    'm.file': {
      'caption': 2,
      'max_size': 2097152000,
      'mime_types': {'*/*': 2},
    },
    'm.image': {
      'caption': 2,
      'mime_types': {
        'image/gif': 2,
        'image/png': 2,
        'image/heic': 2,
        'image/heif': 2,
        'image/jpeg': 2,
        'image/webp': 2,
      },
    },
    'm.video': {
      'caption': 2,
      'mime_types': {'video/mp4': 2, 'video/quicktime': 1},
    },
    'm.audio': {
      'mime_types': {'*/*': 2},
    },
  },
};

/// `com.beeper.room_features` content from a real Google Messages bridge
/// room, cut down to the `file` map.
const Map<String, Object?> googleMessagesFeatures = {
  'file': {
    'm.file': {
      'caption': 2,
      'max_size': 104857600,
      'mime_types': {'text/*': 2, 'application/*': 2},
    },
    'm.image': {
      'caption': 2,
      'mime_types': {
        'image/bmp': 2,
        'image/gif': 2,
        'image/png': 2,
        'image/jpeg': 2,
        'image/wbmp': 2,
        'image/webp': 2,
      },
    },
    'm.video': {
      'caption': 2,
      'mime_types': {'video/mp4': 2, 'video/3gpp': 2, 'video/webm': 2},
    },
  },
};

/// A made-up room that refuses captions on every media type, standing in for
/// the RCS rooms where the bridge answers "captions are not supported here".
const Map<String, Object?> noCaptionFeatures = {
  'file': {
    'm.file': {
      'caption': -2,
      'mime_types': {'*/*': 2},
    },
    'm.image': {
      'caption': -2,
      'mime_types': {'image/png': 2, 'image/jpeg': 2},
    },
    'm.video': {
      'caption': -2,
      'mime_types': {'video/mp4': 2},
    },
  },
};

// What the bridges on Grayson's server declare besides `file`, as a
// read-only survey of their rooms found it on 2026-12-03, transcribed from
// the survey's table rather than copied raw (iMessage's from its live
// content). Levels are 2 full, 1 partial,
// -1 dropped, -2 rejected; a member left out was not published.

/// An iMessage DM, as the bridge's fixed declaration (deployed 2026-12-03
/// 15:40 CST) publishes it: edits for 15 minutes and five times, unsend for
/// two minutes, no threads.
const Map<String, Object?> iMessageDmFeatures = {
  'id': 'fi.mau.imessage.capabilities.2026_12+dm+nordr',
  'reply': 2,
  'edit': 2,
  'edit_max_count': 5,
  'edit_max_age': 900,
  'delete': 2,
  'delete_max_age': 120,
  'delete_chat': true,
  'reaction': 2,
  'reaction_count': 1,
  'formatting': {
    'bold': 2,
    'italic': 2,
    'underline': 2,
    'strikethrough': 2,
    'user_link': 2,
  },
  'max_text_length': 40000,
  'typing_notifications': true,
};

/// A Google Messages RCS chat.
const Map<String, Object?> googleMessagesRcsFeatures = {
  'id': 'fi.mau.gmessages.capabilities.2026_11_09.rcs',
  'reply': 2,
  'delete_for_me': true,
  'delete_chat': true,
  'reaction': 2,
  'reaction_count': 1,
  'read_receipts': true,
  'typing_notifications': true,
};

/// A Google Messages SMS chat: no replies, no typing.
const Map<String, Object?> googleMessagesSmsFeatures = {
  'id': 'fi.mau.gmessages.capabilities.2026_11_09.sms',
  'delete_for_me': true,
  'delete_chat': true,
  'reaction': 1,
  'reaction_count': 1,
  'read_receipts': true,
};

/// A LinkedIn chat, edits and deletes within an hour. Its formatting map
/// (mostly dropped) is left out.
const Map<String, Object?> linkedInFeatures = {
  'reply': 2,
  'edit': 2,
  'edit_max_age': 3600,
  'delete': 2,
  'delete_max_age': 3600,
  'delete_chat': true,
  'reaction': 2,
  'location_message': -1,
  'max_text_length': 8000,
  'read_receipts': true,
  'typing_notifications': true,
};

/// A restricted LinkedIn DM, which refuses replies and reactions.
final Map<String, Object?> linkedInRestrictedDmFeatures = {
  ...linkedInFeatures,
  'reply': -2,
  'reaction': -2,
};

/// A Telegram DM, which refuses polls. Its formatting map is cut down.
const Map<String, Object?> telegramDmFeatures = {
  'reply': 2,
  'edit': 2,
  'delete': 2,
  'delete_chat': true,
  'reaction': 2,
  'reaction_count': 3,
  'custom_emoji_reactions': true,
  'poll': -2,
  'location_message': 2,
  'formatting': {'bold': 2, 'italic': 2},
  'max_text_length': 4096,
};

/// A Telegram group, which takes polls.
final Map<String, Object?> telegramGroupFeatures = {
  ...telegramDmFeatures,
  'poll': 2,
};

/// An Xbox chat: deleting and nothing else besides files.
const Map<String, Object?> xboxFeatures = {
  'delete': 2,
  'delete_chat': true,
  'max_text_length': 256,
};
