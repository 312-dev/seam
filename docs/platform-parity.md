# Platform parity

Seam ships every user-facing feature on Android, iOS, macOS and Windows
(`CLAUDE.md`, Rules). Where a platform cannot do it the same way it gets the
closest native equivalent, or a row here saying what is missing, why, and who
owns it. This table covers what landed on `feat/integration2` in the week to
2026-12-01, read from the code at `a4c4a4372` plus `feat/platform-parity`.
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
| Bubbles | the system's chat bubbles | none (no such system feature) | chat windows | chat windows (built) |
| Launch | the splash screen, its icon handed to the Dart stitch loader | the launch screen, ideally matching the loader's first pose | none: desktop apps open a window | none: the window shows with its first frame |

## The table

"yes" means the feature reaches that platform as it reaches Android or
through the equivalent above. "n/a" means the platform has nothing to match.

| Feature | Android | iOS | macOS | Windows | Gap and owner |
|---|---|---|---|---|---|
| Share sheet v2: sharing into Seam opens New chat as a sheet (To field, recent chats, the picked chat's real page, composer) | yes, over the app that shared | yes, by hand-off: the extension saves the share to the app group and opens Seam, which shows the same sheet (`ShareSheetPage.presentInApp`); the sharing app is not visible above it | no | yes in the packaged build: a dialog in the main window (`feat/platform-parity`); no in the direct download build | macOS: share extension in progress (native AppKit extension, same `presentInApp` flow in a desktop dialog), owner seam-apple. The dialog form is built: `ShareSheetPage.present` shows a dialog on every desktop, so macOS needs only the hand-off and `opensInApp`. Windows direct download build: cannot be a share target (needs package identity); a package with external location would give it one, not planned |
| Suggested conversations in the system share UI | yes (Direct Share) | iOS conversation suggestions in the system share sheet: plumbing built, unverified on device, owner seam-apple | no | no | iOS: built on `feat/apple` 545ae8cc5: the share extension declares `INSendMessageIntent` and leaves the suggested conversation's room id in the app group, and Runner answers `takeShareTarget` once, which fills the sheet's To field; seen on the simulator with a planted room id. Needs a physical iPhone; iOS may want sent messages donated, not just incoming (seam-apple). macOS: not assessed (seam-apple). Windows: the contacts row needs contacts registered with the package, Windows |
| Chat bubbles | yes | n/a | no chat windows | yes, as chat windows | macOS: one `NSWindow` per chat, seam-apple |
| Firm press peek with pressure and haptics | yes | partial: peeks after a long hold with a heavy haptic at the peek; no pressure ramp | partial: no peek with a mouse or trackpad; right-click opens the menu without the preview | partial: no peek with a mouse; right-click opens the menu without the preview; a touchscreen's long hold is unverified | iOS: answer `peekRamp` with Core Haptics, seam-apple. macOS: Force Touch, seam-apple. Windows: a preview on right-click or hover is a design choice, Grayson, then Windows |
| Sending in the background (`SendingService`) | yes | no: the foreground-task plugin does nothing on iOS (unverified on device) | yes, nothing needed | yes, nothing needed | iOS: background time for in-flight sends, seam-apple |
| Splash with the stitch animation | yes | partial: a static mark on cobalt, then the Dart loader if loading takes over 300 ms | yes, nothing needed (Dart loader if slow) | yes, nothing needed (Dart loader if slow) | iOS: launch screen matching the loader's first pose, seam-apple |
| Network switcher dropdown in the chat app bar | yes | yes | yes | yes | |
| Menus with icons, 48 dp rows on phones and 44 dp on desktops | yes | yes | yes | yes | The Windows composer's right-click menu is a native Win32 menu by design |
| Link preview icons | yes | yes | yes | yes | |
| Media auth refresh and Try again | yes | yes | yes | yes | |
| Push fallback with room names | yes | partial: the Notification Service Extension has its own room-name fallback; its placeholder is not replaced after a sync; push only in builds with `SEAM_PUSH_GATEWAY_URL` | n/a: notifications come from the running app's sync | n/a: as macOS | iOS: replace the placeholder after sync, seam-apple |
| Group avatars in New chat | yes | yes | yes | yes | |
| Contacts per bridge (bridge contact search) | yes | yes | yes | yes | |
| Chat list search ignoring `#` | yes | yes | yes | yes | |
| Hardware keyboard Enter sends | yes, with its own switch | partial: an iPad keyboard's Enter follows "Send on enter" (off by default on iOS); no switch of its own | yes (Enter sends, Shift+Enter is a new line) | yes, as macOS | iOS: give the hardware keyboard its own switch, seam-apple |
| Image viewer open flight | yes | yes | yes, the desktop viewer's own flight | yes, as macOS | |
| Reactions keep the list at the bottom | yes | yes | yes | yes | |
| Photo send flow (picker with instant tiles) | yes | partial: system multi-pick, no instant tiles | partial: a file dialog, no camera row; videos go without a thumbnail | partial: a file dialog, no camera row | iOS and macOS: seam-apple. Windows camera: `CameraCaptureUI`, Windows |
| Media compression to 1080p30 | yes | yes | yes | partial: video only with `ffmpeg` on the `PATH`; otherwise a video over the limit is refused | Windows: transcode with Media Foundation (`Windows.Media.Transcoding.MediaTranscoder`) behind `PlatformMediaCompressor`, Windows |
| Notification taps open the chat | yes | no: taps on notifications the extension delivers are not handled (unverified on device) | yes while Seam runs | yes while Seam runs; from a closed Seam (toast activator) unverified | iOS: seam-apple. Windows: check a tap that starts Seam, Windows |
| UI sounds | yes | yes | no | no | Phones only by decision (`docs/sounds.md`); the desktops' messaging apps play such sounds, Grayson |
| Message and effect haptics | yes | yes | n/a | n/a | |
| Video poster frames | yes | yes | no | yes | macOS: seam-apple |
| App zoom | n/a | n/a | yes (Cmd) | yes (Ctrl) | |
| Desktop image viewer full screen | n/a | n/a | no | yes | macOS: seam-apple |
| Spell check in the composer | yes | yes | no | yes | macOS: `NSSpellChecker`, seam-apple |
| Photos in notifications | yes | partial: the room avatar only | no | yes | seam-apple |
| Conversation notifications and shortcuts | yes | no | no | partial: toasts with avatar or collage; Windows has no conversation shortcuts | iOS and macOS: `INSendMessageIntent` communication notifications, seam-apple |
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
and the constraints. Dart contracts are on `feat/integration2`; native code
belongs on `feat/apple`.

1. **macOS share extension.** A native AppKit Share Extension (no Flutter in
   it: a second process must not open the encrypted database, and an
   extension has a tight memory cap) that copies each item into the app group
   `group.dev.threeonetwo.seam` and opens Seam, as the iOS one does. In Dart,
   add macOS to `ShareSheetPage.opensInApp`; `ShareSheetPage.present` already
   shows the sheet as a centered dialog on every desktop
   (`defaultTargetPlatform` macOS included), and `presentInApp` adds the "Sent
   to" confirmation. Feed the share through the same path as iOS
   (`receive_sharing_intent` into `ChatListController._processIncomingSharedMedia`).
   Also declare `CFBundleDocumentTypes` so Seam is in Open With.
2. **iOS share suggestions on a device.** Verify on a physical iPhone that the
   `INSendMessageIntent` donations put conversations in the share sheet and
   that picking one fills the To field (`AndroidDirectShare.takeTargetShortcutId`
   answers on iOS through the `chat.fluffy.fluffychat/share` channel). Donate
   sent messages too if iOS ranks by them.
3. **iOS share extension limits.** The extension runs under a memory cap of
   about 120 MB: copy attachments by streaming file URLs, never loading a
   video into memory. The activation rule allows at most 10 images, movies or
   files, and items offered only as data (vCard, pass) are not accepted
   (`docs/apple/STATUS.md`, Share-to).
4. **Background sending on iOS.** `SendKeepAlive` (`lib/utils/send_keep_alive.dart`)
   picks a host per platform; on iOS today that is `_ForegroundServicesHost`,
   which does nothing there. Add an iOS host answering the Android contract
   on `chat.fluffy.fluffychat/sending` (`show` with `title`, `files`, `done`,
   `route`; `hide`): begin a `BGContinuedProcessingTask` (iOS 26 and later)
   with the files as its progress, else `UIApplication.beginBackgroundTask`,
   and end it on `hide`. Uploads run in Dart, so a background `URLSession`
   would only help if uploads moved to native code. Check on a device that a
   large video keeps uploading after the app is left.
5. **Firm press peek.** iOS: answer `peekRamp` (`from`, `durationMs`) and
   `peekRampStop` on `chat.fluffy.fluffychat/haptics` with a Core Haptics
   continuous event whose intensity rises from `from` to the peek over
   `durationMs` (contract in `lib/utils/haptics.dart`, Android's in
   `PeekRamp.kt`); lift the `_android()` gate on `chatPeekRamp` for iOS.
   Check whether iOS reports a usable pressure range on any device
   (`FirmPress` arms on pressure only when the range varies). macOS: a peek
   from a Force Touch trackpad (pressure events), or a long press; today mouse
   and trackpad pointers never peek (`lib/utils/firm_press.dart`, `_touchInput`).
6. **iOS launch.** Make the launch screen match the first pose of the Dart
   stitch loader so the hand-off does not jump; optionally answer
   `chat.fluffy.fluffychat/splash` (`takeOver` with the animation's start in
   milliseconds since the epoch, then `released`) as `SplashHandoff.kt` does,
   if the launch screen animates.
7. **iOS notifications.** Handle taps on notifications the Notification
   Service Extension delivers (`UNUserNotificationCenterDelegate`
   `didReceive`), opening the room, since `flutter_local_notifications` ignores
   notifications it did not post; replace the extension's placeholder after
   the next sync; attach message photos (`UNNotificationAttachment`); send
   communication notifications (`INSendMessageIntent`).
8. **iPad hardware keyboard Enter.** `ComposerEnter.sends`
   (`lib/utils/composer_enter.dart`) gives a hardware keyboard its own switch
   only on Android; extend it and the settings row
   (`settings_chat_view.dart`) to iOS, and check on an iPad that the soft
   keyboard's Return is not reported as a physical Enter.
9. **macOS gaps that are Dart or AppKit.** Chat windows (one `NSWindow` per
   chat behind `ChatWindows`' backend), video poster frames
   (`VideoPoster.isSupported` excludes macOS), viewer full screen
   (`image_viewer.dart` is Windows-only), spell check (`NSSpellChecker`;
   `messageSpellCheckConfiguration` returns null for macOS), video thumbnails
   when sending (`_desktopVideoPoster`).
10. **Photo picker on iOS.** Instant tiles as on Android: answer
    `chat.fluffy.fluffychat/media_picker` (`MediaPickerBridge.kt` is the
    reference) with `PHPickerViewController`, streaming copies into the app's
    container.
