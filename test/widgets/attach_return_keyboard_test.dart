// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_early_media_picker.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

XFile _photo() =>
    XFile.fromData(Uint8List(16), name: 'waffles.jpg', mimeType: 'image/jpeg');

/// A system picker that returns a photo, or nothing when [cancel] is set.
class _ImagePicker extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  bool cancel = false;

  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async =>
      cancel ? [] : [_photo()];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => cancel ? null : _photo();

  @override
  Future<XFile?> getVideo({
    required ImageSource source,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    Duration? maxDuration,
  }) async => cancel ? null : _photo();
}

final class _PickedFile extends PlatformFile {
  @override
  String get name => 'waffles.jpg';

  @override
  Uri get uri => Uri.parse('memory:waffles.jpg');

  @override
  XFile get xFile => _photo();

  @override
  int? lengthSync() => 16;

  @override
  Future<int?> length() async => 16;

  @override
  Future<Uint8List> readAsBytes() async => Uint8List(16);

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(Uint8List(16));
}

class _FilePicker extends FilePickerPlatform with MockPlatformInterfaceMixin {
  bool cancel = false;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => cancel ? [] : [_PickedFile()];
}

/// After media is staged from any attach path the composer goes back to
/// keyboard mode: the attachment panel closes and the input is focused with
/// its cursor at the end of the typed text. A cancelled pick leaves the
/// focus as it was.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late _ImagePicker imagePicker;
  late _FilePicker filePicker;

  setUp(() async {
    client = await setUpFakeChatList('attach return keyboard');
    room = addFakeChat(client, '!grp:x', 'Squad Goals');
    imagePicker = _ImagePicker();
    filePicker = _FilePicker();
    ImagePickerPlatform.instance = imagePicker;
    FilePickerPlatform.instance = filePicker;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(AndroidSpellCheckService.channelName),
          null,
        );
    PlatformInfos.debugOperatingSystem = null;
    EarlyMediaPicker.override = null;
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

  late GoRouter router;

  /// Opens the chat on a phone, where the add button opens the panel.
  Future<ChatController> open(WidgetTester tester, {double width = 400}) async {
    PlatformInfos.debugOperatingSystem = 'android';
    // Android's spell checker, which finds no typos here.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(AndroidSpellCheckService.channelName),
          (_) async => const <Object?>[],
        );
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
        GoRoute(path: '/other', builder: (_, _) => const Scaffold()),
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

  Future<void> openPanel(WidgetTester tester, ChatController chat) async {
    chat.sendController.text = 'my caption';
    await tester.tap(find.byKey(const ValueKey('composer-attach')));
    await settle(tester);
    expect(chat.showAttachmentPanel, isTrue);
    expect(chat.inputFocus.hasFocus, isFalse);
  }

  void expectKeyboard(ChatController chat) {
    expect(chat.showAttachmentPanel, isFalse, reason: 'panel closed');
    expect(chat.inputFocus.hasFocus, isTrue, reason: 'input focused');
    expect(
      chat.sendController.selection,
      TextSelection.collapsed(offset: chat.sendController.text.length),
      reason: 'cursor at the end',
    );
    expect(chat.pendingAttachments, isNotEmpty, reason: 'staged');
  }

  final paths = <String, Future<void> Function(ChatController)>{
    'gallery': (chat) => chat.openGalleryAction(),
    'camera': (chat) => chat.openCameraAction(),
    'video camera': (chat) => chat.openVideoCameraAction(),
    'files': (chat) => chat.pickFilesToComposer(),
    'paste': (chat) => chat.sendImageFromClipBoard(Uint8List(8)),
    'keyboard content': (chat) async => chat.addPendingAttachments([_photo()]),
  };

  for (final MapEntry(key: label, value: attach) in paths.entries) {
    testWidgets('$label from the panel: back to the keyboard', (tester) async {
      final chat = await open(tester);
      await openPanel(tester, chat);
      await tester.runAsync(
        () => chat.attachFromPanel(() => attach(chat), media: true),
      );
      await settle(tester);
      expectKeyboard(chat);
    });

    testWidgets('$label with no panel: the input is focused with the cursor '
        'at the end', (tester) async {
      final chat = await open(tester);
      chat.sendController.text = 'my caption';
      chat.sendController.selection = const TextSelection.collapsed(offset: 2);
      await tester.runAsync(() => attach(chat));
      await settle(tester);
      expectKeyboard(chat);
    });
  }

  testWidgets('the early gallery picker and a pick the activity held come '
      'back to the keyboard too', (tester) async {
    final picker = FakeEarlyMediaPicker();
    EarlyMediaPicker.override = picker;
    final chat = await open(tester);
    await openPanel(tester, chat);
    chat.stagePicked([
      const PickedMedia(
        id: 'a',
        uri: 'content://media/a',
        name: 'a.jpg',
        mimeType: 'image/jpeg',
      ),
    ], picker);
    await settle(tester);
    expectKeyboard(chat);
  });

  group('a cancelled pick leaves the focus as it was', () {
    for (final (label, action)
        in <(String, Future<void> Function(ChatController))>[
          ('gallery', (c) => c.openGalleryAction()),
          ('camera', (c) => c.openCameraAction()),
          ('video camera', (c) => c.openVideoCameraAction()),
          ('files', (c) => c.pickFilesToComposer()),
        ]) {
      testWidgets('$label: focused before, focused after', (tester) async {
        imagePicker.cancel = true;
        filePicker.cancel = true;
        final chat = await open(tester);
        chat.inputFocus.requestFocus();
        await settle(tester);
        await tester.runAsync(() => action(chat));
        await settle(tester);
        expect(chat.pendingAttachments, isEmpty);
        expect(chat.inputFocus.hasFocus, isTrue);
      });

      testWidgets('$label: not focused before, not forced up', (tester) async {
        imagePicker.cancel = true;
        filePicker.cancel = true;
        final chat = await open(tester);
        chat.inputFocus.unfocus();
        await settle(tester);
        expect(chat.inputFocus.hasFocus, isFalse);
        await tester.runAsync(() => action(chat));
        await settle(tester);
        expect(chat.inputFocus.hasFocus, isFalse);
      });
    }
  });

  testWidgets('the emoji panel keeps today\'s behaviour', (tester) async {
    final chat = await open(tester);
    chat.sendController.text = 'my caption';
    chat.emojiPickerAction();
    await settle(tester);
    expect(chat.showEmojiPicker, isTrue);
    final focused = chat.inputFocus.hasFocus;
    chat.addPendingAttachments([_photo()]);
    await settle(tester);
    expect(chat.showEmojiPicker, isTrue, reason: 'the emoji panel stays');
    expect(chat.inputFocus.hasFocus, focused, reason: 'focus untouched');
  });

  testWidgets('no focus is taken once another page is on top', (tester) async {
    final chat = await open(tester);
    chat.inputFocus.unfocus();
    unawaited(router.push('/other'));
    await settle(tester);
    chat.addPendingAttachments([_photo()]);
    await settle(tester);
    expect(chat.inputFocus.hasFocus, isFalse);
  });

  testWidgets('no focus is taken while the app is in the background', (
    tester,
  ) async {
    final chat = await open(tester);
    chat.inputFocus.unfocus();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    chat.addPendingAttachments([_photo()]);
    await settle(tester);
    expect(chat.inputFocus.hasFocus, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
