// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'chat_list_fakes.dart';

/// The pinned row with a long word in a preview bubble, written to
/// `build/pin_hyphen/` for checking by eye.
final _out = Directory('build/pin_hyphen');

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    _out.createSync(recursive: true);
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  setUp(() async {
    client = await setUpFakeChatList('pinned preview hyphenation');
  });

  tearDown(() => tearDownFakeChatList(client));

  /// A pinned, unread chat named [name] whose newest message is [body].
  void pin(String name, String body) {
    final id = '!${name.toLowerCase()}:x';
    final room = addFakeChat(
      client,
      id,
      name,
      partner: '@${name.toLowerCase()}:x',
      notificationCount: 1,
    )..pin();
    room.lastEvent = Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: '\$$id-last',
      senderId: '@${name.toLowerCase()}:x',
      originServerTs: DateTime(2026),
      room: room,
    );
  }

  /// The preview's text paragraph.
  RenderParagraph preview(WidgetTester tester, String contains) =>
      tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains(contains),
        ),
      );

  testWidgets('a long word breaks with a hyphen and the bubble keeps two '
      'lines', (tester) async {
    pin('Ada', 'I miscalculated the tip again');
    pin('Bea', 'see you soon');
    pin('Cy', 'Did you see https://example.com/miscalculated-things yet');
    await pumpFakeChatList(tester, client, brightness: Brightness.dark);

    final long = preview(tester, 'I miscal');
    final text = long.text.toPlainText();
    expect(text, startsWith('I miscal'));
    expect(text, contains('-\n'));
    expect(text.replaceAll('-\n', ''), 'I miscalculated the tip again');
    expect(long.maxLines, 2);
    expect(long.overflow, TextOverflow.ellipsis);
    // Two lines tall, and the rest of the text cut off after them.
    expect(long.size.height, closeTo(2 * 11 * 1.15, 1));
    expect(long.didExceedMaxLines, isTrue);

    expect(preview(tester, 'see you soon').text.toPlainText(), 'see you soon');
    expect(
      preview(tester, 'example.com').text.toPlainText(),
      isNot(contains('-\n')),
    );

    // The page's repaint boundary, which holds the whole row.
    RenderObject boundary = long;
    while (boundary is! RenderRepaintBoundary || boundary.size.height < 500) {
      boundary = boundary.parent!;
    }
    final row = tester.getRect(find.text('Ada'));
    final bytes = await tester.runAsync(() async {
      final image = await (boundary.debugLayer! as OffsetLayer).toImage(
        Rect.fromLTWH(
          0,
          0,
          800,
          row.bottom + 20,
        ).intersect(boundary.paintBounds),
        pixelRatio: 2,
      );
      return image.toByteData(format: ui.ImageByteFormat.png);
    });
    File(
      '${_out.path}/pinned_row.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
    await finishFakeChatList(tester, client);
  });
}
