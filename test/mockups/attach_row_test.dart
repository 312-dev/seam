// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Mockups of the action row in the attachment panel with the embedded
// photo picker, at phone width (412), dark and light, under a composer
// stub. The picker is a native platform view that cannot render in a test,
// so placeholder tiles stand in for it. Three layouts, written to
// build/attach_row/<theme>_<layout>.png:
//
//   current: the row as built in _PickerPanel, seven Expanded cells of a
//     40 dp tonal icon button over a labelSmall label.
//   grid: Google Messages' plus panel, four columns of 72 x 56 stadium
//     containers with a bodyMedium label under each, wrapping to a second
//     row, over the picker.
//   scroll: the same stadium containers and labels in one row that scrolls
//     sideways, 92 dp a cell so the fifth one peeks past the edge.
//
//   flutter test test/mockups/attach_row_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _seed = Color(0xFF1A5AD7);

/// The panel's height at rest, as `_PickerPanel.height`.
const double _panelHeight = 360;

class _Action {
  final IconData icon;
  final String label;
  final bool available;

  const _Action(this.icon, this.label, {this.available = true});
}

/// The actions of a bridged chat that takes location and polls, on a
/// homeserver that schedules, with the composer empty so Schedule is dimmed.
List<_Action> _actions(L10n l10n) => [
  _Action(Icons.photo_outlined, l10n.gallery),
  _Action(Icons.photo_camera_outlined, l10n.camera),
  _Action(Icons.videocam_outlined, l10n.videoCamera),
  _Action(Icons.attach_file, l10n.files),
  _Action(Icons.location_on_outlined, l10n.location),
  _Action(Icons.poll_outlined, l10n.poll),
  _Action(Icons.schedule_send_outlined, l10n.schedule, available: false),
];

Color _dim(ThemeData theme) => theme.colorScheme.onSurface.withAlpha(97);

/// The current row's cell, as `_CompactAction`.
Widget _compact(ThemeData theme, _Action action) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    IconButton.filledTonal(
      onPressed: () {},
      icon: Icon(
        action.icon,
        size: 22,
        color: action.available ? null : _dim(theme),
      ),
    ),
    Text(
      action.label,
      maxLines: 2,
      textAlign: TextAlign.center,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelSmall?.copyWith(
        color: action.available
            ? theme.colorScheme.onSurfaceVariant
            : _dim(theme),
      ),
    ),
  ],
);

/// Google Messages' plus panel cell: a 72 x 56 stadium container over a
/// one-line bodyMedium label, the same as the grid panel's
/// `_AttachmentButton`.
Widget _pill(ThemeData theme, _Action action) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    Ink(
      width: 72,
      height: 56,
      decoration: ShapeDecoration(
        color: action.available
            ? theme.colorScheme.surfaceContainerHighest
            : theme.colorScheme.onSurface.withAlpha(20),
        shape: const StadiumBorder(),
      ),
      child: Icon(
        action.icon,
        size: 24,
        color: action.available ? theme.colorScheme.onSurface : _dim(theme),
      ),
    ),
    const SizedBox(height: 8),
    Text(
      action.label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: action.available
            ? theme.colorScheme.onSurfaceVariant
            : _dim(theme),
      ),
    ),
  ],
);

Widget _actionsFor(String layout, ThemeData theme, List<_Action> actions) {
  switch (layout) {
    case 'current':
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final action in actions)
              Expanded(child: _compact(theme, action)),
          ],
        ),
      );
    case 'grid':
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cellWidth = constraints.maxWidth / 4;
            return Wrap(
              runSpacing: 16,
              children: [
                for (final action in actions)
                  SizedBox(width: cellWidth, child: _pill(theme, action)),
              ],
            );
          },
        ),
      );
    case 'scroll':
      return SizedBox(
        height: 100,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          children: [
            for (final action in actions)
              SizedBox(width: 92, child: _pill(theme, action)),
          ],
        ),
      );
  }
  throw ArgumentError(layout);
}

/// Stand-ins for the picker's tiles: three columns, 2 dp gutters.
Widget _pickerStub(ThemeData theme) {
  const hues = [8.0, 205.0, 130.0, 40.0, 270.0, 175.0, 330.0, 60.0, 225.0];
  final dark = theme.brightness == Brightness.dark;
  return GridView.count(
    crossAxisCount: 3,
    mainAxisSpacing: 2,
    crossAxisSpacing: 2,
    physics: const NeverScrollableScrollPhysics(),
    children: [
      for (var i = 0; i < 12; i++)
        ColoredBox(
          color: HSLColor.fromAHSL(
            1,
            hues[i % hues.length],
            0.35,
            dark ? 0.32 : 0.72,
          ).toColor(),
        ),
    ],
  );
}

Widget _panel(BuildContext context, String layout) {
  final theme = Theme.of(context);
  final actions = _actions(L10n.of(context));
  return Scaffold(
    body: Column(
      children: [
        const Expanded(child: SizedBox()),
        // Composer stub: an input pill with the add button open.
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
          child: Container(
            height: 56,
            decoration: ShapeDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              shape: const StadiumBorder(),
            ),
            child: Row(
              children: [
                const SizedBox(width: 4),
                IconButton(onPressed: () {}, icon: const Icon(Icons.close)),
                Text(
                  'Message',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          clipBehavior: Clip.hardEdge,
          margin: const EdgeInsets.only(top: 8),
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          width: double.infinity,
          height: _panelHeight,
          child: Material(
            color: theme.colorScheme.surfaceContainer,
            child: Column(
              children: [
                SizedBox(
                  height: 24,
                  child: Center(
                    child: Container(
                      width: 32,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.onSurfaceVariant.withAlpha(
                          102,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                _actionsFor(layout, theme, actions),
                Expanded(child: _pickerStub(theme)),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

void main() {
  setUpAll(() async {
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
    expect(icons.existsSync(), isTrue, reason: icons.path);
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
  });

  for (final brightness in Brightness.values) {
    for (final layout in ['current', 'grid', 'scroll']) {
      testWidgets('attach row, ${brightness.name}, $layout', (tester) async {
        final out = Directory('build/attach_row')..createSync(recursive: true);
        const size = Size(412, 520);
        tester.view.physicalSize = size * 2;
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
                data: FluffyThemes.buildTheme(context, brightness, _seed),
                child: child!,
              ),
              home: Builder(builder: (context) => _panel(context, layout)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File(
            '${out.path}/${brightness.name}_$layout.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      });
    }
  }
}
