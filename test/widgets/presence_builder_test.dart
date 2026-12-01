// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'dart:async';

import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'online_status_harness.dart' show CountingPresenceStream;

/// Answers presence requests when the test says so.
class _Client extends Client {
  _Client({required super.database}) : super('presence builder test');

  final fetches = <String, Completer<CachedPresence>>{};

  final _presenceStream = CountingPresenceStream();

  @override
  CountingPresenceStream get onPresenceChanged => _presenceStream;

  @override
  Future<CachedPresence> fetchCurrentPresence(
    String userId, {
    bool fetchOnlyFromCached = false,
  }) => (fetches[userId] = Completer()).future;
}

void main() {
  late _Client client;

  Future<_Client> newClient() async {
    sqfliteFfiInit();
    return _Client(
      database: await MatrixSdkDatabase.init(
        'presence builder test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  }

  setUp(() async => client = await newClient());

  CachedPresence presence(String user, PresenceType type) =>
      CachedPresence(type, null, null, null, user);

  Future<void> show(WidgetTester tester, String? userId, [Client? other]) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PresenceBuilder(
            client: other ?? client,
            userId: userId,
            builder: (_, presence) => Text(
              presence == null
                  ? 'none'
                  : '${presence.userid} ${presence.presence.name}',
            ),
          ),
        ),
      );

  /// Delivers what is on its way, then shows it.
  Future<void> settle(WidgetTester tester) async {
    await tester.idle();
    await tester.pump();
  }

  Future<void> answer(WidgetTester tester, String user, PresenceType type) {
    client.fetches[user]!.complete(presence(user, type));
    return settle(tester);
  }

  Future<void> announce(WidgetTester tester, String user, PresenceType type) {
    client.onPresenceChanged.add(presence(user, type));
    return settle(tester);
  }

  testWidgets('a changed user is asked for and followed', (tester) async {
    await show(tester, '@a:x');
    await answer(tester, '@a:x', PresenceType.online);
    expect(find.text('@a:x online'), findsOneWidget);

    await show(tester, '@b:x');
    // Never one person's status under another's name.
    expect(find.text('none'), findsOneWidget);
    await answer(tester, '@b:x', PresenceType.unavailable);
    expect(find.text('@b:x unavailable'), findsOneWidget);

    await announce(tester, '@a:x', PresenceType.offline);
    expect(find.text('@b:x unavailable'), findsOneWidget);
    await announce(tester, '@b:x', PresenceType.online);
    expect(find.text('@b:x online'), findsOneWidget);
  });

  testWidgets('the answer for an earlier user is dropped', (tester) async {
    await show(tester, '@a:x');
    await show(tester, '@b:x');
    await answer(tester, '@a:x', PresenceType.online);
    expect(find.text('none'), findsOneWidget);

    // Also when it was for the same user, asked for again since.
    final first = client.fetches['@b:x']!;
    await show(tester, null);
    await show(tester, '@b:x');
    first.complete(presence('@b:x', PresenceType.online));
    await settle(tester);
    expect(find.text('none'), findsOneWidget);
  });

  testWidgets('a late answer does not replace a newer update', (tester) async {
    await show(tester, '@a:x');
    await announce(tester, '@a:x', PresenceType.offline);
    await answer(tester, '@a:x', PresenceType.online);
    expect(find.text('@a:x offline'), findsOneWidget);
  });

  testWidgets('no user shows no presence', (tester) async {
    await show(tester, '@a:x');
    await answer(tester, '@a:x', PresenceType.online);
    await show(tester, null);
    expect(find.text('none'), findsOneWidget);
    await announce(tester, '@a:x', PresenceType.unavailable);
    expect(find.text('none'), findsOneWidget);
  });

  testWidgets('a changed client is followed', (tester) async {
    await show(tester, '@a:x');
    await answer(tester, '@a:x', PresenceType.online);
    final other = (await tester.runAsync(newClient))!;
    await show(tester, '@a:x', other);
    expect(find.text('none'), findsOneWidget);
    other.onPresenceChanged.add(presence('@a:x', PresenceType.unavailable));
    await settle(tester);
    expect(find.text('@a:x unavailable'), findsOneWidget);
  });

  group('several users', () {
    Future<void> showAll(WidgetTester tester, Set<String> users) =>
        tester.pumpWidget(
          PresencesBuilder(
            client: client,
            userIds: users,
            builder: (_, presences) => Text(
              [
                for (final user in users)
                  '$user ${presences[user]?.presence.name}',
              ].join(', '),
              textDirection: TextDirection.ltr,
            ),
          ),
        );

    testWidgets('each is fetched once and followed', (tester) async {
      await showAll(tester, {'@a:x', '@b:x'});
      final fetches = {...client.fetches};
      expect(fetches.keys, {'@a:x', '@b:x'});
      await answer(tester, '@a:x', PresenceType.online);
      expect(find.text('@a:x online, @b:x null'), findsOneWidget);
      await announce(tester, '@b:x', PresenceType.unavailable);
      expect(find.text('@a:x online, @b:x unavailable'), findsOneWidget);
      // Late, so dropped, and somebody else's changes nothing.
      await answer(tester, '@b:x', PresenceType.offline);
      await announce(tester, '@c:x', PresenceType.online);
      expect(find.text('@a:x online, @b:x unavailable'), findsOneWidget);
      // Rebuilding with the same users asks nobody again.
      await showAll(tester, {'@b:x', '@a:x'});
      expect(client.fetches, fetches);
    });

    testWidgets('users in both sets keep their presence', (tester) async {
      await showAll(tester, {'@a:x', '@b:x'});
      await answer(tester, '@a:x', PresenceType.online);
      await answer(tester, '@b:x', PresenceType.online);
      final first = client.fetches['@b:x'];
      await showAll(tester, {'@b:x', '@c:x'});
      expect(find.text('@b:x online, @c:x null'), findsOneWidget);
      expect(identical(client.fetches['@b:x'], first), isTrue);
      await answer(tester, '@c:x', PresenceType.unavailable);
      expect(find.text('@b:x online, @c:x unavailable'), findsOneWidget);
    });

    testWidgets('a repeated presence rebuilds nothing', (tester) async {
      var builds = 0;
      Future<void> pump({required bool followActivity}) => tester.pumpWidget(
        PresencesBuilder(
          client: client,
          userIds: const {'@a:x'},
          followActivity: followActivity,
          builder: (_, presences) {
            builds++;
            return const SizedBox();
          },
        ),
      );
      Future<int> buildsFor(CachedPresence presence) async {
        builds = 0;
        client.onPresenceChanged.add(presence);
        await settle(tester);
        return builds;
      }

      CachedPresence beat(int ago, {String? game, bool? active}) =>
          CachedPresence(PresenceType.online, ago, game, active, '@a:x');

      await pump(followActivity: false);
      expect(await buildsFor(beat(0)), 1);
      expect(await buildsFor(beat(20000)), 0);
      expect(await buildsFor(beat(0, game: 'Halo')), 1);
      expect(await buildsFor(beat(50000, game: 'Halo')), 0);
      expect(await buildsFor(beat(0, game: 'Halo', active: true)), 1);
      // Where the time of it shows, it counts.
      await pump(followActivity: true);
      expect(await buildsFor(beat(90000, game: 'Halo', active: true)), 1);
    });

    testWidgets('what the client knows shows without waiting', (tester) async {
      client.presences['@a:x'] = presence('@a:x', PresenceType.online);
      await showAll(tester, {'@a:x'});
      expect(find.text('@a:x online'), findsOneWidget);
    });

    testWidgets('a user followed again is not known until asked', (
      tester,
    ) async {
      await showAll(tester, {'@a:x', '@b:x'});
      await answer(tester, '@b:x', PresenceType.online);
      await showAll(tester, {'@a:x'});
      await showAll(tester, {'@a:x', '@b:x'});
      expect(find.text('@a:x null, @b:x null'), findsOneWidget);
    });

    testWidgets('nobody is followed without users, or once gone', (
      tester,
    ) async {
      bool listened() => client.onPresenceChanged.listeners > 0;
      await showAll(tester, {});
      expect(client.fetches, isEmpty);
      expect(listened(), isFalse);
      await showAll(tester, {'@a:x'});
      expect(listened(), isTrue);
      await showAll(tester, {});
      expect(listened(), isFalse);
      await showAll(tester, {'@a:x'});
      await tester.pumpWidget(const SizedBox());
      await tester.idle();
      expect(listened(), isFalse);
      client.fetches['@a:x']!.complete(presence('@a:x', PresenceType.online));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
