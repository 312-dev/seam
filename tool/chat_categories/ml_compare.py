"""Compares the rules in classify.py with small on-device-sized models.

Needs scikit-learn and fastembed (ONNX Runtime with a ~90 MB MiniLM model,
the size class that would ship in the app), CPU only:

    uv venv .venv && uv pip install scikit-learn fastembed
    .venv/bin/python tool/chat_categories/ml_compare.py TRAIN.jsonl TEST.jsonl [--uci PATH]

Models are trained on TRAIN only and scored on TEST, so the rules (tuned on
dev.jsonl) and the models see the same held-out messages. Each model gets
the sender type (contact, short code, number, ...) and the group, contact
and replied flags as features along with the text. Also scored: the hybrid,
where the rules settle groups, contacts, named senders and one-time codes,
and the model sorts the rest. The sets say only whether the user replied,
so a reply counts as one sent message, short of the three that make an SMS
chat Personal (see classify.SENT_FOR_PERSONAL).
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from collections import Counter
from pathlib import Path

import numpy as np
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import classification_report, confusion_matrix
from sklearn.model_selection import StratifiedKFold, cross_val_predict
from sklearn.pipeline import make_pipeline

sys.path.insert(0, str(Path(__file__).parent))
from classify import (  # noqa: E402
    BUSINESS,
    Chat,
    _CODE_PHRASE,
    classify,
    find_one_time_code,
    sender_type,
)

LABELS = ["personal", "updates", "codes", "offers", "spam"]
SENDER_TYPES = ["contact", "short_code", "toll_free", "alphanumeric", "number", "named"]
EMBEDDING_MODEL = "sentence-transformers/all-MiniLM-L6-v2"


def load(path: str) -> list[dict]:
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def uci_rows(path: str) -> list[dict]:
    rows = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            label, _, text = line.rstrip("\n").partition("\t")
            rows.append(
                dict(
                    sender="+13125550100",
                    kind="dm",
                    saved_contact=False,
                    replied=False,
                    text=text,
                    label="personal" if label == "ham" else "spam",
                )
            )
    return rows


def meta(row: dict) -> list[float]:
    kind = sender_type(row["sender"], row.get("saved_contact", False))
    return [float(kind == t) for t in SENDER_TYPES] + [
        float(row.get("kind") == "group"),
        float(row.get("replied", False)),
        float(find_one_time_code(row["text"]) is not None),
    ]


def as_text(row: dict) -> str:
    """The text with the sender type as a leading token, for TF-IDF."""
    kind = sender_type(row["sender"], row.get("saved_contact", False))
    flags = [f"__{kind}__"]
    if row.get("kind") == "group":
        flags.append("__group__")
    if row.get("replied"):
        flags.append("__replied__")
    return " ".join(flags) + " " + row["text"]


def rules_settle(row: dict) -> str | None:
    """The rules' answer where they are near certain, else None."""
    kind = sender_type(row["sender"], row.get("saved_contact", False))
    if row.get("kind") == "group" or kind in ("contact", "named"):
        return "personal"
    if find_one_time_code(row["text"]) is not None:
        return "codes"
    if kind in BUSINESS and _CODE_PHRASE.search(row["text"]):
        return "codes"
    return None


def rule_label(row: dict) -> str:
    return classify(
        Chat(
            sender=row["sender"],
            text=row["text"],
            kind=row.get("kind", "dm"),
            saved_contact=row.get("saved_contact", False),
            sent=1 if row.get("replied") else 0,
        )
    )[0]


def scores(name: str, truth: list[str], guess: list[str]) -> dict:
    present = [l for l in LABELS if l in truth or l in guess]
    print(f"\n### {name}\n")
    print("Confusion (rows true, columns predicted):", present)
    print(confusion_matrix(truth, guess, labels=present))
    report = classification_report(
        truth, guess, labels=present, output_dict=True, zero_division=0
    )
    print("| category | precision | recall | F1 |\n|---|---|---|---|")
    for label in present:
        r = report[label]
        print(f"| {label} | {r['precision']:.0%} | {r['recall']:.0%} | {r['f1-score']:.2f} |")
    accuracy = sum(t == g for t, g in zip(truth, guess)) / len(truth)
    bundled = sum(1 for t, g in zip(truth, guess) if t == "personal" and g != "personal")
    people = truth.count("personal")
    print(f"Accuracy {accuracy:.1%}; personal wrongly bundled {bundled} of {people}")
    return dict(accuracy=accuracy, bundled=bundled, people=people)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("train")
    parser.add_argument("test")
    parser.add_argument("--uci")
    args = parser.parse_args()
    train, test = load(args.train), load(args.test)
    y_train = [r["label"] for r in train]
    y_test = [r["label"] for r in test]
    print(f"Train {len(train)} {dict(Counter(y_train))}; test {len(test)} {dict(Counter(y_test))}")

    # Rules.
    rules = [
        classify(
            Chat(
                sender=r["sender"],
                text=r["text"],
                kind=r.get("kind", "dm"),
                saved_contact=r.get("saved_contact", False),
                sent=1 if r.get("replied") else 0,
            )
        )[0]
        for r in test
    ]
    scores("Rules (classify.py)", y_test, rules)

    # TF-IDF word and character n-grams with logistic regression: the
    # fastText / average-word-embedding size class (well under 1 MB).
    tfidf = make_pipeline(
        TfidfVectorizer(analyzer="char_wb", ngram_range=(2, 5), sublinear_tf=True),
        LogisticRegression(max_iter=2000, C=10, class_weight="balanced"),
    )
    tfidf.fit([as_text(r) for r in train], y_train)
    tfidf_guess = list(tfidf.predict([as_text(r) for r in test]))
    scores("TF-IDF + logistic regression", y_test, tfidf_guess)

    # MiniLM sentence embeddings (ONNX) with logistic regression.
    from fastembed import TextEmbedding

    model = TextEmbedding(EMBEDDING_MODEL)
    start = time.perf_counter()
    e_train = np.array(list(model.embed([r["text"] for r in train])))
    e_test = np.array(list(model.embed([r["text"] for r in test])))
    per_message = (time.perf_counter() - start) / (len(train) + len(test)) * 1000
    print(f"\nMiniLM embedding: {per_message:.1f} ms per message on this CPU (batched)")
    x_train = np.hstack([e_train, np.array([meta(r) for r in train])])
    x_test = np.hstack([e_test, np.array([meta(r) for r in test])])
    minilm = LogisticRegression(max_iter=4000, C=10, class_weight="balanced")
    minilm.fit(x_train, y_train)
    minilm_guess = list(minilm.predict(x_test))
    scores("MiniLM embeddings + logistic regression", y_test, minilm_guess)

    # Zero-shot: the label whose description is closest to the message.
    descriptions = {
        "personal": "a personal text message from a friend, family member or acquaintance",
        "updates": "an automated notice about an order, delivery, bill, payment, bank alert, "
        "pharmacy, appointment, flight, parking or account",
        "codes": "a one-time verification code or login passcode",
        "offers": "a marketing promotion with a sale, discount, coupon or deal",
        "spam": "a scam or junk message: fake toll or package fee, prize, loan, "
        "crypto, or a suspicious link",
    }
    names = list(descriptions)
    e_labels = np.array(list(model.embed(list(descriptions.values()))))
    sims = e_test @ e_labels.T
    zero_guess = [names[i] for i in sims.argmax(axis=1)]
    scores("MiniLM zero-shot (nearest label description)", y_test, zero_guess)

    # Hybrid: rules where near certain, the MiniLM model for the rest.
    hybrid = [rules_settle(r) or g for r, g in zip(test, minilm_guess)]
    scores("Hybrid: rules first, MiniLM model for the rest", y_test, hybrid)
    hybrid_tfidf = [rules_settle(r) or g for r, g in zip(test, tfidf_guess)]
    scores("Hybrid: rules first, TF-IDF model for the rest", y_test, hybrid_tfidf)

    # Five-fold cross-validation over train and test together, a steadier
    # estimate of what a model learns from about 300 examples.
    both = train + test
    y_both = [r["label"] for r in both]
    folds = StratifiedKFold(n_splits=5, shuffle=True, random_state=0)
    e_both = np.vstack([e_train, e_test])
    x_both = np.hstack([e_both, np.array([meta(r) for r in both])])
    cv = cross_val_predict(
        LogisticRegression(max_iter=4000, C=10, class_weight="balanced"),
        x_both,
        y_both,
        cv=folds,
    )
    scores("MiniLM + LR, 5-fold cross-validation on all hand-written sets", y_both, list(cv))
    cv_hybrid = [rules_settle(r) or g for r, g in zip(both, cv)]
    scores("Hybrid with cross-validated MiniLM", y_both, cv_hybrid)

    # Gated hybrid: the model only chooses among updates, offers and codes
    # for business senders (short codes, toll-free numbers, sender IDs);
    # every other chat is left to the rules, so a person's text can only be
    # bundled by a rule.
    proba = cross_val_predict(
        LogisticRegression(max_iter=4000, C=10, class_weight="balanced"),
        x_both,
        y_both,
        cv=folds,
        method="predict_proba",
    )
    classes = sorted(set(y_both))
    allowed = [classes.index(c) for c in ("updates", "offers", "codes")]
    gated = []
    for row, p in zip(both, proba):
        settled = rules_settle(row)
        kind = sender_type(row["sender"], row.get("saved_contact", False))
        if settled:
            gated.append(settled)
        elif kind in BUSINESS:
            gated.append(classes[max(allowed, key=lambda i: p[i])])
        else:
            gated.append(rule_label(row))
    scores("Gated hybrid: rules, MiniLM only for business senders (cross-validated)", y_both, gated)
    rules_both = [rule_label(r) for r in both]
    scores("Rules on all hand-written sets, for the same comparison", y_both, rules_both)

    if args.uci:
        # Ham versus spam on the UCI set: how often a person's text would be
        # bundled away, with the models trained on the hand-written sets
        # only (no UCI data in training), then on half of UCI.
        rows = uci_rows(args.uci)
        e_uci = np.array(list(model.embed([r["text"] for r in rows])))
        x_uci = np.hstack([e_uci, np.array([meta(r) for r in rows])])
        truth = [r["label"] for r in rows]
        full = LogisticRegression(max_iter=4000, C=10, class_weight="balanced").fit(x_both, y_both)
        guess = [g if g == "personal" else "spam" for g in full.predict(x_uci)]
        scores("UCI, MiniLM + LR trained on hand-written sets only (non-personal counted as spam)", truth, guess)
        half = len(rows) // 2
        order = np.random.default_rng(0).permutation(len(rows))
        a, b = order[:half], order[half:]
        uci_model = LogisticRegression(max_iter=4000, class_weight="balanced").fit(
            x_uci[a], [truth[i] for i in a]
        )
        scores(
            "UCI, MiniLM + LR trained on the other half of UCI",
            [truth[i] for i in b],
            list(uci_model.predict(x_uci[b])),
        )


if __name__ == "__main__":
    main()
