// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The view configuration and pointer handling below are adapted from
// scaled_app 2.3.2 (BSD-3-Clause, Copyright 2023 DING MINGZHE), whose
// binding sizes every window from the implicit view and so cannot be used
// with the chat windows.

import 'dart:async';
import 'dart:collection';
import 'dart:ui' show PointerDataPacket;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A [WidgetsFlutterBinding] that lays every view out as if its device pixel
/// ratio were [zoom] times larger, which is what a browser's page zoom does:
/// the logical size of the window shrinks by [zoom], so everything drawn
/// grows by it. Pointer positions are converted with the same ratio.
///
/// [MediaQuery] still reports the view's own metrics; [AppZoomScope] corrects
/// those. Text input reports the caret position to the platform in logical
/// pixels, so an IME popup is placed as if the zoom were 1.
class ZoomWidgetsFlutterBinding extends WidgetsFlutterBinding {
  ZoomWidgetsFlutterBinding._();

  static ZoomWidgetsFlutterBinding? _instance;

  /// The binding, created on first use. Call it before anything else touches
  /// [WidgetsBinding.instance].
  static ZoomWidgetsFlutterBinding ensureInitialized() =>
      _instance ??= ZoomWidgetsFlutterBinding._();

  double _zoom = 1.0;

  /// How much larger than the platform's own scale everything is drawn.
  double get zoom => _zoom;

  /// Re-lays every view out at the new [zoom].
  set zoom(double value) {
    if (value == _zoom) return;
    _zoom = value;
    handleMetricsChanged();
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final view = renderView.flutterView;
    if (view.physicalSize.isEmpty) {
      return super.createViewConfigurationFor(renderView);
    }
    final devicePixelRatio = view.devicePixelRatio * _zoom;
    final physicalConstraints = BoxConstraints.fromViewConstraints(
      view.physicalConstraints,
    );
    return ViewConfiguration(
      physicalConstraints: physicalConstraints,
      logicalConstraints: physicalConstraints / devicePixelRatio,
      devicePixelRatio: devicePixelRatio,
    );
  }

  /// [GestureBinding] converts pointer data with the view's own device pixel
  /// ratio, which is not the one the views are laid out with.
  @override
  void initInstances() {
    super.initInstances();
    platformDispatcher.onPointerDataPacket = _handlePointerDataPacket;
  }

  @override
  void unlocked() {
    super.unlocked();
    _flushPointerEventQueue();
  }

  final Queue<PointerEvent> _pendingPointerEvents = Queue<PointerEvent>();

  double _devicePixelRatioOf(int viewId) =>
      (platformDispatcher.view(id: viewId)?.devicePixelRatio ?? 1.0) * _zoom;

  void _handlePointerDataPacket(PointerDataPacket packet) {
    try {
      _pendingPointerEvents.addAll(
        PointerEventConverter.expand(packet.data, _devicePixelRatioOf),
      );
      if (!locked) _flushPointerEventQueue();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'gestures library',
          context: ErrorDescription('while handling a zoomed pointer packet'),
        ),
      );
    }
  }

  @override
  void cancelPointer(int pointer) {
    if (_pendingPointerEvents.isEmpty && !locked) {
      scheduleMicrotask(_flushPointerEventQueue);
    }
    _pendingPointerEvents.addFirst(PointerCancelEvent(pointer: pointer));
  }

  void _flushPointerEventQueue() {
    assert(!locked);
    while (_pendingPointerEvents.isNotEmpty) {
      handlePointerEvent(_pendingPointerEvents.removeFirst());
    }
  }
}
