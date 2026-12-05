#!/usr/bin/env python3
"""Check the Swift port of the Junk rule (ios/Notification Service
Extension/ChatJunk.swift) against the rules it ports.

Needs swiftc (Xcode or a Swift toolchain). From the repository root:

    python3 scripts/check_chat_junk_swift.py

What is compared, each case by itself:

- every row of tool/chat_categories/dev.jsonl and heldout.jsonl, as it is
  and again as if an ordinary number that was never answered had sent its
  text: Junk or not as tool/chat_categories/classify.py sorts it, and what
  the scam, link and transactional patterns find in the text. The test
  test/utils/chat_categories/category_rules_test.dart holds the Dart rules
  to classify.py on the same rows, and the count of Junk rows it expects
  of each set is compared too;
- the `_category(...)` cases and the sender kinds of that Dart test;
- the stored JSON the extension reads its facts from, on cases written
  here from the formats lib/utils/chat_categories/category_settings.dart,
  lib/utils/matrix_features.dart, lib/utils/merged_contacts/model.dart and
  the Matrix SDK's database write.

Prints each case the port gets wrong and exits non-zero if there is one.
"""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SETS = ROOT / "tool/chat_categories"
DART_TEST = ROOT / "test/utils/chat_categories/category_rules_test.dart"
EXTENSION = ROOT / "ios/Notification Service Extension"

sys.path.insert(0, str(SETS))
import classify  # noqa: E402

_LITERAL = r"'((?:[^'\\]|\\.)*)'"

# A sender the rules read as an ordinary ten-digit number.
NUMBER = "+13125550142"


def _unescape(literal: str) -> str:
    return literal.replace("\\'", "'").replace("\\$", "$")


def _swift(value) -> str:
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    # A JSON string is a Swift string literal but for three escapes.
    return re.sub(
        r"\\(u[0-9a-fA-F]{4}|.)",
        lambda m: {"b": "\\u{08}", "f": "\\u{0C}"}.get(
            m.group(1), "\\u{" + m.group(1)[1:] + "}" if len(m.group(1)) == 5 else m.group(0)
        ),
        json.dumps(value, ensure_ascii=False),
    )


def _is_junk(sender, text, group=False, saved=False, sent=0, sms=True) -> bool:
    chat = classify.Chat(
        sender=sender,
        text=text,
        kind="group" if group else "dm",
        saved_contact=saved,
        sent=sent,
        sms=sms,
    )
    return classify.classify(chat)[0] == "spam"


def set_rows(name: str) -> list[dict]:
    lines = (SETS / name).read_text(encoding="utf-8").splitlines()
    return [json.loads(line) for line in lines if line.strip()]


def rule_cases() -> list[tuple]:
    """(name, sender, text, group, saved, sent, sms, expected Junk)."""
    cases = []
    for name in ("dev.jsonl", "heldout.jsonl"):
        for index, row in enumerate(set_rows(name)):
            facts = (
                row["sender"],
                row["text"],
                row["kind"] == "group",
                row.get("saved_contact") is True,
                1 if row.get("replied") else 0,
                True,
            )
            cases.append((f"{name}:{index + 1}", *facts, _is_junk(*facts)))
            as_number = (NUMBER, row["text"], False, False, 0, True)
            cases.append(
                (f"{name}:{index + 1} from a number", *as_number, _is_junk(*as_number))
            )
    source = DART_TEST.read_text(encoding="utf-8")
    call = re.compile(
        r"_category\(\s*" + _LITERAL + r",\s*" + _LITERAL + r"((?:,\s*\w+:\s*\w+)*),?\s*\),"
        r"\s*ChatCategory\.(\w+)",
        re.S,
    )
    found = call.findall(source)
    if len(found) != source.count("_category(") - 1:
        sys.exit("could not read every _category(...) case of the Dart test")
    for sender, text, named, category in found:
        options = dict(re.findall(r"(\w+):\s*(\w+)", named))
        cases.append(
            (
                f"Dart test: {_unescape(text)[:40]}",
                _unescape(sender),
                _unescape(text),
                options.get("isGroup") == "true",
                options.get("savedContact") == "true",
                int(options.get("sentCount", "0")),
                options.get("isSms", "true") == "true",
                category == "junk",
            )
        )
    return cases


def expected_junk_counts() -> dict[str, int]:
    """Rows the Dart test expects in Junk, by set."""
    source = DART_TEST.read_text(encoding="utf-8")
    counts = {}
    for name in ("dev.jsonl", "heldout.jsonl"):
        block = source[source.index(f"_score('{name}')"):]
        block = block[: block.index("});")]
        counts[name] = sum(int(n) for n in re.findall(r"'\w+>junk':\s*(\d+)", block))
    return counts


def sender_cases() -> list[tuple[str, bool]]:
    source = DART_TEST.read_text(encoding="utf-8")
    block = source[source.index("group('sender kinds'"):]
    block = block[: block.index("};")]
    found = re.findall(_LITERAL + r":\s*SenderKind\.(\w+)", block)
    if not found:
        sys.exit("could not read the sender kinds of the Dart test")
    return [(_unescape(sender), kind == "number") for sender, kind in found]


ROOM = "!sms:example.org"
GHOST = "@gmessages_13125550142:example.org"


def _bridge(content: dict) -> str:
    return json.dumps({"type": "m.bridge", "state_key": "k", "content": content})


def _event(sender: str, kind: str) -> str:
    return json.dumps({"type": kind, "sender": sender, "event_id": "$e", "content": {}})


def _typed(expression: str, expected) -> str:
    """The Swift literal for what `expression` should give."""
    if expression.startswith(("ChatJunk.correction(", "ChatJunk.bridgeId(")):
        return f"{_swift(expected)} as String?"
    if expression.startswith("ChatJunk.bridgeSaysOneToOne("):
        return f"{_swift(expected)} as Bool?"
    return _swift(expected)


# (Swift expression, the value it should give)
FACT_CASES = [
    ("ChatJunk.junkIsOn(settingsContent: nil)", True),
    (f"ChatJunk.junkIsOn(settingsContent: {_swift(json.dumps({'version': 1}))})", True),
    (f"ChatJunk.junkIsOn(settingsContent: {_swift(json.dumps({'enabled': False}))})", False),
    (f"ChatJunk.junkIsOn(settingsContent: {_swift(json.dumps({'enabled': 0}))})", True),
    (
        "ChatJunk.junkIsOn(settingsContent: "
        + _swift(json.dumps({"enabled": True, "categories": {"junk": False}}))
        + ")",
        False,
    ),
    (
        "ChatJunk.junkIsOn(settingsContent: "
        + _swift(json.dumps({"enabled": True, "categories": {"offers": False}}))
        + ")",
        True,
    ),
    ("ChatJunk.correction(roomAccountDataEvent: nil)", None),
    (
        "ChatJunk.correction(roomAccountDataEvent: "
        + _swift(json.dumps({"type": "t", "content": {"version": 1, "category": "updates"}}))
        + ")",
        "updates",
    ),
    (
        "ChatJunk.correction(roomAccountDataEvent: "
        + _swift(json.dumps({"type": "t", "content": {}}))
        + ")",
        None,
    ),
    (
        "ChatJunk.correction(roomAccountDataEvent: "
        + _swift(json.dumps({"type": "t", "content": {"category": "elsewhere"}}))
        + ")",
        None,
    ),
    (
        "ChatJunk.directPartners(directContent: "
        + _swift(json.dumps({GHOST: [ROOM], "@ana:example.org": ["!other:example.org"]}))
        + f", roomId: {_swift(ROOM)}).joined(separator: \" \")",
        GHOST,
    ),
    (
        "ChatJunk.directPartners(directContent: "
        + _swift(json.dumps({"@ana:example.org": ["!other:example.org"]}))
        + f", roomId: {_swift(ROOM)}).count",
        0,
    ),
    (f"ChatJunk.directPartners(directContent: nil, roomId: {_swift(ROOM)}).count", 0),
    (f"ChatJunk.bridgeId(ofUser: {_swift(GHOST)})", "gmessages"),
    ('ChatJunk.bridgeId(ofUser: "@imessage_abc_def:example.org")', "imessage"),
    ('ChatJunk.bridgeId(ofUser: "@ana:example.org")', None),
    ('ChatJunk.bridgeId(ofUser: "@_ana:example.org")', None),
    ("ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: nil)", None),
    (
        "ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: "
        + _swift(_bridge({"com.beeper.room_type": "dm"}))
        + ")",
        True,
    ),
    (
        "ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: "
        + _swift(_bridge({"com.beeper.room_type": "group"}))
        + ")",
        False,
    ),
    (
        "ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: "
        + _swift(_bridge({"com.beeper.room_type": "dm", "com.beeper.room_type.v2": "group_dm"}))
        + ")",
        False,
    ),
    (
        "ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: "
        + _swift(_bridge({"bridgebot": "@gmessagesbot:example.org"}))
        + ")",
        None,
    ),
    (
        "ChatJunk.isInMergedContact(contactsContent: "
        + _swift(json.dumps({"contacts": {"a": {"rooms": [ROOM, "!b:example.org"]}}}))
        + f", roomId: {_swift(ROOM)})",
        True,
    ),
    (
        "ChatJunk.isInMergedContact(contactsContent: "
        + _swift(json.dumps({"contacts": {"a": {"rooms": ["!b:example.org"]}}}))
        + f", roomId: {_swift(ROOM)})",
        False,
    ),
    (
        "ChatJunk.isInMergedContact(contactsContent: "
        + _swift(json.dumps({"contacts": {"a": {"removed": True, "rooms": [ROOM]}}}))
        + f", roomId: {_swift(ROOM)})",
        False,
    ),
    (f"ChatJunk.isInMergedContact(contactsContent: nil, roomId: {_swift(ROOM)})", False),
    (
        f"ChatJunk.isSent(storedEvent: {_swift(_event('@me:example.org', 'm.room.message'))},"
        ' by: "@me:example.org")',
        True,
    ),
    (
        f"ChatJunk.isSent(storedEvent: {_swift(_event('@me:example.org', 'm.room.encrypted'))},"
        ' by: "@me:example.org")',
        True,
    ),
    (
        f"ChatJunk.isSent(storedEvent: {_swift(_event('@me:example.org', 'm.reaction'))},"
        ' by: "@me:example.org")',
        False,
    ),
    (
        f"ChatJunk.isSent(storedEvent: {_swift(_event(GHOST, 'm.room.message'))},"
        ' by: "@me:example.org")',
        False,
    ),
    ('ChatJunk.isSent(storedEvent: nil, by: "@me:example.org")', False),
    (
        f"ChatJunk.eventIds(timelineFragment: {_swift(json.dumps(['$b', '$a']))})"
        '.joined(separator: " ")',
        "$b $a",
    ),
    ("ChatJunk.eventIds(timelineFragment: nil).count", 0),
]


def main() -> int:
    rules = rule_cases()
    lines = [
        "import Foundation",
        "var failed = 0",
        "var checked = 0",
        "func check<T: Equatable>(_ name: String, _ got: T, _ expected: T) {",
        "    checked += 1",
        "    if got != expected {",
        "        failed += 1",
        '        print("FAIL \\(name): got \\(got), expected \\(expected)")',
        "    }",
        "}",
        "func junk(_ sender: String, _ text: String, _ group: Bool, _ saved: Bool,",
        "          _ sent: Int, _ sms: Bool) -> Bool {",
        "    var facts = ChatJunk.Facts(sender: sender, text: text)",
        "    facts.isGroup = group",
        "    facts.savedContact = saved",
        "    facts.sentCount = sent",
        "    facts.isSms = sms",
        "    return ChatJunk.rulesSayJunk(facts)",
        "}",
        "let rules: [(String, String, String, Bool, Bool, Int, Bool, Bool)] = [",
    ]
    for case in rules:
        lines.append("    (" + ", ".join(_swift(value) for value in case) + "),")
    lines += [
        "]",
        "for (name, sender, text, group, saved, sent, sms, expected) in rules {",
        "    check(name, junk(sender, text, group, saved, sent, sms), expected)",
        "}",
    ]

    lines.append("let texts: [(String, String, Bool, Bool, Bool)] = [")
    counts = {}
    for name in ("dev.jsonl", "heldout.jsonl"):
        rows = set_rows(name)
        counts[name] = sum(
            _is_junk(
                row["sender"],
                row["text"],
                row["kind"] == "group",
                row.get("saved_contact") is True,
                1 if row.get("replied") else 0,
            )
            for row in rows
        )
        for index, row in enumerate(rows):
            text = row["text"]
            found = (
                classify._SPAM.search(text) is not None,
                classify._LINK.search(text) is not None,
                classify._STRONG_UPDATE.search(text) is not None,
            )
            lines.append(
                f"    ({_swift(f'{name}:{index + 1} patterns')}, {_swift(text)}, "
                + ", ".join(_swift(value) for value in found)
                + "),"
            )
    lines += [
        "]",
        "for (name, text, scam, link, strong) in texts {",
        "    let found = ChatJunk.signals(in: text)",
        '    check(name + " scam", found.scam, scam)',
        '    check(name + " link", found.link, link)',
        '    check(name + " transactional", found.strongUpdate, strong)',
        "}",
    ]

    for sender, number in sender_cases():
        lines.append(
            f"check({_swift('sender kind of ' + sender)}, "
            f"ChatJunk.isOrdinaryNumber({_swift(sender)}), {_swift(number)})"
        )
    for expression, expected in FACT_CASES:
        typed = _typed(expression, expected)
        lines.append(f"check({_swift(expression)}, {expression}, {typed})")
    lines += [
        'print("\\(checked - failed) of \\(checked) cases pass")',
        "exit(failed == 0 ? 0 : 1)",
    ]

    wanted = expected_junk_counts()
    if counts != wanted:
        print(f"FAIL Junk rows by set: classify.py finds {counts}, the Dart test expects {wanted}")
        return 1

    with tempfile.TemporaryDirectory() as work:
        main_swift = Path(work) / "main.swift"
        main_swift.write_text("\n".join(lines) + "\n", encoding="utf-8")
        binary = Path(work) / "check"
        subprocess.run(
            [
                "swiftc",
                "-O",
                str(EXTENSION / "ChatJunk.swift"),
                str(EXTENSION / "OneTimeCode.swift"),
                str(main_swift),
                "-o",
                str(binary),
            ],
            check=True,
        )
        return subprocess.run([str(binary)]).returncode


if __name__ == "__main__":
    sys.exit(main())
