// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:flutter_test/flutter_test.dart';

/// The labelled messages of tool/chat_categories/[name] scored by
/// [categorizeChat], as "label>category" counts. The sets say only whether
/// the user ever replied, which counts as one message sent, as
/// tool/chat_categories/evaluate.py counts it.
Map<String, int> _score(String name) {
  final counts = <String, int>{};
  final lines = File('tool/chat_categories/$name').readAsLinesSync();
  for (final line in lines.where((line) => line.trim().isNotEmpty)) {
    final row = jsonDecode(line) as Map<String, Object?>;
    final category = categorizeChat(
      ChatCategoryFacts(
        sender: row['sender'] as String,
        text: row['text'] as String,
        isGroup: row['kind'] == 'group',
        savedContact: row['saved_contact'] == true,
        sentCount: row['replied'] == true ? 1 : 0,
      ),
    ).category;
    final label = row['label'] == 'spam' ? 'junk' : row['label'] as String;
    final key = '$label>${category.name}';
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return counts;
}

ChatCategory _category(
  String sender,
  String text, {
  bool isGroup = false,
  bool savedContact = false,
  int sentCount = 0,
  bool isSms = true,
}) => categorizeChat(
  ChatCategoryFacts(
    sender: sender,
    text: text,
    isGroup: isGroup,
    savedContact: savedContact,
    sentCount: sentCount,
    isSms: isSms,
  ),
).category;

void main() {
  // The counts tool/chat_categories/evaluate.py prints for classify.py:
  // the Dart rules must sort every set exactly as the prototype does.
  group('scores as the prototype on', () {
    test('dev.jsonl', () {
      expect(_score('dev.jsonl'), {
        'codes>codes': 15,
        'offers>offers': 13,
        'personal>personal': 20,
        'junk>personal': 2,
        'junk>junk': 6,
        'updates>updates': 33,
      });
    });
    test('heldout.jsonl', () {
      expect(_score('heldout.jsonl'), {
        'codes>codes': 31,
        'codes>updates': 4,
        'offers>offers': 24,
        'offers>personal': 1,
        'offers>updates': 10,
        'personal>personal': 49,
        'personal>updates': 1,
        'junk>personal': 12,
        'junk>junk': 12,
        'junk>updates': 1,
        'updates>codes': 1,
        'updates>offers': 1,
        'updates>personal': 2,
        'updates>updates': 71,
      });
    });
  });

  group('sender kinds', () {
    const cases = {
      '72975': SenderKind.shortCode,
      '227898': SenderKind.shortCode,
      '+18885550100': SenderKind.tollFree,
      '+1 (312) 555-0142': SenderKind.number,
      '+13125550142': SenderKind.number,
      'ParkSpot': SenderKind.alphanumeric,
      'HarborviewHotel': SenderKind.alphanumeric,
      'Maria Lopez': SenderKind.named,
    };
    cases.forEach((sender, kind) {
      test(sender, () {
        expect(senderKindOf(sender, savedContact: false), kind);
      });
    });
    test('a saved contact', () {
      expect(senderKindOf('72975', savedContact: true), SenderKind.contact);
    });
  });

  group('always Personal', () {
    test('a group', () {
      expect(
        _category('55504', '30% off everything today', isGroup: true),
        ChatCategory.personal,
      );
    });
    test('a saved contact', () {
      expect(
        _category('Ana', 'your code is 482913', savedContact: true),
        ChatCategory.personal,
      );
    });
    test('a chat off SMS', () {
      expect(
        _category('55504', '30% off everything today', isSms: false),
        ChatCategory.personal,
      );
    });
    test('an SMS sender the user has sent 3 messages', () {
      expect(
        _category('55504', '30% off everything today', sentCount: 3),
        ChatCategory.personal,
      );
    });
  });

  group('sorted by content', () {
    test('two sent messages are not enough', () {
      expect(
        _category('55504', '30% off everything today', sentCount: 2),
        ChatCategory.offers,
      );
    });
    test('a code', () {
      expect(
        _category('55501', 'Your Quillfield Bank code is 482913.'),
        ChatCategory.codes,
      );
    });
    test('a code phrase from a business', () {
      expect(
        _category('86753', 'Enter 604117 to sign in.'),
        ChatCategory.codes,
      );
    });
    test('a shipment that also advertises', () {
      expect(
        _category('87654', 'Your order shipped! Use code THANKS10 next time.'),
        ChatCategory.updates,
      );
    });
    test('a promotion', () {
      expect(
        _category('55504', 'FLASH SALE! 40% off today only.'),
        ChatCategory.offers,
      );
    });
    test('a business with nothing to go on', () {
      expect(_category('55509', 'Hello from us'), ChatCategory.updates);
    });
    test('a reminder from a number', () {
      expect(
        _category(
          '+17735550142',
          'Reminder: your cleaning is Tue at 3:30pm. Reply C to confirm.',
        ),
        ChatCategory.updates,
      );
    });
    test('a scam from a number', () {
      expect(
        _category(
          '+12095550133',
          'You have an unpaid toll of \$4.15. Pay now: toll-pay.example',
        ),
        ChatCategory.junk,
      );
    });
    test('a stranger', () {
      expect(
        _category('+12245550177', 'Hey! We met at the party, it is Nina'),
        ChatCategory.personal,
      );
    });
  });
}
