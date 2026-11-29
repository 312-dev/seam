// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:fluffychat/utils/app_zoom/zoom_binding.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' show expect, group, test;

/// The binding replaces flutter_test's, so this file runs on it alone.
void main() {
  final binding = ZoomWidgetsFlutterBinding.ensureInitialized();
  final view = binding.platformDispatcher.implicitView!;

  /// Pumps a frame so the root render view picks its configuration up.
  void frame() {
    binding.handleBeginFrame(Duration.zero);
    binding.handleDrawFrame();
  }

  group('zoom', () {
    test('lays the view out at the zoomed device pixel ratio', () {
      binding.attachRootWidget(
        binding.wrapWithDefaultView(const SizedBox.expand()),
      );
      frame();
      final renderView = binding.renderViews.first;
      expect(renderView.configuration.devicePixelRatio, view.devicePixelRatio);

      binding.zoom = 1.25;
      frame();
      expect(
        renderView.configuration.devicePixelRatio,
        view.devicePixelRatio * 1.25,
      );
      expect(
        renderView.size,
        view.physicalSize / (view.devicePixelRatio * 1.25),
      );
    });

    test('converts pointer positions with the zoomed ratio', () {
      binding.zoom = 2.0;
      final events = <PointerEvent>[];
      binding.pointerRouter.addGlobalRoute(events.add);
      binding.platformDispatcher.onPointerDataPacket!(
        ui.PointerDataPacket(
          data: [
            ui.PointerData(
              viewId: view.viewId,
              change: ui.PointerChange.add,
              kind: ui.PointerDeviceKind.mouse,
              physicalX: 300,
              physicalY: 150,
            ),
            ui.PointerData(
              viewId: view.viewId,
              change: ui.PointerChange.hover,
              kind: ui.PointerDeviceKind.mouse,
              physicalX: 300,
              physicalY: 150,
            ),
          ],
        ),
      );
      expect(
        events.last.position,
        const Offset(300, 150) / (view.devicePixelRatio * 2.0),
      );
    });

    test('going back to 1 restores the platform scale', () {
      binding.zoom = 1.0;
      frame();
      expect(
        binding.renderViews.first.configuration.devicePixelRatio,
        view.devicePixelRatio,
      );
      expect(binding.zoom, 1.0);
    });
  });
}
