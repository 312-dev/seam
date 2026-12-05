// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

// Renders a message whose link preview has only the site's favicon, the
// way Synapse answers for metrp.io (an ICO it cannot thumbnail, so no
// dimensions), in the real bubble, dark theme at phone size, to
// build/link_preview/<SHOT>.png:
//
//   flutter test test/screenshots/link_preview_icon_test.dart --dart-define=SHOT=after

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import '../widgets/link_preview_fakes.dart';

const _shot = String.fromEnvironment('SHOT', defaultValue: 'after');
final _out = Directory('build/link_preview');
const _link = 'https://metrp.io/i/IpoOe4';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;
  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

class _Interaction implements TimelineInteraction {
  @override
  bool timeRevealed(Event event) => false;
  @override
  void onToggleTime(Event event) {}
  @override
  Set<String> get bigEmojis => const {};
  @override
  bool animatesIn(Event event) => false;
  @override
  bool highlights(Event event) => false;
  @override
  bool showsReadMarker(Event event) => false;
  @override
  bool isSelected(Event event) => false;
  @override
  bool isSingleSelected(Event event) => false;
  @override
  Key? get readMarkerKey => null;
  @override
  bool get selecting => false;
  @override
  bool get hideReactionPicker => true;
  @override
  String? get editHistoryEventId => null;
  @override
  void onEditHistory(Event? event) {}
  @override
  void onSelect(Event event) {}
  @override
  void onFailedOptions(Event event) {}
  @override
  String? failedNetworkName(Event event) => null;
  @override
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  }) {}
  @override
  void onInfo(Event event) {}
  @override
  void onSwipe(Event event) {}
  @override
  void onMention(Event event) {}
  @override
  void onEdit() {}
  @override
  void scrollToEventId(String eventId) {}
  @override
  void Function(String eventId)? get enterThread => null;
}

/// A 32 pixel stand-in favicon: a white M on a blue rounded square.
int _mark(int x, int y) {
  final px = x + 0.5;
  final py = y + 0.5;
  // Outside the rounded square: transparent.
  const radius = 7.0;
  final dx = max(0.0, (px - 16).abs() - (15 - radius));
  final dy = max(0.0, (py - 16).abs() - (15 - radius));
  if (sqrt(dx * dx + dy * dy) > radius) return 0;
  double toSegment(double ax, double ay, double bx, double by) {
    final abx = bx - ax;
    final aby = by - ay;
    final t = (((px - ax) * abx + (py - ay) * aby) / (abx * abx + aby * aby))
        .clamp(0.0, 1.0);
    final cx = ax + t * abx - px;
    final cy = ay + t * aby - py;
    return sqrt(cx * cx + cy * cy);
  }

  final stroke = [
    toSegment(9, 9, 9, 23),
    toSegment(23, 9, 23, 23),
    toSegment(9, 9, 16, 17),
    toSegment(23, 9, 16, 17),
  ].reduce(min);
  return stroke < 1.7 ? 0xFFFFFFFF : 0xFF1F4FD8;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  final server = LinkPreviewServer();

  setUpAll(() async {
    _out.createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere((room) => !room.isSpace);
    await client.authenticatedMediaSupported();
    Future<void> font(String family, List<File> files) async {
      final loader = FontLoader(family);
      for (final file in files) {
        if (file.existsSync()) {
          loader.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
        }
      }
      await loader.load();
    }

    await font('GoogleSansFlex', [
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold'])
        File('assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf'),
    ]);
    await font('MaterialIcons', [
      File(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
        '/material_fonts/MaterialIcons-Regular.otf',
      ),
    ]);
  });

  testWidgets('a favicon-only preview', (tester) async {
    tester.view.physicalSize = const Size(412 * 2.625, 560 * 2.625);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    clearServerLinkPreviewCache();
    server.previews[_link] = {
      'og:title': 'Metropolis',
      'og:image': 'mxc://fakeserver.notexisting/metrp-favicon',
      'og:image:type': 'image/vnd.microsoft.icon',
      'matrix:image:size': 666,
    };
    server.files['metrp-favicon'] = faviconIco(size: 32, argb: _mark);

    final event = Event(
      content: {
        'msgtype': 'm.text',
        'body':
            'Metropolis: Welcome to 111 South Wacker Garage - thank you for '
            'making a reservation. View your visit details at $_link',
      },
      type: EventTypes.Message,
      eventId: r'$metropolis',
      senderId: '@metropolis:example.org',
      originServerTs: DateTime(2026, 12, 1, 9, 39),
      room: room,
    );
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [event]),
    );
    final entries = TimelineEntries.of(timeline);
    final key = GlobalKey();
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view),
        child: Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: RepaintBoundary(
            key: key,
            child: Builder(
              builder: (context) => MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: FluffyThemes.buildTheme(context, Brightness.dark),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: Scaffold(
                  appBar: AppBar(title: const Text('Metropolis')),
                  body: Align(
                    alignment: Alignment.topCenter,
                    child: TimelineEntry(
                      entries: entries,
                      index: 0,
                      interaction: _Interaction(),
                      expandedStateGroups: <String>{},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The preview lookup, the icon's download and its decoding are real
    // async work.
    for (var round = 0; round < 10; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2.625);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$_shot.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    // MatrixFeatures debounces its recompute by 500 ms; let it run so the
    // test ends with no timer pending.
    await tester.pump(const Duration(seconds: 1));
  });
}
