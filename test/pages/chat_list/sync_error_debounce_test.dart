// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list_header.dart';
import 'package:fluffychat/utils/shown_sync_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'chat_list_fakes.dart';

/// A sync failure shows only once a second one follows it, or
/// [ShownSyncStatus.errorDelay] passes with no sync working; a sync that
/// works clears it.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('sync error debounce test');
    addFakeChat(client, '!a:x', 'Drew');
  });

  tearDown(() => tearDownFakeChatList(client));

  bool toastShown() => find
      .descendant(
        of: find.byType(SyncStatusToast),
        matching: find.byType(CircularProgressIndicator),
      )
      .evaluate()
      .isNotEmpty;

  Future<void> failSync(WidgetTester tester) async {
    client.onSyncStatus.add(
      SyncStatusUpdate(
        SyncStatus.error,
        error: SdkError(exception: Exception('Failed host lookup')),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// What the SDK reports before each retry.
  Future<void> retry(WidgetTester tester) async {
    client.onSyncStatus.add(
      const SyncStatusUpdate(SyncStatus.waitingForResponse),
    );
    await tester.pump();
  }

  Future<void> pumpList(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client);
    expect(toastShown(), isFalse, reason: 'synced');
  }

  testWidgets('one failed sync shows nothing, even after a retry begins', (
    tester,
  ) async {
    await pumpList(tester);
    await failSync(tester);
    expect(toastShown(), isFalse);

    await retry(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(toastShown(), isFalse);

    client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.finished));
    await tester.pump(ShownSyncStatus.errorDelay * 2);
    expect(toastShown(), isFalse, reason: 'the success cancelled the delay');

    await finishFakeChatList(tester, client);
  });

  testWidgets('two failed syncs in a row show at once', (tester) async {
    await pumpList(tester);
    await failSync(tester);
    await retry(tester);
    await tester.pump(const Duration(seconds: 1));
    await failSync(tester);
    expect(toastShown(), isTrue);

    await finishFakeChatList(tester, client);
  });

  testWidgets('one failure with no sync working for 10 s shows', (
    tester,
  ) async {
    await pumpList(tester);
    await failSync(tester);
    await retry(tester);
    await tester.pump(
      ShownSyncStatus.errorDelay - const Duration(seconds: 1),
    );
    expect(toastShown(), isFalse, reason: 'within the delay');

    await tester.pump(const Duration(seconds: 2));
    expect(toastShown(), isTrue, reason: 'after the delay');

    await finishFakeChatList(tester, client);
  });

  testWidgets('a sync that works clears a shown failure, and the count '
      'starts over', (tester) async {
    await pumpList(tester);
    await failSync(tester);
    await failSync(tester);
    expect(toastShown(), isTrue);

    client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.finished));
    await tester.pump(const Duration(seconds: 1));
    expect(toastShown(), isFalse);

    await failSync(tester);
    expect(toastShown(), isFalse, reason: 'one failure again');
    client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.finished));
    await tester.pump();

    await finishFakeChatList(tester, client);
  });

  test('the delay is 10 s', () {
    expect(ShownSyncStatus.errorDelay, const Duration(seconds: 10));
  });
}
