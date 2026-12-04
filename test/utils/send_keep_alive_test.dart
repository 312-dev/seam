// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:fluffychat/utils/send_keep_alive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'fake_early_media_picker.dart';
import 'message_search/search_test_client.dart';

/// Records every call, and can make one wait so calls overlap.
class _FakeHost implements SendKeepAliveHost {
  final calls = <String>[];
  Completer<void>? slowShow;

  @override
  Future<void> show(SendKeepAliveState state) async {
    calls.add('show ${state.done}/${state.files} ${state.route}');
    await slowShow?.future;
  }

  @override
  Future<void> hide() async => calls.add('hide');
}

/// A room whose uploads wait for [release] and then succeed, or fail when
/// [fail] is set. Each send is written to [log] as well, beside the host's
/// calls, so their order shows.
class _Room extends Room {
  _Room(Client client, String id, {this.fail = false, this.log})
    : super(id: id, client: client);

  final bool fail;
  final List<String>? log;
  final uploads = <String>[];

  // Made by the upload that waits, in the zone the send runs in: a
  // completer made in the test's fake-async zone would deliver there,
  // where nothing runs while the send does.
  final _waiting = <Completer<void>>[];
  var _released = false;

  /// Lets every upload, waiting now or later, go on.
  void release() {
    _released = true;
    for (final upload in _waiting) {
      upload.complete();
    }
    _waiting.clear();
  }

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    uploads.add(file.name);
    if (!_released) {
      final upload = Completer<void>();
      _waiting.add(upload);
      await upload.future;
    }
    if (fail) throw const SocketException('upload failed');
    final caption = extraContent?['body'];
    log?.add('sent ${file.name}${caption == null ? '' : ' with "$caption"'}');
    return null;
  }

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    uploads.add('caption');
    log?.add('sent "${content['body']}"');
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;
  late _FakeHost host;
  final original = SendKeepAlive.instance;

  setUpAll(() async {
    client = await createSearchTestClient();
    folder = Directory.systemTemp.createTempSync('seam_keep_alive');
  });
  tearDownAll(() {
    SendKeepAlive.instance = original;
    folder.deleteSync(recursive: true);
  });

  setUp(() {
    host = _FakeHost();
    SendKeepAlive.instance = SendKeepAlive(host);
    showInstantPlaceholder = (room, txid, placeholder) async {};
    removeSendingPlaceholder = (room, txid) async {};
  });

  XFile document(String name) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(Uint8List(20));
    return XFile(file.path, name: name, mimeType: 'application/pdf');
  }

  String route(Room room) => '/rooms/${room.id}?client=${client.clientName}';

  group('bookkeeping', () {
    test('holds from the first send to the end of the last', () async {
      final keepAlive = SendKeepAlive.instance;
      final room = _Room(client, '!one:example.com');
      final first = Completer<void>();
      final second = Completer<void>();
      final a = keepAlive.hold(
        room: room,
        files: 2,
        send: (done) async {
          await first.future;
          done();
          done();
        },
      );
      final b = keepAlive.hold(
        room: room,
        files: 1,
        send: (done) => second.future,
      );
      await keepAlive.settled;
      expect(keepAlive.sending, 2);
      first.complete();
      await a;
      await keepAlive.settled;
      expect(host.calls, isNot(contains('hide')), reason: 'one send is left');
      second.complete();
      await b;
      await keepAlive.settled;
      expect(host.calls, [
        'show 0/2 ${route(room)}',
        'show 0/3 ${route(room)}',
        'show 1/3 ${route(room)}',
        'show 2/3 ${route(room)}',
        'show 0/1 ${route(room)}',
        'hide',
      ]);
      expect(keepAlive.sending, 0);
    });

    test('lets go when the send throws, and the error still reaches the '
        'caller', () async {
      final keepAlive = SendKeepAlive.instance;
      final room = _Room(client, '!two:example.com');
      await expectLater(
        keepAlive.hold<void>(
          room: room,
          files: 1,
          send: (done) async => throw StateError('cancelled'),
        ),
        throwsStateError,
      );
      await keepAlive.settled;
      expect(host.calls, ['show 0/1 ${route(room)}', 'hide']);
    });

    test('a hide waits for a show still on its way', () async {
      final keepAlive = SendKeepAlive.instance;
      final room = _Room(client, '!three:example.com');
      host.slowShow = Completer<void>();
      final sent = keepAlive.hold(room: room, files: 1, send: (done) async {});
      await sent;
      await pumpEventQueue();
      expect(host.calls, ['show 0/1 ${route(room)}'], reason: 'still showing');
      host.slowShow!.complete();
      await keepAlive.settled;
      expect(host.calls.last, 'hide');
    });

    test('a failing host never breaks a send', () async {
      final keepAlive = SendKeepAlive(_ThrowingHost());
      final room = _Room(client, '!four:example.com');
      expect(
        await keepAlive.hold(room: room, files: 1, send: (done) async => 7),
        7,
      );
      await keepAlive.settled;
    });

    test('the newest send names the chat a tap opens', () async {
      final keepAlive = SendKeepAlive.instance;
      final older = _Room(client, '!older:example.com');
      final newer = _Room(client, '!newer:example.com');
      final hold = Completer<void>();
      final a = keepAlive.hold(
        room: older,
        files: 1,
        send: (done) => hold.future,
      );
      final b = keepAlive.hold(
        room: newer,
        files: 1,
        send: (done) => hold.future,
      );
      await keepAlive.settled;
      expect(host.calls.last, 'show 0/2 ${route(newer)}');
      hold.complete();
      await Future.wait([a, b]);
      await keepAlive.settled;
      expect(host.calls.last, 'hide');
    });
  });

  group('the host per platform', () {
    const channel = MethodChannel('chat.fluffy.fluffychat/sending');
    late List<String> calls;

    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments;
            calls.add(
              args is Map
                  ? '${call.method} ${args['done']}/${args['files']} '
                        '${args['route']} ${args['title']}'
                  : call.method,
            );
            return true;
          });
    });

    tearDown(() {
      PlatformInfos.debugOperatingSystem = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<void> sendOne(SendKeepAlive keepAlive, Room room) async {
      await keepAlive.hold(room: room, files: 1, send: (done) async => done());
      await keepAlive.settled;
    }

    for (final os in ['android', 'ios']) {
      test('$os keeps the app running through the native host', () async {
        PlatformInfos.debugOperatingSystem = os;
        final room = _Room(client, '!native:example.com');
        await sendOne(SendKeepAlive.forPlatform(), room);
        expect(calls, [
          'show 0/1 ${route(room)} Sending 1 file',
          'show 1/1 ${route(room)} Sending 1 file',
          'hide',
        ]);
      });
    }

    for (final os in ['macos', 'windows']) {
      test('$os needs nothing: the process outlives its window', () async {
        PlatformInfos.debugOperatingSystem = os;
        final room = _Room(client, '!desktop:example.com');
        await sendOne(SendKeepAlive.forPlatform(), room);
        expect(calls, isEmpty);
      });
    }
  });

  group('sendAttachments', () {
    testWidgets('holds the app while every file and the caption send', (
      tester,
    ) async {
      final room = _Room(client, '!send:example.com', log: host.calls);
      await tester.runAsync(() async {
        final sending = sendAttachments(
          room: room,
          files: [document('a.pdf'), document('b.pdf')],
          caption: 'Both of them',
          videoPoster: (_) async => null,
        );
        while (room.uploads.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await SendKeepAlive.instance.settled;
        expect(host.calls, ['show 0/2 ${route(room)}']);
        room.release();
        await sending;
        await SendKeepAlive.instance.settled;
      });
      // The two upload at once (docs/send-order.md), so both are sent
      // before the count catches up.
      expect(host.calls, [
        'show 0/2 ${route(room)}',
        'sent a.pdf',
        'sent b.pdf with "Both of them"',
        'show 1/2 ${route(room)}',
        'show 2/2 ${route(room)}',
        'hide',
      ]);
    });

    testWidgets('lets go after uploads that fail', (tester) async {
      final room = _Room(client, '!fail:example.com', fail: true);
      final errors = <Object>[];
      room.release();
      await tester.runAsync(() async {
        await sendAttachments(
          room: room,
          files: [document('c.pdf'), document('d.pdf')],
          videoPoster: (_) async => null,
          onError: (e, _) => errors.add(e),
        );
        await SendKeepAlive.instance.settled;
      });
      // The second uploads beside the first (docs/send-order.md): it fails
      // on its own upload, or with its cluster when the first failed before
      // its upload began, whichever comes first.
      expect(errors, hasLength(inInclusiveRange(1, 2)));
      expect(room.uploads.first, 'c.pdf');
      expect(host.calls.first, 'show 0/2 ${route(room)}');
      expect(host.calls.last, 'hide');
      expect(SendKeepAlive.instance.sending, 0);
    });

    testWidgets('lets go when a picked file never arrives', (tester) async {
      final room = _Room(client, '!cancel:example.com');
      final picker = FakeEarlyMediaPicker();
      final errors = <Object>[];
      await tester.runAsync(() async {
        final pick = PendingPickFile(
          PickedMedia(
            id: '1',
            uri: 'content://media/1',
            name: 'clip.mp4',
            mimeType: 'video/mp4',
          ),
          picker,
        )..start();
        final sending = sendAttachments(
          room: room,
          files: [pick],
          videoPoster: (_) async => null,
          onError: (e, _) => errors.add(e),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        picker.fail('1');
        await sending;
        await SendKeepAlive.instance.settled;
      });
      expect(errors.single, isA<PickCopyFailed>());
      expect(room.uploads, isEmpty);
      expect(host.calls, [
        'show 0/1 ${route(room)}',
        'show 1/1 ${route(room)}',
        'hide',
      ]);
    });

    testWidgets('two sends that overlap hold the app until both are done', (
      tester,
    ) async {
      final first = _Room(client, '!first:example.com');
      final second = _Room(client, '!second:example.com');
      await tester.runAsync(() async {
        final a = sendAttachments(
          room: first,
          files: [document('e.pdf')],
          videoPoster: (_) async => null,
        );
        final b = sendAttachments(
          room: second,
          files: [document('f.pdf'), document('g.pdf')],
          videoPoster: (_) async => null,
        );
        while (first.uploads.isEmpty || second.uploads.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        first.release();
        await a;
        await SendKeepAlive.instance.settled;
        expect(host.calls, isNot(contains('hide')));
        second.release();
        await b;
        await SendKeepAlive.instance.settled;
      });
      expect(host.calls.where((c) => c == 'hide'), hasLength(1));
      expect(host.calls.last, 'hide');
      expect(host.calls, contains('show 0/3 ${route(second)}'));
    });

    testWidgets('a send of no files holds nothing', (tester) async {
      final room = _Room(client, '!nothing:example.com');
      await tester.runAsync(() => sendAttachments(room: room, files: const []));
      expect(host.calls, isEmpty);
    });
  });
}

class _ThrowingHost implements SendKeepAliveHost {
  @override
  Future<void> show(SendKeepAliveState state) async =>
      throw MissingPluginException('no service');

  @override
  Future<void> hide() async => throw MissingPluginException('no service');
}
