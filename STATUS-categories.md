# Chat categories: implementation status

Branch `feat/chat-categories` (worktree `C:/src/fluffychat-cat-impl`), for the release after 2.13.
Design: `classifier-report.md` (design/chat-categories; scratchpad copy) and the mockups in
`test/mockups/chat_categories_test.dart` on `design/chat-categories`.

## Plan (each step: red test first, break and restore, analyze clean, commit, push)

1. [x] Rules classifier in Dart, scored on `tool/chat_categories/*.jsonl` with the same counts as `classify.py`
2. [x] `findOneTimeCode`: alphanumeric codes, "Enter N to sign in"; iOS `OneTimeCode.swift` port; `classify.py` port
3. [x] Category store: switches (`dev.threeonetwo.seam.chat_categories`) and per-room corrections (`dev.threeonetwo.seam.chat_category`), merge-safe
4. [x] Sent-message count per chat (3-sent rule)
5. [x] Chat list: collapsed category rows interleaved by newest message; opened category list
6. [x] Single Codes row; Copy for 10 minutes (`chatListOneTimeCode`)
7. [x] Notification Copy action limit
8. [x] Move to... sheet
9. [x] Settings > Chat > Categories
10. [x] l10n keys, `docs/chat-categories.md`, platform parity

## Current state

All 10 steps committed on feat/chat-categories (rebased on 2.13.0, faa82ccf4), for the
release after 2.13: 3f7a3f68f rules, 9f4a80878 codes, 4f1776329 switches and corrections,
091be10b6 sent counts, 87dbf92b1 categorizer and grouping, bfc578baa Copy for 10 minutes,
5d3ae882f Junk silent, 97acdcac8 list rows, opened list and Move to, 44de6bb3a settings
page, then docs. Each behaviour had a red run on a stub and a break that turned its test
red, restored byte-identical. Green: the 10 category, code and push test files plus the
selection, archive and quick-actions chat list files. `flutter analyze lib test`: no issue
in the new code (the issues left are in unrelated tests).

Windows runs: one flutter test at a time across agents (no flutter_tester.exe or dart.exe test
running, 900 MB free); `scratchpad/wfl.sh` gates and reaps a run that times out.

Not in scope here: release notes (Grayson approves each entry, `docs/release-notes-style.md`).

## Open for the Mac (seam-apple)

- `OneTimeCode.swift` (step 2): compile-verified by seam-apple at 9f4a80878 with Swift 6.4, no
  warnings; `scripts/check_one_time_code_swift.py` gives 47 of 47, and a perturbed expected
  value fails 46 of 47. Still open: a full Xcode build of the extension with the
  `NotificationService.swift` call site, when the branch is ready for the simulator or a device.
- Step 6 changes `NotificationService.oneTimeCode(of:ownUserId:now:)` and adds
  `NotificationEvent.originServerTs`: not compiled yet.
- Junk on iOS (step 7): the extension shows pushes itself, so a Junk text still notifies there.
  Logged in `docs/platform-parity.md`; the fix needs the rules (or a synced Junk room list) in
  the extension.
