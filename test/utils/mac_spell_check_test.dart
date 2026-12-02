// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/composer_native_menu.dart';
import 'package:fluffychat/utils/mac_spell_check.dart';
import 'package:fluffychat/utils/markdown_context_builder.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/spell_check_ffi.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _text = 'Ths is a smple tset';

class _FakeDictionary implements SpellCheckDictionary {
  final added = <String>[];
  final ignored = <String>[];

  @override
  void add(String word) => added.add(word);

  @override
  void ignore(String word) => ignored.add(word);
}

class _FakeSpellCheckService implements SpellCheckService {
  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async => [
    if (text.contains('smple'))
      SuggestionSpan(
        TextRange(start: text.indexOf('smple'), end: text.indexOf('smple') + 5),
        const ['simple', 'sample'],
      ),
    if (text.contains('qzxw'))
      SuggestionSpan(
        TextRange(start: text.indexOf('qzxw'), end: text.indexOf('qzxw') + 4),
        const [],
      ),
  ];
}

void main() {
  group('on macOS', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'macos');
    tearDown(() => PlatformInfos.debugOperatingSystem = null);

    test('the composer checks spelling with NSSpellChecker', () {
      final configuration = messageSpellCheckConfiguration();
      expect(configuration?.spellCheckService, isA<MacSpellCheckService>());
      // Left to TextField, which gives Apple platforms the red dotted line.
      expect(configuration?.misspelledTextStyle, isNull);
      expect(messageSpellCheckDictionary(), isA<MacSpellCheckService>());
    });
  });

  group('MacSpellCheckService', () {
    const channel = MethodChannel('test/mac_spell_check');
    final calls = <MethodCall>[];
    late Object? Function(MethodCall) answer;
    final service = MacSpellCheckService(channel: channel);

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return answer(call);
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    test('turns the checker\'s spans into suggestion spans', () async {
      answer = (_) => [
        {
          'startIndex': 9,
          'endIndex': 14,
          'suggestions': ['simple', 'sample'],
        },
      ];
      final spans = await service.fetchSpellCheckSuggestions(
        const Locale('en', 'US'),
        _text,
      );
      expect(calls.single.method, 'check');
      expect(calls.single.arguments, ['en-US', _text]);
      expect(spans, [
        const SuggestionSpan(TextRange(start: 9, end: 14), [
          'simple',
          'sample',
        ]),
      ]);
    });

    test('asks nothing for blank text', () async {
      answer = (_) => fail('should not be called');
      expect(
        await service.fetchSpellCheckSuggestions(const Locale('en'), '  '),
        isEmpty,
      );
      expect(calls, isEmpty);
    });

    test('keeps the old results when the check fails', () async {
      answer = (_) => throw PlatformException(code: 'failed');
      expect(
        await service.fetchSpellCheckSuggestions(const Locale('en'), _text),
        isNull,
      );
    });

    test('learns and ignores words through the channel', () async {
      answer = (_) => null;
      service.add('Seam');
      service.ignore('qzxw');
      await Future<void>.delayed(Duration.zero);
      expect(
        [for (final c in calls) '${c.method} ${c.arguments}'],
        ['learn Seam', 'ignore qzxw'],
      );
    });
  });

  group('the right-click menu with a dictionary', () {
    Future<(TextEditingController, Offset Function(int))> pump(
      WidgetTester tester,
      SpellCheckDictionary dictionary,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextField(
                controller: controller,
                spellCheckConfiguration: SpellCheckConfiguration(
                  spellCheckService: _FakeSpellCheckService(),
                ),
                contextMenuBuilder: (_, state) => MarkdownContextBuilder(
                  editableTextState: state,
                  controller: controller,
                  dictionary: dictionary,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '$_text qzxw');
      await tester.pumpAndSettle();
      final renderEditable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      Offset at(int offset) => renderEditable.localToGlobal(
        renderEditable
            .getLocalRectForCaret(TextPosition(offset: offset))
            .center,
      );
      return (controller, at);
    }

    Future<void> rightClick(WidgetTester tester, Offset position) async {
      final gesture = await tester.startGesture(
        position,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('puts the suggestions, Ignore and Add to dictionary first', (
      tester,
    ) async {
      final dictionary = _FakeDictionary();
      final (controller, at) = await pump(tester, dictionary);
      await rightClick(tester, at(11));

      final labels = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AdaptiveTextSelectionToolbar),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .toList();
      expect(labels.take(4), [
        'simple',
        'sample',
        'Ignore',
        'Add to dictionary',
      ]);
      expect(labels, contains('Copy'));

      await tester.tap(find.text('sample'));
      await tester.pumpAndSettle();
      expect(controller.text, 'Ths is a sample tset qzxw');
      expect(find.text('Copy'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('Add to dictionary teaches the word and drops its underline', (
      tester,
    ) async {
      final dictionary = _FakeDictionary();
      final (_, at) = await pump(tester, dictionary);
      await rightClick(tester, at(11));
      await tester.tap(find.text('Add to dictionary'));
      await tester.pumpAndSettle();
      expect(dictionary.added, ['smple']);
      final state = tester.state<EditableTextState>(find.byType(EditableText));
      expect(state.findSuggestionSpanAtCursorIndex(11), isNull);
      expect(state.findSuggestionSpanAtCursorIndex(22), isNotNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a word with no suggestions says so and can be ignored', (
      tester,
    ) async {
      final dictionary = _FakeDictionary();
      final (_, at) = await pump(tester, dictionary);
      await rightClick(tester, at(22));
      expect(find.text('(No spelling suggestions)'), findsOneWidget);
      await tester.tap(find.text('Ignore'));
      await tester.pumpAndSettle();
      expect(dictionary.ignored, ['qzxw']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('away from a misspelling it has only the usual items', (
      tester,
    ) async {
      final (_, at) = await pump(tester, _FakeDictionary());
      await rightClick(tester, at(5));
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('simple'), findsNothing);
      expect(find.text('Ignore'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });
}
