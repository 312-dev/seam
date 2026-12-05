# Platform parity

Seam ships every user-facing feature on Android, iOS, macOS and Windows
(`CLAUDE.md`, Rules). Where a platform cannot do it the same way it gets the
closest native equivalent, or a row here saying what is missing, why, and who
owns it. This table covers what landed on `feat/integration2` in the week to
2026-12-01, read from the code at `a4c4a4372` plus `feat/platform-parity`.
Native iOS and macOS work lands on `feat/apple` first, which that read did not
cover; what seam-apple reports from there is in the iOS and macOS cells, each
saying where it lives and whether it was seen on the simulator or a device.
iOS and macOS detail, and the gaps found earlier, are in
`docs/apple/STATUS.md`.

Owners: **seam-apple** is the session that builds iOS and macOS on the Mac;
**Windows** is work on this repository's Windows runner, unassigned unless a
branch is named; **Grayson** marks a product decision that has to come first.

## Closest native equivalent

What each gap is measured against, per platform:

| Feature | Android | iOS | macOS | Windows |
|---|---|---|---|---|
| Sharing into Seam | the share sheet's own window over the app that shared (`ShareSheetActivity`) | a Share Extension that hands the share to the app, which shows the same sheet | a Share Extension, the same hand-off, the sheet as a dialog | a Share Target in the MSIX package; the sheet as a dialog in the main window |
| Suggested conversations in the system share UI | Direct Share shortcuts | `INSendMessageIntent` donations | the same donations, where the Share menu shows them | the share sheet's contacts row (contacts registered with the package) |
| Firm press peek | pressure from the touchscreen, a haptic that follows it | long press (Haptic Touch), Core Haptics | Force Touch on a trackpad, or a long press | right-click or hover opening the preview |
| Sending in the background | a foreground service (`dataSync`) | background time for the upload (`BGContinuedProcessingTask` on iOS 26 and later, `beginBackgroundTask` before), or a background `URLSession` if uploads move to native code | nothing: the process stays alive with no window | nothing: the process stays alive in the tray |
| Bubbles | the system's chat bubbles | none (no such system feature) | chat windows (built) | chat windows (built) |
| Launch | the splash screen, its icon handed to the Dart stitch loader | the launch screen, ideally matching the loader's first pose | none: desktop apps open a window | none: the window shows with its first frame |

## The table

"yes" means the feature reaches that platform as it reaches Android or
through the equivalent above. "n/a" means the platform has nothing to match.

| Feature | Android | iOS | macOS | Windows | Gap and owner |
|---|---|---|---|---|---|
| Share sheet v2: sharing into Seam opens New chat as a sheet (To field, recent chats, the picked chat's real page, composer) | yes, over the app that shared | yes, by hand-off: the extension saves the share to the app group and opens Seam, which shows the same sheet (`ShareSheetPage.presentInApp`); the sharing app is not visible above it. The extension is on `feat/apple`, the Dart side on `feat/integration2` | yes, by hand-off into a dialog in the main window, as on iOS: the AppKit extension is on `feat/apple`, the Dart side on `feat/integration2`. Open With is seen working; a share from another app is unverified (needs a signed build) | yes in the packaged build: a dialog in the main window; no in the direct download build | macOS: a share from another app, checked on a signed build, owner seam-apple. Windows direct download build: cannot be a share target (needs package identity); a package with external location would give it one, not planned |
| Suggested conversations in the system share UI | yes (Direct Share) | iOS conversation suggestions in the system share sheet: plumbing built, unverified on device, owner seam-apple | no | no | iOS: plumbing done on `feat/apple` 545ae8cc5: the share extension declares `INSendMessageIntent` and leaves the suggested conversation's room id in the app group, and Runner answers `takeShareTarget` once, which fills the sheet's To field; seen on the simulator with a planted room id. The device check is pending (Device checks, below); iOS may want sent messages donated, not just incoming (seam-apple). macOS: not assessed (seam-apple). Windows: the contacts row needs contacts registered with the package, Windows |
| Chat bubbles | yes | n/a | yes, as chat windows | yes, as chat windows | macOS rests on a private engine switch, checked by hand on each Flutter upgrade (`docs/apple/STATUS.md`) |
| Firm press peek with pressure and haptics | yes; a screen whose pressure does not vary peeks after the long hold, with the ramp during the hold | partial: peeks after a long hold, the ramp (`peekRamp` in `EffectHaptics.swift`, a Core Haptics pattern) rising over the hold's 600 ms and the heavy haptic at the peek; on a 3D Touch iPhone the press arms on pressure as on Android (item 5). The calls were seen on the simulator; unfelt on a device | partial on `feat/apple`: a click held on peeks after the long hold (`FirmPressGate.holdsPointerPresses`), as on an iPhone without 3D Touch; no Force Touch, as Flutter's macOS embedding reports no pressure; right-click opens the menu without the preview. Seen in the running app | partial: no peek with a mouse; right-click opens the menu without the preview; a touchscreen's long hold is unverified | iOS: the feel needs a device. macOS: Force Touch pressure needs a native bridge (item 5), seam-apple. Windows: a preview on right-click or hover is a design choice, Grayson, then Windows |
| Sending in the background (`SendingService`) | yes | yes: `SendKeepAlive` uses the native host on iOS too (`feat/integration2`), and `SendingTask.swift` on `feat/apple` holds a UIKit background task, plus a `BGContinuedProcessingTask` from iOS 26. The UIKit task was seen on the simulator; the continued task cannot run there. Tapping the system's progress UI opens nothing | yes, nothing needed | yes, nothing needed | iOS: a large upload surviving backgrounding needs a device (Device checks, below), seam-apple |
| Splash with the stitch animation | yes | partial: the launch screen is the loader's first pose (the mark at the same size and place, measured on the simulator in light and dark), then the Dart loader if loading takes over 300 ms; on the simulator the launch screen's cobalt is more saturated than the loader's | yes, nothing needed (Dart loader if slow) | yes, nothing needed (Dart loader if slow) | iOS: see on a physical iPhone whether the cobalt shifts too (item 6), seam-apple |
| Emoji picker from the composer's emoji button | the panel in the keyboard's place, where the chat offers stickers (the keyboard has the emoji) | as Android; a tablet showing two columns opens the popover | Seam's picker as a popover anchored to the button (`EmojiPopover`) | as macOS | Ctrl+Cmd+Space (macOS) and Win+. (Windows) still open the system pickers at the cursor; the systems provide those themselves |
| Voice message transcripts, on the device | yes (whisper, model downloaded on first use) | built on `feat/apple`: Apple's Speech framework, on-device recognition required, no model download; the language is the first preferred one the device recognizes offline, else the button says it cannot be transcribed here. Prompt, refusal and language messages seen on the simulator, which has no English speech model | built on `feat/apple`, the same code; a transcript seen on the Mac on 2026-12-02 | yes (whisper) | iOS: a transcript on a physical iPhone, seam-apple |
| Chat list width set with a handle on its edge with the chat card (column mode) | yes on a tablet showing two columns: the handle always shows, with a 48 dp target; n/a on a phone | as Android on an iPad; a trackpad's pointer also finds it as on a desktop | yes: the handle shows over the edge, with the resize cursor | yes, as macOS | Seen only in tests and renders; not yet on a tablet or an iPad |
| Network switcher dropdown in the chat app bar | yes | yes | yes | yes | |
| Menus with icons, 48 dp rows on phones and 44 dp on desktops | yes | yes | yes | yes | The Windows composer's right-click menu is a native Win32 menu by design |
| Link preview icons | yes | yes | yes | yes | |
| Link cards as iMessage draws them: a link on its own is a card with no bubble and no URL, a link with words is a text bubble and a card of its own, the card a neutral grey in light and dark, Copy link in the message menu | yes | yes | yes | yes | Shared Dart code (`LinkPreviewCard`, `Message`); seen in tests and renders, not yet on a device |
| Link card plays a page's own video file (`og:video` or `og:video:secure_url`, an MP4 or WebM by `og:video:type` or extension; Synapse passes the tag through) in place, in the app's video player (video_player): a play button over the homeserver's picture, and the file is fetched from its host only after the tap; a tap on the video pauses it, the bar under it seeks, and it pauses when scrolled out of view | built, unverified on a device | built, not compiled here | built, not compiled here | built (video_player_media_kit), unverified with a real page | Linux opens the link in the browser, as chat videos have no player there. No full-screen button for these yet; a device check of a real page with `og:video`, Windows runner and seam-apple |
| Link card plays a Spotify track, album, playlist or episode, or an Apple Music album, playlist or song, in place: a strip as tall as the provider's compact player (Spotify 152, Apple 175) with the homeserver's artwork, title and artist line and a play button, swapped for the provider's embed (open.spotify.com/embed, embed.music.apple.com) only after the tap. Out of view, Spotify's player gets the embed's `{command: 'pause'}` message; Apple's has no pause message, so it is unloaded and the strip comes back | built, unverified on a device, as the video row | built, not compiled here | built, not compiled here | no: the play button opens the link in the browser | as the video row; whether the pause message is honoured is unverified |
| Link card plays a YouTube or Vimeo video in place: a play button over the homeserver's thumbnail, and only after the tap the provider's player (youtube-nocookie.com, or player.vimeo.com with Do Not Track) in a web view (`InlineEmbedPlayer`, webview_flutter); it pauses when scrolled out of view and stops when the chat closes | built: the system WebView; the player's own full-screen button shows the video on a route of its own (the web view's custom view callbacks). Unverified on a device | built: WKWebView with inline playback, so it plays in the bubble; full screen is WebKit's own. Not compiled here | built: WKWebView; whether the players' full-screen buttons work in it is unknown. Not compiled here | no: the play button opens the link in the browser, as webview_flutter has no Windows implementation (Linux and web do the same) | Android: play, pause on scroll and full screen on a device, Windows runner with an emulator. iOS and macOS: compile and play check, seam-apple. Windows: an inline player needs a WebView2 package, not planned |
| Media auth refresh and Try again | yes | yes | yes | yes | |
| Messages sent in order (send queue), Queued, Cancel sending, retries in the order tapped | yes | yes | yes | yes | Shared Dart code; seen in tests and renders, not yet on a device |
| Push fallback with room names | yes | partial: the Notification Service Extension has its own room-name fallback; push only in builds with `SEAM_PUSH_GATEWAY_URL`; whether its placeholder is replaced after the next sync is being checked | n/a: notifications come from the running app's sync | n/a: as macOS | iOS: seam-apple is checking what happens to the placeholder today before calling it a gap; a push through the push gateway arrived on an iPhone on 2026-12-02 (Apple's sandbox) |
| Group avatars in New chat | yes | yes | yes | yes | |
| Contacts per bridge (bridge contact search) | yes | yes | yes | yes | |
| Phone contacts in New chat (the offer row, matching the address book) | yes | yes on `feat/apple` (`PhoneContacts.isSupported`): the same row and matching; iOS 18's limited access reads only the contacts shared; after a refusal (iOS asks once) or with access off in Settings there is no row. Seen on the simulator | no (`PhoneContacts.isSupported` leaves it out) | no, as macOS | macOS: the plugin builds there, not assessed, seam-apple. Windows: not assessed, Windows |
| Chat list search ignoring `#` | yes | yes | yes | yes | |
| Hardware keyboard Enter sends | yes, with its own switch | yes on `feat/apple`, with its own switch as on Android: a hardware keyboard's Return sends, Shift+Return is a new line, and the on-screen keyboard's Return follows Send on enter. Seen on the iPhone simulator with hardware key events; not yet on an iPad | yes (Enter sends, Shift+Enter is a new line) | yes, as macOS | iOS: see it on an iPad with a hardware keyboard, seam-apple |
| Image viewer open flight | yes | yes | yes, the desktop viewer's own flight | yes, as macOS | |
| Reactions keep the list at the bottom | yes | yes | yes | yes | |
| Add button: the attachment panel on phones, a menu on desktop and in two-column windows; Schedule message among its actions where the homeserver supports it; on a phone the actions are one row of stadium buttons that scrolls sideways | panel (a menu in a two-column window) | panel (a menu in a two-column window) | menu | menu | |
| Camera in the add button: one entry for a photo or a video | a sheet offers Photo and Video, then the system camera for it (image_picker) | yes on `feat/attach-row`: Apple's camera with its own Photo and Video switcher (`UIImagePickerController` through `capture` on the media picker channel); the microphone purpose string names the sound of videos. Built and seen on the simulator; a device with no camera answers `no_camera`, shown in a snackbar (tested, not reachable on the simulator, which reports a camera) | n/a: no camera entry | n/a: as macOS | iOS: take a photo and a video on a device, seam-apple. Android: see the sheet on a device, Android |
| Photo picker inside the attachment panel (`EmbeddedPhotoPicker`): picks stage as tiles while the panel stays open, unpicking removes the tile and removing a tile unpicks it; a tap on the handle or a swipe up on the handle or actions expands it, a swipe down shrinks it and then closes it, back closes it; the photos run under the gesture bar; no photo permission | yes where the system has the Embedded Photo Picker (Android 14 or newer with SDK extension 15), else the panel's buttons. A swipe on the photos expands or shrinks the panel too: the collapsed picker scrolls nothing and hands every vertical drag to the app, the expanded one a drag down from the top of its grid. Seen on API 35 extension 15 and API 36 emulators, and the buttons on an API 34 extension 7 one | yes on iOS 17 or newer: PHPicker inline with continuous selection, with the same tiles, unpicking both ways and expanding; no Photos permission. Seen on the simulators | n/a: a menu | n/a: a menu | Android and iOS: see it on a device |
| Photo send flow (picker with instant tiles) | yes | yes on `feat/apple`: `PHPickerViewController` answers the same channel, so tiles show at once and fill in as each copy finishes; a tile's thumbnail waits for its copy, as PHPicker gives nothing to read before. Seen on the simulator; an item that downloads from iCloud needs a device (Device checks, below) | partial: a file dialog, no camera row; videos go with their poster as thumbnail (`feat/apple`) | partial: a file dialog, no camera row | iOS: the iCloud download on a device, seam-apple. macOS: seam-apple. Windows camera: `CameraCaptureUI`, Windows |
| Location in picked photos and videos | always removed: the Photo Picker redacts location for an app without `ACCESS_MEDIA_LOCATION`, which Seam does not hold, and the picker has no option for it; this is Android's closest native equivalent | follows the picker's own Location option (Options, Include, Location; on by default): on, the file keeps its location; off, PHPicker hands over the file without it. Seam itself removes nothing. Seen on the simulator | n/a: a file dialog sends the file as it is | n/a: as macOS | |
| Media compression to 1080p30 | yes | yes | yes | partial: video only with `ffmpeg` on the `PATH`; otherwise a video over the limit is refused | Windows: transcode with Media Foundation (`Windows.Media.Transcoding.MediaTranscoder`) behind `PlatformMediaCompressor`, Windows |
| Notification taps open the chat | yes | yes on `feat/apple`: a tap on a push the extension delivered opens the right chat, and Reply and Mark as read work without opening the app; seen on the simulator with real APNs sandbox pushes, 2026-11-28. Not on `feat/integration2` | yes while Seam runs | yes while Seam runs; from a closed Seam (toast activator) unverified | iOS: Copy code and Mute buttons built (a `seam.code` category for a message with a one-time code); still to see on the simulator: the extension picking it for a real push, and Mute changing the push rule, seam-apple. Windows: check a tap that starts Seam, Windows |
| UI sounds | yes | yes | no | no | Phones only by decision (`docs/sounds.md`); the desktops' messaging apps play such sounds, Grayson |
| Message and effect haptics | yes | yes | n/a | n/a | |
| Video poster frames | yes | yes | yes on `feat/apple`: AVFoundation (`VideoPosterChannel.swift`); seen in the running app | yes | |
| App zoom | n/a | n/a | yes (Cmd) | yes (Ctrl) | |
| Desktop image viewer full screen | n/a | n/a | yes on `feat/apple`: the window's native full screen; Escape leaves it first. Seen in the running app | yes | |
| A big emoji with no bubble, its drawn edge at the bubble edge | yes (Noto Color Emoji, measured) | partial: no bubble and no side padding, but Apple Color Emoji's side bearing is not measured, so the glyph sits that far in | partial, as iOS | yes (Segoe UI Emoji, measured) | iOS, macOS: run `test/mockups/emoji_side_bearing_test.dart` on a Mac and add the 😂 numbers to `_emojiSideBearing` in `message_content.dart`, seam-apple |
| Spell check in the composer | yes | yes | yes on `feat/apple`: `NSSpellChecker` through `SpellCheckChannel.swift`; suggestions, Ignore and Add to dictionary lead the right-click menu. Seen in the running app | yes | |
| Photos in notifications | yes | yes on `feat/apple`: message photos are attached, decrypted for end-to-end encrypted rooms; seen on the simulator, where the thumbnail itself cannot be drawn | no | yes | iOS: the thumbnail needs a device (Device checks, below); macOS: seam-apple |
| Conversation notifications and shortcuts | yes | yes on `feat/apple`: pushes are communication notifications with the sender's avatar and the group's name (simulator), and the intent donated for them holds no message text; conversation suggestions as in the share UI row | no | partial: toasts with avatar or collage; Windows has no conversation shortcuts | macOS: `INSendMessageIntent` communication notifications, seam-apple |
| Data detectors, add to calendar | yes | yes (unverified in a chat) | yes | yes | |
| Android Auto | yes | no | n/a | n/a | CarPlay needs Apple's CarPlay messaging entitlement, Grayson, then seam-apple |

## Windows: built on `feat/platform-parity`

- **Share target.** `scripts/make_msix.dart` builds the MSIX through msix's
  build and pack steps and adds a `windows.shareTarget` extension in between
  (msix 3.18 cannot declare one): text, web links, bitmaps and files of any
  type, as Android accepts any type. When Seam is picked in the share sheet,
  Windows starts the packaged `fluffychat.exe`; the runner reads the share
  (`windows/runner/share_target.cpp`), reports it complete, and adds it to the
  arguments as `--shared-text=`, `--shared-link=`, `--shared-file=` and
  `--shared-unreadable`. A running Seam gets them forwarded like a `matrix:`
  link; a new one gets them as its own arguments. `WindowsActivation` hands
  them to the chat list, which opens the share sheet as a dialog
  (`ShareSheetPage.present`, 560 wide, 56 from the window's edges, Material 3's
  dialog limits), and a "Sent to" confirmation whose View opens the chat.
- **The direct download build cannot be a share target.** Windows lists only
  apps with package identity in the share sheet. A package with external
  location could give the installer build one; it is not planned.
- **Verified:** unit and widget tests (arguments, forwarding, the dialog, the
  chat list opening it, the manifest patch); the runner compiling; a package
  made with `scripts/make_msix.dart` passing `makeappx` and
  `scripts/check-windows-package.ps1 -Msix`; and Windows registering it with
  the share target among its extensions. **Not yet verified:** a real share
  into an installed test package. `scripts/check-windows-package.ps1
  -Installed` walks through it, and needs no other Seam running, because a
  second Seam forwards what it was started with to the first.

## iOS and macOS work list

For seam-apple. Self-contained: each item names what to build, what to reuse
and the constraints, and where it stands. Dart contracts are on
`feat/integration2`; native code belongs on `feat/apple`.

1. **macOS share extension.** Built; one check left. The native AppKit Share
   Extension `dev.threeonetwo.seam.share` (no Flutter in it: a second process
   must not open the encrypted database, and an extension has a tight memory
   cap) is on `feat/apple`. It copies each item into the app group
   `8MRX27GBLK.dev.threeonetwo.seam` (macOS uses the team-prefixed form,
   because the `group.` form needs a provisioning profile there) and opens
   Seam. `ShareIntake` in `macos/Runner` answers `receive_sharing_intent`'s
   channels, so Dart takes the iOS path: `ShareSheetPage.receivesFromExtension`
   covers iOS and macOS, and the chat list feeds the share into the desktop
   dialog through `presentInApp`. `CFBundleDocumentTypes` (rank Alternate) puts
   Seam in Open With, through the same path. Seen: Open With on the running
   app shows the dialog with the photo staged. Left: a share from another app,
   which an ad hoc build cannot test (macOS asks for access to other apps'
   data), so it waits for a signed build.
2. **iOS share suggestions on a device.** Plumbing done on `feat/apple`
   545ae8cc5 and seen on the simulator with a planted room id; the device
   check is pending (Device checks, below). Verify on a physical iPhone that
   the `INSendMessageIntent` donations put conversations in the share sheet
   and that picking one fills the To field
   (`AndroidDirectShare.takeTargetShortcutId` answers on iOS through the
   `chat.fluffy.fluffychat/share` channel). Donate sent messages too if iOS
   ranks by them.
3. **iOS share extension limits.** The extension runs under a memory cap of
   about 120 MB. It already streams by file URL on `feat/apple`: it copies
   files and decodes nothing, and 12 photos arrived as 12 files. Under
   re-check: the cap of 10 images, movies or files in the activation rule
   (`docs/apple/STATUS.md`, Share-to), which seam-apple believes the rule no
   longer has. Items offered only as data (vCard, pass) are not accepted.
4. **Background sending on iOS.** Built; one check left. `SendKeepAlive`
   (`lib/utils/send_keep_alive.dart`) gives iOS the same native host as
   Android (`_NativeSendingHost`), answering `chat.fluffy.fluffychat/sending`
   (`show` with `title`, `files`, `done`, `route`; `hide`). On `feat/apple`,
   `ios/Runner/SendingTask.swift` begins a UIKit background task on every iOS
   version and, from iOS 26, also submits a `BGContinuedProcessingTaskRequest`
   (`dev.threeonetwo.seam.sending`, listed in
   `BGTaskSchedulerPermittedIdentifiers`) with the title, and "done/files" as
   subtitle and progress; `hide` ends both. Taps on the progress UI are
   Android only (`listenForTaps`), since iOS's system UI has no tap route.
   Seen on the simulator: the UIKit task begins and ends with a send, and the
   continued request is submitted; the simulator cannot run it ("BGTaskScheduler
   is not available on this platform"), leaving the UIKit task's ~30 seconds.
   Left: a large video still uploading after the app is left, on a device
   (Device checks, below).
5. **Firm press peek.** iOS built on `feat/apple`: `EffectHaptics.swift`
   answers `peekRamp` (`from`, `durationMs`) with one Core Haptics continuous
   event whose intensity curve rises from `from` to the peek over
   `durationMs`, at Android's strengths (`PeekRamp.kt`), and `peekRampStop`
   stops it; `Haptics.chatPeekRamp` sends it on iOS too. Pressure: Flutter's
   iOS engine reports a touch's `UITouch.force` as its pressure and
   `maximumPossibleForce` as the top of its range
   (`FlutterViewController.mm`, `dispatchTouches`). A finger's force varies
   only on 3D Touch hardware (`UITraitCollection.forceTouchCapability`),
   which Apple left out from the iPhone XR and 11 on; of the iPhones that run
   iOS 17, only the XS and XS Max have it. Apple Pencil does report a
   varying force, but `FirmPressGate` reads pressure from touches only
   (`PointerDeviceKind.touch`), so a pencil never arms. On every other iPhone
   the press peeks after the long hold, and the ramp plays during the hold
   (Grayson's decision, 2026-12-02): `FirmPressGate.claimLongPress` sends
   `peekRamp` with `from` 0 and `durationMs` 600 (`extendedHold`) as the
   hold starts, `peekRampStop` when it is given up (lift, a move past the
   touch slop, a cancel, a second finger, the row going away) or just
   before the heavy haptic of the peek. This is shared Dart, so an Android
   screen whose pressure does not vary gets it too. Seen on the simulator
   through the channel: a 1.2 s hold on a chat row sent the ramp 0.53 s
   after touch-down and the stop 0.6 s later as the peek opened; a 0.8 s
   hold sent the stop at the lift. Not felt: haptics need a physical
   iPhone. macOS, on `feat/apple`: a mouse or trackpad click held on peeks
   after the long hold, as an iPhone without 3D Touch does
   (`FirmPressGate.holdsPointerPresses`, macOS only; Windows and phones
   unchanged). A Force Touch click cannot arm it: Flutter's macOS embedding
   fills no pressure in its pointer events (`FlutterViewController.mm`,
   `dispatchMouseEvent`, and nothing handles `NSEventTypePressure`), so
   mouse and trackpad presses reach Dart with a pressure range of 0. Pressure
   would need the runner to forward `pressureChange` events (stage and
   pressure) over a channel; not built. Seen in the running app: a 3 s
   click-hold on a chat row opened its peek with the menu, which stayed open
   after the release; a click on the scrim closed it with the chat
   unselected, and so does Escape (below).
6. **iOS launch.** The launch screen (`LaunchScreen.storyboard`, the 192 pt
   `LaunchImage` centred on cobalt) already shows the loader's first pose:
   `SeamStartup` puts `SeamStitchLoader` at 192 centred on cobalt in both
   appearances, starting on the logo pose. Measured on the iPhone simulator,
   light and dark: the mark's box is the same pixels in the last launch frame
   and the first loader frame (417,1142 to 802,1456 at 3x), and the shapes
   differ only in edge smoothing (36 white and 190 pale pixels). The colour
   does jump there: the launch frames show cobalt as (0, 92, 223) and the
   loader as (26, 90, 215), #1A5AD7. The cached launch snapshots
   (`Library/SplashBoard/Snapshots`) hold #1A5AD7's numbers tagged Display
   P3, so the system shows them as the more saturated P3 colour. Tagging the
   launch PNGs sRGB or Display P3, and giving the storyboard a Display P3
   colour, changed nothing, as the asset and storyboard compilers hand the
   launch screen sRGB either way. Whether a device does the same needs a
   physical iPhone (a screen recording of a cold start); no correction is
   made until then. The animated hand-off
   (`chat.fluffy.fluffychat/splash`, as `SplashHandoff.kt`) is not needed
   while the launch screen is still.
7. **iOS notifications.** Mostly done on `feat/apple`, seen on the simulator
   with real APNs sandbox pushes on 2026-11-28: tapping a push the extension
   delivered opens the right chat, Reply and Mark as read work without
   opening the app, message photos are attached (decrypted for end-to-end
   encrypted rooms; the thumbnail itself cannot be drawn on a simulator),
   and pushes are communication notifications with the sender's avatar and
   the group's name. Still open: whether the extension's placeholder is
   replaced after the next sync (check what happens today before calling it
   a gap), and seeing the extension give a real push with a one-time code its
   Copy code button (built, and seen with `simctl push`), and Mute change the
   room's push rule. The photo thumbnail needs a device (Device
   checks, below); a push through the push gateway arrived on an iPhone on
   2026-12-02, on Apple's sandbox route and, with a distribution-signed
   build, on the production route.
8. **iPad hardware keyboard Enter.** Built on `feat/apple`:
   `ComposerEnter.physicalKeyboardHasOwnSwitch` is true on Android and iOS,
   and the settings row follows it. iOS sends Flutter a key event only for a
   hardware key (a `UIPress`, keyed by its USB HID usage); the on-screen
   keyboard's Return is typed text, never a key event, so it cannot be taken
   for a physical Enter. A hardware Return the app leaves alone is typed by
   UIKit and becomes the field's text input action, which sends with Send on
   enter on, so the composer types that line break itself
   (`ComposerEnter.typesLineBreak`). Seen on the iPhone simulator with HID
   key events; still to see on an iPad.
9. **macOS gaps that are Dart or AppKit.** Done: chat windows, one
   `NSWindow` per chat behind `ChatWindows`' backend
   (`lib/utils/chat_windows/macos_backend.dart`), drawn by the main
   window's engine through the macOS twin of the API the Windows backend
   uses (`RegularWindowControllerMacOS`, `WindowingOwnerMacOS`). The
   engine's own switch for more views (`enableMultiView` in
   `FlutterEngine.mm`) asserts that no view exists yet, and Seam's main
   window is a `FlutterViewController` made in
   `MainFlutterWindow.awakeFromNib`, which every plugin reads as
   `registrar.view`. So the runner sets the field behind that switch
   directly (`macos/Runner/ChatWindowsChannel.swift`), and the main window
   stays as it is. Where the field is missing the Mac has no chat windows
   and nothing else changes. Done on
   `feat/apple`: viewer full screen, the window's native full screen
   through `macos/Runner/FullScreenChannel.swift` (`MacFullScreen` in Dart),
   which follows the window however it changes; Escape leaves full screen
   before it closes the viewer, and closing the viewer leaves only a full
   screen it entered. Seen in the running app. Video
   poster frames and the thumbnails of videos being sent, both through
   `VideoPoster`, whose frames `macos/Runner/VideoPosterChannel.swift`
   cuts with `AVAssetImageGenerator` (`chat.fluffy.fluffychat/video_poster`,
   `frame` with `path` and `positionMs`); seen in the running app. Spell
   check. Flutter's
   macOS embedding has no spell check service, so
   `macos/Runner/SpellCheckChannel.swift` answers
   `chat.fluffy.fluffychat/spell_check` with `NSSpellChecker` and
   `messageSpellCheckConfiguration` gives macOS `MacSpellCheckService`;
   the right-click menu leads with the suggestions, Ignore and Add to
   dictionary (`spellingButtonItems`). Seen in the running app.
10. **Photo picker on iOS.** Done on `feat/apple`:
    `ios/Runner/MediaPickerChannel.swift` answers
    `chat.fluffy.fluffychat/media_picker` as `MediaPickerBridge.kt` does,
    with `PHPickerViewController` (no photo library permission). Picks come
    back in the order chosen; each copy goes to `Library/Caches/picked/<id>/`
    and is deleted when its message is sent, its tile is removed, or the app
    next starts. Location follows the picker's own Location option (on by
    default): Seam copies what PHPicker hands over, which has no location
    when the option is off. HEIC, HEIF and RAW photos come as the JPEG
    PHPicker renders, and videos in their current format (HEVC stays HEVC).
    Seen on the simulator against the local test server: picks sent as
    messages in the order chosen, a 444 MB video copied without raising
    the app's footprint above what the open picker took, a photo and a
    video with GPS arriving with it with the option on and without it with
    the option off, and a finished copy deleted when its tile is removed. Still
    to see on a device: an item that downloads from iCloud, a Live Photo and
    a slow-motion video.

### Device checks

These need Grayson's iPhone:

- item 2, conversation suggestions in the share sheet;
- item 4, a large upload surviving backgrounding;
- item 7, a message photo's thumbnail in a push;
- item 10, a picked photo or video that downloads from iCloud (its tile's
  ring filling, and a failed download leaving a notice), a Live Photo and a
  slow-motion video.
