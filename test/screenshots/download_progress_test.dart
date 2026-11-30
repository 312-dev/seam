// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Renders the download controls while they download, to PNG files under
// build/download_progress, to look at them without a phone:
//
//   flutter test test/screenshots/download_progress_test.dart

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message_download_content.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:fluffychat/utils/video_prefetcher.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/download_progress_fixtures.dart';

final _out = Directory('build/download_progress');

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late Directory cache;

  setUpAll(() async {
    _out.createSync(recursive: true);
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await iconLoader.load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('download progress shots');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    cache = Directory.systemTemp.createTempSync('download_progress_shots');
    VideoFileCache.debugDirectory = cache;
  });

  tearDown(() {
    VideoFileCache.debugDirectory = null;
    cache.deleteSync(recursive: true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  /// [bubble]'s content in a dark chat bubble on a 390x844 screen.
  Future<void> show(
    WidgetTester tester,
    Widget Function(Color textColor) content,
  ) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(context, Brightness.dark),
            child: child!,
          ),
          home: Builder(
            builder: (context) {
              final scheme = Theme.of(context).colorScheme;
              return Scaffold(
                backgroundColor: scheme.surface,
                body: SafeArea(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Material(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(18),
                        clipBehavior: Clip.antiAlias,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 340),
                          child: content(scheme.onPrimary),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Widget file(Event event, Color textColor) =>
      MessageDownloadContent(event, textColor: textColor, linkColor: textColor);

  testWidgets('a file message idle, at 40% and of unknown size', (
    tester,
  ) async {
    final known = GatedDownloadEvent(id: 'shotA', room: room, size: 5400000);
    final unknown = GatedDownloadEvent(
      id: 'shotB',
      room: room,
      size: null,
      body: 'notes.pdf',
    );
    addTearDown(() {
      known.finish();
      unknown.finish();
    });
    await show(tester, (color) => file(known, color));
    await capture(tester, 'file_idle');

    await tester.tap(find.byType(InkWell).first);
    await tester.pump();
    await tester.runAsync(known.started);
    known.emit(2160000);
    await settle(tester);
    await capture(tester, 'file_40');

    await show(tester, (color) => file(unknown, color));
    await tester.tap(find.byType(InkWell).first);
    await tester.pump();
    await tester.runAsync(unknown.started);
    unknown.emit(2160000);
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, 'file_unknown_size');
  });

  testWidgets('pressing play on a video the background is fetching, at 40%', (
    tester,
  ) async {
    final event = GatedDownloadEvent(
      id: 'shotC',
      room: room,
      size: 20000000,
      msgtype: MessageTypes.Video,
      body: 'clip.mp4',
      info: {'w': 1080, 'h': 1920, 'duration': 12000},
    );
    addTearDown(event.finish);
    // What the prefetcher does at the start: fetch with no one listening.
    await tester.runAsync(() async {
      unawaited(VideoFileCache.fetch(event).catchError((_) => File('')));
      await event.started();
    });
    await show(
      tester,
      (color) => EventVideoPlayer(
        event,
        playInline: true,
        textColor: color,
        linkColor: color,
        prefetch: (_) => VideoPrefetch(Future.value(null), () {}),
      ),
    );
    event.emit(8000000);
    await tester.pump();
    await capture(tester, 'video_idle_while_fetching');

    await tester.tap(find.byTooltip('Play video'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await capture(tester, 'video_joined_40');
  });
}
