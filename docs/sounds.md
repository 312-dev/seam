# Sounds for messages

Seam plays a short sound when you send a message, when one arrives in the chat
you have open, and when someone reacts (or you do), and a notification sound
for new messages. The clips are original works made for Seam (see Licence).

## Which sound, when

| Moment | Sound | Where it plays |
|---|---|---|
| You send a message (text, files with a caption, voice message) | `message_sent` | in the app |
| A message or sticker from someone else arrives in the open chat | `message_received` (quiet) | in the app |
| Someone reacts to a message of yours in the open chat | the reaction sound of that emoji | in the app |
| You pick a reaction | the reaction sound of that emoji | in the app |
| A new message notification | `new_message` | the system, from the notification channel |
| Typing indicator, read receipt, edit, redaction | none | |

The in-app sounds go through `FeedbackCues` (`lib/utils/feedback_cues.dart`),
the same call that plays the haptics (`docs/haptics.md`). An incoming event
earns a sound exactly when it earns a haptic: `Haptics.incomingCue` decides
(not your own echo, not an edit, synced, fresh within 30 s, timeline open,
app in the foreground, a reaction only to your own message), and incoming
sounds share the 1 s throttle of incoming haptics, each with its own
clock. Sends and reactions you pick are never throttled.

## Reactions

`reactionSoundFor` (`lib/utils/ui_sounds.dart`) maps the key of an `m.reaction`.
The six standard iMessage tapbacks each have a sound; every other key gets
`reaction_generic`. Bridged iMessage tapbacks reach Seam as ordinary
`m.reaction` events whose key is the tapback's emoji (the bridge's choice of
emoji and spelling was not checked on a live bridge, so the table lists the
variants a bridge or another client may plausibly send).

| Sound | Keys |
|---|---|
| `reaction_heart` | ❤️ ❤ ♥️ ♥ |
| `reaction_thumbs_up` | 👍 in any skin tone |
| `reaction_thumbs_down` | 👎 in any skin tone |
| `reaction_haha` | 😂 🤣 |
| `reaction_emphasis` | ‼️ ‼ ❗ ❕ `!!` `!` |
| `reaction_question` | ❓ ❔ `?` `？` |
| `reaction_generic` | anything else |

The emoji variation selectors (U+FE0E, U+FE0F) and the skin tone modifiers
(U+1F3FB to U+1F3FF) are ignored, and the key is trimmed, before matching.

## How the in-app clips play

`UiSounds` (`lib/utils/ui_sounds.dart`) plays them with `just_audio`, one
player per clip, all loaded when the first chat opens (`warmUp`), so playing is
a seek and a play. Clips overlap freely; the same clip again restarts. The
files are 44.1 kHz mono 16-bit WAV in `assets/sounds/ui/`, 340 kB in all, kept
uncompressed because that is small and avoids decoding.

- Phones only (Android and iOS), only while the app is in the foreground, and
  not when Settings > Chat > Sounds is off (`AppSettings.uiSounds`, default on).
- Android: audio attributes usage `NOTIFICATION_EVENT`, content type
  `SONIFICATION`, and the players never take audio focus (no focus request, no
  session activation), so music keeps playing at full volume. The usage puts
  the sound on the notification stream, which follows the ringer mode and Do
  Not Disturb. A phone on silent or vibrate plays nothing.
- iOS: the audio session is not touched, so the system default applies and the
  silent switch mutes the clips. Whether that default pauses music from
  another app has not been tried.

## Notification sound

Android fixes a notification channel's sound when the channel is created and
ignores the notification's own sound from Android 8. Seam posts each
conversation on its own channel, so:

- Conversation channels have the id `seam_msg_<conversation>`
  (`AndroidConversationNotifications.channelIdOf`) and are created natively
  with the sound `res/raw/new_message.wav` and the notification audio
  attributes. Their old ids, the bare conversation id, had the system default
  sound and cannot be changed.
- When an old channel exists, the new channel takes over its importance (a chat
  muted in Android's settings stays muted) and the old one is deleted, so
  Settings does not list the chat twice. Other settings of the old channel,
  such as a custom sound, are not carried over.
- Android's channel settings stay in charge: a sound the user picks on a
  channel is kept, because an existing channel is never recreated.
- Not changed: the parent channel `fluffychat_push` (the group summary, which
  is silent, and the fallback notification shown when a push could not be
  read, which keeps the system default sound).
- Below Android 8 the notification itself names the sound.

Reactions: the default push rules of a Matrix server do not notify for
`m.reaction` events (the spec's `.m.rule.reaction` rule; not checked against
Seam's server), so reactions normally make no notification, and the
notification code has no reaction path. Were a custom rule to notify one, it
would play `new_message` like any other event, because a channel plays one
sound. Per-type sounds would need a channel per reaction type for every
conversation, or a silent notification plus a clip played from the push
handler while the app is not running; neither is built.

Web uses `new_message.wav` for its own notification sound (`webNotificationSound`).
Linux uses the sound theme's `message-new-instant` and Windows its toast
default. On iOS the sound of a push is named by the push gateway; the file is
in the app bundle (`ios/Runner/new_message.wav`), but nothing sets it as the
sound of a notification yet.

## Licence

The clips in `assets/sounds/ui/`, and the copies of `new_message.wav` in
`android/app/src/main/res/raw/` and `ios/Runner/`, are original works made for
Seam, listed in `REUSE.toml` under the licence of the repository.
