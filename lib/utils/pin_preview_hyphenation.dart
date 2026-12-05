// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/hyphenation_patterns.dart';
import 'package:flutter/painting.dart';

/// Where a word may be broken, by Knuth-Liang patterns (see
/// `hyphenation_patterns.dart`).
class Hyphenator {
  /// The fewest letters that stay before a break, and after it.
  static const int minBefore = 2, minAfter = 3;

  final Map<String, List<int>> _patterns = {};
  final Map<String, Set<int>> _exceptions = {};
  int _longest = 0;

  Hyphenator._(String patterns, String exceptions) {
    for (final pattern in patterns.split(' ')) {
      if (pattern.isEmpty) continue;
      final letters = StringBuffer();
      final levels = <int>[0];
      for (final rune in pattern.runes) {
        final char = String.fromCharCode(rune);
        final digit = int.tryParse(char);
        if (digit != null) {
          levels[levels.length - 1] = digit;
        } else {
          letters.write(char);
          levels.add(0);
        }
      }
      final key = letters.toString();
      _patterns[key] = levels;
      if (key.length > _longest) _longest = key.length;
    }
    for (final exception in exceptions.split(' ')) {
      if (exception.isEmpty) continue;
      final breaks = <int>{};
      var length = 0;
      for (final rune in exception.runes) {
        if (rune == 0x2d) {
          breaks.add(length);
        } else {
          length++;
        }
      }
      _exceptions[exception.replaceAll('-', '')] = breaks;
    }
  }

  static final Map<String, Hyphenator> _byLanguage = {};

  /// The hyphenator for [languageCode], or English for a language without
  /// patterns.
  static Hyphenator forLanguage(String languageCode) => _byLanguage.putIfAbsent(
    languageCode,
    () {
      final data = hyphenationData[languageCode] ?? hyphenationData[_fallback]!;
      return Hyphenator._(data.patterns, data.exceptions);
    },
  );

  static const String _fallback = 'en';

  /// The offsets in [word] a hyphen may stand at, ascending. A break at `n`
  /// leaves the first `n` letters before it. [word] is letters only.
  List<int> breaks(String word) {
    final lower = word.toLowerCase();
    final length = lower.length;
    if (length < minBefore + minAfter) return const [];
    final exception = _exceptions[lower];
    if (exception != null) {
      return [
        for (final at in exception)
          if (at >= minBefore && length - at >= minAfter) at,
      ]..sort();
    }
    final marked = '.$lower.';
    final levels = List<int>.filled(marked.length + 1, 0);
    for (var start = 0; start < marked.length; start++) {
      final stop = (start + _longest).clamp(0, marked.length);
      for (var end = start + 1; end <= stop; end++) {
        final found = _patterns[marked.substring(start, end)];
        if (found == null) continue;
        for (var i = 0; i < found.length; i++) {
          if (found[i] > levels[start + i]) levels[start + i] = found[i];
        }
      }
    }
    // levels[k] sits before marked[k]; marked[1] is the word's first letter.
    return [
      for (var at = minBefore; at <= length - minAfter; at++)
        if (levels[at + 1].isOdd) at,
    ];
  }
}

/// A word to hyphenate: letters, possibly marks (accents), and nothing else.
final RegExp _letters = RegExp(r'^[\p{L}\p{M}]+$', unicode: true);

/// A character that ends a word in a preview.
bool _isSpace(String char) => char.trim().isEmpty;

/// The words longer than this many letters take a hyphen.
const int _minWordLength = 6;

final Map<Object, String> _cache = {};
const int _cacheSize = 256;

/// [text] as a pinned chat's preview bubble shows it: where the first line
/// would end short of the width, or in a word that does not fit a line at
/// all, the word breaks after its last syllable that fits, with a hyphen
/// and a line break. So "I miscalculated the tip again" in a bubble 80
/// wide reads "I miscal-" and "culated the tip again", where the text
/// alone would leave "I" on its own line and cut the word off.
///
/// The break only goes in a word of letters (not a link, an address, a
/// number or an emoji) and only where [languageCode]'s patterns allow one.
/// Flutter does not break at a soft hyphen (U+00AD) and draws no hyphen
/// there, so the break is measured and written here. The caller shows the
/// result with two lines at most and an ellipsis.
///
/// [style] and [textScaler] are those of the text that shows it, and
/// [maxWidth] the width it has. Results are kept for repeats.
String hyphenatePreview(
  String text, {
  required TextStyle style,
  required double maxWidth,
  TextScaler textScaler = TextScaler.noScaling,
  TextDirection textDirection = TextDirection.ltr,
  String languageCode = 'en',
}) {
  final key = (text, style, maxWidth, textScaler, textDirection, languageCode);
  final cached = _cache.remove(key);
  if (cached != null) return _cache[key] = cached;
  final result = _hyphenate(
    text,
    style,
    maxWidth,
    textScaler,
    textDirection,
    languageCode,
  );
  if (_cache.length >= _cacheSize) _cache.remove(_cache.keys.first);
  return _cache[key] = result;
}

String _hyphenate(
  String text,
  TextStyle style,
  double maxWidth,
  TextScaler textScaler,
  TextDirection textDirection,
  String languageCode,
) {
  TextPainter paint(String string, {double width = double.infinity}) =>
      TextPainter(
        text: TextSpan(text: string, style: style),
        textScaler: textScaler,
        textDirection: textDirection,
      )..layout(maxWidth: width);

  final whole = paint(text, width: maxWidth);
  final lines = whole.computeLineMetrics();
  if (lines.length < 2) return text;
  final lineEnd = whole.getLineBoundary(const TextPosition(offset: 0)).end;
  if (lineEnd <= 0 || lineEnd >= text.length) return text;

  // The word the first line ends in or in front of.
  var start = lineEnd;
  while (start > 0 && !_isSpace(text[start - 1])) {
    start--;
  }
  var end = lineEnd;
  while (end < text.length && !_isSpace(text[end])) {
    end++;
  }
  final cutMidWord = start < lineEnd;
  final tooWide =
      paint(text.substring(start, end), width: double.infinity).width >
      maxWidth;
  // A word that fits a line of its own and leaves the text within two lines
  // is better left whole.
  if (!cutMidWord && !tooWide && lines.length <= 2) return text;

  // Punctuation around the word stays outside the part that is hyphenated.
  var from = start;
  var to = end;
  while (from < to && !_letters.hasMatch(text[from])) {
    from++;
  }
  while (to > from && !_letters.hasMatch(text[to - 1])) {
    to--;
  }
  final word = text.substring(from, to);
  if (word.length < _minWordLength || !_letters.hasMatch(word)) return text;

  final points = Hyphenator.forLanguage(languageCode).breaks(word);
  for (final point in points.reversed) {
    final at = from + point;
    final head = '${text.substring(0, at)}-';
    if (paint(head).width <= maxWidth) {
      return '$head\n${text.substring(at)}';
    }
  }
  return text;
}
