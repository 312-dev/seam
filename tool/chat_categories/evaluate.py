"""Scores classify.py against labeled sets and prints confusion matrices.

    python3 tool/chat_categories/evaluate.py [--uci PATH] [--show-errors] SET.jsonl...

Each set is JSON lines with sender, kind, saved_contact, replied, text,
label and, for updates, sub (see dev.jsonl). The sets say only whether the
user ever replied, not how often, so a reply counts as --replied-as sent
messages (default 1, the cautious reading; 3 shows the other extreme). --uci also scores the UCI SMS
Spam Collection (https://archive.ics.uci.edu/dataset/228, CC BY 4.0),
which has text only: its messages are scored as from an unknown ten-digit
number never replied to, ham counted as personal and spam as anything but
personal.
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from classify import Chat, classify, update_sub  # noqa: E402

LABELS = ["personal", "updates", "codes", "offers", "spam"]


def load(path: str) -> list[dict]:
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


REPLIED_AS = 1


def predict(row: dict) -> str:
    return classify(
        Chat(
            sender=row["sender"],
            text=row["text"],
            kind=row.get("kind", "dm"),
            saved_contact=row.get("saved_contact", False),
            sent=REPLIED_AS if row.get("replied") else 0,
        )
    )[0]


def report(name: str, rows: list[dict], show_errors: bool) -> None:
    pairs = [(r["label"], predict(r)) for r in rows]
    matrix = Counter(pairs)
    print(f"\n## {name}: {len(rows)} messages\n")
    print("| true \\ predicted | " + " | ".join(LABELS) + " | recall |")
    print("|---" * (len(LABELS) + 2) + "|")
    for truth in LABELS:
        total = sum(matrix[(truth, p)] for p in LABELS)
        if total == 0:
            continue
        cells = [str(matrix[(truth, p)]) for p in LABELS]
        print(f"| {truth} | " + " | ".join(cells) + f" | {matrix[(truth, truth)] / total:.0%} |")
    print("\n| category | precision | recall | F1 | support |\n|---|---|---|---|---|")
    for label in LABELS:
        tp = matrix[(label, label)]
        predicted = sum(matrix[(t, label)] for t in LABELS)
        actual = sum(matrix[(label, p)] for p in LABELS)
        if actual == 0 and predicted == 0:
            continue
        precision = tp / predicted if predicted else 0.0
        recall = tp / actual if actual else 0.0
        f1 = 2 * precision * recall / (precision + recall) if precision + recall else 0.0
        print(f"| {label} | {precision:.0%} | {recall:.0%} | {f1:.2f} | {actual} |")
    correct = sum(matrix[(l, l)] for l in LABELS)
    print(f"\nAccuracy: {correct / len(rows):.1%}")
    # The costly mistake: a person's chat bundled away.
    people = [p for t, p in pairs if t == "personal"]
    bundled = sum(1 for p in people if p != "personal")
    print(f"Personal chats wrongly bundled: {bundled} of {len(people)}")
    updates = [r for r in rows if r["label"] == "updates" and r.get("sub")]
    if updates:
        subs = Counter((r["sub"], update_sub(r["text"])) for r in updates)
        right = sum(n for (t, p), n in subs.items() if t == p)
        print(f"Updates sub-kind accuracy: {right} of {len(updates)} ({right / len(updates):.0%})")
    if show_errors:
        print("\nErrors:")
        for row, (truth, guess) in zip(rows, pairs):
            if truth != guess:
                print(f"- {truth} -> {guess}: [{row['sender']}] {row['text'][:90]}")


def uci(path: str, show_errors: bool) -> None:
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            label, _, text = line.rstrip("\n").partition("\t")
            rows.append((label, text))
    kept = Counter()
    errors = []
    for label, text in rows:
        guess = classify(Chat(sender="+13125550100", text=text))[0]
        kept[(label, guess)] += 1
        if show_errors and (label == "ham") != (guess == "personal"):
            errors.append((label, guess, text))
    ham = sum(n for (l, _), n in kept.items() if l == "ham")
    spam = sum(n for (l, _), n in kept.items() if l == "spam")
    ham_bundled = ham - kept[("ham", "personal")]
    spam_caught = spam - kept[("spam", "personal")]
    print(f"\n## UCI SMS Spam Collection: {ham} ham, {spam} spam\n")
    print("| true \\ predicted | " + " | ".join(LABELS) + " |\n|---" * 1 + "|---" * len(LABELS) + "|")
    for label in ["ham", "spam"]:
        print(f"| {label} | " + " | ".join(str(kept[(label, p)]) for p in LABELS) + " |")
    print(f"\nHam wrongly taken out of Personal: {ham_bundled} of {ham} ({ham_bundled / ham:.2%})")
    print(f"Spam taken out of Personal: {spam_caught} of {spam} ({spam_caught / spam:.1%})")
    if show_errors:
        for label, guess, text in errors[:60]:
            print(f"- {label} -> {guess}: {text[:100]}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("sets", nargs="*")
    parser.add_argument("--uci")
    parser.add_argument("--show-errors", action="store_true")
    parser.add_argument("--replied-as", type=int, default=1)
    args = parser.parse_args()
    global REPLIED_AS
    REPLIED_AS = args.replied_as
    for path in args.sets:
        report(Path(path).name, load(path), args.show_errors)
    if args.uci:
        uci(args.uci, args.show_errors)


if __name__ == "__main__":
    main()
