# Release notes: the standard

How Seam's release notes are written, and the one grammar the app, the release script and every store
read them in. Seam ships by hand: each release's notes are drafted in a chat, written into
`CHANGELOG.md`, and Grayson approves every entry before it is tagged. Claude follows this file when
drafting them.

The notes are the only place most people learn what changed. Stores bury their "What's new" fields and
updates install themselves, so the words people actually read are the banner and sheet in the app. Write
for that reader: someone who uses Seam to talk to friends, mid-day, with no interest in how it was built.

## Voice

- **Lead with what the person can now do**, not what was built. "Read voice messages as text", not
  "Added on-device speech recognition".
- **Speak to them as "you".** Never "users".
- **Short, plain, declarative sentences.** One idea each. Present tense. No hedging ("should",
  "attempts to"), no hype ("amazing", "powerful", "seamless").
- **Warm, not cute.** Confident and friendly, no jokes, no exclamation marks.
- **Name things the way the app names them.** Use the label on the button ("Show transcript", "Media",
  "Add to calendar"), and say where it is when that helps ("in Settings").
- **No jargon or internal names.** No branch, class, ticket, bridge or protocol names, no "UI", "UX",
  "sync", "API", "regression", "refactor".
- **No commit-speak.** Never "fix(chat): ...", "bump", "chore", "misc".

| Instead of | Write |
|---|---|
| Added merged contacts support across bridged networks. | **One thread per person.** Chats with the same person on different networks become one conversation. |
| Implemented on-device ASR for voice messages via whisper. | **Read voice messages.** Show a transcript under any voice message, made on your device. |
| Fixed bug where copying marked room as read. | Copying a message leaves the chat unread. |
| Users can now see presence in groups. | **See who's around.** Online status shows in chats and groups, and you can hide yours in Settings. |
| SendingService keeps uploads alive in the background (dataSync FGS). | **Sending that keeps going.** Photos and videos finish sending after you leave Seam. |
| Various bug fixes and performance improvements. | Say which: name the two or three fixes people would notice. When none would, write no Fixed section. |

## What never goes in

These are machine-checked (`scripts/release-notes check`), and the same rules hold for every channel, so
one entry passes them all:

- **Other networks and companies by name**: WhatsApp, Telegram, Signal, Discord, LinkedIn, Xbox,
  Instagram, Messenger, Facebook, Slack, SMS, iMessage, Apple, Google Messages. Say "other networks" or
  "your bridges". (Store rules, `android/store/check.js`.)
- **Price and ranking words**: free, best, top, new, #1, number one. Play bars them in release notes, so
  "new" is out even as "a new way to": write "now" or name the thing.
- **Version numbers in prose.** The heading already says which version.
- **Links, HTML, code formatting, emoji.**
- **Em and en dashes, smart quotes, tabs.** Use a comma, colon or full stop, and straight quotes. This
  file shows no refused dash, so that it holds none; the tests carry that case.

## Structure of a release

1. **One summary sentence**: what this release means for the person, at most 160 characters. It is the
   banner's text after an update, and it opens every store's notes.
2. **Headline features**, under `### Added` (something you could not do before) or `### Improved`
   (something that works better). Each is a short bold lead-in, a few words ending in a full stop, then
   one sentence. Three or four is plenty; put the one people will feel first.
3. **A brief Fixed section**: one or two plain sentences, no lead-in, only fixes a person would notice.
4. **A patch release may be its summary alone**, with no sections at all.

## The grammar

This is the whole of the Markdown `CHANGELOG.md` may use. The parser
(`lib/utils/release_notes/release_notes.dart`) accepts exactly this and refuses anything else with the line
number and the reason, so an entry that would not show properly in the app fails the check and the build.

- Everything above the first `## ` heading is the file's header (the licence comment and its own
  description) and is not parsed.
- `## [Unreleased]`, optional, above every version: what has merged for the next release. Same grammar;
  never shown.
- A version: `## [X.Y.Z] - YYYY-MM-DD`, newest first, each version once, dates not going forward.
- Under it, the summary: one paragraph of plain text (it may wrap over lines; lines join with a space).
- Then optionally `### Added`, `### Improved`, `### Fixed`, in that order, each at most once and each
  with at least one item.
- An item: a line starting `- `. Under Added and Improved it starts with a bold lead-in,
  `- **Lead-in.** Sentence.`; under Fixed it is a plain sentence. A long item may continue on the next
  line indented by exactly two spaces.
- Blank lines anywhere between blocks.
- Nothing else: no other heading level or title, no `*` or `+` bullets, no numbered or nested lists, no
  quotes, tables, code, rules, HTML, links (inline, raw or reference), and no bold or italic outside the
  lead-in.

Lengths: summary 160 characters, lead-in 40, item 200 (lead-in and sentence together). Every sentence
ends with a full stop.

### Examples

The tests parse every example below (`test/utils/release_notes_test.dart`): each `valid` one must parse
and pass the check, each `invalid` one must fail it.

A feature release:

<!-- example: valid -->
```markdown
## [2.13.0] - 2026-12-18

Reply from a notification, and choose which sounds Seam plays.

### Added

- **Reply from notifications.** Reply or mark a chat as read without opening Seam, on your phone and
  your computer.
- **Your sounds, your way.** Turn send, receive and reaction sounds on or off in Settings.

### Fixed

- Photos shared from another app send once.
```

A patch release:

<!-- example: valid -->
```markdown
## [2.13.1] - 2026-12-20

Sending works again after your connection drops and comes back.
```

Refused: a nested list.

<!-- example: invalid -->
```markdown
## [2.13.0] - 2026-12-18

Reply from a notification.

### Added

- **Reply from notifications.** Reply without opening Seam.
  - On phones and computers.
```

Refused: a link.

<!-- example: invalid -->
```markdown
## [2.13.0] - 2026-12-18

Read the details at https://seam.312.dev.
```

Refused: a heading the grammar does not have.

<!-- example: invalid -->
```markdown
## [2.13.0] - 2026-12-18

Reply from a notification.

#### Under the hood

- Faster startup.
```

Refused by the check: a headline without a lead-in, and a word Play bars.

<!-- example: invalid -->
```markdown
## [2.13.0] - 2026-12-18

A new way to reply.

### Added

- Reply from a notification.
```

## How each output is made

One entry, many places. `scripts/release-notes build` writes all of them; nobody retypes notes into a
console.

| Where | Made as | Cap |
|---|---|---|
| The app: banner after an update | "Seam was updated to X.Y.Z" and the summary | 160 (summary) |
| The app: What's new sheet, Settings > About | Each version: heading, date, summary, sections; lead-ins in bold | |
| Google Play, F-Droid | Plain text: summary, then each section's heading and "• Lead-in. Sentence." lines, cut by whole items from the end | 500 |
| Microsoft Store | The same plain text, whole | 1500 |
| App Store, TestFlight | The same plain text, whole | 4000 |
| GitHub release | Markdown, lead-ins in bold; for a release post, the hand-written intro and downloads around it (`docs/releases/X.Y.Z.md`) | |
| Sparkle (macOS direct download) | An HTML fragment for the appcast item's `<description>`, this version and the five before it, each in a `div` with `data-sparkle-version` | |
| Linux software centres | The AppStream `<release>`: summary and items as plain text | |
| Direct-download update prompt | The app reads `CHANGELOG.md` at the incoming version's tag and shows every version since yours | |

## Tooling

The release workflow relies on this contract. Run from the repository root; it needs the Dart SDK
(Flutter's is fine) and `flutter pub get` done.

    scripts/release-notes check
    scripts/release-notes build [--version X.Y.Z] [--out DIR]

`scripts/release-notes` runs `dart run scripts/release_notes.dart` with the same arguments. The forms
without a command name stay supported, as the release workflow (`.github/workflows/release.yml`) and
`docs/releasing.md` use them: `--check` is `check`, and `--version X.Y.Z --out DIR` alone is `build`.

- `check` parses `CHANGELOG.md` against the grammar, then checks every version against the rules
  above, the lengths, and that every output renders (Play text holds the summary and an item, the
  Microsoft and App Store texts hold every item, the Sparkle fragment and AppStream element parse with
  one block per version and one entry per item, the Markdown parses back). CI runs it next to
  `node android/store/check.js`.
- `build` runs the same check, then writes one version (the newest when `--version` is left out) to
  `DIR`, `build/release-notes/X.Y.Z/` by default:

  | File | For |
  |---|---|
  | `play-release-notes.txt` | Google Play, Release notes |
  | `fdroid/<versionCode>.txt` | `fastlane/metadata/android/en-US/changelogs/` (`default.txt` when the build number is unknown) |
  | `app-store-whats-new.txt` | App Store Connect, What's New in This Version |
  | `testflight-what-to-test.txt` | TestFlight, What to Test |
  | `microsoft-store-whats-new.txt` | Partner Center, What's new in this version |
  | `github-release.md` | The GitHub release body |
  | `sparkle-notes.html` | `scripts/sign-macos-update.sh --notes-html` (seam-apple), before signing |
  | `appstream-releases.xml` | `<releases>` of `dev._312.seam.Seam.metainfo.xml` |

- Exit codes: `0` done; `1` `CHANGELOG.md` (or the release post) has problems, each printed to stderr as
  `CHANGELOG.md line N: reason` or `CHANGELOG.md: Version X.Y.Z ...`; `2` bad arguments, no
  `CHANGELOG.md` in the working directory, or no such version.
- Build numbers (F-Droid's file name, Sparkle's `data-sparkle-version`) come from `pubspec.yaml` when its
  version is the one asked for, else from `pubspec.yaml` at the tag `vX.Y.Z`; without one the script says
  so on stdout and still exits `0`.
- A release post: when `docs/releases/X.Y.Z.md` exists, `github-release.md` is that file with the
  version's notes put in place of the line `<!-- release-notes -->`. Only the intro, downloads and credits
  are written by hand; the notes always come from `CHANGELOG.md`. A post without the mark exits `1`.

## Before proposing notes

Claude runs through this before showing Grayson a draft:

1. Read what merged since the last tag (`git log vLAST..HEAD`), and keep only what a person would notice.
2. Write the summary first: one sentence, what changes for them.
3. Pick at most four headlines; each a bold lead-in of a few words with a full stop, then one sentence
   that starts with what they can do.
4. Fixes: one or two a person would have hit. None is fine.
5. Read every line against "Voice" and "What never goes in": "you" not "users", no jargon, no network
   names, no "new", no version numbers, no dashes.
6. Run `scripts/release-notes check` and `scripts/release-notes build`, and read
   `play-release-notes.txt`: does it still make sense where it was cut?
7. Show Grayson the entry as the What's new sheet will show it, and wait for his approval before tagging.
