# Seam on iOS and macOS: status

Branch `feat/apple`, cut from `feat/integration2`. Work tree: `~/Repos/seam-apple` on
Graysons-MacBook-Pro. Goal: iOS (built against the iOS 27 SDK) and macOS at feature parity with
Android and Windows, then kept there as features land.

## Build environment

| Item | Value |
|---|---|
| Xcode | 27.0 (27A266a), iOS 27.0 simulator runtime |
| Flutter | 3.50.1 through `fvm` (`.fvmrc`); run as `fvm flutter ...` |
| rsync | put `/usr/bin` first on `PATH`: Flutter's SwiftPM plugin copy fails with Homebrew rsync 3.4.4 (`mkdir ... SourcePackages ... No such file or directory`) |
| Signing | no identities on the Mac yet. iOS: simulator only. macOS: `FLUTTER_XCODE_CODE_SIGN_IDENTITY=- FLUTTER_XCODE_DEVELOPMENT_TEAM= FLUTTER_XCODE_CODE_SIGN_ENTITLEMENTS=<copy of DebugProfile.entitlements without keychain-access-groups>` in front of `fvm flutter build macos --debug` (that entitlement needs a development certificate). The override applies to every target, the `Seam Share` extension included, so the copy keeps `com.apple.security.application-groups` |
| Native tools | `brew install cmake ninja` (webcrypto's build hook); `rustup target add aarch64-apple-ios aarch64-apple-ios-sim` (vodozemac) |
| One build at a time | iOS and macOS builds share `.dart_tool` and the Swift package state; running both at once fails with unrelated errors |
| Test account | a throwaway Synapse in a container on the Mac, `seam-test-synapse`, listening on `127.0.0.1:8008` only, data and the two test users' fixture passwords in `~/.cache/seam-apple/synapse` (`alice`, `bob`; `seed.py` has bob open a chat with alice and send messages). Sign in on the simulator with server `http://localhost:8008`. No bridges, so merged contacts and network colours are not covered |
| Driving the app | build with `--dart-define=SEAM_DEV_CONTROL=true` and use `tools/devctl/devctl.py` with `DEVCTL_FILE` pointing at the app's `devctl.json` (docs/dev-control.md). The simulator is headless and `screencapture` has no Screen Recording permission over ssh, so this is also how macOS screenshots are taken |
| Git | the Mac has no GitHub credentials: commit here, fetch from the laptop over ssh, push there |

## Phases

1. **Builds and runs.** First iOS simulator and macOS debug builds; fix what fails.
2. **Identity.** Bundle ids `dev.threeonetwo.seam` (+ `.share`, `.nse`), app group
   `group.dev.threeonetwo.seam`, team `8MRX27GBLK`, Firebase plist and FluffyChat fastlane removed,
   purpose strings, icons, URL schemes, export compliance flag.
3. **Push and notifications.** APNs token channel, pusher registration, Notification Service
   Extension (decrypt, attach media, communication notifications with sender avatars and group
   images), actions (reply, mark read, copy code).
4. **Native conventions.** Data detectors, haptics for the peek and effects, share sheet and
   share extension, photo picker, Dynamic Type, macOS menu bar, Dock badge, window behaviour.
5. **Parity sweep.** Walk every feature in the gap table on a simulator and on the Mac;
   screenshots at each milestone.
6. **Maintenance.** Merge `feat/integration2` regularly; each new Android/Windows feature gets an
   Apple row in the gap table.

## Open decisions

- Push delivery (gateway). Asked 2026-11-27; native work assumes a Sygnal gateway with an APNs key.

## Gap table

From a read of the code at `7df544eb1` (nothing here is verified on a device unless the Log says
so). "Gate" is the Dart platform check that keeps the feature off Apple platforms today.

### Build blockers found on the first builds

| Blocker | Fix on this branch |
|---|---|
| `opus_codec_ios` / `_macos` keep `opus.xcframework` outside their Swift package | vendored under `third_party/`, framework moved inside the package |
| No `ios/Podfile`; Flutter's template names a `RunnerTests` target that does not exist | committed `ios/Podfile` |
| `ffmpeg_kit_flutter_new_min` (through `whisper_ggml`) has no arm64 simulator slice | vendored Android only under `third_party/` |
| `webcrypto` does not link for the x86_64 simulator | `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64` in `ios/Flutter/*.xcconfig` |
| Runner at iOS 15.0 while Swift packages need 15.6, extension at 18.5 | all iOS targets at 17.0 |
| No `macos/Podfile`; the pub.dev `opus_codec_macos` framework lost its `Versions/Current` links | committed `macos/Podfile`; framework rebuilt as a versioned bundle in `third_party/` |

### Absent on Apple platforms, native work needed

| Area | Android / Windows today | iOS today | macOS today | Apple route |
|---|---|---|---|---|
| Push delivery | UnifiedPush | **seen on the simulator**: `ApnsTokenChannel.swift` gets a real APNs sandbox token (80 bytes there, so the pushkey is 160 hex characters), `setupApplePush` registers the pusher as `dev.threeonetwo.seam.ios-sandbox.<device>` (production: `.ios.<device>`), and a push sent to Apple's sandbox with the Seam sandbox key arrives. Needs `--dart-define=SEAM_PUSH_GATEWAY_URL=...`; the gateway (a Cloudflare Worker, `~/repos/seam-push` on the laptop) is live at `push.seam.312.dev`, and on 2026-12-02 a push went homeserver to gateway to Apple's sandbox to an iPhone 15 Pro. Not tried with the production key. The system asks to allow notifications when push is set up for the first signed-in account (`requestAppleNotificationPermission` in `lib/utils/notification_permission.dart`), before the token is asked for; the plugin is initialized at start without asking | none (local only); the system asks to allow notifications after an account's first sync, so not before sign-in | APNs token channel, `setupPusher` to the gateway |
| Notification content | `MessagingStyle`, `Person`, sender icons | **seen on the simulator**: for a real APNs push the extension shows the chat name and the message text, for a plain event and for a megolm-encrypted one (decrypted with `ios/seam_nse_crypto` from the app's database). It reads `event_id`, `room_id`, `unread_count` and `client_name` from the payload. A message whose megolm session the app has not synced yet keeps the placeholder text. Shown as a communication notification (`INSendMessageIntent`): the sender's picture, or an initial on a colour when there is none, with the Seam icon as a badge; seen for a one-to-one chat, for a sender with a real picture (the extension fetches a thumbnail from the homeserver when the app has not cached one), and for a named group (sender, then the group's name). The intent, which is donated and can be kept in the system's suggestions store, carries the sender, the chat and its picture but no message text (`content` is nil); the banner's text is the notification content's own body, which `updating(from:)` keeps. A room with no name and one other person shows as that person. An image message or sticker carries its picture as an attachment, an encrypted one decrypted in the extension (AES-256-CTR, hash checked): **half seen**. The system took the attachment for a plain and for an encrypted picture, and the stored file of the encrypted one is byte for byte the original, but this simulator draws no thumbnail (its QuickLook agent refuses the system's own request: `Invalid type identifier com.apple.private.quicklook.notification`), so how the picture looks in the banner needs a physical iPhone. Not yet seen: a group with a picture of its own, a physical device | plain text while a window is open | macOS: the same styling for local notifications |
| Notification actions | reply, mark read, mute, copy code | **iPhone, mostly seen on the simulator**: a message push carries Reply (typed in the notification), Mark as read and Mute; a push whose message holds a one-time code carries Copy code, Reply and Mark as read instead, as on Android. None opens the app. The extension gives a push the `seam.message` category, or `seam.code` once the decrypted message holds a code (`OneTimeCode.swift`, a port of `findOneTimeCode` with the conditions of `oneTimeCodeOf`), and the notifications plugin's own keys, so the plugin routes a tap or a button to `notificationTap` like on Android; a code travels as the payload's fourth field (`FluffyChatPushPayload.code`). The categories are `darwinNotificationCategories` in `lib/utils/push_helper.dart`. Seen with real APNs sandbox pushes: tapping the banner opened its chat, a reply arrived as the signed-in user, and Mark as read moved the read marker. Seen with `simctl push` notifications that carry the plugin's keys: both button sets, and Copy code writing the code to the pasteboard and moving the read marker from the background engine, with the app suspended and with it not running. Not yet seen: the extension choosing `seam.code` for a real push, and Mute changing the room's push rule. | **written, half seen**: message notifications carry `seam.message` or, when `oneTimeCodeOf` finds a code, `seam.code`, with the same buttons as iPhone, and the system log shows macOS delivering each with its category. How the buttons look and whether they act is unseen: the screen cannot be captured over ssh, so it needs a look at the Mac. | `UNNotificationCategory`, `UNTextInputNotificationAction` |
| Photos in notifications | Android | none | none | `UNNotificationAttachment` from the extension |
| Group collage icon | Android shortcut icon, Windows toast | room avatar only | none | collage rendered for the intent's `INImage` |
| Conversation shortcuts, direct share | Android | **half built**: the share extension declares `INSendMessageIntent` and hands the suggested conversation's room ID to the app (`ShareTarget` in the app group's defaults, taken once over the `chat.fluffy.fluffychat/share` channel), and the share sheet opens on that chat. Seen on the simulator with the room ID planted in the app group. Not seen: the system's share sheet offering a Seam conversation (the simulator shows no suggestions row), which needs a physical iPhone; Seam donates incoming messages only, and outgoing ones may be needed before iOS suggests anything | none | iOS: confirm suggestions on a device, donate sent messages if needed |
| Unread badge | Windows taskbar | extension sets it | **seen**: against the local test server the Dock badge read `1` with one unread chat and cleared when the chat was read from another session (`_updateTaskbarBadge` in `lib/widgets/matrix.dart`) | `NSApp.dockTile.badgeLabel` from sync |
| Effect haptics | `effect_haptics.dart` (Android channel) | **built**: `ios/Runner/EffectHaptics.swift` answers the same channel; not yet felt on a device | n/a | Core Haptics patterns behind the same channel |
| Firm press ramp | `PeekRamp.kt`: a vibration that builds while a firm press rises to its peek | **built, not felt**: `EffectHaptics.swift` answers `peekRamp` and `peekRampStop` with one continuous Core Haptics event under a rising intensity curve. A 3D Touch iPhone (XS, XS Max) arms on pressure and gets it as Android does; other iPhones peek after a long hold and get it over the hold (`from` 0, 600 ms, stopped when the hold is given up). The calls were seen on the simulator through the channel; the simulator has no haptics, so nothing plays there | **seen**: a click held on peeks after the long hold, with no haptic (none on a Mac); Force Touch pressure does not reach Flutter, see platform-parity item 5 | device check of the feel |
| Voice transcripts | whisper (`isAndroid \|\| isWindows`) | **built, half seen**: `SFSpeechRecognizer` with `requiresOnDeviceRecognition` (`ios/Runner/VoiceTranscription.swift`, channel `chat.fluffy.fluffychat/transcription`, Dart `apple_speech.dart`). Ogg Opus is decoded to 16 kHz WAV by the same libopus path whisper uses, and the file goes to the recognizer by URL. The language is the first of the user's preferred languages the device recognizes without a network; with none, or when the on-device model cannot load, the button says the language cannot be transcribed on the device, never a server fallback. No model download dialog. Permission is asked at the first transcript; after a refusal the button says where to allow it. Seen on the simulator: the button, the prompt, the refusal message, the language message (only French preferred, and the simulator's missing English model, `kLSRErrorDomain` 300). A real transcript needs a physical iPhone | **seen on the Mac**: the same Swift file (the macOS project lists `../../ios/Runner/VoiceTranscription.swift`), `NSSpeechRecognitionUsageDescription` in `macos/Runner/Info.plist`, no entitlement (the sandboxed debug build reached the system prompt with none). Seen on the Mac on 2026-12-02: Show transcript under a 4 second voice message wrote "Please bring the blue notebook to the meeting on Thursday afternoon", the sentence that was spoken | none: `SpeechAnalyzer`/`SpeechTranscriber` (iOS and macOS 26) is a later option |
| Contacts import | Android | **seen on the simulator**: New chat offers the address book as on Android (`PhoneContacts.isSupported`), with `NSContactsUsageDescription`. Limited access (iOS 18 and later) counts as allowed and reads only the shared contacts; the system prompt is shown once, and once it was refused, or access is off in Settings, there is no offer row (the plugin reports `permanentlyDenied` or `restricted`, and a request would show nothing). Entries are matched on the device; a picked person's number or email goes to the user's bridges (`resolve_identifier`, `create_dm`), as on Android | hidden | macOS: `flutter_contacts` gate, not assessed |
| Spell check | Android and Windows bridges | Flutter default (`UITextChecker`) | **built, seen**: Flutter's macOS embedding has no spell check service (only iOS answers `flutter/spellcheck`), so `macos/Runner/SpellCheckChannel.swift` answers `chat.fluffy.fluffychat/spell_check` with `NSSpellChecker` (misspellings only, the languages set in System Settings) and `MacSpellCheckService` (`lib/utils/mac_spell_check.dart`) feeds the composer. Misspelled words get the red dotted underline; a right-click on one leads the menu with up to five suggestions, Ignore (this run of Seam) and Add to dictionary (`learnWord`, the user's dictionary every app shares) | none needed |
| Hardware keyboard Enter | Android: its own switch, Send on enter with a physical keyboard | **built, seen on the iPhone simulator**: the same switch (`ComposerEnter.physicalKeyboardHasOwnSwitch`); a hardware Return sends, Shift+Return starts a line, the on-screen keyboard's Return follows Send on enter. With Send on enter on and the hardware switch off, the composer types the line break itself, since UIKit would turn the Return into the send action (`ComposerEnter.typesLineBreak`). Not seen on an iPad | Enter sends, Shift+Enter a new line | none needed |
| Context menus | Windows native menu | Flutter menu | Flutter menu | `SystemContextMenu` on iOS, `NSMenu` on macOS |
| Chat windows | Windows | n/a | **built**: `lib/utils/chat_windows/macos_backend.dart`, `macos/Runner/ChatWindowsChannel.swift`; see the Flutter upgrade check below | |
| Stay running, launch at login | Windows tray | n/a | quits with the last window | keep running after close, `SMAppService`, `NSStatusItem` |
| Menu bar | n/a | n/a | **built**: `lib/widgets/mac_menu_bar.dart` (Settings, New chat, New group, Edit commands, Chats, Window); signed in, Settings, New chat, New group and Chats each went to their route when clicked through accessibility; File/Edit/View/Window/Undo/Redo titles are English only | `PlatformMenuBar` |
| Title bar with search | `WindowsChrome` | n/a | **built, without the search**: no title bar strip; the content fills the window and the window buttons float over its top left corner (`WindowChromeChannel.swift`, `MacWindowChrome`, `MacTitleBarInset`) | unified `NSToolbar` title bar |
| Data detectors | Android `TextClassifier`, Windows Seam's own (`lib/utils/data_detectors`, branch `feat/data-detectors-v3`) | **built**: `ios/Runner/DataDetectors.swift` answers `chat.fluffy.fluffychat/data_detectors` with `NSDataDetector` (Maps, Call, FaceTime, Create Event, Show in Calendar); seen in a chat on the simulator: address, date, phone and flight are underlined, the tap menu lists Create Event and Show in Calendar before Seam's Copy, and Create Event opens the system sheet on the right day and hour. Call, FaceTime and Maps not exercised (the simulator has no phone). Relative dates resolve from today, titles are English, no icons | Seam's own Dart detector | `NSDataDetector` behind that channel (contract in `data_detector_platform.dart`) |
| Sending in the background | `SendingService`, a foreground service with a notification | **built, half seen**: `SendingTask` (ios/Runner/SendingTask.swift) answers the `chat.fluffy.fluffychat/sending` channel: a UIKit background task on every version, and from iOS 26 a continued processing task the system shows with "Sending 2 files" and its progress (identifier `<bundle id>.sending` in `BGTaskSchedulerPermittedIdentifiers`). Seen on the simulator: the UIKit task begins with a send and ends with it, and the continued request is submitted with the right title. Not seen: the continued task itself, which the simulator refuses ("BGTaskScheduler is not available on this platform"), so a large video outliving the app on screen needs a physical iPhone | nothing needed, the process keeps running | iOS: device check with a large video |
| Share-to | Android intents (`SEND`, `SEND_MULTIPLE`, any type) | **built**: Seam's own `ShareViewController` copies every attachment as a file into the app group's `SharedItems` folder and a `SUBQUERY` activation rule takes any number of data, link or text items. Seen on the simulator against the local test server: 12 photos from Photos list Seam, are staged on the New chat screen, and arrive on the server as 12 `m.image` messages. What is shared opens in the share sheet Android shows (`ShareSheetPage.presentInApp`): To field, recent chats, the picked chat's own page and composer, then a Sent to / View confirmation; seen with one photo sent to a chat. It opens in Seam, over the page Seam is on, so the app that shared is not visible above it as on Android. Not yet seen: a contact card or pass, slow-motion video, a physical device | **built, app side seen in part**: the `Seam Share` extension (`macos/Seam Share/`, AppKit, no Flutter) takes the same data, link and text items, copies each into a folder of its own under the app group `8MRX27GBLK.dev.threeonetwo.seam` (`SharedItems/<time>-<uuid>/`, list in `Share.json`) and opens the app that embeds it with `ShareMedia-dev.threeonetwo.seam:share`. `Runner/ShareIntake.swift` answers the receive_sharing_intent channels, so Dart takes the share exactly as on iOS (`ShareSheetPage.receivesFromExtension`) and shows the sheet as the desktop dialog `ShareSheetPage.present` draws. Files opened with Seam from Finder's Open With (`CFBundleDocumentTypes`, rank Alternate: images, movies, audio, PDF, any data) go the same way, from where they are. Seen: the extension builds into `Seam.app/Contents/PlugIns`, the system registers it, and once enabled in System Settings (Login Items & Extensions, Sharing) AppKit offers Seam for a link, text and a file. Opening a PNG with the running app (`open -a Seam.app file.png`, as Open With does) showed the desktop dialog with the photo staged, through `ShareIntake` and the plugin channels. Ad hoc builds: macOS refuses the group container to an app with no team ID ("Group containers identifiers should be prefixed by requestor's team ID") and asks the user "would like to access data from other apps" instead, so an unattended share was not run. Not yet seen: a share from Finder, Safari, Photos or Preview reaching the sheet; a signed build | macOS: see a share and an Open With end to end in a signed build |
| Push settings row | UnifiedPush distributors | hidden | hidden | APNs status row |
| Photo picker with instant tiles | `MediaPickerBridge.kt`: the Photo Picker answers at once, then thumbnails and copies each item while its tile shows | **seen on the simulator**: `ios/Runner/MediaPickerChannel.swift` answers the same channel with `PHPickerViewController` (no photo library permission, no prompt; nothing for Seam in the simulator's TCC database afterwards). Picks come back in the order chosen; each copy goes to `Library/Caches/picked/<id>/` and is deleted after its message is sent, when its tile is removed, and at the next start. A tile's thumbnail is made from its copy (PHPicker gives nothing to read before), so a tile shows a plain icon and its ring until then. Location follows the picker's Location option (Options in the Sort and Filter menu, on by default): Seam copies the file PHPicker writes, which keeps its location with the option on and has none with it off (Android's picker always redacts it, having no such option). HEIC, HEIF and RAW come as PHPicker's JPEG; videos in their current format. The same Options sheet offers a Format (Automatic, Current, Most Compatible) and showed Automatic chosen although Seam asks for `.current`; an HEVC video still arrived as HEVC, and what another choice there changes was not tried. Not yet seen: an iCloud download, a Live Photo, a slow-motion video, swipe-down dismissal (the test driver's drags did not close the sheet) | file dialog (image_picker) | iOS: the device checks |
| Launch screen | Android 12+ splash icon handed to the stitch loader (`SplashHandoff.kt`) | **matches in shape, colour unconfirmed**: the 192 pt mark on cobalt is the loader's first pose to the pixel on the simulator, light and dark, but the simulator shows the launch screen's cobalt as (0, 92, 223) against the loader's (26, 90, 215): its launch snapshots carry sRGB numbers tagged Display P3 | n/a | see a cold start on a physical iPhone before correcting the colour |

### Present through a fallback, below parity

Gallery picker and camera (macOS is file picker only),
plain `HapticFeedback` calls (fine on iOS, nothing on macOS), macOS keychain access group is empty
in both entitlements files.

### Checked on the first run

`loadDynamicPrimaryColor()` does not stop startup on iOS: the app reaches the intro screen on the
iOS 27 simulator (2026-11-27). No change made there.

### No gap (platform-neutral Dart)

Merged contacts, network bubble colours, effect visuals and replay, chat peek, search, chat list,
reply thumbnails, link previews, stitch loader, settings, About dialog, emoticons, mentions as bold names,
typing indicators, read status, app lock, one-time-code detection.

## Log

- 2026-11-27: repo cloned, Flutter 3.47.9 installed. First green iOS simulator build and first
  green macOS debug build; app launches on the iPhone 18 Pro simulator (iOS 27.0). Seam identity
  applied to both projects. `feat/integration2` @ 4a52f278c (calls removed) and `feat/dev-control`
  merged in.

- 2026-11-27 (later): `feat/integration2` @ 587616abb merged. APNs token channel, Core Haptics
  effect haptics, Seam icons and launch screen, megolm decryption in the notification extension.
  All compile; none of the four has run with a signed-in account or on a device.

- 2026-11-27 (night): macOS menu bar and Dock badge wiring; macOS debug build green. `dart analyze`
  cannot run here: the `dart_code_linter` analyzer plugin fails to resolve (`version "latest"`).

- 2026-11-28 (overnight): iOS data detectors (`NSDataDetector` behind the shared channel), Seam's own
  share extension (12 photos from Photos arrive as 12 files), pusher app ids per APNs environment
  (`dev.threeonetwo.seam.ios` and `.ios-sandbox`), and the layered icon `ios/Runner/AppIcon.icon`
  (Icon Composer format: `brand/apple/icon-composer` layers at scale 1024/432 on a cobalt fill,
  dark and tinted left to the system). The iOS 27 simulator Home Screen shows the layered icon; the
  flat `AppIcon.appiconset` stays as the icon for iOS 17 and 18. Simulator taps and screenshots of
  other apps come from a scripted XCUITest driver kept outside the repo
  (`~/.cache/seam-apple/uidriver`).

- 2026-11-28 (overnight): privacy manifests `ios/Runner/PrivacyInfo.xcprivacy` and
  `ios/Seam Share/PrivacyInfo.xcprivacy`: no tracking, no collected data types, `UserDefaults`
  reasons CA92.1 (the app's own) and 1C8F.1 (the app group). The collected data answer must match
  the App Store privacy labels (stores session to confirm). macOS has none yet.

- 2026-11-28 (overnight): signed in on the simulator against a local test homeserver, which
  unblocked in-app checks without the store reviewer's account. Seen working there: sign-in with a
  password, chat list with unread count, data detectors and Create Event, 12 shared photos sent.
  Found on the way: the New chat screen's recent conversation rows carry no accessibility label
  (the driver could not find "Group with bob" by name; VoiceOver users likely cannot either).

- 2026-11-28 (overnight): Mac app signed in to the local test server as the second user (ad hoc
  signed, no keychain group). Menu items and Dock badge seen working. Emoji button: it reaches
  `TSMLaunchCharacterPalette`, which answers `okToLaunch: 0`; the system's own Edit > Emoji &
  Symbols gets the same refusal in this session, where another app (a KVM viewer) holds the front
  and Seam cannot be made frontmost over ssh. So the Character Viewer and the emoji landing in
  the composer still need a look at the Mac in person.

- 2026-11-28 (overnight): first real pushes. `simctl push` does not start the notification
  extension, so the test sends to Apple's sandbox API with the Seam sandbox key (through
  sandbroker) and the simulator's own APNs token. Found and fixed on the way: the extension only
  understood FluffyChat's gateway payload (`counts` and `devices` JSON strings) and fell back to
  "New message - open app to read"; Runner defines no `DEBUG` condition, so the APNs environment
  was reported as production on a simulator.

- 2026-11-28 morning: merged integration2 `af686eb4e`; both platforms build. iPhone pushes gained
  Reply and Mark as read, verified against the test server with real sandbox pushes.
  **Found and fixed:** the extension read the access token from the app's database and could not
  refresh it. On a server with refreshable tokens (Synapse's default lifetime is 5 minutes) the
  token has expired once the app has been in the background longer than that, the event fetch
  answers 401 "Access token has expired", and the push showed "New message - open app to read"
  (reproduced twice). The extension now refreshes an expired token itself and writes the new pair
  to the keychain record the SDK reads before its own refresh; both sides hold a file lock in the
  app group while refreshing (`lib/utils/session_refresh_lock.dart`). Seen: app 7 minutes in the
  background, push shows the text (server log: 401, refresh 200, event 200), app reopened still
  signed in and syncing. An account signed in through a homeserver's OIDC provider (matrix.org's MAS) is covered too: it
  refreshes at the provider's token endpoint, and the expired token there answers `M_UNKNOWN_TOKEN`
  with `soft_logout: false`, so a refresh is tried for any unknown token while a refresh token is
  held. Seen against a local Synapse with MAS 1.30 (`~/.cache/seam-apple/mas` on the MacBook, 2
  minute tokens): Seam signed in on the simulator through the MAS page as a second account, and
  after 160 seconds in the background a push showed the text (event 401, auth_metadata 200, token
  200 from the extension, event 200); the app reopened still signed in and syncing. Not seen:
  matrix.org itself.
- 2026-12-01: merged integration2 `c8c523276` then `8ffb52456`; both platforms build and the
  simulator reopens signed in. Sharing into Seam on iPhone now uses the share sheet (shared Dart on
  `feat/share-sheet-ios-shared`, four tests in `test/pages/share_sheet/share_sheet_page_test.dart`),
  with the suggested conversation passed from the extension to the To field. The push gateway is
  live at `push.seam.312.dev`; the route through it is not tested yet.
- 2026-12-02: signing and the first device run. An App Store Connect team key "Seam" (key id
  `3YN2LQJG2V`, vault item `seam-asc`) lets `xcodebuild -allowProvisioningUpdates` create the
  development certificate and the profiles; iPhone and Mac builds are development-signed, and the
  iPhone build has `aps-environment`, the app group and communication notifications. Signing has to
  run in the login session (a LaunchAgent in `gui/<uid>`), since an ssh session cannot reach the
  login keychain. On Grayson's iPhone 15 Pro a message sent on the test homeserver went homeserver
  to `push.seam.312.dev` to Apple's sandbox to the phone; the Notification Service Extension
  fetched the event and the system presented it with the message text. An Apple build needs
  `--dart-define=SEAM_PUSH_GATEWAY_URL=https://push.seam.312.dev/_matrix/push/v1/notify`, or it
  sets no pusher. The local network prompt had no reason text; `NSLocalNetworkUsageDescription`
  now gives one. Still for a device: share suggestions, a large upload after leaving the app, the
  photo in a push, the production APNs route (needs a TestFlight build).
- 2026-12-01: macOS share-to. A `Seam Share` share extension target in `macos/Runner.xcodeproj`
  (bundle id `dev.threeonetwo.seam.share`, display name Seam) and an app side in
  `Runner/ShareIntake.swift`; on macOS the chat list takes shares as on iOS and shows the share
  sheet in the desktop dialog (mockups in `build/share_sheet_built/mac-*.png`). Open With from
  Finder feeds the same channel. The app group is the team-prefixed form, which a signed Mac
  build can use without a provisioning profile naming it; the `group.` form iOS uses needs one
  on macOS.
  Measured: an ad hoc signed app or extension can carry either app group form
  (`8MRX27GBLK.dev.threeonetwo.seam` or `group.dev.threeonetwo.seam`) and a probe run from a shell
  writes to it, but launched normally containermanagerd rejects the request for want of a team ID
  and tccd prompts "Seam would like to access data from other apps"; the main thread waited on
  that prompt, so the container is read off it. The local entitlements override
  (`FLUTTER_XCODE_CODE_SIGN_ENTITLEMENTS`) applies to every target, the extension included, so the
  local copy carries the app group too. A new third-party share extension starts switched off:
  Seam is offered in the Share menu only after it is enabled (`pluginkit -e use -i
  dev.threeonetwo.seam.share`, or System Settings). A Finder folder is offered too (it is a file
  URL) and is skipped.
- 2026-12-01 (night): iPhone holds a background task while files send (`SendingTask`), and the
  Mac got its share extension and Open With (see Share-to). Device checks now waiting on signing:
  share suggestions, a large upload after leaving the app, the photo in a push, and the first push
  through `push.seam.312.dev`.
- 2026-12-01: Mute and Copy code on iPhone and Mac notifications, in a second category
  (`seam.code`) since Apple fixes a category's buttons. On the simulator Copy code wrote the
  pasteboard from the background engine without bringing the app forward, measured with
  `simctl pbpaste` with the app suspended and with it not running, so the button does not open
  the app. The Swift port of the code detector agrees with the 27 cases of
  `test/utils/one_time_code_test.dart` and with the Dart original on 120,000 generated texts.
- 2026-12-01 (late): a notification button pressed while the app was not running signed the
  account out. The app registered its isolate for button presses on Android only, so on iOS every
  press made a second client; a press that launched the app raced the app's own start, which failed
  on the locked database, and the SDK cleared the session. The app registers on iOS too and the
  handler waits for it (`mainIsolatePort`). Seen on the simulator with the app terminated: the
  press goes to the app's isolate, one client start per account, read marker moved. The simulator's
  first test account (alice) was signed out by the bug and has to be signed in again.
- 2026-12-02: a hardware keyboard's Return has its own switch on iPhone and iPad, as on Android.
  iOS gives Flutter key events only for hardware keys (`FlutterViewController` `pressesBegan`, the
  key's HID usage as its physical key); the on-screen Return arrives as typed text. On the
  simulator, driven with HID key events (`axe key 40`): Return sends with the defaults; with Send
  on enter on and the hardware switch off it sent before the fix (UIKit typed the line break and
  the composer's send action took it) and starts a new line after; the on-screen Return sends or
  starts a line as Send on enter says, whatever the hardware switch. No iPad run: the iPad
  simulators have no signed-in account.
- 2026-12-02: the firm press ramp on iPhone (`peekRamp` in `EffectHaptics.swift`). Flutter gives
  a touch `UITouch.force` as its pressure and `maximumPossibleForce` as its range, so only a 3D
  Touch iPhone reports a pressure that varies; elsewhere a press never arms and peeks after the
  long hold. Built and compiled; the pattern was built with the same code on macOS. Not felt:
  the simulator has no Taptic Engine and no force.
- 2026-12-02: the iPhone launch screen against the stitch loader's first frame, measured from
  `simctl io screenshot` bursts at launch (`~/.cache/seam-apple/shots/ls-*`): the mark is the same
  size and place in light and dark (the start screen is cobalt in both), but the launch frames'
  cobalt is (0, 92, 223) and the loader's (26, 90, 215). The SplashBoard snapshots hold (26, 90,
  215) tagged Display P3. Retagging the launch image and the storyboard colour did not change what
  reaches the snapshot; left as it was until a device shows whether it happens there.
- 2026-12-02: phone contacts in New chat on iPhone. Seen on the simulator: the offer row, the
  system prompt with Seam's purpose string, Select Contacts with two picked (New chat then lists
  only those two), Don't Allow (the row goes and stays gone), and full access. Found on the way:
  with access refused at the system level but not declined in the app, the row was shown and a
  tap did nothing, as iOS shows its prompt once; the row is now left out in that state.
- 2026-12-02: the donated `INSendMessageIntent` no longer carries the message text. Shown with
  real APNs sandbox pushes: with the intent's `content` set to a marker unlike the body, the banner
  still showed the body, and `updating(from:)` returned the content's own body for both the
  marker and a nil `content` (logged in the extension); with `content` nil the banner, sender
  picture, title and group name look as before (`~/.cache/seam-apple/shots/nb-*`). Whether iOS
  keeps the donation could not be seen: the simulator wrote nothing to its Biome interaction
  streams for either push.
- 2026-12-02: voice message transcripts on iPhone and Mac with Apple's Speech framework, on the
  device only. `SFSpeechRecognizer` because the targets are iOS 17 and macOS 12.2: the SDK declares
  `SpeechAnalyzer` and `SpeechTranscriber` for iOS and macOS 26 only (`anyAppleOS 26`), while
  `supportsOnDeviceRecognition` (iOS 13) and `requiresOnDeviceRecognition` (iOS 13, macOS 10.15)
  cover every supported version. Ogg Opus goes through the whisper path's `oggOpusToWav` (libopus,
  16 kHz mono) to a temporary WAV, read by `SFSpeechURLRecognitionRequest`. On the simulator: the
  button, the system prompt, the refusal message (its Settings path matches Settings), and the
  language message twice: with only French preferred (`supportsOnDeviceRecognition` false, so no
  request is made) and for English, where the recognizer claims on-device support but fails with
  `kLSRErrorDomain` 300 because the simulator has no `com.apple.speech.automaticspeechrecognition`
  assets (its `localspeechrecognition` log). `simctl privacy` has no speech service, so the
  permission was turned on through the Settings app. iOS's own prompt text says speech data is sent
  to Apple, whatever the request asks; Seam's purpose string follows it. A transcript itself needs
  a physical iPhone or the Mac prompt answered. A command-line harness on the Mac is attributed to
  the ssh session's `tailscaled` by TCC and was stopped at the prompt.
- 2026-12-02: the Mac's `emoji_palette` channel handler is gone: the composer's emoji button opens
  Seam's own popover (`EmojiPopover`), and Ctrl+Cmd+Space still opens the Character Viewer, which
  macOS provides itself. Seen on the Mac build: the popover's right edge at x 776, the emoji
  glyph's right edge (button 740 to 788, 24 dp glyph centred); Escape closes it, a click on the
  chat list closes it, a picked emoji lands in the composer and the popover stays open for more
  (`~/.cache/seam-apple/shots/mac-emoji-*`).
- 2026-12-02: the chat list's resize handle on the Mac (window 864 wide): from 380, a drag of
  -40 gave 340, -300 stopped at 300, +60 gave 360, +400 stopped at 396, the widest this window
  allows (`ChatListWidth.maxFor`: 864 - 80 rail - 8 inset - 380 for the card); 560 needs a window
  of 1028 or more, not tried. The width is stored (`chat.fluffy.chat_list_width` = 396) and
  the list came back at 396 after the app was quit and opened again (`mac-resize-after-restart.png`).
  Found on the way: with the card at 380 or narrower, the row of two Add to calendar chips under
  a message overflows (1.8 px at 380, 18 px at 396; `mac-resize-max.png`).
- 2026-12-02: the peek ramp plays during the long hold where pressure does not vary (every
  iPhone without 3D Touch, and such Android screens), from nothing over the hold's 600 ms, as
  Grayson decided. Seen on the simulator with a temporary log in the haptics channel handler: a
  1.2 s hold on a chat row sent `peekRamp` (`from` 0, `durationMs` 600) 0.53 s after touch-down
  and `peekRampStop` 0.6 s later as the peek opened; a 0.8 s hold sent the stop at the lift and
  left the chat selected, no peek. Not felt: no Taptic Engine in the simulator.
- 2026-12-02: the iPhone's gallery is `PHPickerViewController` behind the media picker channel
  (`MediaPickerChannel.swift`, platform-parity item 10). Seen on the simulator as carol in Book
  club: five picks (a HEIC and a JPEG photo with GPS, a photo rotated by EXIF, an H.264 `.mov`
  with a location and an HEVC `.mov`) showed as tiles in the order picked and arrived on the
  test server as five messages in that order: two `image/jpeg`, the rotated one as 4032x3024
  with its orientation tag, the videos with their own codecs, none carrying GPS; the copies were
  gone after the send. A JPEG's compressed image data is byte for byte the library's. A 444 MB
  HEVC video copied in 0.7 s with the app's footprint 406 MB before, 431 MB at most during and
  414 MB after; a 1.8 GB one removed while copying stopped within 20 ms and left nothing in
  `picked`. The picker's Cancel answers an empty pick (`pk-*` in `~/.cache/seam-apple/shots/`).
- 2026-12-02: picked media keeps or loses its location by the picker's own Location option, as
  Grayson decided, and Seam no longer removes it itself. Seen on the simulator: the option is on by
  default and stays as the user last set it. With it on, a JPEG, a HEIC (sent as JPEG) and a
  `.mov` with GPS arrived on the test server with their GPS (exiftool, ImageIO, AVAsset
  `com.apple.quicktime.location.ISO6709`); with it off, PHPicker handed over all three without
  GPS, keeping camera, date and an EXIF rotation. With the option off the system re-encodes a
  JPEG (162589 bytes became 232694, image data no longer the library's); with it on the copy is
  byte for byte the library's (`pk2-*` in `~/.cache/seam-apple/shots/`).

- 2026-12-02: spell check in the Mac composer (`NSSpellChecker`, platform-parity item 9). Seen in
  the running app as bob: "Ths is a smple tset of speling" underlined Ths, smple and tset in red
  dots (`speling` too after the next edit); a right-click on smple listed simple, smile, sample,
  ample (the same four `NSSpellChecker` gives a standalone probe), Ignore and Add to dictionary
  above Cut and Copy; sample replaced the word, and Ignore on tset dropped its underline
  (`m9-01` to `m9-04` in `~/.cache/seam-apple/shots/`). Add to dictionary was not pressed, so the
  Mac's user dictionary is untouched; it is covered by a test against the channel.

- 2026-12-02: video posters and sent videos' thumbnails on the Mac (`VideoPosterChannel.swift`,
  `AVAssetImageGenerator`, platform-parity item 9). Seen in the running app as bob: two videos
  alice sent with no thumbnail got posters, a JPEG 640x360 each in the app's `video_posters`
  cache; the one that opens on 0.8 s of black shows its test pattern's clock at 0.200 (the frame
  one second in), and a 0.5 s clip shows 0.400 (its last frame, as a position past the end
  reads). A video opened with Seam (`open -a`) showed its poster on the staged tile and arrived
  on the server with `thumbnail_url` and `thumbnail_info` 640x360 `image/jpeg`
  (`m9-10` to `m9-13` in `~/.cache/seam-apple/shots/`).

- 2026-12-02: opening a photo or video in the Mac viewer ended the app: the viewer drew
  Windows' own window buttons (`WindowButtons`), whose first `windowManager.isMaximized` call
  hit window_manager's macOS plugin before anything had set it up (`WindowManager.swift:60:
  Fatal error: Unexpectedly found nil`, in the app's log twice, on tapping a photo). Its move
  area (`WindowMoveArea`) would do the same on a drag. Both are Windows only now; on macOS
  the traffic lights and moving the window stay AppKit's.

- 2026-12-04: chat windows on the Mac (`feat/macos-chat-windows`). **On every Flutter upgrade,
  check by hand**: open a chat in its own window, open a second, close one. They rest on
  `FlutterEngine`'s private field `_multiViewEnabled` (3.47.9 and 3.50.1: read only where
  `addViewController` numbers a new view), which `ChatWindowsChannel.swift` sets through
  key-value coding because the public `enableMultiView` asserts that no view exists yet. A
  missing field is handled (no chat windows; `test/utils/chat_windows/macos_backend_test.dart`
  covers the Dart side); a field that stays but means something else is not detectable in code.
  Seen in a debug build, engine assertions on: opened from the chat's More menu, the chat
  list's context menu and a double-click on a row; a second window opens down and right of the
  first; choosing an open chat again brings its window forward, out of the Dock too; the close
  button removes window and view; chat details stay in the chat's window; Send a message on a
  member's profile, with the main window minimized, brought the main window back on that
  chat; full screen of a chat window and back; Quit with two windows open ended cleanly. That
  last-but-two step first ended the app (`window_manager/WindowManager.swift:60`, the shared
  redirect called `WindowsDesktop.showWindow()`); on macOS it now calls the runner. Open: the
  desktop viewer's bar overflows in a 480 point wide chat window. Not seen: the share sheet
  from a chat window, a release build.

- 2026-12-04: the Mac window has no title bar strip (`fix/macos-unified-titlebar`). The window
  is a full size content view with a transparent title bar and a hidden title
  (`WindowChromeChannel.swift`); it reports the height of the band the window buttons float in
  (32 points on macOS 26, 0 in full screen), and `MacTitleBarInset` adds that to the top padding
  of the app's `MediaQuery`, above the app zoom, so every page's header draws through the band
  and lays its row out below it, as under a phone's status bar. The desktop media viewer drops
  top padding for Windows' title bar, so its bar is placed below the band by hand. Seen in the
  running app, each from the window's own picture: chat list and chat in two columns, dark and
  light; a 420 point window on a chat, the chat list and Settings (the back button clear of the
  buttons); New chat; the viewer; full screen from the View menu (no band, content at the top
  edge) and back (band again). Dragging the band moved the window. A double-click on the band
  reaches the content view, not a title bar view, so the channel does what System Settings
  chooses for it (zoom when unset, seen zooming and restoring; Minimize and None not seen). Not
  seen: the app lock screen (a `Scaffold` with an `AppBar`, as Settings is), sign-in, macOS
  before 26, and Control-Command-F leaving full screen (my synthetic keystroke did nothing;
  the View menu item did).

- 2026-12-02: the media viewer's full screen on the Mac is the window's native full screen
  (`FullScreenChannel.swift`, `toggleFullScreen`; Dart `MacFullScreen`), platform-parity item 9.
  It follows the window however it changes (the green button, View > Enter Full Screen,
  Control-Command-F), Escape leaves full screen before it closes the viewer, as in Preview and
  QuickTime Player, and closing the viewer leaves only a full screen the viewer entered. Measured
  in the running app with `CGWindowListCopyWindowInfo`: F11 in the viewer took Seam's window
  from 864x752 at (324, 128) to 1512x949 at (0, 33) with the system's title bar strip above it;
  Escape brought it back to 864x752 with the viewer still open, and a second Escape closed the
  viewer; entering again and pressing Close left full screen as the viewer closed
  (`m9-21` to `m9-24`). The More menu's Full screen item is covered by widget tests only: a
  dev-control tap on the menu button did not open the menu. Control-Command-F and the green
  button were not pressed (no way to send them without a person at the Mac).

- 2026-12-02: a peek from a long press with a mouse or trackpad on the Mac (platform-parity
  item 5). Flutter's macOS embedding sends mouse and trackpad events with no pressure (engine
  3.47.9 source, `FlutterViewController.mm`), so Force Touch cannot arm a firm press; a click
  held on after the long press peeks, as on an iPhone without 3D Touch. Seen as bob: a 3 s
  click-hold on Dinner club opened its peek and menu (`m9-30`), still open after the release
  (`m9-31`); a click on the scrim closed it with the chat unselected (`m9-32`).

- 2026-12-02: tests pinned to macOS and iOS (`PlatformInfos.debugOperatingSystem`): the
  Cupertino push path shows one notification per message under the room's name, clears every
  shown message of a room read elsewhere through `getActiveNotifications` and leaves other
  rooms', and sets and removes the badge (`push_helper_test.dart`); `SendKeepAlive` drives the
  native host on Android and iOS and none on macOS and Windows (`send_keep_alive_test.dart`);
  `ShareSheetPage.receivesFromExtension` and `opensInApp` per platform
  (`share_sheet_platform_test.dart`). Each was broken once on purpose and went red. Found: the
  push path gives its Darwin details as `iOS:` only, so on macOS the plugin would show it with
  no category or thread; the Mac shows notifications from the running app's sync
  (`local_notifications_extension.dart`, which gives `macOS:`), and runs this path only to clear.

- 2026-12-02: the push path gives macOS its own Darwin details, the same category and thread as
  iOS, for a message and for the generic text (`push_helper.dart`); the plugin reads `macOS:` on
  a Mac and had found nothing there. Tests pinned to macOS went red first. The error
  notification in `client_manager.dart` sets only `iOS:` (a sound), with no category or thread;
  it is not a message notification and is left as it is.

- 2026-12-02: distribution. iOS 2.11.6 (3582), then (3635), went to TestFlight; 3635 is in the
  internal group "Internal" and, in the external group "Public" with a public link, was submitted
  to Beta App Review. The same archive, exported ad hoc and installed on an iPhone 15 Pro, set a
  pusher with the app id `dev.threeonetwo.seam.ios` and received a message push on Apple's
  production route: homeserver to `push.seam.312.dev` to APNs, and the Notification Service
  Extension delivered its content 0.2 s after the push arrived. The App Store record gained a
  macOS version, so iPhone and Mac share one record (universal purchase). A voice message was
  transcribed on the Mac. `flutter` on this Mac must be `fvm flutter`: Homebrew's own SDK is
  older than `.fvmrc` and breaks the kernel cache.
- 2026-12-02: Escape closes a chat peek on macOS, Windows and iOS (an iPad with a keyboard).
  The peek's Escape binding sat on a node set to `autofocus`, which takes the focus only where
  nothing in the scope has it, and the chat list's scope always did, so Escape went to the list;
  the peek now takes the focus when it opens (not on Android, where Back closes it and the
  search field's keyboard stays), and the list gets it back after. Tests pinned to those three
  platforms went red first. Seen as bob: a held click opened Dinner club's peek (`m9-40`), and
  Escape through dev control closed it (`m9-41`).

## Needs Grayson

1. Push gateway decision (asked).
2. A signing identity on the Mac (Xcode signed in to the 312.dev team, or development certificates
   made through the App Store Connect API): needed for the macOS keychain, any run on a real
   iPhone, push, and app groups on device. On the Mac it also lets the app and the `Seam Share`
   extension (`dev.threeonetwo.seam.share`, App ID shared with iOS) open their app group without
   the "access data from other apps" prompt.
3. An account to sign in with on the simulator and the Mac (the only test account is the store
   reviewer's `@seam-review:matrix.org`, which has no bridges).
