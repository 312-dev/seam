// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/mention_controller.dart';
import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _drew = '@imessage_drew:x';
const _mia = '@imessage_mia:x';

/// A composer saying [text] with [mentions] bound, the caret at [caret]
/// (the end when null).
MentionController composer(
  String text,
  List<ComposerMention> mentions, {
  int? caret,
}) {
  final controller = MentionController()..setTextWithMentions(text, mentions);
  if (caret != null) {
    controller.selection = TextSelection.collapsed(offset: caret);
  }
  return controller;
}

/// What a keyboard that only changes the text (Gboard, the iOS keyboard)
/// does: the new text and caret, no key event.
void keyboardSets(MentionController controller, String text, int caret) =>
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );

void main() {
  group('Backspace from a soft keyboard, as a change of text', () {
    test('at a mention\'s end takes its last word, keeping it a mention', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      keyboardSets(c, 'Drew Anderse', 12);
      expect(c.text, 'Drew');
      expect(c.mentions, [const ComposerMention(0, 4, _drew)]);
      expect(c.selection, const TextSelection.collapsed(offset: 4));
    });

    test('on its last word takes the whole mention, leaving nothing', () {
      final c = composer('Drew', [const ComposerMention(0, 4, _drew)]);
      keyboardSets(c, 'Dre', 3);
      expect(c.text, '');
      expect(c.mentions, isEmpty);
    });

    test('after the space that follows a picked mention takes the space', () {
      final c = composer('Drew Andersen ', [
        const ComposerMention(0, 13, _drew),
      ]);
      keyboardSets(c, 'Drew Andersen', 13);
      expect(c.text, 'Drew Andersen');
      expect(c.mentions, [const ComposerMention(0, 13, _drew)]);
    });

    test('inside a message moves what follows along', () {
      final c = composer('hi Drew Andersen and Mia Chen', [
        const ComposerMention(3, 16, _drew),
        const ComposerMention(21, 29, _mia),
      ], caret: 16);
      keyboardSets(c, 'hi Drew Anderse and Mia Chen', 15);
      expect(c.text, 'hi Drew and Mia Chen');
      expect(c.mentions, [
        const ComposerMention(3, 7, _drew),
        const ComposerMention(12, 20, _mia),
      ]);
      expect(c.selection, const TextSelection.collapsed(offset: 7));
    });

    test('the same letter next to the caret is told apart', () {
      // "Ann" then a plain "n": Backspace at the mention's end deletes the
      // mention's last letter, not the "n" after it, so the mention goes.
      final c = composer('Annn', [const ComposerMention(0, 3, _drew)]);
      c.selection = const TextSelection.collapsed(offset: 3);
      keyboardSets(c, 'Ann', 2);
      expect(c.text, 'n');
      expect(c.mentions, isEmpty);
    });
  });

  group('text rewritten inside a mention ends it, keeping the text', () {
    test('autocorrect', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.value = const TextEditingValue(
        text: 'Drew Anderson',
        selection: TextSelection.collapsed(offset: 13),
      );
      expect(c.text, 'Drew Anderson');
      expect(c.mentions, isEmpty);
    });

    test('an input method composing a word inside it', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      // The keyboard composes "Andersen" again and changes it.
      c.value = const TextEditingValue(
        text: 'Drew Andersin',
        selection: TextSelection.collapsed(offset: 13),
        composing: TextRange(start: 5, end: 13),
      );
      expect(c.text, 'Drew Andersin');
      expect(c.mentions, isEmpty);
    });

    test('paste over part of it', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.selection = const TextSelection(baseOffset: 2, extentOffset: 8);
      c.value = const TextEditingValue(
        text: 'Drxxersen',
        selection: TextSelection.collapsed(offset: 4),
      );
      expect(c.text, 'Drxxersen');
      expect(c.mentions, isEmpty);
    });

    test('a cut in the middle of its last word', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.selection = const TextSelection(baseOffset: 7, extentOffset: 13);
      c.value = const TextEditingValue(
        text: 'Drew An',
        selection: TextSelection.collapsed(offset: 7),
      );
      expect(c.mentions, isEmpty);
    });

    test('a cut of its last word keeps the words before it', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.selection = const TextSelection(baseOffset: 5, extentOffset: 13);
      c.value = const TextEditingValue(
        text: 'Drew ',
        selection: TextSelection.collapsed(offset: 5),
      );
      expect(c.text, 'Drew ');
      expect(c.mentions, [const ComposerMention(0, 4, _drew)]);
    });
  });

  group('mentions move with the text around them', () {
    test('typed before one', () {
      final c = composer('Drew Andersen', [
        const ComposerMention(0, 13, _drew),
      ], caret: 0);
      keyboardSets(c, 'hey Drew Andersen', 4);
      expect(c.mentions, [const ComposerMention(4, 17, _drew)]);
    });

    test('deleted before one', () {
      final c = composer('hey Drew Andersen', [
        const ComposerMention(4, 17, _drew),
      ], caret: 4);
      c.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
      keyboardSets(c, 'Drew Andersen', 0);
      expect(c.mentions, [const ComposerMention(0, 13, _drew)]);
    });

    test('typed right after one, which stays as it is', () {
      final c = composer('Drew', [const ComposerMention(0, 4, _drew)]);
      keyboardSets(c, 'Drew!', 5);
      expect(c.mentions, [const ComposerMention(0, 4, _drew)]);
    });

    test('two mentions, one at each end of the message', () {
      final c = composer('Drew Andersen and Mia Chen', [
        const ComposerMention(0, 13, _drew),
        const ComposerMention(18, 26, _mia),
      ]);
      keyboardSets(c, 'Drew Andersen and Mia Che', 25);
      expect(c.text, 'Drew Andersen and Mia');
      expect(c.mentions, [
        const ComposerMention(0, 13, _drew),
        const ComposerMention(18, 21, _mia),
      ]);
    });
  });

  group('the caret', () {
    test('landing inside a mention selects it', () {
      final c = composer('Drew Andersen see', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.selection = const TextSelection.collapsed(offset: 6);
      expect(c.selection, const TextSelection(baseOffset: 0, extentOffset: 13));
    });

    test('typing over a selected mention replaces it with plain text', () {
      final c = composer('Drew Andersen see', [
        const ComposerMention(0, 13, _drew),
      ]);
      c.selection = const TextSelection.collapsed(offset: 6);
      c.value = const TextEditingValue(
        text: 'x see',
        selection: TextSelection.collapsed(offset: 1),
      );
      expect(c.text, 'x see');
      expect(c.mentions, isEmpty);
    });
  });

  group('a hardware keyboard', () {
    Future<MentionController> field(WidgetTester tester) async {
      final c = composer('hi Drew Andersen', [
        const ComposerMention(3, 16, _drew),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: MentionActions(
              controller: c,
              child: TextField(controller: c, autofocus: true),
            ),
          ),
        ),
      );
      await tester.pump();
      c.selection = const TextSelection.collapsed(offset: 16);
      await tester.pump();
      return c;
    }

    testWidgets('Backspace takes the last word, as a soft keyboard does', (
      tester,
    ) async {
      final c = await field(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(c.text, 'hi Drew');
      expect(c.mentions, [const ComposerMention(3, 7, _drew)]);
    });

    testWidgets(
      'Ctrl+Backspace takes the whole mention',
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.android,
      }),
      (tester) async {
        final c = await field(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(c.text, 'hi ');
        expect(c.mentions, isEmpty);
      },
    );

    testWidgets(
      'Alt+Backspace takes the whole mention on a Mac',
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
      (tester) async {
        final c = await field(tester);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        expect(c.text, 'hi ');
        expect(c.mentions, isEmpty);
      },
    );

    testWidgets(
      'Option+Backspace on an iPad keyboard, which iOS sends as a selector, '
      'takes the whole mention',
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      (tester) async {
        final c = await field(tester);
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .performSelector('deleteWordBackward:');
        await tester.pump();
        expect(c.text, 'hi ');
        expect(c.mentions, isEmpty);
      },
    );

    testWidgets(
      'Ctrl+Backspace away from a mention deletes a word as it does',
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
      (tester) async {
        final c = await field(tester);
        c.setTextWithMentions('hi there friend', const []);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(c.text, 'hi there ');
      },
    );
  });

  group('drafts', () {
    test('mentions survive JSON', () {
      final c = composer('Drew and Mia', [
        const ComposerMention(0, 4, _drew),
        const ComposerMention(9, 12, _mia),
      ]);
      expect(ComposerMention.listFromJson(c.mentionsJson), c.mentions);
    });

    test('a draft kept without mentions, or with broken ones, has none', () {
      expect(ComposerMention.listFromJson(null), isEmpty);
      expect(ComposerMention.listFromJson('not json'), isEmpty);
      expect(ComposerMention.listFromJson('{"start": 0}'), isEmpty);
    });
  });
}
