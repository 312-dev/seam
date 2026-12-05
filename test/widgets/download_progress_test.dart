// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message_download_content.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/download_progress.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/widgets/download_progress_builder.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/download_progress_fixtures.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late RecordingFilePicker picker;
  final events = <GatedDownloadEvent>[];

  setUp(() async {
    client = await setUpFakeChatList('download progress');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    picker = RecordingFilePicker();
    FilePickerPlatform.instance = picker;
  });

  tearDown(() {
    // Downloads still waiting must not leak into the next test.
    for (final event in events) {
      event.finish();
    }
    events.clear();
    tearDownFakeChatList(client);
  });

  var counter = 0;
  GatedDownloadEvent gated({
    String msgtype = MessageTypes.File,
    String body = 'report.pdf',
    int? size = 10000,
    Map<String, Object?> info = const {},
  }) {
    final event = GatedDownloadEvent(
      id: 'file${counter++}',
      room: room,
      msgtype: msgtype,
      body: body,
      size: size,
      info: info,
    );
    events.add(event);
    return event;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  group('a file message', () {
    Future<void> pumpFile(WidgetTester tester, Event event) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: MessageDownloadContent(
                event,
                textColor: Colors.white,
                linkColor: Colors.blue,
              ),
            ),
          ),
        ),
      );
      // The localizations load asynchronously.
      await settle(tester);
    }

    final icon = find.byIcon(Icons.file_download_outlined);
    final ring = find.byType(DownloadProgressRing);

    testWidgets('shows the download icon until it is tapped', (tester) async {
      await pumpFile(tester, gated());
      expect(icon, findsOneWidget);
      expect(ring, findsNothing);
    });

    testWidgets('a tap turns the icon into a ring of the same size, with '
        'no dialog and no shift', (tester) async {
      final event = gated();
      await pumpFile(tester, event);
      final before = tester.getSize(find.byType(MessageDownloadContent));
      final avatar = tester.getSize(find.byType(CircleAvatar));

      await tester.tap(find.byType(InkWell).first);
      await tester.pump();

      expect(icon, findsNothing);
      expect(ring, findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      expect(tester.getSize(ring), avatar);
      expect(tester.getSize(find.byType(MessageDownloadContent)), before);
    });

    testWidgets('fills as bytes arrive and announces the percent', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final event = gated();
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);

      event.emit(4000);
      await tester.pump();

      // The 40 px ring has no room for the figure; screen readers get it.
      expect(find.textContaining('%'), findsNothing);
      final indicator = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: ring,
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(indicator.value, closeTo(0.4, 0.001));
      final node = tester.getSemantics(ring);
      expect(node.value, '40%');
      expect(node.label, L10n.of(tester.element(ring)).downloadFile);
      semantics.dispose();
    });

    testWidgets('a file of unknown size shows an indeterminate ring', (
      tester,
    ) async {
      final event = gated(size: null);
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);
      event.emit(4000);
      await tester.pump();

      final indicator = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: ring,
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(indicator.value, isNull);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('a second tap while it downloads starts no second '
        'download', (tester) async {
      final event = gated();
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      expect(event.downloads, 1);
    });

    testWidgets('saves the file when the download ends, and the icon '
        'returns', (tester) async {
      final event = gated();
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);
      event.emit(10000);
      event.finish();
      await settle(tester);

      expect(picker.saved, ['report.pdf']);
      expect(ring, findsNothing);
      expect(icon, findsOneWidget);
      expect(DownloadProgressHub.shared.isActive(
        DownloadProgressHub.saveKey(event),
      ), isFalse);
    });

    testWidgets('a failed download brings the icon back with a snack '
        'bar', (tester) async {
      final event = gated();
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);
      event.emit(3000);
      event.fail(Exception('offline'));
      await settle(tester);

      expect(picker.saved, isEmpty);
      expect(ring, findsNothing);
      expect(icon, findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('offline'), findsOneWidget);
      expect(
        DownloadProgressHub.shared.listenerCount(
          DownloadProgressHub.saveKey(event),
        ),
        1,
        reason: 'only the mounted icon listens',
      );
    });

    testWidgets('leaving the message and coming back mid-download shows '
        'the live ring', (tester) async {
      final event = gated();
      await pumpFile(tester, event);
      await tester.tap(find.byType(InkWell).first);
      await tester.pump();
      await tester.runAsync(event.started);
      event.emit(4000);
      await tester.pump();

      await tester.pumpWidget(const SizedBox());
      expect(
        DownloadProgressHub.shared.listenerCount(
          DownloadProgressHub.saveKey(event),
        ),
        0,
        reason: 'a removed message stops listening',
      );
      event.emit(6000);

      await pumpFile(tester, event);
      expect(ring, findsOneWidget);
      double? value() => tester
          .widget<CircularProgressIndicator>(
            find.descendant(
              of: ring,
              matching: find.byType(CircularProgressIndicator),
            ),
          )
          .value;
      expect(value(), closeTo(0.6, 0.001));
      event.emit(9000);
      await tester.pump();
      expect(value(), closeTo(0.9, 0.001));
    });
  });

  group('a save outlives its control', () {
    Future<void> pumpHome(WidgetTester tester, Widget home) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: Center(child: home)),
        ),
      );
      await settle(tester);
    }

    Widget fileRow(Event event) => MessageDownloadContent(
      event,
      textColor: Colors.white,
      linkColor: Colors.blue,
    );

    for (final fails in [false, true]) {
      testWidgets(
        'the file message is removed (the list recycled the row) and the '
        'download ${fails ? 'fails' : 'completes'}',
        (tester) async {
          final event = gated();
          await pumpHome(tester, fileRow(event));
          await tester.tap(find.byType(InkWell).first);
          await tester.pump();
          await tester.runAsync(event.started);
          event.emit(3000);

          await pumpHome(tester, const SizedBox());
          expect(find.byType(MessageDownloadContent), findsNothing);
          if (fails) {
            event.fail(Exception('offline'));
          } else {
            event.finish();
          }
          await settle(tester);

          expect(picker.saved, fails ? isEmpty : ['report.pdf']);
          expect(
            find.byType(SnackBar),
            findsOneWidget,
            reason: fails ? 'the error' : 'the saved-at notice',
          );
          if (fails) expect(find.textContaining('offline'), findsOneWidget);
        },
      );
    }

    for (final fails in [false, true]) {
      testWidgets(
        'the page is popped and the download ${fails ? 'fails' : 'completes'}',
        (tester) async {
          final event = gated();
          await pumpHome(
            tester,
            Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(body: fileRow(event)),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await settle(tester);
          await tester.tap(find.byType(InkWell).last);
          await tester.pump();
          await tester.runAsync(event.started);

          Navigator.of(tester.element(find.byType(MessageDownloadContent)))
              .pop();
          await tester.pumpAndSettle();
          expect(find.byType(MessageDownloadContent), findsNothing);
          if (fails) {
            event.fail(Exception('offline'));
          } else {
            event.finish();
          }
          await settle(tester);

          expect(picker.saved, fails ? isEmpty : ['report.pdf']);
          expect(find.byType(SnackBar), findsOneWidget);
        },
      );
    }

    testWidgets('a menu save (saveFileFromMenu on a file) completes after '
        'the caller is gone', (tester) async {
      final event = gated();
      await pumpHome(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => event.saveFileFromMenu(context),
            child: const Text('save'),
          ),
        ),
      );
      await tester.tap(find.text('save'));
      await tester.pump();
      await tester.runAsync(event.started);
      await pumpHome(tester, const SizedBox());
      event.finish();
      await settle(tester);
      expect(picker.saved, ['report.pdf']);
    });
  });

  group('saveFileFromMenu keeps each type\'s earlier behaviour', () {
    for (final entry in {
      MessageTypes.Image: true,
      MessageTypes.Audio: true,
      MessageTypes.Sticker: true,
      MessageTypes.File: false,
      MessageTypes.Video: false,
    }.entries) {
      testWidgets(
        '${entry.key} ${entry.value ? 'keeps the dialog' : 'shows progress'}',
        (tester) async {
          final event = gated(msgtype: entry.key);
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => event.saveFileFromMenu(context),
                    child: const Text('save'),
                  ),
                ),
              ),
            ),
          );
          await settle(tester);
          await tester.tap(find.text('save'));
          await tester.pump();
          // The dialog waits 300 ms before it shows.
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(
            find.byWidgetPredicate((widget) => widget is LoadingDialog),
            entry.value ? findsOneWidget : findsNothing,
          );
          expect(
            DownloadProgressHub.shared.isActive(
              DownloadProgressHub.saveKey(event),
            ),
            !entry.value,
          );
          event.finish();
          await settle(tester);
        },
      );
    }
  });

  group('the image viewer', () {
    Future<void> open(WidgetTester tester, {required bool desktop}) async {
      ImageViewer.debugDesktopLayout = desktop;
      addTearDown(() => ImageViewer.debugDesktopLayout = null);
      tester.view.physicalSize = desktop
          ? const Size(1400, 900)
          : const Size(1080, 2400);
      tester.view.devicePixelRatio = desktop ? 1 : 2.625;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final pictures = [
        for (var i = 1; i <= 3; i++)
          gated(
            msgtype: MessageTypes.Image,
            body: 'IMG_$i.jpg',
            info: {'w': 400, 'h': 300},
          ),
      ];
      final newestFirst = pictures.reversed.toList();
      final timeline = Timeline(
        room: room,
        chunk: TimelineChunk(events: newestFirst),
      );
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      PageRouteBuilder<void>(
                        opaque: false,
                        pageBuilder: (_, _, _) => ImageViewer(
                          pictures[1],
                          timeline: timeline,
                          outerContext: context,
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('open'));
      await settle(tester);
    }

    for (final desktop in [false, true]) {
      group(desktop ? 'on desktop' : 'on a phone', () {
        Finder saveButton() => find.byTooltip('Download file').first;

        testWidgets('the save icon becomes a ring while it downloads, with '
            'no dialog', (tester) async {
          await open(tester, desktop: desktop);
          final viewer = tester.state<ImageViewerController>(
            find.byType(ImageViewer),
          );
          final event = viewer.currentEvent as GatedDownloadEvent;
          final size = tester.getSize(saveButton());
          expect(find.byType(DownloadProgressRing), findsNothing);

          await tester.tap(saveButton());
          await tester.pump();
          expect(find.byType(DownloadProgressRing), findsOneWidget);
          expect(find.byType(Dialog), findsNothing);
          // The tooltip stays and the button keeps its size.
          expect(saveButton(), findsOneWidget);
          expect(tester.getSize(saveButton()), size);

          await tester.runAsync(event.started);
          event.emit(5000);
          await tester.pump();
          final indicator = tester.widget<CircularProgressIndicator>(
            find.descendant(
              of: find.byType(DownloadProgressRing),
              matching: find.byType(CircularProgressIndicator),
            ),
          );
          expect(indicator.value, closeTo(0.5, 0.001));

          // A second tap does not download again.
          await tester.tap(saveButton());
          await tester.pump();
          expect(event.downloads, 1);

          event.finish();
          await settle(tester);
          expect(picker.saved, ['IMG_2.jpg']);
          expect(find.byType(DownloadProgressRing), findsNothing);
          expect(find.byIcon(Icons.download_outlined), findsWidgets);
        });

        for (final fails in [false, true]) {
          testWidgets('closing the viewer mid-download, then the download '
              '${fails ? 'fails' : 'completes'}', (tester) async {
            await open(tester, desktop: desktop);
            final viewer = tester.state<ImageViewerController>(
              find.byType(ImageViewer),
            );
            final event = viewer.currentEvent as GatedDownloadEvent;
            await tester.tap(saveButton());
            await tester.pump();
            await tester.runAsync(event.started);

            Navigator.of(tester.element(find.byType(ImageViewer))).pop();
            await settle(tester);
            expect(find.byType(ImageViewer), findsNothing);
            if (fails) {
              event.fail(Exception('offline'));
            } else {
              event.finish();
            }
            await settle(tester);

            expect(picker.saved, fails ? isEmpty : ['IMG_2.jpg']);
            expect(find.byType(SnackBar), findsOneWidget);
          });
        }
      });
    }
  });
}
