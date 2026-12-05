# Chat categories: implementation status

Branch `feat/chat-categories` (worktree `C:/src/fluffychat-cat-impl`), for the release after 2.13.
Design: `classifier-report.md` (design/chat-categories; scratchpad copy) and the mockups in
`test/mockups/chat_categories_test.dart` on `design/chat-categories`.

## Plan (each step: red test first, break and restore, analyze clean, commit, push)

1. [x] Rules classifier in Dart, scored on `tool/chat_categories/*.jsonl` with the same counts as `classify.py`
2. [ ] `findOneTimeCode`: alphanumeric codes, "Enter N to sign in"; iOS `OneTimeCode.swift` port; `classify.py` port
3. [ ] Category store: switches (`dev.threeonetwo.seam.chat_categories`) and per-room corrections (`dev.threeonetwo.seam.chat_category`), merge-safe
4. [ ] Sent-message count per chat (3-sent rule)
5. [ ] Chat list: collapsed category rows interleaved by newest message; opened category list
6. [ ] Single Codes row; Copy for 10 minutes (`chatListOneTimeCode`)
7. [ ] Notification Copy action limit
8. [ ] Move to... sheet
9. [ ] Settings > Chat > Categories
10. [ ] l10n keys, `docs/chat-categories.md`, platform parity

## Current state

Step 1 done (24 tests, same counts as classify.py on dev and heldout). Step 2 red tests written.
