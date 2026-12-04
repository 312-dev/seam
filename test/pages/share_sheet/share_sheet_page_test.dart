// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat/chat_event_list.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/pages/chat/composer_attachments.dart';
import 'package:fluffychat/pages/chat/events/link_preview_card.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/new_private_chat/compose_widgets.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/pages/share_sheet/share_sheet_page.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/merged_contacts/network_badges.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;
import '../chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// New chat with nothing to load and a send that only notes what went.
class _Delivery extends NewChatDelivery {
  final List<String> sent = [];

  @override
  Future<void> loadSources(Client client, NewChatSources sources) async =>
      sources.onChanged();

  @override
  Future<bool> hasBridges(Client client) async => false;

  @override
  Future<void> sendShare(
    BuildContext context,
    Room room,
    SharePayload payload, {
    MessageEffect? effect,
    void Function()? onSending,
  }) async {
    onSending?.call();
    sent.add('${room.id}: ${payload.files.length} "${payload.text}"');
  }
}

/// New chat's iMessage bridge, which starts groups and reaches anyone
/// asked about.
class _GroupDelivery extends _Delivery {
  static const _imessage = BridgeInfo(
    name: 'imessage',
    networkId: 'imessage',
    displayName: 'iMessage',
    icon: null,
    loginId: 'l-imessage',
    bridgeBot: '@imessagebot:x',
    spaceRoomId: '!im-space:x',
  );

  @override
  Future<void> loadSources(Client client, NewChatSources sources) async {
    sources.bridges = const [_imessage];
    sources.onChanged();
  }

  @override
  Future<bool> hasBridges(Client client) async => true;

  @override
  Future<BridgeLookups> lookupsOn(Client client, BridgeInfo bridge) async =>
      BridgeLookups.knownFor(bridge);

  @override
  Future<BridgeGroupType?> groupTypeOn(
    Client client,
    BridgeInfo bridge,
  ) async => const BridgeGroupType(id: 'group', nameAllowed: true);

  @override
  Future<BridgeUser?> resolveOnNetwork(
    Client client,
    BridgeInfo bridge,
    String identifier,
  ) async => BridgeUser(
    id: identifier,
    mxid: identifier.startsWith('@') ? identifier : null,
  );
}

const _link = 'https://chicago.eater.com/ramen';

/// A phone: 412 by 915, with a 24 high status bar.
const _screen = Size(412, 915);
const _statusBar = 24.0;

/// The share sheet: New chat over the app that shared, for a new person or
/// group, and the chat page itself for a chat that is already there.
void main() {
  late FakeChatListClient client;
  late _Delivery delivery;
  late FakeChatListRoom mia;
  late FakeChatListRoom squad;
  late FakeChatListRoom drewOnIMessage;
  late FakeChatListRoom drewOnGoogle;
  late File notes;

  /// The router of a page opened with `routed`.
  late GoRouter router;
  final calls = <MethodCall>[];
  const channel = MethodChannel('chat.fluffy.fluffychat/share_sheet');

  setUp(() async {
    client = await setUpFakeChatList('share sheet page');
    // Typing in the chat page would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    notes = File(
      '${Directory.systemTemp.createTempSync('share_sheet').path}/notes.txt',
    )..writeAsStringSync('notes');
    final now = DateTime.now();
    mia = addFakeChat(
      client,
      '!mia:x',
      'Mia Chen',
      partner: '@imessage_mia:x',
      lastMessageTime: now,
    );
    addFakeBridge(mia);
    mia.setMessages(
      ['Dinner tonight?', 'See you at 7'],
      partner: '@imessage_mia:x',
      end: now,
    );
    squad = addFakeChat(
      client,
      '!squad:x',
      'Squad Goals',
      lastMessageTime: now.subtract(const Duration(minutes: 1)),
    );
    addFakeBridge(squad);
    for (final member in ['@imessage_mia:x', '@imessage_dad:x', '@me:x']) {
      squad.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': member},
          senderId: member,
          stateKey: member,
        ),
      );
    }
    squad.setMessages([
      'Who is in for Sunday?',
      'Me!',
    ], end: now.subtract(const Duration(minutes: 1)));
    drewOnIMessage = addFakeChat(
      client,
      '!drew-im:x',
      'Drew Andersen',
      partner: '@imessage_drew:x',
      lastMessageTime: now.subtract(const Duration(minutes: 2)),
    );
    drewOnGoogle = addFakeChat(
      client,
      '!drew-gm:x',
      'Drew Andersen',
      partner: '@gmessages_drew:x',
      lastMessageTime: now.subtract(const Duration(minutes: 3)),
    );
    addFakeBridge(drewOnIMessage);
    addFakeBridge(
      drewOnGoogle,
      bot: '@gmessagesbot:x',
      network: 'Google Messages',
    );
    final quinn = addFakeChat(
      client,
      '!quinn:x',
      'Quinn Imsg',
      partner: '@imessage_quinn:x',
      lastMessageTime: now.subtract(const Duration(minutes: 6)),
    );
    addFakeBridge(quinn);
    // The bridges' spaces, which the chat page's network switcher shows.
    addFakeSpace(client, '!im-space:x', 'iMessage', [
      mia.id,
      squad.id,
      drewOnIMessage.id,
      quinn.id,
    ]);
    addFakeSpace(client, '!gm-space:x', 'Google Messages', [drewOnGoogle.id]);
    setMergedContacts(client, {
      'c_drew': {
        'rooms': [drewOnIMessage.id, drewOnGoogle.id],
        'send_via': drewOnIMessage.id,
        'updated': 1,
      },
    });
    addFakeChat(
      client,
      '!jordan:x',
      'Jordan Lee',
      partner: '@jordan:x',
      lastMessageTime: now.subtract(const Duration(minutes: 4)),
    );
    addFakeChat(
      client,
      '!sam:x',
      'Sam Rivera',
      partner: '@sam:x',
      lastMessageTime: now.subtract(const Duration(minutes: 5)),
    );
    for (final room in [mia, squad, drewOnIMessage, drewOnGoogle]) {
      room.recordTexts = true;
    }
    delivery = _Delivery();
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      })
      // The chat page keeps the screen on while it is open.
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    ShareSheet.target = null;
    ShareSheet.active.value = false;
    notes.parent.deleteSync(recursive: true);
    await AppSettings.chatListNetworkBadges.setItem(true);
    await AppSettings.sendTypingNotifications.setItem(true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The share page on a phone with [shared] as what another app shared,
  /// sent to the chat [target] picked in Android's Direct Share, if any.
  /// When [routed], the page is the router's share page, as in the sheet's
  /// window, with a chat page of its own at /rooms/<id>.
  Future<void> open(
    WidgetTester tester,
    List<SharedMediaFile> shared, {
    String? target,
    bool routed = false,
  }) async {
    tester.view.physicalSize = _screen;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: _statusBar);
    addTearDown(tester.view.reset);
    ReceiveSharingIntent.setMockValues(
      initialMedia: shared,
      mediaStream: const Stream.empty(),
    );
    ShareSheet.target = target;
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: routed
            ? MaterialApp.router(
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                routerConfig: router = GoRouter(
                  initialLocation: ShareSheet.route,
                  redirect: (_, state) => ShareSheet.redirect(state),
                  routes: [
                    GoRoute(
                      path: ShareSheet.route,
                      builder: (_, _) => ShareSheetPage(delivery: delivery),
                    ),
                    GoRoute(
                      path: '/rooms/:roomid',
                      builder: (_, state) =>
                          Text('room ${state.pathParameters['roomid']}'),
                    ),
                  ],
                ),
              )
            : MaterialApp(
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: ShareSheetPage(delivery: delivery),
              ),
      ),
    );
    await settle(tester);
    await settle(tester);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  }

  /// The main window on a phone, as on iOS, showing the sheet for the
  /// link another app shared, sent to the chat [target] picked in the
  /// system's share sheet, if any. Routes View opens land in [opened].
  final opened = <String>[];
  Future<void> openInApp(WidgetTester tester, {String? target}) async {
    tester.view.physicalSize = _screen;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: _statusBar);
    addTearDown(tester.view.reset);
    opened.clear();
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ShareSheetPage.presentInApp(
                  context,
                  SharedDraft([TextShareItem(_link)], fromShareIntent: true),
                  delivery: delivery,
                  target: target,
                  openChat: opened.add,
                ),
                child: const Text('the chat list'),
              ),
            ),
          ),
        ),
      ),
    );
    // The app's strings load first.
    await settle(tester);
    await tester.tap(find.text('the chat list'));
    await settle(tester);
    await settle(tester);
  }

  final link = [SharedMediaFile(path: _link, type: SharedMediaType.url)];
  final recent = find.byKey(const ValueKey('share-sheet-recent'));
  final sheet = find.byType(BottomSheet);

  Color? sendColor(WidgetTester tester) => tester
      .widget<IconButton>(find.byKey(const Key('send_button')))
      .style
      ?.backgroundColor
      ?.resolve({});

  group('nobody picked', () {
    testWidgets('the recent chats show, and the link waits in the message '
        'field', (tester) async {
      await open(tester, link);
      expect(recent, findsOneWidget);
      expect(find.byType(ChatPageWithRoom), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ComposeBar),
          matching: find.text(_link),
        ),
        findsOneWidget,
      );
      expect(find.byType(LinkPreviewCard), findsNothing);
      await done(tester);
    });

    testWidgets('a photo is staged in the composer, text is in its field', (
      tester,
    ) async {
      await open(tester, [
        SharedMediaFile(
          path: 'C:/shared/ramen.png',
          type: SharedMediaType.image,
          mimeType: 'image/png',
        ),
        SharedMediaFile(path: 'Look at this', type: SharedMediaType.text),
      ]);
      final strip = tester.widget<ComposerAttachmentStrip>(
        find.byType(ComposerAttachmentStrip),
      );
      expect(
        [for (final XFile file in strip.files) file.path.split('/').last],
        ['ramen.png'],
      );
      expect(find.text('Look at this'), findsOneWidget);
      await done(tester);
    });

    testWidgets('a recent chat named after a person takes their name once '
        'the server answers for their member event', (tester) async {
      const bob = '@bob:localhost';
      final room = addFakeUnloadedDirectChat(client, '!bob:localhost', bob);
      // The server's answer to the request for the member alone.
      final server = Completer<Map<String, Object?>>();
      client.serverMemberStates[(room.id, bob)] = server.future;
      await open(tester, link);
      Finder named(String name) =>
          find.descendant(of: recent, matching: find.text(name));
      // It is the last of the recent chats.
      await tester.scrollUntilVisible(
        named('Bob'),
        200,
        scrollable: find.descendant(
          of: recent,
          matching: find.byType(Scrollable),
        ),
      );
      expect(named('Bob'), findsOneWidget);

      server.complete({'membership': 'join', 'displayname': 'bob'});
      await settle(tester);
      expect(room.chatDisplayname(), 'bob');
      expect(named('bob'), findsOneWidget);
      expect(named('Bob'), findsNothing);
      await done(tester);
    });

    testWidgets('a long name under a recent chat wraps to two lines and '
        'ends in an ellipsis', (tester) async {
      const long = 'The Saturday Morning Run Club of Chicago';
      addFakeChat(client, '!run:x', long, lastMessageTime: DateTime.now());
      await open(tester, link);
      // It is the last of the recent chats.
      await tester.scrollUntilVisible(
        find.descendant(of: recent, matching: find.text(long)),
        200,
        scrollable: find.descendant(
          of: recent,
          matching: find.byType(Scrollable),
        ),
      );
      RenderParagraph label(String name) => tester.renderObject(
        find.descendant(of: recent, matching: find.text(name)),
      );
      final longLabel = label(long);
      final text = tester.widget<Text>(
        find.descendant(of: recent, matching: find.text(long)),
      );
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(text.textAlign, TextAlign.center);
      final style = text.style!;
      expect(longLabel.didExceedMaxLines, isTrue);
      expect(
        longLabel.size.height,
        closeTo(2 * style.fontSize! * style.height!, 1),
      );
      // The avatars stay in line, so the names start level.
      expect(
        tester.getTopLeft(find.text(long)).dy,
        tester.getTopLeft(find.text('Sam Rivera')).dy,
      );
      await done(tester);
    });

    testWidgets('the recent chats carry network badges while the chat list '
        'does', (tester) async {
      await open(tester, link);
      expect(
        find.descendant(of: recent, matching: find.byType(MergedBadge)),
        findsOneWidget,
      );
      await done(tester);
    });

    testWidgets('the recent chats carry no network badges while the chat '
        'list does not', (tester) async {
      await AppSettings.chatListNetworkBadges.setItem(false);
      await open(tester, link);
      expect(
        find.descendant(of: recent, matching: find.byType(MergedBadge)),
        findsNothing,
      );
      await done(tester);
    });

    testWidgets('a new group has no history to show, so the sheet says the '
        'first message creates it', (tester) async {
      delivery = _GroupDelivery();
      await open(tester, link);
      final controller = tester.state<NewPrivateChatController>(
        find.byType(NewPrivateChat),
      );
      // Picking asks the networks about the person on timers, which only
      // settling runs.
      for (final name in ['Mia Chen', 'Quinn Imsg']) {
        unawaited(
          controller.pickPerson(
            controller.recentPeople.firstWhere((person) => person.name == name),
          ),
        );
        await settle(tester);
      }
      expect(find.text('Your first message creates the group'), findsOneWidget);
      expect(find.byType(ChatPageWithRoom), findsNothing);
      expect(find.byType(ComposeBar), findsOneWidget);
      await done(tester);
    });
  });

  group('an existing chat', () {
    testWidgets('a link sent with Direct Share opens the chat page with the '
        'link in its message field', (tester) async {
      await open(tester, link, target: '!mia:x');
      expect(
        find.descendant(
          of: find.byType(RecipientField),
          matching: find.text('Mia Chen'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.text(_link),
        ),
        findsOneWidget,
      );
      expect(find.byType(ComposeBar), findsNothing);
      expect(find.byType(LinkPreviewCard), findsNothing);
      await done(tester);
    });

    testWidgets('its history shows as the chat page shows it, in place of '
        'the recent chats', (tester) async {
      await open(tester, link, target: '!mia:x');
      expect(find.byType(ChatEventList), findsOneWidget);
      expect(find.text('Dinner tonight?'), findsOneWidget);
      expect(find.text('See you at 7'), findsOneWidget);
      expect(recent, findsNothing);
      await done(tester);
    });

    testWidgets('an iMessage group shows its network and a send button in '
        'iMessage\'s colour', (tester) async {
      await open(tester, link, target: '!squad:x');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('compose-to-locked')),
          matching: find.byType(GroupAvatar),
        ),
        findsOneWidget,
      );
      expect(find.text('Who is in for Sunday?'), findsOneWidget);
      expect(find.byType(ChatNetworkButton), findsOneWidget);
      expect(sendColor(tester), NetworkColors.defaults['imessage']);
      await done(tester);
    });

    testWidgets('switching a merged contact to Google Messages turns the '
        'send button its colour and sends there', (tester) async {
      await open(tester, link, target: 'contact_c_drew');
      expect(sendColor(tester), NetworkColors.defaults['imessage']);
      await tester.tap(find.byKey(const ValueKey('network-menu-button')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('network-!drew-gm:x')));
      await settle(tester);
      expect(sendColor(tester), NetworkColors.defaults['gmessages']);
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(drewOnGoogle.sentTexts.map((sent) => sent.text), [_link]);
      expect(drewOnIMessage.sentTexts, isEmpty);
      expect(calls.map((c) => c.method), ['confirm']);
      expect(find.text('Sent to Drew Andersen'), findsOneWidget);
      await done(tester);
    });

    testWidgets('sending folds the sheet away and confirms over the app '
        'that shared', (tester) async {
      await open(tester, link, target: '!mia:x');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(mia.sentTexts.map((sent) => sent.text), [_link]);
      expect(find.byType(ChatPageWithRoom), findsNothing);
      expect(calls.map((c) => c.method), ['confirm']);
      expect(find.text('Sent to Mia Chen'), findsOneWidget);
      await tester.tap(find.text('View'));
      await settle(tester);
      expect(calls.last.method, 'openChat');
      expect(calls.last.arguments, '/rooms/!mia:x');
      await done(tester);
    });

    testWidgets('the confirmation goes on its own and the window closes', (
      tester,
    ) async {
      await open(tester, link, target: '!mia:x');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(find.text('Sent to Mia Chen'), findsOneWidget);
      // A snack bar's four seconds, then its exit.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Sent to Mia Chen'), findsNothing);
      expect(calls.map((c) => c.method), ['confirm', 'finish']);
      await done(tester);
    });

    testWidgets('a file folds the sheet away as its upload starts, and the '
        'upload goes on behind it', (tester) async {
      mia.recordFiles = true;
      final upload = mia.fileGate = Completer<void>();
      // The composer's file tile is taller than its 60 square once the
      // file's size shows (icon, name and size); that is not what this
      // test is about.
      final reportError = FlutterError.onError;
      FlutterError.onError = (details) {
        if ('${details.exception}'.contains('RenderFlex overflowed')) return;
        reportError?.call(details);
      };
      addTearDown(() => FlutterError.onError = reportError);
      await open(tester, [
        SharedMediaFile(
          path: notes.path,
          type: SharedMediaType.file,
          mimeType: 'text/plain',
        ),
      ], target: '!mia:x');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(find.byType(ChatPageWithRoom), findsNothing);
      expect(calls.map((c) => c.method), ['confirm']);
      expect(find.text('Sent to Mia Chen'), findsOneWidget);
      expect(mia.sentFiles, isEmpty);
      upload.complete();
      await settle(tester);
      expect(mia.sentFiles.map((file) => file.name), ['notes.txt']);
      await done(tester);
    });

    testWidgets('text typed in the chat carries over when a second person '
        'makes it a new group', (tester) async {
      delivery = _GroupDelivery();
      await open(tester, link, target: '!mia:x');
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(EditableText),
        ),
        'Look at this place',
      );
      await settle(tester);
      final controller = tester.state<NewPrivateChatController>(
        find.byType(NewPrivateChat),
      );
      unawaited(
        controller.pickPerson(
          controller.recentPeople.firstWhere(
            (person) => person.name == 'Quinn Imsg',
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(ChatPageWithRoom), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ComposeBar),
          matching: find.text('Look at this place'),
        ),
        findsOneWidget,
      );
      await done(tester);
    });

    testWidgets('text typed before picking carries over into the chat', (
      tester,
    ) async {
      await open(tester, link);
      await tester.enterText(
        find.descendant(
          of: find.byType(ComposeBar),
          matching: find.byType(EditableText),
        ),
        'Dinner here?',
      );
      await settle(tester);
      await tester.tap(
        find.descendant(of: recent, matching: find.text('Mia Chen')),
      );
      await settle(tester);
      expect(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.text('Dinner here?'),
        ),
        findsOneWidget,
      );
      await done(tester);
    });

    testWidgets('a link in the history to another chat leaves the sheet as '
        'it is', (tester) async {
      ShareSheet.active.value = true;
      await open(tester, link, target: '!mia:x', routed: true);
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      // What opening a matrix.to link to a chat does.
      router.go('/rooms/!squad:x');
      await settle(tester);
      expect(find.text('room !squad:x'), findsNothing);
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      expect(find.text('Send to'), findsOneWidget);
      await done(tester);
    });

    testWidgets('opening an unread chat moves its read marker, as the chat '
        'page does', (tester) async {
      final unread = addFakeChat(
        client,
        '!una:x',
        'Una Park',
        partner: '@una:x',
        notificationCount: 2,
      )..setMessages(['Hey', 'You around?'], partner: '@una:x');
      // The sheet's window is in front, so the app is.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await open(tester, link, target: '!una:x');
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      expect(unread.calls, contains('read'));
      await done(tester);
    });

    testWidgets('closing the sheet sends nothing and closes the window', (
      tester,
    ) async {
      await open(tester, link, target: '!mia:x');
      await tester.tap(find.byKey(const ValueKey('share-sheet-close')));
      await settle(tester);
      expect(mia.sentTexts, isEmpty);
      expect(calls.map((c) => c.method), ['finish']);
      await done(tester);
    });

    testWidgets('with no drag handle, swiping the header down sends nothing '
        'and closes the window', (tester) async {
      await open(tester, link, target: '!mia:x');
      expect(tester.widget<BottomSheet>(sheet).showDragHandle, isNot(true));
      await tester.fling(find.text('Send to'), const Offset(0, 600), 2000);
      await settle(tester);
      expect(mia.sentTexts, isEmpty);
      expect(calls.map((c) => c.method), ['finish']);
      await done(tester);
    });
  });

  group('the sheet\'s height', () {
    /// Where the sheet's top edge stands: 48 under the status bar.
    const top = _statusBar + 48;

    testWidgets('it stands 48 under the status bar, and stays there as a '
        'chat is picked', (tester) async {
      await open(tester, link);
      expect(tester.getRect(sheet).top, closeTo(top, 0.5));
      expect(tester.getRect(sheet).bottom, closeTo(_screen.height, 0.5));
      await tester.tap(
        find.descendant(of: recent, matching: find.text('Mia Chen')),
      );
      await settle(tester);
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      expect(tester.getRect(sheet).top, closeTo(top, 0.5));
      await done(tester);
    });

    testWidgets('with the keyboard up it keeps its top, and the To field and '
        'the chat\'s composer stay in view', (tester) async {
      const keyboard = 320.0;
      await open(tester, link, target: '!mia:x');
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await settle(tester);
      expect(tester.getRect(sheet).top, closeTo(top, 0.5));
      final above = _screen.height - keyboard;
      expect(
        tester.getRect(find.byType(RecipientField)).bottom,
        lessThan(above),
      );
      expect(
        tester.getRect(find.byType(ChatComposer)).bottom,
        lessThanOrEqualTo(above + 0.5),
      );
      await done(tester);
    });

    testWidgets('with the keyboard up New chat\'s composer stays in view', (
      tester,
    ) async {
      const keyboard = 320.0;
      await open(tester, link);
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await settle(tester);
      expect(tester.getRect(sheet).top, closeTo(top, 0.5));
      expect(
        tester.getRect(find.byType(ComposeBar)).bottom,
        lessThanOrEqualTo(_screen.height - keyboard + 0.5),
      );
      await done(tester);
    });
  });
  group('in the main window', () {
    testWidgets('the sheet shows over the page the app is on, with the '
        'recent chats and the link in the message field', (tester) async {
      await openInApp(tester);
      expect(sheet, findsOneWidget);
      expect(find.text('the chat list'), findsOneWidget);
      expect(recent, findsWidgets);
      expect(
        find.descendant(
          of: find.byType(ComposeBar),
          matching: find.text(_link),
        ),
        findsOneWidget,
      );
      expect(calls, isEmpty);
      await done(tester);
    });

    testWidgets('a chat picked in the system\'s share sheet opens as the '
        'chat page', (tester) async {
      await openInApp(tester, target: '!mia:x');
      expect(
        find.descendant(
          of: find.byType(RecipientField),
          matching: find.text('Mia Chen'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ChatPageWithRoom), findsOneWidget);
      await done(tester);
    });

    testWidgets('sending folds the sheet away and confirms, and View opens '
        'the chat', (tester) async {
      await openInApp(tester, target: '!mia:x');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(mia.sentTexts.map((sent) => sent.text), [_link]);
      expect(sheet, findsNothing);
      expect(find.text('Sent to Mia Chen'), findsOneWidget);
      expect(opened, isEmpty);
      await tester.tap(find.text('View'));
      await settle(tester);
      expect(opened, ['/rooms/!mia:x']);
      // The sheet's Android window is not asked for anything.
      expect(calls, isEmpty);
      await done(tester);
    });

    testWidgets('the confirmation goes on its own', (tester) async {
      await openInApp(tester, target: '!mia:x');
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      expect(find.text('Sent to Mia Chen'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Sent to Mia Chen'), findsNothing);
      expect(opened, isEmpty);
      await done(tester);
    });

    testWidgets('closing the sheet sends nothing and confirms nothing', (
      tester,
    ) async {
      await openInApp(tester, target: '!mia:x');
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(sheet, findsNothing);
      expect(mia.sentTexts, isEmpty);
      expect(find.textContaining('Sent to'), findsNothing);
      await done(tester);
    });
  });

  group('on a desktop', () {
    const window = Size(1280, 800);
    final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

    /// The sheet for [share] presented over a page of the main window, with
    /// [target] in the To field; what it returns lands in [sent].
    Future<List<({String route, String name})?>> present(
      WidgetTester tester,
      SharedDraft share, {
      String? target,
    }) async {
      tester.view.physicalSize = window;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sent = <({String route, String name})?>[];
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => sent.add(
                  await ShareSheetPage.present(
                    context,
                    share,
                    delivery: delivery,
                    target: target,
                  ),
                ),
                child: const Text('share'),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('share'));
      await settle(tester);
      await settle(tester);
      return sent;
    }

    final draft = SharedDraft([TextShareItem(_link)], fromShareIntent: true);

    testWidgets(
      'the sheet is a dialog in the middle of the window, as wide as a '
      'dialog gets and 56 in from its top and bottom',
      (tester) async {
        await present(tester, draft);
        expect(sheet, findsNothing);
        final dialog = find.byType(Dialog);
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(of: dialog, matching: find.byType(NewPrivateChat)),
          findsOneWidget,
        );
        final rect = tester.getRect(
          find.descendant(of: dialog, matching: find.byType(Material)).first,
        );
        expect(rect.width, 560);
        expect(rect.top, 56);
        expect(rect.bottom, window.height - 56);
        expect(rect.center.dx, window.width / 2);
        expect(
          find.descendant(
            of: find.byType(ComposeBar),
            matching: find.text(_link),
          ),
          findsOneWidget,
        );
        await done(tester);
      },
      variant: desktop,
    );

    testWidgets(
      'sending to the chat in the To field closes it and returns that chat',
      (tester) async {
        final sent = await present(tester, draft, target: '!mia:x');
        expect(find.byType(ChatPageWithRoom), findsOneWidget);
        await tester.tap(find.byKey(const Key('send_button')));
        await settle(tester);
        expect(mia.sentTexts.map((sent) => sent.text), [_link]);
        expect(find.byType(Dialog), findsNothing);
        expect(sent, [(route: '/rooms/!mia:x', name: 'Mia Chen')]);
        // The window that shared is not Seam's: nothing goes back to it.
        expect(calls, isEmpty);
        await done(tester);
      },
      variant: desktop,
    );

    testWidgets('closing it sends nothing and returns no chat', (tester) async {
      final sent = await present(tester, draft, target: '!mia:x');
      await tester.tap(find.byKey(const ValueKey('share-sheet-close')));
      await settle(tester);
      expect(mia.sentTexts, isEmpty);
      expect(find.byType(Dialog), findsNothing);
      expect(sent, [null]);
      await done(tester);
    }, variant: desktop);
  });

  group('shared from another app on a Mac', () {
    final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
    tearDown(() => ShareSheetPage.debugReceivesFromExtension = null);

    /// The chat list in a Mac's window, given [shared] the way the app's
    /// share intake (macos/Runner/ShareIntake.swift) hands it over.
    Future<void> pumpChatList(
      WidgetTester tester,
      List<SharedMediaFile> shared,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ShareSheetPage.debugReceivesFromExtension = true;
      ReceiveSharingIntent.setMockValues(
        initialMedia: shared,
        mediaStream: const Stream.empty(),
      );
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            // The chat list applies the app bar's overlay style on start.
            theme: ThemeData(
              appBarTheme: const AppBarTheme(
                systemOverlayStyle: SystemUiOverlayStyle.dark,
              ),
            ),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: GoRouter(
              initialLocation: '/rooms',
              routes: [
                GoRoute(
                  path: '/rooms',
                  builder: (_, _) =>
                      const Scaffold(body: ChatList(activeChat: null)),
                ),
              ],
            ),
          ),
        ),
      );
      await settle(tester);
      await settle(tester);
    }

    testWidgets(
      'a link and a photo open New chat in the dialog over the chat list, '
      'the link in the message field and the photo staged',
      (tester) async {
        const photo = '/shared/ramen.png';
        await pumpChatList(tester, [
          SharedMediaFile(path: _link, type: SharedMediaType.url),
          SharedMediaFile(
            path: photo,
            type: SharedMediaType.image,
            mimeType: 'image/png',
          ),
        ]);
        final dialog = find.byType(Dialog);
        expect(
          find.descendant(of: dialog, matching: find.byType(NewPrivateChat)),
          findsOneWidget,
        );
        expect(sheet, findsNothing);
        expect(
          find.descendant(
            of: find.byType(ComposeBar),
            matching: find.text(_link),
          ),
          findsOneWidget,
        );
        final strip = tester.widget<ComposerAttachmentStrip>(
          find.byType(ComposerAttachmentStrip),
        );
        expect([for (final XFile file in strip.files) file.path], [photo]);
        await finishFakeChatList(tester, client);
      },
      variant: mac,
    );
  });
}
