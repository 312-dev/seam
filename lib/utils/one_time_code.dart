// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:clock/clock.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:matrix/matrix.dart';

/// How long after it was sent a code is offered for copying. Codes expire
/// within minutes, and one older than this is not worth a button.
const oneTimeCodeLifetime = Duration(minutes: 10);

/// The one-time passcode in [event], see [findOneTimeCode], when it is a
/// text message or notice from someone else sent at most
/// [oneTimeCodeLifetime] ago. A message sent with invisible ink keeps its
/// text hidden outside its bubble, so it offers no code.
///
/// The iOS notification service extension applies the same conditions to a
/// push (`NotificationService.oneTimeCode(of:ownUserId:)` in
/// ios/Notification Service Extension/NotificationService.swift): change
/// the two together.
String? oneTimeCodeOf(Event event) {
  if (event.redacted ||
      event.type != EventTypes.Message ||
      event.senderId == event.room.client.userID ||
      !{MessageTypes.Text, MessageTypes.Notice}.contains(event.messageType) ||
      effectOf(event) == MessageEffect.invisibleInk ||
      clock.now().difference(event.originServerTs) > oneTimeCodeLifetime) {
    return null;
  }
  return findOneTimeCode(event.body);
}

/// Words that say a number nearby is a one-time passcode.
final _keyword = RegExp(
  r'\b(?:codes?|otp|passcodes?|pass code|verification|verify|pin|'
  r'one[- ]time|2fa|is your)\b',
  caseSensitive: false,
);

/// "Enter 604117 to sign in", "Use 5521 for login": a verb that puts the
/// number in front of signing in counts as a keyword.
final _signInPhrase = RegExp(
  r'\b(?:enter|use)\s+\d{4,8}\s+(?:to|for)\s+(?:sign|log)[\s-]?in\b',
  caseSensitive: false,
);

/// The keywords a code of letters and digits must be near. "is your" and
/// "verify" are left out: they sit next to order and account numbers.
final _passcodeKeyword = RegExp(
  r'\b(?:codes?|otp|passcodes?|pass code|verification|pin)\b',
  caseSensitive: false,
);

/// A code of capital letters and digits, 6 to 8 of them or two groups of 3
/// or 4 joined by a hyphen ("7Q2X9B", "A7K-39Q"), standing on its own: not
/// after "#", which marks an order or reference number.
final _alphanumericCode = RegExp(
  r'(?<![\w#-])(?:[A-Z0-9]{3,4}-[A-Z0-9]{3,4}|[A-Z0-9]{6,8})(?![\w-])',
);

/// Promotion words that make a code of letters and digits a coupon
/// ("Use code THANKS10 for 10% off").
final _promotion = RegExp(
  r'\b(?:promo|coupon|discount|use code|with code|off)\b|%',
  caseSensitive: false,
);

/// A run of digits, its groups joined by single spaces or hyphens, so
/// "123 456", "555-123-4567" and "2024-05-12" are each one run.
final _digitRun = RegExp(r'\d+(?:[ -]\d+)*');

/// Text after a number that makes it an amount.
final _amountAfter = RegExp(
  r'^\s*(?:%|usd\b|eur\b|gbp\b|dollars?\b|euros?\b|pounds?\b|k\b|m\b)',
  caseSensitive: false,
);

/// How far a code may be from its keyword, in characters.
const _maxKeywordDistance = 40;

/// The one-time passcode in [text], or null if there is none.
///
/// A code is 4 to 8 digits, or two groups of 3 or 4 digits split by a space
/// or hyphen ("123 456"), within a few words of a keyword such as "code",
/// "OTP", "PIN", "verification" or "is your", or put in front of signing in
/// ("Enter 604117 to sign in"). Numbers that read as part of a phone number,
/// a date, a price or another longer number are skipped, and so is a bare
/// year unless the keyword introduces it ("code: 2024"). A digit code comes
/// back as digits only.
///
/// A code of capital letters and digits ("7Q2X9B", "A7K-39Q") needs at
/// least two digits and a letter, a passcode keyword such as "code" or
/// "PIN" within the same few words, and no promotion words in the text
/// ("promo", "% off"). It comes back as written, hyphen included, since
/// sites differ on whether they accept the hyphen.
///
/// When several candidates qualify, the one closest to a keyword wins.
///
/// The iOS notification service extension has a port of this, down to the
/// regular expressions (ios/Notification Service Extension/OneTimeCode.swift),
/// to pick the buttons of a push: change the two together, and run the cases
/// of test/utils/one_time_code_test.dart through the port with
/// scripts/check_one_time_code_swift.py.
String? findOneTimeCode(String text) {
  final keywords = [
    ..._keyword.allMatches(text),
    ..._signInPhrase.allMatches(text),
  ];
  if (keywords.isEmpty) return null;

  String? best;
  var bestDistance = _maxKeywordDistance + 1;
  void consider(String code, Match run, Iterable<Match> near) {
    for (final keyword in near) {
      final distance = _distance(keyword, run);
      if (distance >= bestDistance) continue;
      if (_isYear(code) && !_introduces(text, keyword, run)) continue;
      best = code;
      bestDistance = distance;
    }
  }

  for (final run in _digitRun.allMatches(text)) {
    final code = _codeOfRun(text, run);
    if (code != null) consider(code, run, keywords);
  }
  if (!_promotion.hasMatch(text)) {
    final passcodeKeywords = _passcodeKeyword.allMatches(text).toList();
    for (final run in _alphanumericCode.allMatches(text)) {
      final code = run[0]!;
      if (RegExp(r'\d').allMatches(code).length < 2 ||
          !RegExp('[A-Z]').hasMatch(code)) {
        continue;
      }
      consider(code, run, passcodeKeywords);
    }
  }
  return best;
}

/// How many characters lie between [keyword] and [run], 0 if they overlap.
int _distance(Match keyword, Match run) => keyword.end <= run.start
    ? run.start - keyword.end
    : keyword.start >= run.end
    ? keyword.start - run.end
    : 0;

/// The digits of [run] if its shape and surroundings fit a code.
String? _codeOfRun(String text, RegExpMatch run) {
  final groups = run[0]!.split(RegExp('[ -]'));
  final digits = groups.join();
  if (groups.length == 1) {
    if (digits.length < 4 || digits.length > 8) return null;
  } else if (groups.length != 2 ||
      groups.any((group) => group.length < 3 || group.length > 4)) {
    return null;
  }

  final before = run.start == 0 ? '' : text[run.start - 1];
  final after = run.end == text.length ? '' : text[run.end];
  // Glued to a word or symbol: "x1234", "$1234", "+1234", "(555)", or part
  // of a date, decimal or path: "12/05", "1,234", "1.5", "10:30".
  if (RegExp(r'[\w$€£¥+(/.,:]').hasMatch(before)) return null;
  if (RegExp(r'\w|%').hasMatch(after)) return null;
  if (RegExp(r'[/.,:]').hasMatch(after) &&
      run.end + 1 < text.length &&
      RegExp(r'\d').hasMatch(text[run.end + 1])) {
    return null;
  }
  // "G-123456" is a code; "12-123456" was already one run.
  if (before == '-' &&
      run.start >= 2 &&
      !RegExp(r'[A-Za-z]').hasMatch(text[run.start - 2])) {
    return null;
  }
  // The tail of a longer number: "(555) 123-4567", "$ 1234".
  final lead = text.substring(0, run.start).trimRight();
  if (lead.isNotEmpty && RegExp(r'[\d)$€£¥]$').hasMatch(lead)) return null;
  if (_amountAfter.hasMatch(text.substring(run.end))) return null;
  return digits;
}

bool _isYear(String code) {
  if (code.length != 4) return false;
  final value = int.parse(code);
  return value >= 1900 && value <= 2099;
}

/// Whether [keyword] directly introduces [run], as in "code 2024",
/// "PIN: 2024" or "code is 2024".
bool _introduces(String text, Match keyword, Match run) =>
    keyword.end <= run.start &&
    RegExp(
      r'^\s*(?:[:#-]\s*|is\s+)?$',
      caseSensitive: false,
    ).hasMatch(text.substring(keyword.end, run.start));
