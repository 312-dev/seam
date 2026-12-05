// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/audio_transcript.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/voice_transcription/apple_speech.dart';
import 'package:fluffychat/utils/voice_transcription/voice_transcriber.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// Points path_provider's folders at a temporary directory.
class _Paths extends PathProviderPlatform {
  final String root;
  _Paths(this.root);

  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';

  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
}

/// A voice message whose download returns [bytes] without a server.
class _VoiceEvent extends Event {
  final Uint8List bytes;

  _VoiceEvent(String id, Room room, this.bytes)
    : super(
        content: {
          'msgtype': MessageTypes.Audio,
          'body': 'voice.m4a',
          'url': 'mxc://example.org/$id',
          'info': {'mimetype': 'audio/mp4', 'size': bytes.length},
        },
        type: EventTypes.Message,
        eventId: '\$$id',
        senderId: '@dave:example.org',
        originServerTs: DateTime(2026, 12, 2),
        room: room,
      );

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async => MatrixFile(bytes: bytes, name: 'voice.m4a');
}

void main() {
  const channel = MethodChannel('chat.fluffy.fluffychat/transcription');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late PathProviderPlatform paths;
  late List<MethodCall> calls;
  // What the channel answers: a transcript, or a PlatformException to throw.
  late Object answer;
  // The audio file the channel was handed, read while the call was open.
  Uint8List? handed;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('apple_speech');
    Directory('${dir.path}/tmp').createSync();
    paths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.path);
    calls = [];
    handed = null;
    answer = 'hello from the recognizer';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final path = (call.arguments as Map)['path'] as String;
      handed = File(path).readAsBytesSync();
      final reply = answer;
      if (reply is PlatformException) throw reply;
      return reply;
    });
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    PathProviderPlatform.instance = paths;
    messenger.setMockMethodCallHandler(channel, null);
    dir.deleteSync(recursive: true);
  });

  final audio = Uint8List.fromList(List.generate(64, (i) => i));

  group('which transcriber each platform uses', () {
    for (final os in ['ios', 'macos']) {
      test('$os offers transcripts through Apple speech, no model', () {
        PlatformInfos.debugOperatingSystem = os;
        expect(VoiceTranscriber.isSupported, isTrue);
        expect(VoiceTranscriber.usesAppleSpeech, isTrue);
        expect(VoiceTranscriber.needsModelDownload, isFalse);
      });
    }

    for (final os in ['android', 'windows']) {
      test('$os keeps whisper and its model download', () {
        PlatformInfos.debugOperatingSystem = os;
        expect(VoiceTranscriber.isSupported, isTrue);
        expect(VoiceTranscriber.usesAppleSpeech, isFalse);
        expect(VoiceTranscriber.needsModelDownload, isTrue);
      });
    }

    test('linux offers no transcripts', () {
      PlatformInfos.debugOperatingSystem = 'linux';
      expect(VoiceTranscriber.isSupported, isFalse);
    });
  });

  group('transcribe', () {
    for (final os in ['ios', 'macos']) {
      test('$os hands the audio file to the Speech channel', () async {
        PlatformInfos.debugOperatingSystem = os;
        final text = await VoiceTranscriber.transcribe(audio, 'voice.m4a');
        expect(text, 'hello from the recognizer');
        expect(calls.single.method, 'transcribe');
        expect(handed, audio);
        // The temporary copy is gone once the transcript is back.
        expect(Directory('${dir.path}/tmp').listSync(), isEmpty);
      });
    }

    for (final os in ['android', 'windows']) {
      test('$os never reaches the Speech channel', () async {
        PlatformInfos.debugOperatingSystem = os;
        // whisper has no native library under flutter test, so it fails;
        // what matters is that it was whisper that ran.
        await expectLater(
          VoiceTranscriber.transcribe(audio, 'voice.m4a'),
          throwsA(anything),
        );
        expect(calls, isEmpty);
      });
    }

    test('a refused permission is reported as such', () async {
      PlatformInfos.debugOperatingSystem = 'ios';
      answer = PlatformException(code: 'denied');
      await expectLater(
        VoiceTranscriber.transcribe(audio, 'voice.m4a'),
        throwsA(
          isA<TranscriptionUnavailableException>().having(
            (e) => e.reason,
            'reason',
            TranscriptionUnavailableReason.denied,
          ),
        ),
      );
    });

    test('a language with no on-device recognizer is reported', () async {
      PlatformInfos.debugOperatingSystem = 'macos';
      answer = PlatformException(code: 'unavailable', details: 'cy-GB');
      await expectLater(
        VoiceTranscriber.transcribe(audio, 'voice.m4a'),
        throwsA(
          isA<TranscriptionUnavailableException>()
              .having(
                (e) => e.reason,
                'reason',
                TranscriptionUnavailableReason.language,
              )
              .having((e) => e.language, 'language', 'cy-GB'),
        ),
      );
    });
  });

  group('the Show transcript button', () {
    late Client client;
    late Room room;
    var counter = 0;

    setUp(() async {
      client = await setUpFakeChatList('apple transcripts');
      room = addFakeChat(client, '!book:x', 'Book club', partner: '@dave:x');
    });

    tearDown(() => tearDownFakeChatList(client));

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> tapShow(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: AudioTranscript(
              _VoiceEvent('voice${counter++}', room, audio),
              color: Colors.black,
              fontSize: 14,
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Show transcript'));
      // The cache lookup and the audio file are real I/O; wait until the
      // transcript or an error shows.
      for (
        var i = 0;
        i < 50 &&
            !tester.any(find.text('Hide transcript')) &&
            !tester.any(find.byType(SnackBar));
        i++
      ) {
        await settle(tester);
      }
    }

    testWidgets('transcribes on iOS without asking for a model download', (
      tester,
    ) async {
      PlatformInfos.debugOperatingSystem = 'ios';
      await tapShow(tester);
      expect(find.text('Download speech recognition model?'), findsNothing);
      expect(find.text('hello from the recognizer'), findsOneWidget);
      expect(find.text('Hide transcript'), findsOneWidget);
    });

    testWidgets('says where to allow speech recognition after a refusal', (
      tester,
    ) async {
      PlatformInfos.debugOperatingSystem = 'ios';
      answer = PlatformException(code: 'denied');
      await tapShow(tester);
      expect(
        find.text(
          'Seam is not allowed to use speech recognition. Allow it in '
          'Settings, Privacy & Security, Speech Recognition.',
        ),
        findsOneWidget,
      );
      expect(find.text('Show transcript'), findsOneWidget);
    });

    testWidgets('says the language cannot be transcribed on the device', (
      tester,
    ) async {
      PlatformInfos.debugOperatingSystem = 'macos';
      answer = PlatformException(code: 'unavailable', details: 'cy-GB');
      await tapShow(tester);
      expect(
        find.text(
          'Your language cannot be transcribed on this device. Seam '
          'transcribes voice messages only on the device.',
        ),
        findsOneWidget,
      );
    });
  });
}
