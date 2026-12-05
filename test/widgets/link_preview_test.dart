// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/link_preview_card.dart';
import 'package:fluffychat/pages/chat/events/message_content.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import 'link_preview_fakes.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  final server = LinkPreviewServer();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere((room) => !room.isSpace);
    // Settles the one-time server version lookup a preview request starts with.
    await client.authenticatedMediaSupported();
  });

  setUp(() {
    clearServerLinkPreviewCache();
    server.reset();
  });

  Event textEvent(Map<String, Object?> extra) => Event(
    content: {
      'msgtype': 'm.text',
      'body': 'read this https://example.com/story',
      ...extra,
    },
    type: EventTypes.Message,
    eventId: '\$link',
    senderId: '@alice:example.org',
    originServerTs: DateTime(2026, 11, 27),
    room: room,
  );

  Future<void> pumpContent(WidgetTester tester, Event event) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MessageContent(
                    event,
                    timeline: Timeline(
                      room: room,
                      chunk: TimelineChunk(events: [event]),
                    ),
                    textColor: Colors.black,
                    linkColor: Colors.blue,
                    borderRadius: BorderRadius.zero,
                    selected: false,
                    bigEmojis: const {},
                  ),
                  // The cards [Message] lays out under the text.
                  LinkCardsBuilder(
                    event: event,
                    builder: (context, cards) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final card in cards)
                          LinkPreviewCard(
                            preview: card,
                            client: client,
                            borderRadius: BorderRadius.circular(20),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The lookup, the picture's download and its decoding are real async
    // work the test clock does not run; a picture that fails gets a second
    // try, so there are a few rounds of it.
    for (var round = 0; round < 8; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
  }

  Finder inCard(Finder finder) =>
      find.descendant(of: find.byType(LinkPreviewCard), matching: finder);

  /// The picture the card draws, which is there only once it has decoded.
  ui.Image? drawnImage(WidgetTester tester) {
    final raw = inCard(find.byType(RawImage));
    if (raw.evaluate().isEmpty) return null;
    return tester.widget<RawImage>(raw).image;
  }

  testWidgets('a bridged message shows the preview it carries', (tester) async {
    await pumpContent(
      tester,
      textEvent({
        beeperLinkPreviewsKey: [
          {
            'matched_url': 'https://example.com/story',
            'og:title': 'The story',
            'og:description': 'What happened next',
            'og:site_name': 'Example News',
          },
        ],
      }),
    );
    expect(find.byType(LinkPreviewCard), findsOneWidget);
    expect(find.text('The story'), findsOneWidget);
    // The card's footer names the site by its address, as iMessage does.
    expect(find.text('example.com'), findsOneWidget);
  });

  testWidgets('an empty bridge list shows no card', (tester) async {
    await pumpContent(tester, textEvent({beeperLinkPreviewsKey: []}));
    expect(find.byType(LinkPreviewCard), findsNothing);
  });

  testWidgets('a link the server cannot preview shows no card', (tester) async {
    // The fake homeserver has no preview for this URL and answers 404.
    await pumpContent(tester, textEvent({}));
    expect(find.byType(LinkPreviewCard), findsNothing);
    expect(find.textContaining('example.com/story'), findsOneWidget);
  });

  group('a reply', () {
    Event reply(String ownText) => textEvent({
      'body': '> <@bob:example.org> https://quoted.example/video\n\n$ownText',
      'm.relates_to': {
        'm.in_reply_to': {'event_id': '\$quoted'},
      },
    });

    List<String> previewLookups() => [
      for (final endpoint in FakeMatrixApi.calledEndpoints.keys)
        if (endpoint.contains('preview_url')) endpoint,
    ];

    testWidgets('does not look up the link it quotes', (tester) async {
      FakeMatrixApi.calledEndpoints.clear();
      await pumpContent(tester, reply('this cannot be real'));
      expect(
        previewLookups().where((e) => e.contains('quoted.example')),
        isEmpty,
      );
    });

    testWidgets('looks up the link in its own text only', (tester) async {
      FakeMatrixApi.calledEndpoints.clear();
      await pumpContent(tester, reply('see https://own.example/page'));
      final lookups = previewLookups();
      expect(lookups.where((e) => e.contains('own.example')), isNotEmpty);
      expect(lookups.where((e) => e.contains('quoted.example')), isEmpty);
    });
  });

  group('the picture', () {
    const link = 'https://metrp.io/i/IpoOe4';

    Event metropolis([Map<String, Object?> extra = const {}]) =>
        textEvent({'body': 'View your visit details at $link', ...extra});

    /// What Synapse answers for a page whose only picture is its favicon:
    /// it falls back to the icon, cannot thumbnail an ICO, and so has no
    /// dimensions to send (as in its URL cache for metrp.io).
    Map<String, Object?> faviconPreview(String mediaId) => {
      'og:title': 'Metropolis',
      'og:image': 'mxc://fakeserver.notexisting/$mediaId',
      'og:image:type': 'image/vnd.microsoft.icon',
      'matrix:image:size': 1150,
    };

    Map<String, Object?> heroPreview(String mediaId) => {
      'og:title': 'Metropolis',
      'og:image': 'mxc://fakeserver.notexisting/$mediaId',
      'og:image:type': 'image/png',
      'og:image:width': 1200,
      'og:image:height': 630,
      'matrix:image:size': 80000,
    };

    void expectIconCard(WidgetTester tester, String mediaId) {
      expect(inCard(find.byType(AspectRatio)), findsNothing);
      final icon = inCard(find.byType(Image));
      expect(icon, findsOneWidget);
      final iconRect = tester.getRect(icon);
      expect(iconRect.width, inInclusiveRange(32, 40));
      expect(iconRect.height, iconRect.width);
      // Beside the title, in the card's text area.
      final title = tester.getRect(inCard(find.text('Metropolis')));
      expect(iconRect.right, lessThanOrEqualTo(title.left));
      expect(iconRect.top, lessThan(title.bottom));
      expect(iconRect.bottom, greaterThan(title.top));
      // The original file: a server has no thumbnail of an ICO to give.
      expect(server.mediaRequests, ['download $mediaId']);
      expect(drawnImage(tester), isNotNull);
    }

    testWidgets('a server ICO is a small icon, never an empty hero box', (
      tester,
    ) async {
      server.previews[link] = faviconPreview('favicon');
      server.files['favicon'] = faviconIco();
      await pumpContent(tester, metropolis());
      expectIconCard(tester, 'favicon');
    });

    testWidgets('a bridged ICO is the same small icon', (tester) async {
      server.files['bridged-favicon'] = faviconIco();
      await pumpContent(
        tester,
        metropolis({
          beeperLinkPreviewsKey: [
            {'matched_url': link, ...faviconPreview('bridged-favicon')},
          ],
        }),
      );
      expectIconCard(tester, 'bridged-favicon');
    });

    testWidgets('a PNG hero keeps its shape and its thumbnail', (tester) async {
      server.previews[link] = heroPreview('hero');
      server.thumbnails['hero'] = onePixelPng;
      await pumpContent(tester, metropolis());
      final hero = inCard(find.byType(AspectRatio));
      expect(hero, findsOneWidget);
      expect(
        tester.widget<AspectRatio>(hero).aspectRatio,
        closeTo(1200 / 630, 0.001),
      );
      expect(server.mediaRequests, ['thumbnail hero']);
      expect(drawnImage(tester), isNotNull);
    });

    testWidgets('a hero the server cannot thumbnail shows the original', (
      tester,
    ) async {
      server.previews[link] = heroPreview('no-thumbnail');
      server.files['no-thumbnail'] = onePixelPng;
      await pumpContent(tester, metropolis());
      expect(inCard(find.byType(AspectRatio)), findsOneWidget);
      expect(server.mediaRequests, [
        'thumbnail no-thumbnail',
        'download no-thumbnail',
      ]);
      expect(drawnImage(tester), isNotNull);
    });

    testWidgets('a hero that cannot load leaves no empty box', (tester) async {
      server.previews[link] = heroPreview('gone');
      await pumpContent(tester, metropolis());
      expect(inCard(find.byType(AspectRatio)), findsNothing);
      expect(inCard(find.text('Metropolis')), findsOneWidget);
      // The thumbnail, then the original once.
      expect(server.mediaRequests, ['thumbnail gone', 'download gone']);
    });

    testWidgets('a hero whose bytes do not decode leaves no box', (
      tester,
    ) async {
      server.previews[link] = heroPreview('garbage');
      final notAPicture = Uint8List.fromList(utf8.encode('<html></html>'));
      server.thumbnails['garbage'] = notAPicture;
      server.files['garbage'] = notAPicture;
      await pumpContent(tester, metropolis());
      expect(inCard(find.byType(AspectRatio)), findsNothing);
      expect(inCard(find.byIcon(Icons.broken_image_outlined)), findsNothing);
      expect(server.mediaRequests, ['thumbnail garbage', 'download garbage']);
    });

    testWidgets('an icon that cannot load leaves the text alone', (
      tester,
    ) async {
      server.previews[link] = faviconPreview('missing-favicon');
      await pumpContent(tester, metropolis());
      expect(inCard(find.byType(AspectRatio)), findsNothing);
      expect(inCard(find.byType(Image)), findsNothing);
      // No space is kept for it: the title starts at the card's padding.
      final card = tester.getRect(inCard(find.byType(InkWell)));
      final title = tester.getRect(inCard(find.text('Metropolis')));
      expect(title.left - card.left, 14);
      expect(server.mediaRequests, ['download missing-favicon']);
    });

    testWidgets('an SVG is dropped, as Flutter cannot draw one', (
      tester,
    ) async {
      server.previews[link] = {
        'og:title': 'Metropolis',
        'og:image': 'mxc://fakeserver.notexisting/logo-svg',
        'og:image:type': 'image/svg+xml',
        'matrix:image:size': 2400,
      };
      server.files['logo-svg'] = Uint8List.fromList(utf8.encode('<svg/>'));
      await pumpContent(tester, metropolis());
      expect(find.byType(LinkPreviewCard), findsOneWidget);
      expect(inCard(find.byType(AspectRatio)), findsNothing);
      expect(inCard(find.byType(Image)), findsNothing);
      expect(server.mediaRequests, isEmpty);
    });
  });
}
