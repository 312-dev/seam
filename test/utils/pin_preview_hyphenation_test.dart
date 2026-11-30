// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/pin_preview_hyphenation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The width a pin's preview text has.
const double width = 80;

/// The preview's style: the theme's labelSmall at 11 with 0.5 of tracking
/// and a line height of 1.15.
const style = TextStyle(
  fontFamily: 'GoogleSansFlex',
  fontSize: 11,
  fontWeight: FontWeight.w500,
  letterSpacing: 0.5,
  height: 1.15,
);

String hyphenate(String text, {String language = 'en', double w = width}) =>
    hyphenatePreview(text, style: style, maxWidth: w, languageCode: language);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  /// The lines [text] makes in [width].
  List<String> lines(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);
    final out = <String>[];
    var at = 0;
    for (final _ in painter.computeLineMetrics()) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      out.add(text.substring(at, end).trimRight());
      at = end;
    }
    return out;
  }

  group('Hyphenator', () {
    test('finds syllable breaks in English', () {
      final breaks = Hyphenator.forLanguage('en').breaks('miscalculated');
      const word = 'miscalculated';
      final pieces = [
        for (var i = 0; i < breaks.length; i++)
          word.substring(i == 0 ? 0 : breaks[i - 1], breaks[i]),
      ];
      expect(pieces.join('-'), startsWith('mis-cal-cu'));
    });

    test('keeps two letters in front and three behind', () {
      for (final word in ['unbelievable', 'international', 'strengths']) {
        for (final at in Hyphenator.forLanguage('en').breaks(word)) {
          expect(at, greaterThanOrEqualTo(2));
          expect(word.length - at, greaterThanOrEqualTo(3));
        }
      }
    });

    test('honours an exception and another language', () {
      expect(Hyphenator.forLanguage('en').breaks('project'), isEmpty);
      expect(
        Hyphenator.forLanguage('de').breaks('Donaudampfschiff'),
        isNotEmpty,
      );
    });

    test('falls back to English', () {
      expect(
        Hyphenator.forLanguage('xx').breaks('miscalculated'),
        Hyphenator.forLanguage('en').breaks('miscalculated'),
      );
    });
  });

  group('hyphenatePreview', () {
    test('fills the first line before breaking, in the mockup\'s shape', () {
      const text = 'I miscalculated the tip again';
      // Unbroken, the first line is the "I" alone.
      expect(lines(text).first, 'I');
      final result = hyphenate(text);
      expect(result, startsWith('I miscal'));
      final shown = lines(result);
      expect(shown.first, startsWith('I miscal'));
      expect(shown.first, endsWith('-'));
      expect(result.replaceAll('-\n', ''), text);
    });

    test('leaves text that fits one line alone', () {
      expect(hyphenate('see you soon'), 'see you soon');
      expect(hyphenate('ok'), 'ok');
      expect(hyphenate(''), '');
    });

    test('leaves a word that wraps whole onto the second line alone', () {
      expect(hyphenate('hello wonderful'), 'hello wonderful');
    });

    test('does not break links, addresses, numbers or emoji', () {
      for (final text in [
        'I read https://example.com/miscalculated-things',
        'I wrote me@miscalculated.example.org',
        'I counted 1234567890123456789',
        'I sent \u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}\u{1F600}',
        'I saw v1.2.3-miscalculated',
      ]) {
        expect(hyphenate(text), isNot(contains('-\n')), reason: text);
      }
    });

    test('keeps punctuation around the word outside the break', () {
      final result = hyphenate('I "miscalculated" it');
      expect(result, contains('-\n'));
      expect(result.replaceAll('-\n', ''), 'I "miscalculated" it');
    });

    test('keeps all the text, so the ellipsis cuts only the end', () {
      const text = 'I miscalculated the tip again and again and again';
      expect(hyphenate(text).replaceAll('-\n', ''), text);
    });

    test('breaks in the language given', () {
      final result = hyphenate('Das ist Donaudampfschifffahrt hier');
      expect(
        result.replaceAll('-\n', ''),
        'Das ist Donaudampfschifffahrt hier',
      );
    });

    test('gives the same text for a repeat', () {
      final first = hyphenate('I miscalculated the tip again');
      expect(hyphenate('I miscalculated the tip again'), first);
    });
  });
}
