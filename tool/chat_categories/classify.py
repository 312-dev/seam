"""Rule-based chat category classifier, a prototype for Seam's bundles.

Sorts a chat into personal, updates, codes, offers or spam from what the
device knows about it: who the sender is (a short code, an alphanumeric
sender ID, a ten-digit number, a saved contact), whether it is a group,
which network it is on, how many messages the user has sent in it, and the
text of its latest message.
Nothing leaves the device and nothing is learned: every decision is a rule
below, in the order it is tried.

The one-time code finder is a port of findOneTimeCode in
lib/utils/one_time_code.dart, so the Codes category agrees with the Copy
button. Change the two together.

    python3 tool/chat_categories/classify.py "<sender>" "<text>"
"""

from __future__ import annotations

import re
import sys
from dataclasses import dataclass

# --- One-time codes (port of lib/utils/one_time_code.dart) -----------------

_KEYWORD = re.compile(
    r"\b(?:codes?|otp|passcodes?|pass code|verification|verify|pin|"
    r"one[- ]time|2fa|is your)\b",
    re.IGNORECASE,
)
_DIGIT_RUN = re.compile(r"\d+(?:[ -]\d+)*")
_AMOUNT_AFTER = re.compile(
    r"^\s*(?:%|usd\b|eur\b|gbp\b|dollars?\b|euros?\b|pounds?\b|k\b|m\b)",
    re.IGNORECASE,
)
_MAX_KEYWORD_DISTANCE = 40


def _code_of_run(text: str, run: re.Match) -> str | None:
    groups = re.split(r"[ -]", run.group(0))
    digits = "".join(groups)
    if len(groups) == 1:
        if len(digits) < 4 or len(digits) > 8:
            return None
    elif len(groups) != 2 or any(len(g) < 3 or len(g) > 4 for g in groups):
        return None
    before = "" if run.start() == 0 else text[run.start() - 1]
    after = "" if run.end() == len(text) else text[run.end()]
    if re.match(r"[\w$€£¥+(/.,:]", before):
        return None
    if re.match(r"\w|%", after):
        return None
    if (
        re.match(r"[/.,:]", after)
        and run.end() + 1 < len(text)
        and text[run.end() + 1].isdigit()
    ):
        return None
    if (
        before == "-"
        and run.start() >= 2
        and not re.match(r"[A-Za-z]", text[run.start() - 2])
    ):
        return None
    lead = text[: run.start()].rstrip()
    if lead and re.search(r"[\d)$€£¥]$", lead):
        return None
    if _AMOUNT_AFTER.match(text[run.end():]):
        return None
    return digits


def _is_year(code: str) -> bool:
    return len(code) == 4 and 1900 <= int(code) <= 2099


def _introduces(text: str, keyword: re.Match, run: re.Match) -> bool:
    return keyword.end() <= run.start() and bool(
        re.match(
            r"^\s*(?:[:#-]\s*|is\s+)?$",
            text[keyword.end(): run.start()],
            re.IGNORECASE,
        )
    )


_SIGN_IN_PHRASE = re.compile(
    r"\b(?:enter|use)\s+\d{4,8}\s+(?:to|for)\s+(?:sign|log)[\s-]?in\b",
    re.IGNORECASE | re.ASCII,
)
_PASSCODE_KEYWORD = re.compile(
    r"\b(?:codes?|otp|passcodes?|pass code|verification|pin)\b",
    re.IGNORECASE | re.ASCII,
)
_ALPHANUMERIC_CODE = re.compile(
    r"(?<![\w#-])(?:[A-Z0-9]{3,4}-[A-Z0-9]{3,4}|[A-Z0-9]{6,8})(?![\w-])",
    re.ASCII,
)
_PROMOTION = re.compile(
    r"\b(?:promo|coupon|discount|use code|with code|off)\b|%",
    re.IGNORECASE | re.ASCII,
)


def _distance(keyword: re.Match, run: re.Match) -> int:
    if keyword.end() <= run.start():
        return run.start() - keyword.end()
    if keyword.start() >= run.end():
        return keyword.start() - run.end()
    return 0


def find_one_time_code(text: str) -> str | None:
    keywords = list(_KEYWORD.finditer(text)) + list(_SIGN_IN_PHRASE.finditer(text))
    if not keywords:
        return None
    best = None
    best_distance = _MAX_KEYWORD_DISTANCE + 1

    def consider(code: str, run: re.Match, near: list) -> None:
        nonlocal best, best_distance
        for keyword in near:
            distance = _distance(keyword, run)
            if distance >= best_distance:
                continue
            if _is_year(code) and not _introduces(text, keyword, run):
                continue
            best = code
            best_distance = distance

    for run in _DIGIT_RUN.finditer(text):
        code = _code_of_run(text, run)
        if code is not None:
            consider(code, run, keywords)
    if not _PROMOTION.search(text):
        passcode_keywords = list(_PASSCODE_KEYWORD.finditer(text))
        for run in _ALPHANUMERIC_CODE.finditer(text):
            code = run.group(0)
            if len(re.findall(r"\d", code)) < 2 or not re.search("[A-Z]", code):
                continue
            consider(code, run, passcode_keywords)
    return best


# --- Senders ---------------------------------------------------------------

_SHORT_CODE = re.compile(r"^\d{5,6}$")
_PHONE = re.compile(r"^\+?1?\d{10}$")
_TOLL_FREE = re.compile(r"^\+?1?8(00|33|44|55|66|77|88)\d{7}$")
# An alphanumeric sender ID or business name: one token of letters, digits
# and a few marks ("ParkSpot", "HarborviewHotel"). Carriers cap SMS sender
# IDs at 11 characters, but RCS and bridged business names run longer, so
# length is not checked. A name with a space is taken for a person's.
_ALPHANUMERIC = re.compile(r"^[A-Za-z0-9&._-]{2,}$")


def sender_type(sender: str, saved_contact: bool) -> str:
    """One of contact, short_code, toll_free, alphanumeric, number, named."""
    if saved_contact:
        return "contact"
    bare = re.sub(r"[\s().-]", "", sender)
    if _SHORT_CODE.match(bare):
        return "short_code"
    if _TOLL_FREE.match(bare):
        return "toll_free"
    if _PHONE.match(bare):
        return "number"
    if _ALPHANUMERIC.match(sender) and re.search(r"[A-Za-z]", sender):
        return "alphanumeric"
    # A display name from a bridge (WhatsApp, Signal) that is not saved.
    return "named"


BUSINESS = {"short_code", "toll_free", "alphanumeric"}

# --- Content signals -------------------------------------------------------

# Transactional and informational words that settle Updates even when the
# message also advertises ("Your order shipped! 10% off next time").
_STRONG_UPDATE = re.compile(
    r"\b(?:shipped|has shipped|delivered|out for delivery|tracking|track(?:ing)?:"
    r"|order\s*#?\s*\d|order (?:is |was |has )?(?:confirmed|ready|placed)"
    r"|prescription|\brx\b|refill|pharmacy|claim\(?s?\)?|appointment"
    r"|card ending|ending in \d|purchase (?:of|was)|charge (?:of|at)"
    r"|payment (?:of|to|was|received|is due|due)|bill (?:of|is)|autopay"
    r"|\bflight\b|boarding|departs|gate [a-z]?\d|reservation|confirmed for"
    r"|table for|check[- ]?in|your room|your driver|is arriving|plate"
    r"|parking|toll|results are|test results|password (?:was|has been) "
    r"(?:changed|reset)|new sign[- ]in|new login|signed in|outage"
    r"|restoration|school is closed|closed tomorrow|weather (?:alert|warning)"
    r"|warning in effect|ready for pickup|is ready|renews? on|balance"
    r"|statement|fraud alert|did you (?:attempt|make|authorize)"
    r"|received|thank you for your (?:payment|order))\b",
    re.IGNORECASE,
)

_WEAK_UPDATE = re.compile(
    r"\b(?:order|package|deliver\w*|reminder|confirm\w*|reschedul\w*|due"
    r"|account|alert|receipt|total|payment|invoice|booking|booked|scheduled"
    r"|status|update|eta|pickup|pick up|office|clinic|dr\.|doctor|dental"
    r"|visit|membership|subscription)\b",
    re.IGNORECASE,
)

_PROMO = re.compile(
    r"(?:\d+\s?%\s?off|\$\d+(?:\.\d\d)? off|\bsale\b|\bdeals?\b|\bcoupons?\b"
    r"|\bpromo\b|\bbogo\b|free shipping|shop now|new arrivals|just dropped"
    r"|limited time|last chance|today only|ends (?:tonight|today|at midnight|soon)"
    r"|\bexclusive\b|double points|\d+x (?:points|rewards)|\bvip\b"
    r"|text club|reply y to join|chip in|donat\w+|\bcart\b|\bflash\b"
    r"|first month free|free (?:trial|gift|month)|use code|with code"
    r"|code:? [A-Z0-9]*[A-Z][A-Z0-9]{3,}\b|\bsave (?:\$|up to|\d)|craving"
    r"|shop\b|\bjoin (?:us|now|today|by))",
    re.IGNORECASE,
)

# Scam tells, only trusted from an unknown ten-digit number: carriers vet
# short codes, and scams come from ordinary numbers.
_SPAM = re.compile(
    r"(?:unpaid toll|toll (?:bill|balance|charge)|avoid (?:a )?\$?\d+ (?:late )?fee"
    r"|on hold due|incomplete address|redeliver|update within|locked|suspended"
    r"|verify your identity|unusual activity|you(?:'ve| have)? won|congratulations"
    r"|claim (?:now|your)|gift card|prize|pre-?approved|no credit check|\bloan\b"
    r"|crypto|bitcoin|usdt|investment opportunity|\$\d+(?:/| per )day|part[- ]time job"
    r"|recruiter|work from home|act now|final notice)",
    re.IGNORECASE,
)

# Codes that findOneTimeCode misses for want of a keyword: "Enter 604117 to
# sign in", "Use 5521 to verify". Trusted only from business senders.
_CODE_PHRASE = re.compile(
    r"\b(?:enter|use)\s+\d{4,8}\b|\b\d{4,8}\s+(?:to|for)\s+(?:sign|log)\s?in\b"
    r"|\b\d{4,8} is your\b",
    re.IGNORECASE,
)

# A business asking for a reply, the mark of a reminder from an ordinary
# number ("Reply C to confirm", "Text back to reschedule").
_ASKS_REPLY = re.compile(
    r"\breply\s+(?:\w{1,3}|yes|stop)\b|\btext back\b|\bto confirm\b|\bto reschedule\b",
    re.IGNORECASE,
)

_LINK = re.compile(r"(?:https?://|www\.|\b[\w-]+\.(?:com|net|org|co|ly|example|info|xyz|top)\b)")


@dataclass
class Chat:
    sender: str
    text: str
    kind: str = "dm"
    saved_contact: bool = False
    # Messages the user has sent in the chat.
    sent: int = 0
    # Whether the chat is SMS (or RCS) through a phone bridge. Chats on
    # other networks (WhatsApp, Signal, Matrix) are always Personal.
    sms: bool = True


# Messages the user must have sent to an SMS sender, short code included,
# before the chat counts as Personal whatever it says (Apple Messages uses
# the same three).
SENT_FOR_PERSONAL = 3


def classify(chat: Chat) -> tuple[str, str]:
    """The chat's category and the rule that chose it."""
    kind = sender_type(chat.sender, chat.saved_contact)
    text = chat.text
    if chat.kind == "group":
        return "personal", "group"
    if kind == "contact":
        return "personal", "saved contact"
    if not chat.sms:
        return "personal", "not SMS"
    if chat.sent >= SENT_FOR_PERSONAL:
        return "personal", f"sent {SENT_FOR_PERSONAL} or more"
    business = kind in BUSINESS
    code = find_one_time_code(text)
    if code is not None and kind != "named":
        return "codes", "one-time code"
    if kind in BUSINESS and _CODE_PHRASE.search(text):
        return "codes", "code phrase from a business"
    if kind == "named":
        # Matrix, WhatsApp or Signal names: people, not short codes.
        return "personal", "named sender"
    strong = _STRONG_UPDATE.search(text)
    promo = _PROMO.search(text)
    weak = _WEAK_UPDATE.search(text)
    if kind == "number":
        if _SPAM.search(text) and (_LINK.search(text) or not strong):
            return "spam", "scam words from a number"
        if strong or (weak and _ASKS_REPLY.search(text)):
            return "updates", "transactional words from a number"
        if promo and _LINK.search(text):
            return "offers", "promotion from a number"
        return "personal", "number, nothing else"
    # A business: short code, toll-free number or sender ID.
    if strong:
        return "updates", "transactional words"
    if promo:
        return "offers", "promotional words"
    if weak:
        return "updates", "account words"
    return "updates", "business sender"


# Sub-kinds of Updates, measured to decide whether Updates should split.
_SUBS = [
    ("health", r"pharmac|prescription|\brx\b|refill|dental|dentist|dr\.|doctor|clinic|"
     r"patient|lab|test results|health|medical|vision|optometr|vaccin"),
    ("finance", r"card ending|ending in|purchase|charge|payment|paid|bill\b|balance|"
     r"statement|deposit|withdraw|transfer|fraud|bank|claim|insurance|autopay|venmo|zelle|"
     r"\$\d"),
    ("travel", r"flight|gate|depart|boarding|airline|driver|ride|plate|parking|park\b|"
     r"toll|hotel|room|check[- ]?in|train|transit|uber|lyft"),
    ("orders", r"order|ship|deliver|package|track|parcel|usps|ups\b|fedex|out for"),
    ("appointments", r"appointment|reservation|table for|booked|booking|salon|"
     r"haircut|vehicle|oil|service|confirm"),
    ("account", r"password|sign[- ]?in|login|account|subscription|renew|membership|"
     r"outage|power|school|closed|alert|warning|weather"),
]


def update_sub(text: str) -> str:
    for name, pattern in _SUBS:
        if re.search(pattern, text, re.IGNORECASE):
            return name
    return "account"


if __name__ == "__main__":
    sender, body = sys.argv[1], sys.argv[2]
    print(*classify(Chat(sender=sender, text=body)), sep="\t")
