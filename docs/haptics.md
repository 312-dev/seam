# Haptics for messages

Seam feels sending, receiving and reacting to messages, modelled on iMessage.
The chat reports each event to `FeedbackCues` (`lib/utils/feedback_cues.dart`),
which plays it through `lib/utils/haptics.dart` (`Haptics.instance`) and
`lib/utils/ui_sounds.dart` (see `docs/sounds.md`). The
"Haptic feedback" switch in Settings > Chat (phones only, default on,
`AppSettings.hapticFeedback`) turns the haptics off; the sounds have their own
switch. Desktop and web do nothing.
Typing indicators and read receipts never produce a haptic.

## What iMessage does, and how well that is known

Apple publishes no per-event list of Messages haptics. Its guidance is
general: haptics should reinforce an action the user took or a meaningful
state change, and not be overused
([HIG, Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics)).
Everything below about Messages is therefore observation or user reports, and
the confidence is stated per row. Nothing here could be checked on an iPhone
from this machine.

| Event | What iMessage does | Confidence and source | Flutter call | iOS (Flutter) | Android (Flutter engine) |
|---|---|---|---|---|---|
| You send a message | A light tap as the bubble leaves. | Observed behaviour, no Apple source. | `lightImpact` | `UIImpactFeedbackGenerator` light | `VIRTUAL_KEY` |
| A message arrives while that chat is open | A soft tick with the in-app receive sound. A message arriving in another chat is the notification path, with the per-app text-tone haptic. | In-chat tick: observed, no Apple source. Notification haptic: documented as a Messages notification setting ([Apple Community](https://discussions.apple.com/thread/255116618), [iOS Hacker](https://ioshacker.com/how-to/enable-vibrations-for-messages-on-iphone)). | `selectionClick` | `UISelectionFeedbackGenerator` | `CLOCK_TICK` |
| Long press opens the Tapback menu | A firm tap as the menu opens. | Observed, no Apple source. Already in Seam before this change (`heavyImpact`). | `heavyImpact` | `UIImpactFeedbackGenerator` heavy | `CONTEXT_CLICK` |
| A firm press in the chat list rises towards its peek | One continuous vibration whose strength follows the press's progress, from barely felt (18 of 255) to moderate (140 of 255), ending as the peek's firm tap plays; its pace is the press's, faster the harder it is pressed. It stops at once when the progress stops rising (the press eases under the release level) and when the touch moves 36 dp away or off its row, lifts, is cancelled, meets a second finger or its row goes away; pressing on again starts it from the progress left. | Seam's choice; iOS's peek has no such build-up and there is no Apple source. The first version, low ticks, felt too clicky on a Pixel 10 Pro. | `Haptics.chatPeekRamp`, over the effect haptics channel (`peekRamp`, `peekRampStop`; waveform in `PeekRamp.kt`) | one continuous Core Haptics event at Android's strengths (18 to 140 of 255 as intensity), its rise an intensity curve (`EffectHaptics.swift`); plays where a press arms on pressure, which needs a 3D Touch iPhone, and on every other iPhone during the long hold (next row); unfelt on a device so far | one amplitude waveform of 20 ms steps, all on, sent again only when the press's pace moves its end by more than 40 ms (needs amplitude control, API 26+); without amplitude control, nothing |
| A long press in the chat list is held on towards its peek, where the screen reports no usable pressure (an iPhone without 3D Touch, an Android screen whose pressure does not vary) | The same vibration, from barely felt to moderate over the 600 ms the hold takes (`FirmPressGate.extendedHold`), ending as the peek's firm tap plays. It stops at once when the finger lifts or moves past the touch slop, the touch is cancelled, a second finger goes down on the row, or the row goes away. | Seam's choice (Grayson, 2026-12-02), so the hold builds to the peek as a firm press does. | `Haptics.chatPeekRamp` with `from` 0 and 600 ms, then `chatPeekRampStop` | as the row above | as the row above |
| A firm press opens a chat's peek in the chat list | The same firm tap as a Tapback menu opening. | Seam's choice, modelled on iOS's peek; no Apple source. | `heavyImpact` | `UIImpactFeedbackGenerator` heavy | `CONTEXT_CLICK` |
| You choose a Tapback | A tap as the Tapback lands on the bubble. | Observed, no Apple source. | `mediumImpact` | `UIImpactFeedbackGenerator` medium | `KEYBOARD_TAP` |
| Someone Tapbacks your message | A haptic tap with the notification. | [Macworld](https://www.macworld.com/article/2482686) says a new Tapback generates a notification and a haptic tap. In an open chat: assumed, same as a message. | `selectionClick`, same throttle as a received message | as above | `CLOCK_TICK` |
| Swipe to reply passes its threshold | A light tap at the point where letting go replies. | Observed, no Apple source. Already in Seam (`lightImpact`). | `lightImpact` | light | `VIRTUAL_KEY` |
| A long press on a chat's network button flips it to the other of two networks | Not an iMessage gesture. | Seam's choice, as a selection changing (the same tick a picker gives). | `selectionClick` (`Haptics.selectionFlipped`) | `UISelectionFeedbackGenerator` | `CLOCK_TICK` |
| Typing indicator | Nothing. | The user asked for none; no source reports one. | none | none | none |
| Read receipt, edit, redaction | Nothing. | No source reports one. | none | none | none |
| Message effects (slam, loud, invisible ink) | Their own haptic patterns. | Out of scope here: Seam's `EffectHaptics` plays these. | `EffectHaptics` | Core Haptics | vibrator compositions |
| Pull to refresh | Not used by Seam's chat. | Out of scope. | none | none | none |

The Flutter-to-Android mapping is in the engine's `PlatformPlugin.java`
([source](https://raw.githubusercontent.com/flutter/flutter/stable/engine/src/flutter/shell/platform/android/io/flutter/plugin/platform/PlatformPlugin.java)):
each call is one `view.performHapticFeedback(constant)` on the activity's
decor view, with no flags. The constants are documented in
[`HapticFeedbackConstants`](https://developer.android.com/reference/android/view/HapticFeedbackConstants).
The plain `HapticFeedback.vibrate` is `LONG_PRESS` and is not used. The
`successNotification`, `warningNotification` and `errorNotification` calls
need Android 11 (API 30) and are not used either.

## Android and the touch feedback setting

`performHapticFeedback` follows the system "touch feedback" switch
(`Settings.System.HAPTIC_FEEDBACK_ENABLED`) unless the caller passes
`FLAG_IGNORE_GLOBAL_SETTING`. Flutter passes no flags, and that flag is
deprecated since API 33 and honoured only for privileged apps from Android 13
([`HapticFeedbackConstants`](https://developer.android.com/reference/android/view/HapticFeedbackConstants)).
So on a phone with touch haptics turned off system-wide, `Haptics` is silent
even with Seam's own switch on, and Seam does not try to get around that. That
the default call honours the setting is inferred from the flag's documented
meaning and from how the framework treats it, not from a page that says so in
one sentence, and has not been tried on a device.

How each constant feels is up to the phone's vibrator and its vendor
tuning, so the same call can feel different from phone to phone.

## When an incoming event is felt

`Haptics.incomingCue` decides, and `ChatController._insert` asks it, through
`FeedbackCues.eventArrived`, for each event that joins the open chat's
timeline. The sounds follow the same decision and the same throttle (see
`docs/sounds.md`). An event earns a cue only when all
of these hold:

- the timeline has finished opening, and the app is in the foreground (so
  neither the first load nor backfill buzzes);
- the sender is not the signed-in user (no echo of your own send);
- the event is synced, not redacted, and not an edit;
- its server timestamp is within `Haptics.freshness` (30 s), so history and a
  catch-up after the app was away stay quiet;
- it is a message or sticker, or a reaction whose target message is in the
  loaded timeline and is the user's own.

Messages and reactions then share one throttle, `Haptics.incomingInterval`
(1 s), so a busy group is felt once a second at most. Sends are not
throttled. A send is felt once per `send()` (text, or the files and caption
together), once per GIF or image a keyboard inserts and once per voice
message, at the moment the message is handed to
the send queue.

## Not covered

Sends from the share sheet, the location dialog, the file dialog and the
keyboard's inserted content do not play the send haptic yet. Messages in a
different chat than the open one are the notification's business, not this
service's.
