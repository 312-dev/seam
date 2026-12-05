// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The system photo picker drawn inside the attachment panel, which shows
/// the newest photos and videos without any photo permission: Android's
/// Embedded Photo Picker (Android 14 with SDK extension 15, or newer)
/// through EmbeddedPhotoPicker.kt, hosted as a hybrid composition platform
/// view, and PHPickerViewController inline (iOS 17 or newer) through
/// ios/Runner/EmbeddedPhotoPicker.swift. Both run out of process and hand
/// the app only what the user picks.
///
/// The `chat.fluffy.fluffychat/embedded_photo_picker` channel answers
/// `isSupported`. Each picker view has its own channel,
/// `chat.fluffy.fluffychat/embedded_photo_picker/<view id>`, on which the
/// platform calls `granted` with a list of picked items (the maps
/// [PickedMedia.fromMap] reads, plus `key`, the picker's own name for the
/// item: its content URI on Android, its asset identifier on iOS),
/// `revoked` with a list of keys the user unpicked, `selectionComplete` when
/// the user is done, and `error` with a message when the picker failed.
/// Dart calls `deselect` with keys the user removed in the app and
/// `setExpanded` with whether the panel fills most of the screen.
///
/// Picked items are copied and thumbnailed by [EarlyMediaPicker], as a
/// gallery pick is.
class EmbeddedPhotoPicker {
  static const viewType = 'chat.fluffy.fluffychat/embedded_photo_picker';

  static const _channel = MethodChannel(viewType);

  /// Tests set this to stand in for the platform view, given what the
  /// platform would be given to open it.
  @visibleForTesting
  static Widget Function(int viewId, Map<String, Object?> params)? viewOverride;

  static Future<bool>? _supported;

  /// Whether this device can show the embedded picker. Asked once per run.
  static Future<bool> isSupported() => _supported ??= _askSupported();

  @visibleForTesting
  static void resetSupported() => _supported = null;

  static Future<bool> _askSupported() async {
    if (!PlatformInfos.isAndroid && !PlatformInfos.isIOS) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      Logs().w('Unable to ask for the embedded photo picker', e);
      return false;
    }
  }
}

/// A picked item from the embedded picker: the [PickedMedia] to stage and
/// the picker's [key] for it.
class EmbeddedPick {
  final PickedMedia media;
  final String key;

  const EmbeddedPick(this.media, this.key);

  factory EmbeddedPick.fromMap(Map<Object?, Object?> map) =>
      EmbeddedPick(PickedMedia.fromMap(map), map['key'] as String);
}

/// What the embedded picker view reports, and the calls the panel makes to
/// it, for one view.
class EmbeddedPhotoPickerController {
  final void Function(List<EmbeddedPick> picks) onGranted;
  final void Function(List<String> keys) onRevoked;
  final VoidCallback onSelectionComplete;
  final void Function(String message) onError;

  MethodChannel? _view;

  EmbeddedPhotoPickerController({
    required this.onGranted,
    required this.onRevoked,
    required this.onSelectionComplete,
    required this.onError,
  });

  /// Connects to the view [viewId] once the platform made it.
  void attach(int viewId) {
    _view?.setMethodCallHandler(null);
    final view = MethodChannel('${EmbeddedPhotoPicker.viewType}/$viewId');
    view.setMethodCallHandler(_handle);
    _view = view;
  }

  void detach() {
    _view?.setMethodCallHandler(null);
    _view = null;
  }

  Future<void> _handle(MethodCall call) async {
    switch (call.method) {
      case 'granted':
        final items = (call.arguments as List).cast<Map<Object?, Object?>>();
        onGranted([for (final item in items) EmbeddedPick.fromMap(item)]);
      case 'revoked':
        onRevoked((call.arguments as List).cast<String>());
      case 'selectionComplete':
        onSelectionComplete();
      case 'error':
        onError(call.arguments as String? ?? '');
    }
  }

  /// Unpicks [keys] in the picker, for items the user removed in the app.
  Future<void> deselect(List<String> keys) async {
    if (keys.isEmpty) return;
    await _view?.invokeMethod<void>('deselect', keys);
  }

  /// Tells the picker whether the panel fills most of the screen.
  Future<void> setExpanded(bool expanded) async {
    await _view?.invokeMethod<void>('setExpanded', expanded);
  }
}

/// The embedded picker's platform view, connected to [controller]. Shows
/// [preselected] as picked, in the theme of [dark].
class EmbeddedPhotoPickerView extends StatefulWidget {
  final EmbeddedPhotoPickerController controller;
  final List<String> preselected;
  final bool dark;
  final Color accent;

  const EmbeddedPhotoPickerView({
    required this.controller,
    required this.preselected,
    required this.dark,
    required this.accent,
    super.key,
  });

  @override
  State<EmbeddedPhotoPickerView> createState() =>
      _EmbeddedPhotoPickerViewState();
}

class _EmbeddedPhotoPickerViewState extends State<EmbeddedPhotoPickerView> {
  /// What the platform needs to open the picker.
  Map<String, Object?> get _params => {
    'preselected': widget.preselected,
    'dark': widget.dark,
    'accent': widget.accent.toARGB32(),
  };

  @override
  void dispose() {
    widget.controller.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final override = EmbeddedPhotoPicker.viewOverride;
    if (override != null) {
      widget.controller.attach(0);
      return override(0, _params);
    }
    if (PlatformInfos.isIOS) {
      return UiKitView(
        viewType: EmbeddedPhotoPicker.viewType,
        creationParams: _params,
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: widget.controller.attach,
      );
    }
    // Hybrid composition: the picker draws in a SurfaceView, which the
    // texture-backed platform views cannot show.
    //
    // The picker's own window takes touches on it directly, so the app sees
    // only what the picker hands back: a vertical drag past the touch slop
    // while it is collapsed, or a drag down from the top of its grid while
    // expanded, which the panel around it takes to expand or shrink. The
    // view claims no gesture of its own: one it claimed would go to the
    // SurfaceView, which drops it.
    return PlatformViewLink(
      viewType: EmbeddedPhotoPicker.viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.opaque,
      ),
      onCreatePlatformView: (params) {
        final controller =
            PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: EmbeddedPhotoPicker.viewType,
                layoutDirection: Directionality.of(context),
                creationParams: _params,
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener(widget.controller.attach);
        unawaited(controller.create());
        return controller;
      },
    );
  }
}
