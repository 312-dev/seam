// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/one_time_code.dart';

/// The categories a chat is sorted into. Personal chats are listed one by
/// one; the others collapse into one row each in the chat list.
enum ChatCategory { personal, updates, codes, offers, junk }

/// Who a chat's sender is, as far as its name or number tells.
enum SenderKind {
  /// In the user's address book or merged contacts.
  contact,

  /// A five or six digit SMS short code ("72975").
  shortCode,

  /// A US toll-free number (800, 833, 844, 855, 866, 877, 888).
  tollFree,

  /// One word of letters and digits: an SMS sender ID or a business name
  /// ("ParkSpot", "HarborviewHotel").
  alphanumeric,

  /// An ordinary ten-digit number.
  number,

  /// A name with a space or other characters: taken for a person's.
  named,
}

/// What [categorizeChat] reads of a chat. All of it is on the device.
class ChatCategoryFacts {
  /// The sender as the chat names it: a number, a short code, a sender ID
  /// or a person's name.
  final String sender;

  /// The body of the chat's latest message.
  final String text;

  final bool isGroup;

  /// Whether the sender is in the address book or a merged contact.
  final bool savedContact;

  /// How many messages the user has sent in the chat.
  final int sentCount;

  /// Whether the chat is SMS or RCS through a phone bridge. Chats on other
  /// networks (WhatsApp, Signal, Matrix) are always Personal.
  final bool isSms;

  const ChatCategoryFacts({
    required this.sender,
    required this.text,
    this.isGroup = false,
    this.savedContact = false,
    this.sentCount = 0,
    this.isSms = true,
  });
}

/// How many messages the user must have sent to an SMS sender, short codes
/// included, before the chat counts as Personal whatever it says. Apple
/// Messages stops filtering a sender at the same three.
const int sentForPersonal = 3;

final _shortCode = RegExp(r'^\d{5,6}$');
final _phone = RegExp(r'^\+?1?\d{10}$');
final _tollFree = RegExp(r'^\+?1?8(00|33|44|55|66|77|88)\d{7}$');

/// A sender ID or business name: one token of letters, digits and a few
/// marks. Carriers cap SMS sender IDs at 11 characters, but RCS and bridged
/// business names run longer, so the length is not checked.
final _alphanumeric = RegExp(r'^[A-Za-z0-9&._-]{2,}$');

SenderKind senderKindOf(String sender, {required bool savedContact}) {
  if (savedContact) return SenderKind.contact;
  final bare = sender.replaceAll(RegExp(r'[\s().-]'), '');
  if (_shortCode.hasMatch(bare)) return SenderKind.shortCode;
  if (_tollFree.hasMatch(bare)) return SenderKind.tollFree;
  if (_phone.hasMatch(bare)) return SenderKind.number;
  if (_alphanumeric.hasMatch(sender) && RegExp('[A-Za-z]').hasMatch(sender)) {
    return SenderKind.alphanumeric;
  }
  return SenderKind.named;
}

const _business = {
  SenderKind.shortCode,
  SenderKind.tollFree,
  SenderKind.alphanumeric,
};

RegExp _words(String pattern) => RegExp(pattern, caseSensitive: false);

/// Transactional and informational words that settle Updates even when the
/// message also advertises ("Your order shipped! 10% off next time").
final _strongUpdate = _words(
  r'\b(?:shipped|has shipped|delivered|out for delivery|tracking|track(?:ing)?:'
  r'|order\s*#?\s*\d|order (?:is |was |has )?(?:confirmed|ready|placed)'
  r'|prescription|\brx\b|refill|pharmacy|claim\(?s?\)?|appointment'
  r'|card ending|ending in \d|purchase (?:of|was)|charge (?:of|at)'
  r'|payment (?:of|to|was|received|is due|due)|bill (?:of|is)|autopay'
  r'|\bflight\b|boarding|departs|gate [a-z]?\d|reservation|confirmed for'
  r'|table for|check[- ]?in|your room|your driver|is arriving|plate'
  r'|parking|toll|results are|test results|password (?:was|has been) '
  r'(?:changed|reset)|new sign[- ]in|new login|signed in|outage'
  r'|restoration|school is closed|closed tomorrow|weather (?:alert|warning)'
  r'|warning in effect|ready for pickup|is ready|renews? on|balance'
  r'|statement|fraud alert|did you (?:attempt|make|authorize)'
  r'|received|thank you for your (?:payment|order))\b',
);

/// Words of an account or service notice too common to settle Updates on
/// their own.
final _weakUpdate = _words(
  r'\b(?:order|package|deliver\w*|reminder|confirm\w*|reschedul\w*|due'
  r'|account|alert|receipt|total|payment|invoice|booking|booked|scheduled'
  r'|status|update|eta|pickup|pick up|office|clinic|dr\.|doctor|dental'
  r'|visit|membership|subscription)\b',
);

final _promo = _words(
  r'(?:\d+\s?%\s?off|\$\d+(?:\.\d\d)? off|\bsale\b|\bdeals?\b|\bcoupons?\b'
  r'|\bpromo\b|\bbogo\b|free shipping|shop now|new arrivals|just dropped'
  r'|limited time|last chance|today only|ends (?:tonight|today|at midnight|soon)'
  r'|\bexclusive\b|double points|\d+x (?:points|rewards)|\bvip\b'
  r'|text club|reply y to join|chip in|donat\w+|\bcart\b|\bflash\b'
  r'|first month free|free (?:trial|gift|month)|use code|with code'
  r'|code:? [A-Z0-9]*[A-Z][A-Z0-9]{3,}\b|\bsave (?:\$|up to|\d)|craving'
  r'|shop\b|\bjoin (?:us|now|today|by))',
);

/// Scam tells, trusted only from an ordinary ten-digit number: carriers
/// vet short codes, and scams come from ordinary numbers.
final _scam = _words(
  r'(?:unpaid toll|toll (?:bill|balance|charge)|avoid (?:a )?\$?\d+ (?:late )?fee'
  r'|on hold due|incomplete address|redeliver|update within|locked|suspended'
  r'|verify your identity|unusual activity|you(?:'
  "'"
  r've| have)? won|congratulations'
  r'|claim (?:now|your)|gift card|prize|pre-?approved|no credit check|\bloan\b'
  r'|crypto|bitcoin|usdt|investment opportunity|\$\d+(?:/| per )day|part[- ]time job'
  r'|recruiter|work from home|act now|final notice)',
);

/// Codes [findOneTimeCode] misses for want of a keyword ("Enter 604117 to
/// sign in"), trusted only from business senders.
final _codePhrase = _words(
  r'\b(?:enter|use)\s+\d{4,8}\b|\b\d{4,8}\s+(?:to|for)\s+(?:sign|log)\s?in\b'
  r'|\b\d{4,8} is your\b',
);

/// A business asking for a reply, the mark of a reminder from an ordinary
/// number ("Reply C to confirm", "Text back to reschedule").
final _asksReply = _words(
  r'\breply\s+(?:\w{1,3}|yes|stop)\b|\btext back\b|\bto confirm\b'
  r'|\bto reschedule\b',
);

final _link = RegExp(
  r'(?:https?://|www\.|\b[\w-]+\.(?:com|net|org|co|ly|example|info|xyz|top)\b)',
);

/// The category of a chat from [facts], and the name of the rule that
/// chose it. The rules run in order and the first that applies wins; the
/// same rules, with the sets they are measured on, are in
/// tool/chat_categories/classify.py: change the two together. The path that
/// ends in Junk is also in ios/Notification Service Extension/ChatJunk.swift,
/// which scripts/check_chat_junk_swift.py checks against these.
({ChatCategory category, String rule}) categorizeChat(ChatCategoryFacts facts) {
  ({ChatCategory category, String rule}) result(ChatCategory c, String r) =>
      (category: c, rule: r);
  final kind = senderKindOf(facts.sender, savedContact: facts.savedContact);
  final text = facts.text;
  if (facts.isGroup) return result(ChatCategory.personal, 'group');
  if (kind == SenderKind.contact) {
    return result(ChatCategory.personal, 'saved contact');
  }
  if (!facts.isSms) return result(ChatCategory.personal, 'not SMS');
  if (facts.sentCount >= sentForPersonal) {
    return result(ChatCategory.personal, 'sent $sentForPersonal or more');
  }
  final business = _business.contains(kind);
  if (kind != SenderKind.named && findOneTimeCode(text) != null) {
    return result(ChatCategory.codes, 'one-time code');
  }
  if (business && _codePhrase.hasMatch(text)) {
    return result(ChatCategory.codes, 'code phrase from a business');
  }
  if (kind == SenderKind.named) {
    return result(ChatCategory.personal, 'named sender');
  }
  final strong = _strongUpdate.hasMatch(text);
  final promo = _promo.hasMatch(text);
  final weak = _weakUpdate.hasMatch(text);
  if (kind == SenderKind.number) {
    if (_scam.hasMatch(text) && (_link.hasMatch(text) || !strong)) {
      return result(ChatCategory.junk, 'scam words from a number');
    }
    if (strong || (weak && _asksReply.hasMatch(text))) {
      return result(ChatCategory.updates, 'transactional words from a number');
    }
    if (promo && _link.hasMatch(text)) {
      return result(ChatCategory.offers, 'promotion from a number');
    }
    return result(ChatCategory.personal, 'number, nothing else');
  }
  if (strong) return result(ChatCategory.updates, 'transactional words');
  if (promo) return result(ChatCategory.offers, 'promotional words');
  if (weak) return result(ChatCategory.updates, 'account words');
  return result(ChatCategory.updates, 'business sender');
}
