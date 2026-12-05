// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings_chat_categories/settings_chat_categories.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late L10n l10n;

  setUpAll(() async => l10n = await lookupL10n(const Locale('en')));

  setUp(() async {
    client = await setUpFakeChatList('settings chat categories test');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pump(WidgetTester tester) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const SettingsChatCategories(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Switch switchOf(WidgetTester tester, String title) => tester.widget<Switch>(
    find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(MergeSemantics),
      ),
      matching: find.byType(Switch),
    ),
  );

  testWidgets('every switch is on until the user turns one off', (
    tester,
  ) async {
    await pump(tester);
    expect(switchOf(tester, 'Sort chats into categories').value, isTrue);
    for (final name in ['Updates', 'Codes', 'Offers', 'Junk']) {
      expect(switchOf(tester, name).value, isTrue, reason: name);
    }
    expect(
      chatCategoriesSummary(l10n, ChatCategorySettings.of(client)),
      'On: Updates, Codes, Offers, Junk',
    );
  });

  testWidgets('a category switched off is stored in the account data', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Offers'));
    await tester.pumpAndSettle();
    expect(switchOf(tester, 'Offers').value, isFalse);
    expect(client.accountDataWrites, [ChatCategorySettings.accountDataType]);
    expect(ChatCategorySettings.of(client).isOn(ChatCategory.offers), isFalse);
    expect(
      chatCategoriesSummary(l10n, ChatCategorySettings.of(client)),
      'On: Updates, Codes, Junk',
    );
  });

  testWidgets('the master switch off disables the others and keeps their '
      'state', (tester) async {
    await ChatCategorySettings.setCategory(client, ChatCategory.junk, false);
    await pump(tester);
    await tester.tap(find.text('Sort chats into categories'));
    await tester.pumpAndSettle();
    expect(ChatCategorySettings.of(client).enabled, isFalse);
    expect(switchOf(tester, 'Updates').onChanged, isNull);
    expect(switchOf(tester, 'Updates').value, isTrue);
    expect(switchOf(tester, 'Junk').value, isFalse);
    expect(chatCategoriesSummary(l10n, ChatCategorySettings.of(client)), 'Off');
  });
}
