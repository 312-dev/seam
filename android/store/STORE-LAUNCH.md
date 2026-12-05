# Before Seam's first Play release

Everything that must be true before Seam is published on Google Play, in the order to do it. Each
line names what is owed; delete a line once it is done, with the date in the commit.

The listing itself is `README.md` beside this file. The Play Console's questionnaires (data
safety, content rating, target audience, permission and foreground-service declarations) are
answered in the seam-site repository, `content/legal/play-declarations.md`. This file points at
both and does not repeat them.

## 0. Decide first

These are the owner's calls, and two of them cannot be undone after the first upload.

- **Free, for good.** Play's Developer Distribution Agreement (3.7): an app first offered free
  stays free. Seam is planned as free; confirm before the first upload.
- **Push: FCM through Seam's gateway by default, UnifiedPush by choice.** Decided; see "Push" below. The
  privacy policy and the data safety form must cover it.
- **Data safety posture and target audience.** `play-declarations.md` recommends "collected, not
  shared" and 18+, and gives the alternatives.
- **Features Play may question** (see "Kept features that need a declaration" below). Each
  needs a declaration or a ruling.

## 1. Developer account

1. Use (or create) a Play Console developer account and finish Google's identity verification.
2. A personal account created recently must run a closed test with enough testers for 14 days
   before it can publish to production. Check the current numbers in the console; this was not
   verified against Google's pages.

## 2. Create the app

In Play Console, Create app: name **Seam**, default language English (United States), **App**,
**Free**, and accept the declarations. The package name is fixed by the first upload: it is
`dev.threeonetwo.seam`, the release build's `applicationId` (see "Release identity").

## 3. Upload key and Play App Signing

Play App Signing is on by default for a new app: Google holds the key that signs what users
install, and you sign uploads with an **upload key** that you keep. Nothing in this repo creates
or holds that key.

1. Create the upload key on a trusted machine, outside the repo:

       keytool -genkeypair -v -keystore ~/seam-upload.jks -storetype JKS \
         -keyalg RSA -keysize 2048 -validity 10000 -alias upload

2. Back it up (on a Mac, the 1Password "MCP" vault; never in git or plain text on disk). Losing
   it is recoverable through Play support's upload-key reset, but slowly.
3. Point the build at it, either with `android/key.properties` (gitignored, as are `*.jks` and
   `*.keystore`):

       storeFile=/absolute/path/to/seam-upload.jks
       storePassword=...
       keyAlias=upload
       keyPassword=...

   or with environment variables, which fill any value the file leaves out:
   `SEAM_UPLOAD_STORE_FILE`, `SEAM_UPLOAD_STORE_PASSWORD`, `SEAM_UPLOAD_KEY_ALIAS`,
   `SEAM_UPLOAD_KEY_PASSWORD`. A relative `storeFile` is resolved against `android/app`.
   `android/app/build.gradle.kts` stops a release bundle that has no upload key, so an unsigned
   bundle never gets as far as the console. Release APKs for a phone are signed with the app
   signing key instead (`tools/release/README.md`).
4. Play App Signing uses Seam's own app signing key (`op://Production/seam-signing`, PKCS12,
   alias `seam`), uploaded through the console's PEPK flow, so APKs signed with it install over
   the Play build.

## 4. Build the bundle

From the repo root, on the commit you mean to ship:

    flutter build appbundle --release

The bundle is `build/app/outputs/bundle/release/app-release.aab`. The version comes from
`pubspec.yaml` (`version: 2.11.6+3580`, inherited from upstream); to give Seam its own version
name without lowering the build number the owner's debug install upgrades from, pass
`--build-name=1.0.0` and keep `--build-number` at or above the pubspec's.

Then, for the AGPL (section 6): tag that commit (`git tag seam-v<version>`) and push the tag to
`github.com/312-dev/seam`, so the source of every published build stays reachable from the link
in the listing and the About screen. Some published builds and listings link
`github.com/GraysonCAdams/fluffychat` for their source; that repository stays up until every
store has shipped an update whose listing and About screen link `github.com/312-dev/seam`.

Before the first upload, check the merged manifest of that build against
`play-declarations.md`'s permission section. "Permissions in the release build" below is the list
as of this commit.

## 5. Internal testing first

1. Testing, Internal testing: create a release, upload the AAB, paste `copy/release-notes.txt`.
2. Add testers by email list and install Seam from the opt-in link.
3. The Play app is `dev.threeonetwo.seam` and installs beside the owner's everyday build
   (`chat.fluffy.fluffychat.fork`); neither replaces the other.
4. Check on a test device: sign in with SSO on a homeserver (the redirect uses the release scheme
   `dev.312.seam.auth`), push with no distributor installed (FCM) and through a UnifiedPush distributor such as ntfy, attaching
   photos and videos from the composer's Gallery button (it opens the system Photo Picker, which
   asks for no permission), and contacts in New Chat.
5. Then a closed test if the account needs one (step 1), then production.

## 6. Store listing and App content

1. **Main store listing**: paste `copy/`, upload `icon-512.png`, `play/feature-graphic.png` and
   the phone screenshots (`play/screenshots/README.md`). Run `node android/store/check.js` first.
   Category Communication; contact email, website and privacy policy as in `README.md`.
2. **Privacy policy**: `https://seam.312.dev/privacy`. It must be live and public before
   submitting.
3. **App access**: `copy/play-app-access-instructions.txt`, with the placeholders replaced in the
   console by the review account's details (never committed). Create the two matrix.org review
   accounts described in `play-declarations.md` first.
4. **Ads**: No.
5. **Content rating, Target audience, Data safety, Government, Financial, Health, News,
   Advertising ID**: as answered in `play-declarations.md`.
6. **Account deletion URL**: Seam lets users register on a homeserver, so Play wants a web page
   that explains deletion. Publish one on seam.312.dev (a `#delete` anchor in the privacy policy or
   a `/delete-account` page) saying that Settings, Security, Delete account deactivates and erases
   the account on its homeserver.
7. **Permission declarations**: see the next section.

## Kept features that need a declaration

These stay in the Play build, and each is a declaration or a decision. Seam has no voice or video
calls and attaches media only through the system Photo Picker, so Play's full-screen intent and
photo and video permission declarations do not apply to it. The foreground service declaration
does, for the one dataSync service below.

| Feature | What Play asks | Status |
|---|---|---|
| Sending attachments in the background (`FOREGROUND_SERVICE_DATA_SYNC`, `SendingService`) | Foreground service declaration (Policy, App content): type dataSync, use case "Network transfer: upload or download", what the feature does, the impact if the system defers or interrupts it, and a video of a user starting it. | Needed before the first Play release with `SendingService`. Description: while photos and videos the user chose to send compress and upload, a silent "Sending 2 files" notification keeps them going with Seam in the background; it starts when the user taps send and stops when the last file is through. Impact: a send interrupted in the background stalls until Seam is reopened and then fails, leaving the message to be retried. Video: pick a long video, send it, go to the home screen, show the notification and the message arriving. Play recommends user-initiated data transfer jobs over dataSync for uploads; Seam uses dataSync because only a foreground service keeps the process when the app is swiped from Recents (see `SendingService.kt`). |
| Contacts in New Chat (`READ_CONTACTS`) | From 2027-01-27 broad contacts access is restricted to apps whose core function needs it; others must use the Contact Picker. | Kept. The request row says contacts are matched on the device and that a picked contact's number or email is sent to the user's server to find them on their networks (`showPhoneContactsMatchHint`). Before 2027-01-27, argue the core use or move to the Contact Picker. |
| Conversation shortcuts to Google (`core-google-shortcuts`) | Not a Play form; a privacy question. | Left out of the release build only (`android/app/build.gradle.kts`): shortcuts, share targets and bubbles use androidx.core's ShortcutManagerCompat and do not need it. Debug and profile builds keep it. |
| Bridge features for the owner's own server | Not a Play form. The network ids `imessage`, `gmessages`, `telegram`, `linkedin`, `xbox` are compiled in (`lib/utils/bridge_provisioning.dart`, `lib/utils/new_chat/new_chat_people.dart`, `lib/utils/merged_contacts/network_colors.dart`), with iMessage first in the network picker. | Kept. The provisioning calls go through `/_matrix/client/unstable/net.graysons.bridge/`, a proxy that exists only on the owner's homeserver, so for anyone else New Chat's network lookup and the start-chat-on-a-network flow find no bridges and do nothing. None of it appears in the listing. |

## Push

Push works out of the box in the Play build, through Firebase by default. On Android:

1. The Play build uses Firebase Cloud Messaging by default, even when a UnifiedPush distributor is
   installed. Where both exist, Notifications settings shows a "Delivered by" choice
   (`AppSettings.androidPushPreference`, `firebase` or `unifiedPush`). Choosing UnifiedPush makes Seam register
   with the distributor (ntfy or another), and the homeserver sends through that distributor's
   gateway or the UnifiedPush project's public one at `matrix.gateway.unifiedpush.org`. A switch
   leaves one Seam pusher per device: the old route's pusher and registration are removed. An
   install that used UnifiedPush before the default changed moves to Firebase at its next start.
2. The Firebase route's pusher goes to Seam's own push gateway (`$PlayPushGateway` in `tools/release/play-fcm.ps1`, passed as
   `--dart-define=SEAM_PUSH_GATEWAY_URL`), which holds the credentials of the Firebase project
   `seam-312dev` and accepts the app ids `dev.threeonetwo.seam.*` and `chat.fluffy.fluffychat.*`.
   The pusher format is `event_id_only`, so the gateway sees room ids, event ids and unread
   counts, never message content. Never point at upstream's `push.fluffychat.im`.
3. The F-Droid build has no FCM, so it uses a distributor whatever the preference. With none it gets no push while Seam is closed, and says
   so until the user taps "Do not show again". The Play build never shows that notice; when FCM
   gives no token (a phone without Google Play services) it only logs it.

The tree in git stays free of Google code, as F-Droid requires (`fdroid/STATUS.md` in
seam-store-launch): FCM is commented out exactly as upstream ships it, and
`tools/release/seam-build.ps1` links it only for the length of a Play build, through
`play-fcm.ps1` (upstream's `scripts/add-firebase-messaging.sh` from PowerShell, plus writing
`android/app/google-services.json` from `op://Production/seam-push/GOOGLE_SERVICES_JSON`). The
google-services Gradle plugin applies only when that file exists, so only to the Play build.
A Gradle product flavour would not do: Flutter links every plugin in `pubspec.yaml` into every
flavour, so `fcm_shared_isolate` and Firebase would be in the F-Droid APK and its pubspec.

The privacy policy and the data safety form must say that Google processes the FCM token and
that Seam's gateway sees the push metadata above. The Firebase artifacts the Play build links are
in "SDKs in the Play build" below.

## SDKs in the Play build

Linked only while `play-fcm.ps1` has FCM in the tree, through `fcm_shared_isolate` 4.0.0, which
pulls in the FlutterFire `firebase_core` plugin and `com.google.firebase:firebase-messaging` from
the Firebase BoM. From the merged release manifest of that build, the components it registers are
Firebase Messaging, Firebase Installations, Firebase common (`FirebaseInitProvider`,
`ComponentDiscoveryService`), Firebase's data transport (`firebase-datatransport`, the
`com.google.android.datatransport` runtime) and Play services' cloud messaging and base
(`gms.cloudmessaging`, `GoogleApiActivity`). No Analytics, measurement or Crashlytics.

`firebase_core` 5.2.0 sets Firebase BoM 35.2.0, which picks `firebase-messaging` 26.0.2. Its own
POM depends on `firebase-common` 23.0.0, `firebase-installations` 20.0.0,
`firebase-datatransport` 21.0.0 with `transport-api`, `transport-backend-cct` and
`transport-runtime` 5.0.0, `firebase-iid-interop`, `firebase-installations-interop`, the
`firebase-encoders` libraries, `firebase-measurement-connector` 19.0.0 (an interface that reports
notification events to Analytics only when Analytics is linked, which it is not), and
`play-services-base`, `-basement` 18.9.0, `-tasks` 18.4.0, `-cloud-messaging` 17.4.0 and
`-stats` 17.0.2. These are all direct dependencies of `firebase-messaging`, so none is excluded:
its classes refer to them. `:app:dependencies --configuration releaseRuntimeClasspath` resolves
exactly these, plus `firebase-annotations` 18.0.0.

One Google library is in the Play build without FCM: `play-services-location` 21.2.0, from
`geolocator_android`. The F-Droid recipe strips it; the Play build keeps it.

## Release identity

Release builds are the Play app. Debug and profile builds stay the owner's everyday install, which
keeps upgrading in place, logged in, with its pushers and notification settings.

| | Release (Play) | Debug and profile |
|---|---|---|
| `applicationId` | `dev.threeonetwo.seam` | `chat.fluffy.fluffychat.fork` |
| Label | Seam | Seam |
| Deep link scheme | `dev.threeonetwo.seam://chat/` | `im.fluffychat://chat/` |
| SSO redirect scheme | `dev.312.seam.auth:/login` | `dev.312.seam.dev.auth:/login` |
| Push app id (pusher) | `dev.threeonetwo.seam.<device>` | `chat.fluffy.fluffychat.<device>` |
| Notification channel id | `fluffychat_push` (internal, never shown) | the same |
| Sign-in server list | none: the user types a homeserver | public list, matrix.org preselected |
| Signing | upload key for bundles (step 3), app signing key for phone APKs (`tools/release/`) | debug key |

The Gradle side is `android/app/build.gradle.kts` (the variant API sets the debug and profile id;
manifest placeholders carry the schemes); the Dart side is `AppConfig.isPlayRelease` in
`lib/config/app_config.dart`, and the build mode for the SSO scheme. That scheme must start with
the reverse of the OIDC client_uri host (`seam.312.dev`), or homeservers refuse the sign-in
registration; `test/utils/sso_redirect_scheme_test.dart` checks it. The Kotlin namespace
`chat.fluffy.fluffychat` is internal and stays. iOS, macOS, Linux and Windows still carry
upstream's bundle ids and deep link schemes; they are not published and need the same treatment
before any other store. iOS and macOS take the SSO scheme from Dart, and Linux and Windows
redirect to `http://localhost:3001`.

## Permissions in the release build

From the manifest inside the signed release bundle built on 2026-11-27 (versionCode 3581, read
with `aapt2 dump xmltree` from `base/manifest/AndroidManifest.xml`).
Package `dev.threeonetwo.seam`, label Seam. No `AD_ID`, SMS, call log, accessibility,
`QUERY_ALL_PACKAGES`, `MANAGE_EXTERNAL_STORAGE`, exact alarm or background location permission,
no `READ_MEDIA_*` or storage permission, no `USE_FULL_SCREEN_INTENT`, and no foreground service
type other than `shortService`. Builds after it add `FOREGROUND_SERVICE_DATA_SYNC` and the
dataSync `SendingService` (attachments sending in the background); the table lists them.

| Permission | From | Why | Play form |
|---|---|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | app, plugins | Talking to the homeserver; connectivity checks | none |
| `VIBRATE`, `WAKE_LOCK` | app | Notification vibration; finishing work after a push | none |
| `RECORD_AUDIO` | app | Voice messages | none (runtime) |
| `CAMERA` | app | Taking a photo or video to send, QR codes | none (runtime) |
| `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | app | Sharing a location once, on the user's action | none; no background location |
| `READ_CONTACTS` | app | Contacts in New Chat, matched on the device; their photos, kept on the device as thumbnails, are people's pictures in the app and its notifications; a picked contact's number or email goes to the user's server and bridges | data safety; contacts policy from 2027-01-27 |
| `USE_BIOMETRIC`, `USE_FINGERPRINT` | app, plugin | Unlocking the app lock | none |
| `POST_NOTIFICATIONS` | plugins | Notifications | none (runtime) |
| `FOREGROUND_SERVICE` | app | `flutter_foreground_task` service, type `shortService` only | none (short service is not a declared type) |
| `FOREGROUND_SERVICE_DATA_SYNC` | app | `SendingService`, type dataSync, only while attachments send | foreground service declaration (see Kept features) |
| `RECEIVE_BOOT_COMPLETED` | plugins | Restoring scheduled notifications after a reboot | none |
| `dev.threeonetwo.seam.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` | androidx | Signature permission private to the app | none |
| Launcher badge permissions (Samsung, HTC, Sony, Huawei, Oppo, Apex and others) | badge plugin | Unread count on the launcher icon | none |
| `com.google.android.c2dm.permission.RECEIVE` | Firebase Messaging | Receiving FCM pushes; in the Play build with FCM only (see below) | none |

The FCM row is from the merged release manifest of the Play build with FCM linked
(`processReleaseMainManifest`, 2026-11-28); every other permission in it matches the table, which
since adds `FOREGROUND_SERVICE_DATA_SYNC`.

Removed from the manifest because nothing starts them: `light_compressor_v2`'s
`CompressionForegroundService` (the app never asks it for background compression) and `geolocator`'s `GeolocatorLocationService` (the app takes one-shot
positions), and the `camera`, `microphone` and `mediaProjection` types on the
`flutter_foreground_task` service (only ever started as `shortService`).
`core-google-shortcuts` and its `shortcut_listener_impl` are absent from the
release build and present in debug and profile, as intended.

## Legal review: what a public binary needed

From the legal report (sections 3.3, 4, 5 and 9). "Done" means done in this repo.

| Requirement | Status |
|---|---|
| New name and icon everywhere user-facing | Done (brand commits; translations in this branch) |
| New application id under a domain the owner controls | Done for Android release: `dev.threeonetwo.seam` |
| URL schemes that do not collide with upstream | Done for Android release |
| Mascot and banner out of the binary | Done (not bundled; files remain in the GitHub fork's tree, which the report allows) |
| Branded strings in every language | Done |
| Upstream store metadata replaced | Done: `android/fastlane/metadata` removed, this kit added |
| No upstream push gateway or Firebase project | Done for Android: Seam's own Firebase project `seam-312dev` and gateway, Firebase by default with UnifiedPush by choice (see "Push"). iOS's `GoogleService-Info.plist` is upstream's; iOS is not published |
| OIDC client metadata (site, logo, privacy, terms) | Done: seam.312.dev URLs. The logo URL `https://seam.312.dev/icon-512.png` must exist when the site goes up |
| Issue tracker, update check, homeserver list | Done earlier: the fork's own repo. The release build fetches no homeserver list |
| Donation and tutorial links | Done: ko-fi tutorials and their buttons removed; donation entry removed earlier |
| Unused `crash.fluffy.chat` endpoint | Done: removed |
| Invite links naming upstream's client | Done: `?client=im.fluffychat` dropped |
| Own privacy policy | Written in seam-site; must be live at `https://seam.312.dev/privacy`. Human step |
| About screen: copyright, AGPL, no warranty, source link | Done earlier (About dialog) |
| Source link in the listing | Done: in `copy/description.txt`, enforced by `check.js` |
| A tag per published build | Human step (step 4) |
| Upstream release workflows that publish under upstream's identity | Done: `release.yaml` and `main_deploy.yaml` removed |
| Play declarations: contacts | Human step (step 6), text in `play-declarations.md` |
| Listing free of other companies' brands (spectrum a or b) | Done: `check.js` enforces it |
| Dependency licence check | Human step: `dart run license_checker check-licenses -c licenses.yaml --problematic` before each release |
| Decide free or paid before the first release | Owner decision (section 0) |
| Trademark search for "Seam" | Not done; worth a USPTO and EUIPO search before investing in the name |
