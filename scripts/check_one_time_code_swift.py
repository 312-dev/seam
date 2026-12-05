#!/usr/bin/env python3
"""Run the cases of test/utils/one_time_code_test.dart through the Swift
port of findOneTimeCode (ios/Notification Service Extension/OneTimeCode.swift).

Needs swiftc (Xcode or a Swift toolchain). From the repository root:

    python3 scripts/check_one_time_code_swift.py

Prints each case the port gets wrong and exits non-zero if there is one.
"""

import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DART_TEST = ROOT / "test/utils/one_time_code_test.dart"
SWIFT_PORT = ROOT / "ios/Notification Service Extension/OneTimeCode.swift"

_LITERAL = r"'((?:[^'\\]|\\.)*)'"


def _unescape(literal: str) -> str:
    return literal.replace("\\'", "'").replace("\\$", "$")


def cases() -> list[tuple[str, str | None]]:
    source = DART_TEST.read_text(encoding="utf-8")
    split = source.index("group('finds no code'")
    found = [
        (_unescape(text), _unescape(code))
        for text, code in re.findall(_LITERAL + r":\s*" + _LITERAL, source[:split])
    ]
    missing = [
        (_unescape(text), None)
        for text in re.findall(r"^\s*" + _LITERAL + r",\s*$", source[split:], re.M)
    ]
    return found + missing


def main() -> int:
    lines = ["import Foundation", "let cases: [(String, String?)] = ["]
    for text, code in cases():
        expected = json.dumps(code) if code is not None else "nil"
        lines.append(f"    ({json.dumps(text)}, {expected}),")
    lines += [
        "]",
        "var failed = 0",
        "for (text, expected) in cases {",
        "    let got = OneTimeCode.find(in: text)",
        "    if got != expected {",
        "        failed += 1",
        '        print("FAIL \\(text): got \\(got ?? "nil"), expected \\(expected ?? "nil")")',
        "    }",
        "}",
        'print("\\(cases.count - failed) of \\(cases.count) cases pass")',
        "exit(failed == 0 ? 0 : 1)",
    ]
    with tempfile.TemporaryDirectory() as work:
        main_swift = Path(work) / "main.swift"
        main_swift.write_text("\n".join(lines) + "\n", encoding="utf-8")
        binary = Path(work) / "check"
        subprocess.run(
            ["swiftc", "-O", str(SWIFT_PORT), str(main_swift), "-o", str(binary)],
            check=True,
        )
        return subprocess.run([str(binary)]).returncode


if __name__ == "__main__":
    sys.exit(main())
