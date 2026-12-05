// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Phone number normalisation for merged contacts.
///
/// Bridges format the same number in many ways (`+14045551234`,
/// `tel:+1404...`, `(404) 555-1234`, `1 404 555 1234`, or escaped as
/// `tel=3a+1404...` inside a ghost user ID). Every number goes through
/// [normalizePhone] before it is compared or stored, so two chats with the
/// same person match on exact string equality of the E.164 form.
///
/// This is deliberately not a full libphonenumber port: it only needs to
/// recognise the formats bridges actually emit and to reject things that are
/// not phone numbers (short codes, alphanumeric senders).
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:fluffychat/config/setting_keys.dart';

final _escapedByte = RegExp(r'=([0-9a-fA-F]{2})');

/// A `tel` prefix, either plain (`tel:`) or with the colon still in its
/// bridge-escaped form when the `=` was lost (`tel3a+1...`, `3a+1...`).
final _telPrefix = RegExp(r'^(?:tel:|(?:tel)?3a(?=\+))', caseSensitive: false);

/// Everything from an extension marker to the end: a URI parameter
/// (`;ext=12`, `;phone-context=...`) or a written extension (`x123`,
/// `ext. 123`, `extension 123`).
final _extension = RegExp(
  r'(?:;|(?:extension|ext\.?|x)\s*\d).*$',
  caseSensitive: false,
);

final _nonDigit = RegExp(r'\D');
final _e164 = RegExp(r'^\+\d{8,15}$');

/// Regions sharing the North American Numbering Plan (country code 1), where
/// a number without a `+` can be completed from its digit count alone.
const _nanpRegions = {'US', 'CA'};

/// Returns [raw] as an E.164 phone number (`+` and 8 to 15 digits), or null
/// when it is not a phone number.
///
/// Steps, in order:
/// 1. Decode bridge escaping (`=3a` is `:`), drop a `tel:` prefix and any
///    extension (`;ext=12`, `x123`).
/// 2. Keep only digits and a leading `+`; a leading `00` becomes `+`.
/// 3. Without a `+`, apply [defaultRegion]. For `US` and `CA` (both +1),
///    10 digits get `+1` and 11 digits starting with `1` get `+`. Other
///    regions have no rule for national numbers, so the number is rejected
///    rather than guessed.
/// 4. The result must be `+` and 8 to 15 digits. Short codes (`83356`) and
///    alphanumeric senders (`AMAZON`) fail here and return null, which lets
///    the caller fall back to name matching.
String? normalizePhone(String raw, {String defaultRegion = 'US'}) {
  // Step 1.
  var text = raw
      .replaceAllMapped(
        _escapedByte,
        (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)),
      )
      .trim()
      .replaceFirst(_telPrefix, '')
      .replaceFirst(_extension, '')
      .trim();

  // Step 2.
  final hasPlus = text.startsWith('+');
  text = text.replaceAll(_nonDigit, '');
  if (text.isEmpty) return null;
  var plus = hasPlus;
  if (!plus && text.startsWith('00')) {
    text = text.substring(2);
    plus = true;
  }

  // Step 3.
  if (!plus) {
    if (!_nanpRegions.contains(defaultRegion.toUpperCase())) return null;
    if (text.length == 10) {
      text = '1$text';
    } else if (!(text.length == 11 && text.startsWith('1'))) {
      return null;
    }
  }

  // Step 4.
  final result = '+$text';
  return _e164.hasMatch(result) ? result : null;
}

/// The region phone numbers are shown for ([formatPhoneForDisplay]): the
/// phone number region picked in the merged contacts settings (`US` for the
/// United States and Canada, `other` for elsewhere), else the device's
/// region. Null when neither says, and numbers then show in the
/// international format.
String? phoneDisplayRegion() {
  final setting = AppSettings.mergedContactsPhoneRegion.value;
  if (setting.isNotEmpty) return setting;
  return PlatformDispatcher.instance.locale.countryCode;
}

/// Formats an E.164 number from [normalizePhone] for people to read, as in
/// "Same number: (404) 555-1234".
///
/// A number from [region]'s own country shows in its national format, one
/// from another country in the international format; [region] is
/// [phoneDisplayRegion] unless given. Only +1 numbers (the United States
/// and Canada) have their layout here, as it is fixed: "(404) 555-1234" at
/// home, "+1 404-555-1234" elsewhere. Other countries group their digits in
/// ways that would need per-country tables, so they show in the
/// international format with the country code apart and the rest
/// unchanged ("+44 2079460958"). Anything that is not E.164, or a +1
/// number of the wrong length, is shown as given.
String formatPhoneForDisplay(String e164, {String? region}) {
  if (!_e164.hasMatch(e164)) return e164;
  final digits = e164.substring(1);
  if (digits.startsWith('1')) {
    // A +1 number has ten digits after the country code.
    if (digits.length != 11) return e164;
    final area = digits.substring(1, 4);
    final exchange = digits.substring(4, 7);
    final line = digits.substring(7);
    final home = (region ?? phoneDisplayRegion())?.toUpperCase();
    return _nanpRegions.contains(home)
        ? '($area) $exchange-$line'
        : '+1 $area-$exchange-$line';
  }
  final country = _countryCodeOf(digits);
  return country == null
      ? e164
      : '+$country ${digits.substring(country.length)}';
}

/// The two-digit country calling codes (ITU-T E.164). Of the rest, 1 and 7
/// are one digit long and the others three.
const _twoDigitCountryCodes = {
  '20', '27', '30', '31', '32', '33', '34', '36', '39', '40', '41', '43', //
  '44', '45', '46', '47', '48', '49', '51', '52', '53', '54', '55', '56', //
  '57', '58', '60', '61', '62', '63', '64', '65', '66', '81', '82', '84', //
  '86', '90', '91', '92', '93', '94', '95', '98',
};

/// The country calling code [digits] (an E.164 number without its `+`)
/// starts with, or null when too little is left after it to be a number.
String? _countryCodeOf(String digits) {
  final String code;
  if (digits.startsWith('1') || digits.startsWith('7')) {
    code = digits.substring(0, 1);
  } else if (_twoDigitCountryCodes.contains(digits.substring(0, 2))) {
    code = digits.substring(0, 2);
  } else {
    code = digits.substring(0, 3);
  }
  return digits.length - code.length >= 4 ? code : null;
}
