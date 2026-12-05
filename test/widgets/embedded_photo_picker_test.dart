// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/composer_attachments.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/embedded_photo_picker.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_early_media_picker.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

const _pickerChannel = 'chat.fluffy.fluffychat/embedded_photo_picker';
const _viewChannel = '$_pickerChannel/0';

/// The permission plugin's channel: the embedded picker needs no photo
/// permission, so nothing may ask through it.
const _permissions = 'flutter.baseflow.com/permissions/methods';

/// The attachment panel with the embedded system photo picker, its
/// platform side faked on its channels: it shows where the platform says
/// it can, and what is picked or unpicked in it is staged or unstaged.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late FakeEarlyMediaPicker picker;
  bool? supported;
  late List<MethodCall> viewCalls;
  late List<MethodCall> permissionCalls;
  late List<Map<String, Object?>> opened;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    client = await setUpFakeChatList('embedded photo picker');
    room = addFakeChat(client, '!grp:x', 'Squad Goals')..recordFiles = true;
    picker = FakeEarlyMediaPicker(frame: Uint8List(4));
    EarlyMediaPicker.override = picker;
    EmbeddedPhotoPicker.resetSupported();
    supported = true;
    viewCalls = [];
    permissionCalls = [];
    opened = [];
    EmbeddedPhotoPicker.viewOverride = (viewId, params) {
      opened.add(params);
      return const ColoredBox(
        key: ValueKey('fake-picker'),
        color: Color(0xFF808080),
      );
    };
    messenger()
      ..setMockMethodCallHandler(const MethodChannel(_pickerChannel), (
        call,
      ) async {
        if (call.method != 'isSupported') return null;
        if (supported == null) throw MissingPluginException();
        return supported;
      })
      ..setMockMethodCallHandler(const MethodChannel(_viewChannel), (
        call,
      ) async {
        viewCalls.add(call);
        return null;
      })
      ..setMockMethodCallHandler(const MethodChannel(_permissions), (
        call,
      ) async {
        permissionCalls.add(call);
        return null;
      })
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      )
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      );
  });

  tearDown(() {
    for (final name in [
      _pickerChannel,
      _viewChannel,
      _permissions,
      AndroidSpellCheckService.channelName,
    ]) {
      messenger().setMockMethodCallHandler(MethodChannel(name), null);
    }
    EmbeddedPhotoPicker.viewOverride = null;
    EmbeddedPhotoPicker.resetSupported();
    EarlyMediaPicker.override = null;
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ChatController> open(WidgetTester tester) async {
    PlatformInfos.debugOperatingSystem = 'android';
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    // The chat over the chat list, as it opens on a phone.
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) => ChatPage(roomId: room.id),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<AppLock>.value(
        value: AppLock(),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
          ),
        ),
      ),
    );
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  Future<void> openPanel(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('composer-attach')));
    await settle(tester);
  }

  /// The platform calls [method] on the picker view's channel.
  Future<void> fromPlatform(
    WidgetTester tester,
    String method, [
    Object? arguments,
  ]) async {
    await tester.runAsync(
      () => messenger().handlePlatformMessage(
        _viewChannel,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      ),
    );
    await settle(tester);
  }

  Map<String, Object?> item(String key) => {
    'id': 'id-$key',
    'uri': 'content://media/picker/0/$key',
    'mimeType': 'image/png',
    'name': '$key.png',
    'size': 16,
    'key': 'content://media/picker/0/$key',
  };

  String keyOf(String key) => 'content://media/picker/0/$key';

  List<String?> stagedKeys(ChatController chat) => [
    for (final file in chat.pendingAttachments)
      if (file is PendingPickFile) file.pickerKey,
  ];

  group('the gate', () {
    testWidgets('where the platform supports it the panel shows the picker '
        'under its actions', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      expect(chat.embeddedPickerSupported, isTrue);
      expect(find.byKey(const ValueKey('fake-picker')), findsOneWidget);
      expect(find.bySemanticsLabel('Gallery'), findsOneWidget);
      expect(find.bySemanticsLabel('Files'), findsOneWidget);
    });

    testWidgets('where it does not, the panel keeps its buttons', (
      tester,
    ) async {
      supported = false;
      final chat = await open(tester);
      await openPanel(tester);
      expect(chat.showAttachmentPanel, isTrue);
      expect(chat.embeddedPickerSupported, isFalse);
      expect(find.byKey(const ValueKey('fake-picker')), findsNothing);
      expect(find.bySemanticsLabel('Gallery'), findsOneWidget);
    });

    testWidgets('a platform with no picker channel keeps the buttons', (
      tester,
    ) async {
      supported = null;
      await open(tester);
      await openPanel(tester);
      expect(find.byKey(const ValueKey('fake-picker')), findsNothing);
    });

    testWidgets('a picker that fails falls back to the buttons', (
      tester,
    ) async {
      final chat = await open(tester);
      await openPanel(tester);
      await fromPlatform(tester, 'error', 'session closed');
      expect(chat.embeddedPickerSupported, isFalse);
      expect(chat.showAttachmentPanel, isTrue);
      expect(find.byKey(const ValueKey('fake-picker')), findsNothing);
    });
  });

  testWidgets('a pick is staged as a chip at once and the panel stays open '
      'for more', (tester) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    expect(stagedKeys(chat), [keyOf('a')]);
    expect(chat.showAttachmentPanel, isTrue);
    // Copied as a gallery pick is.
    expect(picker.copies.keys, ['id-a']);
    await fromPlatform(tester, 'granted', [item('b'), item('c')]);
    expect(stagedKeys(chat), [keyOf('a'), keyOf('b'), keyOf('c')]);
    // A grant the picker repeats is not staged twice.
    await fromPlatform(tester, 'granted', [item('b')]);
    expect(stagedKeys(chat), hasLength(3));
  });

  testWidgets('unpicked in the picker, the chip goes and its copy stops', (
    tester,
  ) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a'), item('b')]);
    await fromPlatform(tester, 'revoked', [keyOf('a')]);
    expect(stagedKeys(chat), [keyOf('b')]);
    expect(picker.cancelled, ['id-a']);
    expect(viewCalls.where((c) => c.method == 'deselect'), isEmpty);
  });

  testWidgets('a chip removed in the app is unpicked in the picker', (
    tester,
  ) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a'), item('b')]);
    chat.removePendingAttachment(chat.pendingAttachments.first);
    await settle(tester);
    expect(stagedKeys(chat), [keyOf('b')]);
    final deselect = viewCalls.singleWhere((c) => c.method == 'deselect');
    expect(deselect.arguments, [keyOf('a')]);
  });

  testWidgets('opened again, the picker shows the staged picks as picked', (
    tester,
  ) async {
    final chat = await open(tester);
    await openPanel(tester);
    expect(opened.last['preselected'], isEmpty);
    await fromPlatform(tester, 'granted', [item('a')]);
    chat.toggleAttachmentPanel();
    await settle(tester);
    expect(find.byKey(const ValueKey('fake-picker')), findsNothing);
    await openPanel(tester);
    expect(opened.last['preselected'], [keyOf('a')]);
    expect(opened.last['dark'], isFalse);
  });

  testWidgets('done in the picker goes back to the keyboard with the picks '
      'staged', (tester) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    await fromPlatform(tester, 'selectionComplete');
    expect(chat.showAttachmentPanel, isFalse);
    expect(chat.inputFocus.hasFocus, isTrue);
    expect(stagedKeys(chat), [keyOf('a')]);
  });

  testWidgets('done in the picker while it holds input (the app inactive) '
      'closes the panel, and the keyboard comes back once the app is '
      'resumed', (tester) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    // As on a device: while the user works in the picker, its own window
    // has input and the app reads as inactive.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await fromPlatform(tester, 'selectionComplete');
    expect(chat.showAttachmentPanel, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(chat.inputFocus.hasFocus, isTrue);
    expect(stagedKeys(chat), [keyOf('a')]);
  });

  testWidgets('a dialog or sheet over the chat takes the picker down, as it '
      'would draw and take touches above them, and it comes back after', (
    tester,
  ) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    expect(find.byKey(const ValueKey('fake-picker')), findsOneWidget);
    final sheet = showModalBottomSheet<void>(
      context: chat.context,
      builder: (_) => const SizedBox(height: 120, child: Text('Photo')),
    );
    await settle(tester);
    expect(find.text('Photo'), findsOneWidget);
    expect(find.byKey(const ValueKey('fake-picker')), findsNothing);
    Navigator.of(chat.context).pop();
    await sheet;
    await settle(tester);
    expect(find.byKey(const ValueKey('fake-picker')), findsOneWidget);
    expect(opened.last['preselected'], [keyOf('a')]);
    expect(chat.showAttachmentPanel, isTrue);
  });

  testWidgets('the handle expands the panel and tells the picker', (
    tester,
  ) async {
    final chat = await open(tester);
    await openPanel(tester);
    final panel = find.byKey(const ValueKey('attachment-picker-panel'));
    final rest = tester.getSize(panel).height;
    await tester.tap(find.byKey(const ValueKey('attachment-panel-handle')));
    await settle(tester);
    expect(chat.attachmentPanelExpanded, isTrue);
    expect(tester.getSize(panel).height, greaterThan(rest));
    expect(
      viewCalls.where((c) => c.method == 'setExpanded').map((c) => c.arguments),
      [true],
    );
  });

  for (final picker in [true, false]) {
    testWidgets(
      'edge to edge, ${picker ? 'the picker panel' : 'the button '
                'panel'} runs to the bottom of the screen behind the gesture bar with '
      'square corners there, ${picker ? 'the photos under it too' : 'its '
                'buttons above it'}, and the closed composer keeps clear of it',
      (tester) async {
        supported = picker;
        final chat = await open(tester);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
        await settle(tester);
        final screen = tester.view.physicalSize.height;
        final attach = find.byKey(const ValueKey('composer-attach'));
        final closedBottom = tester.getRect(attach).bottom;
        expect(closedBottom, lessThanOrEqualTo(screen - 48));
        await openPanel(tester);
        final panel = find.byKey(
          ValueKey(picker ? 'attachment-picker-panel' : 'attachment-panel'),
        );
        expect(tester.getRect(panel).bottom, screen);
        final content = picker
            ? find.byKey(const ValueKey('fake-picker'))
            : find.bySemanticsLabel('Gallery');
        expect(
          tester.getRect(content).bottom,
          picker ? screen : lessThanOrEqualTo(screen - 48),
        );
        // Nothing around the panel rounds off its bottom corners.
        final clips = tester.widgetList<Material>(
          find.ancestor(
            of: panel,
            matching: find.byWidgetPredicate(
              (w) => w is Material && w.borderRadius != null,
            ),
          ),
        );
        for (final clip in clips) {
          final radius = clip.borderRadius!.resolve(TextDirection.ltr);
          expect(radius.bottomLeft, Radius.zero);
          expect(radius.bottomRight, Radius.zero);
        }
        chat.toggleAttachmentPanel();
        await settle(tester);
        expect(tester.getRect(attach).bottom, closedBottom);
      },
    );
  }

  testWidgets('expanded with a pick staged, the composer and its tile stay '
      'in view under the header', (tester) async {
    final chat = await open(tester);
    // A phone's status and navigation bars, as on a Pixel.
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    chat.toggleAttachmentPanelExpanded();
    await settle(tester);
    final header = tester.getRect(find.byType(AppBar));
    final strip = tester.getRect(find.byType(ComposerAttachmentStrip));
    expect(strip.top, greaterThanOrEqualTo(header.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('expanded on an iPhone with a pick staged, the composer and '
      'its tile stay in view under the header', (tester) async {
    final chat = await open(tester);
    // An iPhone 17: 402 by 874 points, the status bar with the Dynamic
    // Island above and the home indicator below.
    tester.view.physicalSize = const Size(402, 874);
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    chat.toggleAttachmentPanelExpanded();
    await settle(tester);
    final header = tester.getRect(find.byType(AppBar));
    final strip = tester.getRect(find.byType(ComposerAttachmentStrip));
    expect(strip.top, greaterThanOrEqualTo(header.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('picks go out on send through the send queue, and nothing '
      'asks for a photo permission', (tester) async {
    final chat = await open(tester);
    await openPanel(tester);
    await fromPlatform(tester, 'granted', [item('a')]);
    final folder = Directory.systemTemp.createTempSync('seam_embedded');
    addTearDown(() => folder.deleteSync(recursive: true));
    final copy = File('${folder.path}/a.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );
    picker.finish('id-a', copy.path);
    await settle(tester);
    await tester.runAsync(chat.send);
    await settle(tester);
    expect(chat.pendingAttachments, isEmpty);
    expect(room.sentFiles.map((f) => f.name), ['a.png']);
    expect(permissionCalls, isEmpty);
  });

  group('getting out', () {
    for (final picker in [true, false]) {
      testWidgets('back closes the ${picker ? 'picker' : 'button'} panel '
          'and leaves the chat open', (tester) async {
        supported = picker;
        final chat = await open(tester);
        await openPanel(tester);
        expect(chat.showAttachmentPanel, isTrue);
        await tester.binding.handlePopRoute();
        await settle(tester);
        expect(chat.mounted, isTrue);
        expect(find.byType(ChatPageWithRoom), findsOneWidget);
        expect(chat.showAttachmentPanel, isFalse);
      });
    }

    testWidgets('the composer\'s close button closes the panel', (
      tester,
    ) async {
      final chat = await open(tester);
      await openPanel(tester);
      expect(chat.showAttachmentPanel, isTrue);
      await tester.tap(find.byKey(const ValueKey('composer-attach')));
      await settle(tester);
      expect(chat.showAttachmentPanel, isFalse);
    });

    testWidgets('a swipe down on the handle closes the panel', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      await tester.drag(
        find.byKey(const ValueKey('attachment-panel-handle')),
        const Offset(0, 200),
      );
      await settle(tester);
      expect(chat.showAttachmentPanel, isFalse);
      // Swiped away, as a keyboard is: the keyboard does not come up.
      expect(chat.inputFocus.hasFocus, isFalse);
    });

    testWidgets('a swipe up on the handle expands the panel, and a swipe '
        'down brings it back to its height', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      final handle = find.byKey(const ValueKey('attachment-panel-handle'));
      await tester.drag(handle, const Offset(0, -200));
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isTrue);
      await tester.drag(handle, const Offset(0, 200));
      await settle(tester);
      expect(chat.showAttachmentPanel, isTrue);
      expect(chat.attachmentPanelExpanded, isFalse);
      expect(
        viewCalls
            .where((c) => c.method == 'setExpanded')
            .map((c) => c.arguments),
        [true, false],
      );
    });

    testWidgets('held down, the handle draws no ink across the panel', (
      tester,
    ) async {
      await open(tester);
      await openPanel(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('attachment-panel-handle'))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      // The ink a press draws (a highlight, a splash or sparkle), not the
      // buttons' Ink fills.
      final ink = [
        for (final box in tester.allRenderObjects)
          if (box.runtimeType.toString() == '_RenderInkFeatures')
            for (final feature
                in (box as dynamic).debugInkFeatures as List<Object?>? ??
                    const [])
              if (feature is InteractiveInkFeature) feature,
      ];
      expect(ink, isEmpty);
      await gesture.up();
      await settle(tester);
    });
  });

  group('following the finger', () {
    // Where the composer sits: on the panel's top edge, so it moves as far
    // as the panel does.
    double composerBottom(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('composer-attach'))).bottom;

    Future<TestGesture> holdHandle(WidgetTester tester) => tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('attachment-panel-handle'))),
    );

    /// Moves [gesture] by [dy] in steps, a frame each, as a finger does.
    Future<void> slide(
      WidgetTester tester,
      TestGesture gesture,
      double dy,
    ) async {
      const steps = 10;
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, dy / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    testWidgets('the panel moves with a drag up while it lasts, and let go '
        'nearer its height it settles back there', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      final rest = composerBottom(tester);
      final gesture = await holdHandle(tester);
      await slide(tester, gesture, -100);
      expect(composerBottom(tester), moreOrLessEquals(rest - 100, epsilon: 1));
      await gesture.up();
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isFalse);
      expect(composerBottom(tester), moreOrLessEquals(rest, epsilon: 1));
    });

    testWidgets('let go nearer the expanded height, the panel settles there '
        'and tells the picker', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      final rest = composerBottom(tester);
      final gesture = await holdHandle(tester);
      await slide(tester, gesture, -220);
      expect(composerBottom(tester), moreOrLessEquals(rest - 220, epsilon: 1));
      await gesture.up();
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isTrue);
      expect(composerBottom(tester), lessThan(rest - 220));
      expect(
        viewCalls
            .where((c) => c.method == 'setExpanded')
            .map((c) => c.arguments),
        [true],
      );
    });

    testWidgets('the panel moves down with the finger too, and comes back '
        'when let go near its height', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      final rest = composerBottom(tester);
      final gesture = await holdHandle(tester);
      await slide(tester, gesture, 60);
      expect(composerBottom(tester), moreOrLessEquals(rest + 60, epsilon: 1));
      await gesture.up();
      await settle(tester);
      expect(chat.showAttachmentPanel, isTrue);
      expect(composerBottom(tester), moreOrLessEquals(rest, epsilon: 1));
    });

    testWidgets('a short fling up expands the panel and a short fling down '
        'closes it from its height', (tester) async {
      final chat = await open(tester);
      await openPanel(tester);
      final handle = find.byKey(const ValueKey('attachment-panel-handle'));
      await tester.fling(handle, const Offset(0, -60), 1000);
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isTrue);
      await tester.fling(handle, const Offset(0, 60), 1000);
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isFalse);
      expect(chat.showAttachmentPanel, isTrue);
      await tester.fling(handle, const Offset(0, 60), 1000);
      await settle(tester);
      expect(chat.showAttachmentPanel, isFalse);
    });
  });

  group('the platform view', () {
    late List<MethodCall> touches;

    setUp(() {
      // The real platform view this time, its Android side faked.
      EmbeddedPhotoPicker.viewOverride = null;
      touches = [];
      messenger().setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'touch') touches.add(call);
        return null;
      });
    });

    tearDown(() {
      messenger().setMockMethodCallHandler(SystemChannels.platform_views, null);
    });

    // The collapsed system picker does not scroll its grid: once a drag
    // passes the touch slop it hands the rest of it to the app, which then
    // sees it start on the picker. The panel takes it to expand or shrink.
    testWidgets('a drag up the picker hands back expands the panel, and a '
        'drag down shrinks it, neither sent back into the picker', (
      tester,
    ) async {
      final chat = await open(tester);
      await openPanel(tester);
      final view = find.byType(PlatformViewLink);
      expect(view, findsOneWidget);
      await tester.drag(view, const Offset(0, -200));
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isTrue);
      await tester.drag(view, const Offset(0, 200));
      await settle(tester);
      expect(chat.attachmentPanelExpanded, isFalse);
      expect(chat.showAttachmentPanel, isTrue);
      expect(touches, isEmpty);
    });

    testWidgets('the panel moves with a drag the picker hands back while '
        'it lasts', (tester) async {
      await open(tester);
      await openPanel(tester);
      double composerBottom() =>
          tester.getRect(find.byKey(const ValueKey('composer-attach'))).bottom;
      final rest = composerBottom();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PlatformViewLink)),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(composerBottom(), moreOrLessEquals(rest - 100, epsilon: 1));
      await gesture.up();
      await settle(tester);
      expect(touches, isEmpty);
    });
  });
}
