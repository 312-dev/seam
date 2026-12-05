// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:fluffychat/widgets/circle_baked_image.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image_byte_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class MxcImage extends StatefulWidget {
  final Uri? uri;
  final Event? event;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final bool isThumbnail;
  final bool animated;
  final Duration retryDuration;
  final Duration animationDuration;
  final Curve animationCurve;
  final ThumbnailMethod thumbnailMethod;
  final Widget Function(BuildContext context)? placeholder;
  final String? cacheKey;
  final String? cacheName;
  final Client? client;
  final BorderRadius borderRadius;

  /// Paints the image at this opacity, which is cheaper than wrapping it in
  /// an [Opacity] widget because no offscreen layer is needed.
  final double? opacity;

  /// Caps the decoded width and height of an image drawn without a known
  /// box, like the full screen viewer, so a large photo is not decoded to a
  /// huge texture. The aspect ratio is kept and nothing is upscaled.
  final int? maxDecodeDimension;

  /// Keeps the image in the middle of a box larger than it, for an image
  /// drawn without a [width] and [height]: the box a [Hero] flies it in, and
  /// its own while that shrinks from the placeholder's size. Otherwise the
  /// image starts in the box's top left corner.
  final bool centered;

  /// Called once when this image cannot be shown: the server refuses the
  /// download (a thumbnail it has none of, a file that is gone) or the
  /// bytes do not decode. A network error is retried instead. The
  /// placeholder stays up, for the caller to try another source or take the
  /// image away. Without it, a thumbnail the server keeps none of is asked
  /// for as the file itself, a file that is gone says so (see
  /// [_MxcImageState._gone]), another refused download offers to try again
  /// over the placeholder, and bytes that do not decode show a broken image
  /// icon.
  final VoidCallback? onError;

  /// Draws a still picture cut into the circle that fills its [width],
  /// over this color, with a smooth edge (see [CircleBakedPicture]), so it
  /// needs no clip. An animation (a GIF, WebP or Lottie file) is clipped
  /// round instead. Needs a [width] equal to its [height].
  final Color? circleBackdrop;

  /// The downloaded bytes of every [MxcImage] with a [cacheKey]: about
  /// 100 MB or 3000 images at most, the least recently used let go first.
  @visibleForTesting
  static final byteCache = MxcImageByteCache(
    maxBytes: 100 * 1024 * 1024,
    maxEntries: 3000,
  );

  static void clearCache(String cacheName) => byteCache.removeName(cacheName);

  /// Puts [bytes] in the cache under [cacheName] and [cacheKey], so an
  /// [MxcImage] with that key draws them from its first frame instead of
  /// its placeholder. A file being sent is primed this way under its
  /// transaction ID, which the event keeps once the server has it.
  ///
  /// With [pin] the bytes stay until [unpin], even when a chat page empties
  /// its room's cache or other images push them out: the picture of media
  /// still being sent exists nowhere else.
  static void prime({
    required String cacheName,
    required String cacheKey,
    required Uint8List bytes,
    bool pin = false,
  }) {
    byteCache.put(cacheName, cacheKey, bytes);
    if (pin) byteCache.pin(cacheName, cacheKey);
  }

  /// Lets go of a [prime] pin; the bytes stay as an ordinary entry.
  static void unpin(String cacheName, String cacheKey) =>
      byteCache.unpin(cacheName, cacheKey);

  static bool isPinned(String cacheName, String cacheKey) =>
      byteCache.isPinned(cacheName, cacheKey);

  /// The bytes [prime] or an earlier load left under [cacheName] and
  /// [cacheKey], which counts as a use of them.
  static Uint8List? cachedBytes(String cacheName, String cacheKey) =>
      byteCache.get(cacheName, cacheKey);

  /// Whether [prime] or an earlier load left bytes under [cacheName] and
  /// [cacheKey].
  static bool isCached(String cacheName, String cacheKey) =>
      byteCache.contains(cacheName, cacheKey);

  const MxcImage({
    this.uri,
    this.event,
    this.width,
    this.height,
    this.fit,
    this.placeholder,
    this.isThumbnail = true,
    this.animated = false,
    this.animationDuration = FluffyThemes.animationDuration,
    this.retryDuration = const Duration(seconds: 2),
    this.animationCurve = FluffyThemes.animationCurve,
    this.thumbnailMethod = ThumbnailMethod.scale,
    this.cacheKey,
    this.client,
    this.borderRadius = BorderRadius.zero,
    this.cacheName,
    this.opacity,
    this.maxDecodeDimension,
    this.centered = false,
    this.onError,
    this.circleBackdrop,
    super.key,
  });

  @override
  State<MxcImage> createState() => _MxcImageState();
}

class _MxcImageState extends State<MxcImage> {
  Uint8List? _imageDataNoCache;

  /// The bytes this image last drew, and the cache key they were drawn
  /// under. A chat page empties its room's cache when it is disposed
  /// ([MxcImage.clearCache]), which can happen while a new page for the
  /// same chat already shows this image, for one when the layout changes on
  /// rotation, and [MxcImage.byteCache] lets the least recently used bytes
  /// go once it is full. [_tryLoad] runs only once per source, so without
  /// this the image would fall back to its placeholder on its next build
  /// and stay there.
  Uint8List? _shownData;
  String? _shownKey;

  /// What the previous source drew, shown while a new one loads (see
  /// [didUpdateWidget]): a bridge's edit that swaps a message's file keeps
  /// its picture on screen until the new file is here.
  Uint8List? _previousData;

  /// The bytes loaded for the current source, if any.
  Uint8List? get _storedData => widget.cacheKey == null
      ? _imageDataNoCache
      : MxcImage.byteCache.get(widget.cacheName ?? '', widget.cacheKey!);

  Uint8List? get _imageData {
    final cacheKey = widget.cacheKey;
    final stored = _storedData;
    if (stored != null) {
      _shownData = stored;
      _shownKey = cacheKey;
      return stored;
    }
    if (cacheKey != null && _shownKey == cacheKey) return _shownData;
    return _previousData;
  }

  set _imageData(Uint8List? data) {
    if (data == null) return;
    _previousData = null;
    final cacheKey = widget.cacheKey;
    if (cacheKey == null) {
      _imageDataNoCache = data;
    } else {
      MxcImage.byteCache.put(widget.cacheName ?? '', cacheKey, data);
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final client =
        widget.client ?? widget.event?.room.client ?? Matrix.of(context).client;
    if (!client.isLogged()) return;

    final uri = widget.uri;
    final event = widget.event;

    if (uri != null && uri.scheme == 'mxc') {
      final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
      final width = widget.width;
      final realWidth = width == null ? null : width * devicePixelRatio;
      final height = widget.height;
      final realHeight = height == null ? null : height * devicePixelRatio;

      Uint8List remoteData;
      try {
        remoteData = await _watched(
          'download',
          () => client.downloadMxcCached(
            uri,
            width: realWidth,
            height: realHeight,
            thumbnailMethod: widget.thumbnailMethod,
            isThumbnail: widget.isThumbnail,
            animated: widget.animated,
          ),
        );
      } on MatrixException catch (e) {
        // No thumbnail: one the server cannot make (of a BMP, an ICO), or
        // of a file that is gone. The file itself tells the two apart,
        // unless the caller has a way of its own (see [MxcImage.onError]).
        if (!widget.isThumbnail || !_isLasting(e) || widget.onError != null) {
          rethrow;
        }
        remoteData = await _watched(
          'download file',
          () => client.downloadMxcCached(uri, animated: widget.animated),
        );
      }
      if (!mounted) return;
      _watch?.step = 'decode';
      setState(() {
        _imageData = remoteData;
      });
    }

    if (event != null) {
      final useThumbnail = widget.isThumbnail && event.hasThumbnail;
      if (!useThumbnail &&
          !{
            MessageTypes.Image,
            MessageTypes.Sticker,
          }.contains(event.messageType)) {
        Logs().e('Event of type ${event.messageType} has no thumbnail!');
      }
      // A message still being sent reads its file from the SDK's local
      // cache; where the file is not cached yet (the chat shows the message
      // the moment it is sent, see showSendingBubble) the SDK would cancel
      // the send and throw. Nothing to load then: the primed picture or
      // the placeholder shows until the real event arrives.
      if (!event.status.isSent &&
          !await _watched(
            'local file check',
            () => _hasLocalFile(event, thumbnail: useThumbnail),
          )) {
        return;
      }
      MatrixFile data;
      try {
        data = await _watched(
          'download',
          () => event.downloadAndDecryptAttachment(getThumbnail: useThumbnail),
        );
      } on MatrixException catch (e) {
        // A thumbnail the server no longer has: a picture's own file.
        final picture = {
          MessageTypes.Image,
          MessageTypes.Sticker,
        }.contains(event.messageType);
        if (!useThumbnail ||
            !picture ||
            !_isLasting(e) ||
            widget.onError != null) {
          rethrow;
        }
        data = await _watched(
          'download file',
          event.downloadAndDecryptAttachment,
        );
      }
      if (data.detectFileType is MatrixImageFile) {
        if (!mounted) return;
        _watch?.step = 'decode';
        setState(() {
          _imageData = data.bytes;
        });
        return;
      }
    }
  }

  /// Whether the SDK's local cache holds the file (or thumbnail) of [event],
  /// a message not sent yet; true for one without a transaction ID, which the
  /// SDK loads from the server as any other.
  static Future<bool> _hasLocalFile(
    Event event, {
    required bool thumbnail,
  }) async {
    final txid = event.transactionId;
    if (txid == null) return true;
    final bytes = await event.room.client.database.getFile(
      Uri(scheme: 'cache', host: thumbnail ? 'thumbnail' : 'file', path: txid),
    );
    return bytes != null;
  }

  Future<void> _tryLoad() async {
    // Loaded already, or shown before its cache was emptied.
    final cacheKey = widget.cacheKey;
    if (_storedData != null ||
        (cacheKey != null && _shownKey == cacheKey && _shownData != null)) {
      return;
    }
    _watch ??= MediaLoadWatch.start(_describeLoad());
    try {
      await _load();
      _failures = 0;
      // Nothing to draw (no session, not a picture): nothing left to watch.
      if (_imageData == null) _finishWatch();
    } on IOException catch (_) {
      // Offline: tried again until the network is back.
      _retryAfter(widget.retryDuration);
    } catch (e) {
      final passing = e is Exception && !_isLasting(e);
      if (passing && _failures < _retries) {
        final retryAfterMs = e is MatrixException ? e.retryAfterMs : null;
        _retryAfter(
          retryAfterMs != null
              ? Duration(milliseconds: retryAfterMs)
              : _firstRetry * (1 << _failures),
        );
        _failures++;
        return;
      }
      _finishWatch();
      Logs().w(
        'Unable to load ${_describeLoad()} after ${_failures + 1} tries',
        e,
      );
      if (mounted) {
        setState(() {
          _failed = true;
          _gone = _isGone(e);
        });
      }
      // Only once the retries are spent, so a card does not drop its
      // picture over a token that is being refreshed.
      _reportError();
    }
  }

  /// Whether [MxcImage.onError] was called for the current source.
  bool _errorReported = false;

  void _reportError() {
    if (_errorReported || !mounted) return;
    _errorReported = true;
    widget.onError?.call();
  }

  /// How many times a load that failed for a reason that can pass (a token
  /// that expired, a server that is busy or down for a moment) is tried
  /// again, the wait doubling from [_firstRetry] (or as long as the server
  /// asks), before the image offers to try again (see [_failed]).
  static const _retries = 4;
  static const _firstRetry = Duration(seconds: 2);

  /// The server's answers that trying again does not change.
  static const _lasting = {
    MatrixError.M_NOT_FOUND,
    MatrixError.M_FORBIDDEN,
    MatrixError.M_TOO_LARGE,
  };

  /// Whether [e] is an answer trying again does not change: one of
  /// [_lasting], or any other 4xx but an expired token (401), a timeout
  /// (408) or a rate limit (429). Synapse answers 400 M_UNKNOWN ("Cannot
  /// find any thumbnails") for a file it cannot thumbnail, such as an ICO.
  static bool _isLasting(Exception e) {
    if (e is! MatrixException) return false;
    if (_lasting.contains(e.error)) return true;
    final status = e.response?.statusCode;
    return status != null &&
        status >= 400 &&
        status < 500 &&
        status != 401 &&
        status != 408 &&
        status != 429;
  }

  /// Whether [e] says the file is gone from the server.
  static bool _isGone(Object e) =>
      e is MatrixException &&
      (e.error == MatrixError.M_NOT_FOUND || e.response?.statusCode == 404);

  /// The loads that failed in a row.
  int _failures = 0;

  /// Whether the server said the file is gone: the image then says so, as
  /// trying again would not bring it back (see [_gonePicture]).
  bool _gone = false;

  /// Whether the load gave up: the image then shows a button that tries
  /// again in place of its placeholder.
  bool _failed = false;

  Timer? _retry;

  void _retryAfter(Duration wait) {
    if (!mounted) return;
    _watch?.step = 'waiting to retry';
    _retry?.cancel();
    _retry = Timer(wait, _tryLoad);
  }

  /// Loads an image that gave up again, from a tap.
  void _tryAgain() {
    _failures = 0;
    _errorReported = false;
    setState(() {
      _failed = false;
      _gone = false;
    });
    _tryLoad();
  }

  /// What a load that gave up shows: its placeholder, without the default
  /// spinner, under a refresh icon, as a button that tries again.
  Widget _failedPicture(BuildContext context) {
    final height = widget.height;
    final placeholder = widget.placeholder;
    return Semantics(
      button: true,
      label: Localizations.of<L10n>(context, L10n)?.tryAgain ?? 'Try again',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tryAgain,
        child: SizedBox(
          width: widget.width,
          height: height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (placeholder != null) placeholder(context),
              Icon(
                Icons.refresh_rounded,
                size: height == null || !height.isFinite
                    ? 24
                    : min(24, height / 2),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The smallest box, in either direction, that says in words that a file
  /// is gone; a smaller one, such as an avatar, keeps its placeholder.
  static const _goneLabelExtent = 72.0;

  /// What a file the server no longer has shows: an icon over "No longer
  /// available" in the box's own colours, or in a box too small for words
  /// the placeholder alone. Nothing to try again.
  Widget _gonePicture(BuildContext context) {
    final width = widget.width;
    final height = widget.height;
    final placeholder = widget.placeholder;
    if ((width != null && width < _goneLabelExtent) ||
        (height != null && height < _goneLabelExtent)) {
      return SizedBox(
        width: width,
        height: height,
        child: placeholder?.call(context),
      );
    }
    final theme = Theme.of(context);
    final onColor = theme.colorScheme.onSurfaceVariant;
    return SizedBox(
      width: width,
      height: height,
      child: ColoredBox(
        color: theme.colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 4,
            children: [
              Icon(Icons.hide_image_outlined, size: 24, color: onColor),
              Text(
                Localizations.of<L10n>(context, L10n)?.noLongerAvailable ??
                    'No longer available',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: onColor),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Watches this image's load from the request to its first frame, so one
  /// that hangs is reported with the step it waits in (see
  /// [MediaLoadWatch]).
  MediaLoadWatch? _watch;

  Future<T> _watched<T>(String step, Future<T> Function() action) =>
      _watch?.run(step, action) ?? action();

  void _finishWatch() {
    _watch?.finish();
    _watch = null;
  }

  String _describeLoad() {
    final event = widget.event;
    final thumbnail = widget.isThumbnail && (event?.hasThumbnail ?? true);
    final source = event == null ? '${widget.uri}' : 'event ${event.eventId}';
    return thumbnail ? '$source, thumbnail' : source;
  }

  @override
  void dispose() {
    _retry?.cancel();
    _finishWatch();
    super.dispose();
  }

  /// Whether the image is drawn without the cross fade from the
  /// placeholder. True only while the bytes were already cached when this
  /// widget was created, so there is nothing to fade in from.
  bool _skipFade = false;

  Uint8List? _lottieSource;
  Uint8List? _lottieData;

  /// Unzipping and re-encoding a Lottie file returns a new list each time,
  /// which would make [Lottie.memory] parse the animation again on every
  /// build, so the result is kept for as long as the bytes are the same.
  Uint8List? _ungzippedLottie(Uint8List data) {
    if (!identical(data, _lottieSource)) {
      _lottieSource = data;
      _lottieData = _ungzipLottie(data);
    }
    return _lottieData;
  }

  double? _opacityValue;
  Animation<double>? _opacityAnimation;

  /// [Image] repaints whenever it gets a different animation object, so one
  /// is kept per opacity value.
  Animation<double>? get _opacity {
    final opacity = widget.opacity;
    if (opacity != _opacityValue) {
      _opacityValue = opacity;
      _opacityAnimation = opacity == null
          ? null
          : AlwaysStoppedAnimation(opacity);
    }
    return _opacityAnimation;
  }

  @override
  void initState() {
    super.initState();
    final data = _imageData;
    _skipFade = data != null && data.isNotEmpty;
    _releaseSentPreview();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryLoad());
  }

  /// The server has the message this image shows: a local preview primed
  /// under its transaction ID (see [MxcImage.prime]) no longer needs to be
  /// kept out of eviction.
  void _releaseSentPreview() {
    final key = widget.cacheKey;
    if (key != null && (widget.event?.status.isSynced ?? false)) {
      MxcImage.unpin(widget.cacheName ?? '', key);
    }
  }

  /// What this image shows, to tell when it is given another picture: an
  /// edited message's event (see Event.getDisplayEvent) has another ID and,
  /// when the edit swaps the file, another URL.
  static Object _sourceOf(MxcImage image) => (
    image.cacheKey,
    image.uri,
    image.isThumbnail,
    image.event?.eventId,
    image.event?.attachmentMxcUrl,
    image.event?.thumbnailMxcUrl,
  );

  @override
  void didUpdateWidget(MxcImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _releaseSentPreview();
    if (_sourceOf(oldWidget) == _sourceOf(widget)) return;
    _finishWatch();
    _errorReported = false;
    _retry?.cancel();
    _failures = 0;
    _failed = false;
    // Keep the old picture until the new one is loaded.
    _previousData = _shownData ?? _previousData;
    _imageDataNoCache = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryLoad());
  }

  @override
  Widget build(BuildContext context) {
    final data = _imageData;
    final hasData = data != null && data.isNotEmpty;
    if (!hasData) _skipFade = false;
    if (_failed && !hasData) {
      return _gone ? _gonePicture(context) : _failedPicture(context);
    }
    final ungzippedLottieData = data == null ? null : _ungzippedLottie(data);

    Widget errorFallback(
      BuildContext context,
      Object error,
      StackTrace? stackTrace,
    ) {
      Logs().d('Unable to render mxc image', error, stackTrace);
      if (widget.onError != null) {
        // Told after this frame: the caller rebuilds without this image,
        // which it cannot do during this build.
        WidgetsBinding.instance.addPostFrameCallback((_) => _reportError());
        return _MxcImagePlaceholder(
          width: widget.width,
          height: widget.height,
          placeholder: widget.placeholder,
        );
      }
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Icon(
            Icons.broken_image_outlined,
            size: min(widget.height ?? 64, 64),
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      );
    }

    final imageChild = data == null
        ? _MxcImagePlaceholder(
            width: widget.width,
            height: widget.height,
            placeholder: widget.placeholder,
          )
        : (ungzippedLottieData != null
              ? _clipRound(
                  _withOpacity(
                    Lottie.memory(
                      ungzippedLottieData,
                      width: widget.width,
                      height: widget.height,
                      fit: widget.fit,
                      errorBuilder: errorFallback,
                    ),
                  ),
                )
              : _circlePicture(context, data, errorFallback) ??
                    Image(
                  image: _imageProvider(context, data),
                  width: widget.width,
                  height: widget.height,
                  fit: widget.fit,
                  opacity: _opacity,
                  filterQuality: widget.isThumbnail
                      ? FilterQuality.low
                      : FilterQuality.medium,
                  // The first frame ends a watched load.
                  frameBuilder: _watch == null
                      ? null
                      : (context, child, frame, synchronous) {
                          if (frame != null || synchronous) _finishWatch();
                          return child;
                        },
                  errorBuilder: (context, error, stackTrace) {
                    _finishWatch();
                    return _withOpacity(
                      errorFallback(context, error, stackTrace),
                    );
                  },
                ));
    // An animation is not decoded ahead: it shows once it has its bytes.
    if (ungzippedLottieData != null) _finishWatch();

    if (_skipFade) {
      // The same layout the cross fade gives a shown first child: a Stack
      // that loosens the constraints, without the hidden placeholder or the
      // animation controller.
      return Stack(
        clipBehavior: Clip.none,
        alignment: widget.centered
            ? Alignment.center
            : AlignmentDirectional.topStart,
        children: [
          ClipRRect(borderRadius: widget.borderRadius, child: imageChild),
        ],
      );
    }

    return AnimatedCrossFade(
      duration: FluffyThemes.animationDuration,
      alignment: widget.centered ? Alignment.center : Alignment.topCenter,
      layoutBuilder: widget.centered
          ? _centeredLayout
          : AnimatedCrossFade.defaultLayoutBuilder,
      firstChild: ClipRRect(
        borderRadius: widget.borderRadius,
        child: imageChild,
      ),
      secondChild: _MxcImagePlaceholder(
        width: widget.width,
        height: widget.height,
        placeholder: widget.placeholder,
      ),
      crossFadeState: hasData
          ? CrossFadeState.showFirst
          : CrossFadeState.showSecond,
    );
  }

  /// [AnimatedCrossFade.defaultLayoutBuilder], with both children in the
  /// middle.
  static Widget _centeredLayout(
    Widget topChild,
    Key topChildKey,
    Widget bottomChild,
    Key bottomChildKey,
  ) => Stack(
    clipBehavior: Clip.none,
    alignment: Alignment.center,
    children: [
      Positioned.fill(key: bottomChildKey, child: bottomChild),
      Positioned(key: topChildKey, child: topChild),
    ],
  );

  /// [child] clipped to the circle of [MxcImage.circleBackdrop], for what
  /// cannot be cut round ahead of drawing; as it is without one.
  Widget _clipRound(Widget child) =>
      widget.circleBackdrop == null ? child : ClipOval(child: child);

  /// [data] cut round when [MxcImage.circleBackdrop] asks for it; null
  /// otherwise. A picture that turns out to be animated is drawn clipped
  /// round instead.
  Widget? _circlePicture(
    BuildContext context,
    Uint8List data,
    ImageErrorWidgetBuilder errorFallback,
  ) {
    final backdrop = widget.circleBackdrop;
    final size = widget.width;
    if (backdrop == null || size == null || !size.isFinite || size <= 0) {
      return null;
    }
    final frameBuilder = _watch == null
        ? null
        : (BuildContext context, Widget child, int? frame, bool synchronous) {
            if (frame != null || synchronous) _finishWatch();
            return child;
          };
    return CircleBakedPicture(
      bytes: data,
      size: size,
      backdrop: backdrop,
      opacity: _opacity,
      frameBuilder: frameBuilder,
      errorBuilder: (context, error, stackTrace) {
        if (error is CircleBakeAnimatedSource) {
          return ClipOval(
            child: ColoredBox(
              color: backdrop,
              child: Image(
                image: _imageProvider(context, data),
                width: size,
                height: size,
                fit: widget.fit,
                opacity: _opacity,
                filterQuality: FilterQuality.low,
                frameBuilder: frameBuilder,
                errorBuilder: (context, error, stackTrace) {
                  _finishWatch();
                  return _clipRound(
                    _withOpacity(errorFallback(context, error, stackTrace)),
                  );
                },
              ),
            ),
          );
        }
        _finishWatch();
        return _clipRound(
          _withOpacity(errorFallback(context, error, stackTrace)),
        );
      },
    );
  }

  /// Applies [MxcImage.opacity] to content that cannot paint with an
  /// opacity of its own.
  Widget _withOpacity(Widget child) {
    final opacity = widget.opacity;
    return opacity == null ? child : Opacity(opacity: opacity, child: child);
  }

  /// Decodes [data] no larger than the box it is drawn into, when that box
  /// is known. A chat full of photos otherwise keeps every one decoded at
  /// full resolution, which costs memory, upload time to the GPU and
  /// garbage collection pauses. Images shown without a size, like the full
  /// screen viewer, keep their resolution for zooming, capped only by
  /// [MxcImage.maxDecodeDimension] when it is set.
  ImageProvider _imageProvider(BuildContext context, Uint8List data) {
    final width = widget.width;
    final height = widget.height;
    final fit = widget.fit;
    if (width == null ||
        height == null ||
        !width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0 ||
        fit == BoxFit.fill ||
        fit == BoxFit.none) {
      final maxDecodeDimension = widget.maxDecodeDimension;
      if (maxDecodeDimension != null) {
        return ResizeImage(
          MemoryImage(data),
          width: maxDecodeDimension,
          height: maxDecodeDimension,
          policy: ResizeImagePolicy.fit,
        );
      }
      return MemoryImage(data);
    }
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    return _BoxSizedMemoryImage(
      data,
      boxWidth: width * devicePixelRatio,
      boxHeight: height * devicePixelRatio,
      fit: fit,
    );
  }
}

/// A [MemoryImage] decoded at the smallest size that still fills a
/// [boxWidth] by [boxHeight] physical pixel box under [fit], and never
/// larger than the encoded image.
///
/// Unlike [ResizeImage], the decoded size follows the image's own aspect
/// ratio, so [BoxFit.cover] never ends up upscaling a downsized image.
@immutable
class _BoxSizedMemoryImage extends ImageProvider<_BoxSizedMemoryImage> {
  final Uint8List bytes;
  final double boxWidth;
  final double boxHeight;

  /// Null behaves like [BoxFit.scaleDown], the default of [paintImage].
  final BoxFit? fit;

  const _BoxSizedMemoryImage(
    this.bytes, {
    required this.boxWidth,
    required this.boxHeight,
    required this.fit,
  });

  @override
  Future<_BoxSizedMemoryImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_BoxSizedMemoryImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _BoxSizedMemoryImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: key._loadAsync(decode),
    scale: 1.0,
    debugLabel: 'MxcImage(${describeIdentity(key.bytes)})',
  );

  Future<ui.Codec> _loadAsync(ImageDecoderCallback decode) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer, getTargetSize: _targetSize);
  }

  ui.TargetImageSize _targetSize(int intrinsicWidth, int intrinsicHeight) {
    if (intrinsicWidth <= 0 || intrinsicHeight <= 0) {
      return const ui.TargetImageSize();
    }
    final widthScale = boxWidth / intrinsicWidth;
    final heightScale = boxHeight / intrinsicHeight;
    final scale = switch (fit) {
      BoxFit.cover => max(widthScale, heightScale),
      BoxFit.fitWidth => widthScale,
      BoxFit.fitHeight => heightScale,
      _ => min(widthScale, heightScale),
    };
    if (scale >= 1) return const ui.TargetImageSize();
    // Giving only the width keeps the aspect ratio; rounding up keeps the
    // decoded image at least as large as the box needs.
    return ui.TargetImageSize(width: (intrinsicWidth * scale).ceil());
  }

  @override
  bool operator ==(Object other) =>
      other is _BoxSizedMemoryImage &&
      identical(other.bytes, bytes) &&
      other.boxWidth == boxWidth &&
      other.boxHeight == boxHeight &&
      other.fit == fit;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(bytes), boxWidth, boxHeight, fit);
}

class _MxcImagePlaceholder extends StatelessWidget {
  final double? width;
  final double? height;
  final Widget Function(BuildContext context)? placeholder;

  const _MxcImagePlaceholder({
    required this.width,
    required this.height,
    required this.placeholder,
  });

  @override
  Widget build(BuildContext context) {
    return placeholder?.call(context) ??
        Container(
          width: width,
          height: height,
          alignment: Alignment.center,
          child: const CircularProgressIndicator.adaptive(strokeWidth: 2),
        );
  }
}

Uint8List? _ungzipLottie(Uint8List data) {
  // early return if the data is not gzipped
  if (data.length < 2 || data.first != 0x1f || data[1] != 0x8b) {
    return null;
  }

  // try decoding json
  try {
    final decompressed = GZipDecoder().decodeBytes(data);
    final jsonStr = utf8.decode(decompressed);
    final json = jsonDecode(jsonStr);
    if (json is Map && json.containsKey('v')) {
      return Uint8List.fromList(utf8.encode(jsonStr));
    }
  } catch (_) {
    return null;
  }

  return null;
}
