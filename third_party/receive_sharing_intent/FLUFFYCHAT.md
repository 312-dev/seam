# receive_sharing_intent 1.9.0, patched for FluffyChat

A copy of the pub.dev release (`lib/`, `android/`, `ios/`), used through
`dependency_overrides` in the app's `pubspec.yaml`.

The patch makes a shared item the app cannot read non-fatal on Android. The
stock plugin copies each shared `content://` URI in `onAttachedToActivity`
(during `MainActivity.onStart`), so a `SecurityException` from
`ContentResolver.openInputStream` crashed the app, and again on every restart
while Android re-delivered the intent. Now `toJsonObject` catches the failure
per item and reports it as `SharedMediaType.error`, and `handleIntent` catches
anything else. The Dart side drops `error` items and shows a notice.

The plugin has no macOS side. On macOS the app answers its channels
(`receive_sharing_intent/messages`, `receive_sharing_intent/events-media`)
itself, in `macos/Runner/ShareIntake.swift`, with what the `Seam Share`
extension saved.
