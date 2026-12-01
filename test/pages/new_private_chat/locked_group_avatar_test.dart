// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/compose_widgets.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_list/chat_list_fakes.dart';

class _Delivery extends NewChatDelivery {
  @override
  Future<void> loadSources(Client client, NewChatSources sources) async =>
      sources.onChanged();

  @override
  Future<bool> hasBridges(Client client) async => false;

  @override
  Future<Timeline> openTimeline(
    ExistingChat chat, {
    void Function()? onUpdate,
  }) async => Timeline(
    room: chat.room,
    chunk: TimelineChunk(events: []),
  );
}

/// A group chat locked into New chat's To field draws its members, as the
/// chat list and the suggestions do.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('locked group avatar');
    final family = addFakeChat(client, '!family:x', 'Family');
    for (final member in ['@mia:x', '@jordan:x', '@dad:x', '@me:x']) {
      family.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': member},
          senderId: member,
          stateKey: member,
        ),
      );
    }
    addFakeChat(client, '!mia:x', 'Mia Chen', partner: '@mia:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// New chat with the chat named [name] picked into the To field.
  Future<void> pick(WidgetTester tester, String name) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: NewPrivateChat(deeplink: null, delivery: _Delivery()),
        ),
      ),
    );
    await settle(tester);
    final controller = tester.state<NewPrivateChatController>(
      find.byType(NewPrivateChat),
    );
    await controller.pickPerson(
      controller.recentPeople.firstWhere((person) => person.name == name),
    );
    await settle(tester);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  }

  testWidgets('a group chat locked into the To field shows its members', (
    tester,
  ) async {
    await pick(tester, 'Family');
    expect(find.byKey(const ValueKey('compose-to-locked')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RecipientField),
        matching: find.byType(GroupAvatar),
      ),
      findsOneWidget,
    );
    await done(tester);
  });

  testWidgets('a person in the To field keeps a chip with their avatar', (
    tester,
  ) async {
    await pick(tester, 'Mia Chen');
    expect(
      find.descendant(
        of: find.byType(RecipientField),
        matching: find.byType(GroupAvatar),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(RecipientField),
        matching: find.byType(Avatar),
      ),
      findsOneWidget,
    );
    await done(tester);
  });
}
