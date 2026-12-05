// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// A link a card can play in place (YouTube, Vimeo, Spotify, Apple Music,
/// or a page's own video file): the provider's embed page for it, or the
/// file, and the shape of the player.
///
/// Nothing here touches the network. The card shows the homeserver's
/// thumbnail and title until its play button is tapped, and only then does
/// [InlineEmbedPlayer] load [embedUrl], so the provider learns of the link
/// only when the user asks to play it.
class InlineEmbed {
  /// The provider: `youtube`, `vimeo`, `spotify` or `applemusic`, or
  /// `video` for a page's video file ([isFile]).
  final String provider;

  /// The provider's ID of the video or track.
  final String id;

  /// The page the player loads, or the video file.
  final Uri embedUrl;

  /// The player's width over its height, for a video.
  final double? aspectRatio;

  /// The player's height, for an audio player, which is a strip of the
  /// provider's compact height across the card rather than a video frame.
  final double? height;

  /// Whether the player is an audio strip of [height].
  bool get isStrip => height != null;

  /// Whether [embedUrl] is a video file (`og:video`), which the app's own
  /// video player plays, rather than a provider's page.
  bool get isFile => provider == 'video';

  /// Whether the player can be paused from outside; one that cannot is
  /// unloaded instead.
  bool get canPause => pauseScript != null || isFile;

  /// JavaScript, run in the page holding the player's iframe, that pauses
  /// it. Null for a player with no way to be paused from outside (Apple
  /// Music), which the card unloads instead.
  final String? pauseScript;

  const InlineEmbed({
    required this.provider,
    required this.id,
    required this.embedUrl,
    required this.pauseScript,
    this.aspectRatio,
    this.height,
  }) : assert((aspectRatio == null) != (height == null));

  /// The video file a page offers ([file], from `og:video`) of [width] by
  /// [height] when the page says, else 16:9.
  factory InlineEmbed.videoFile(Uri file, {int? width, int? height}) =>
      InlineEmbed(
        provider: 'video',
        id: file.toString(),
        embedUrl: file,
        aspectRatio: width != null && height != null && width > 0 && height > 0
            ? (width / height).clamp(0.5, 2.5)
            : 16 / 9,
        pauseScript: null,
      );

  /// The embed for [link], or null when no provider plays it inline.
  static InlineEmbed? of(Uri link) {
    if (link.scheme != 'https' && link.scheme != 'http') return null;
    return _youTube(link) ??
        _vimeo(link) ??
        _spotify(link) ??
        _appleMusic(link);
  }

  static final _youTubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// A YouTube video: `youtube.com/watch?v=`, `youtu.be/`, `/shorts/` and
  /// `/live/` links, in the privacy-enhanced player (youtube-nocookie.com),
  /// which sets no cookies until the video plays. A `t` or `start` in the
  /// link becomes the second it starts at.
  static InlineEmbed? _youTube(Uri link) {
    final host = link.host.toLowerCase();
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    String? id;
    if (host == 'youtu.be' && segments.length == 1) {
      id = segments.single;
    } else if (const {
      'youtube.com',
      'www.youtube.com',
      'm.youtube.com',
      'music.youtube.com',
    }.contains(host)) {
      if (segments.length == 1 && segments.single == 'watch') {
        id = link.queryParameters['v'];
      } else if (segments.length == 2 &&
          const {'shorts', 'live'}.contains(segments.first)) {
        id = segments.last;
      }
    }
    if (id == null || !_youTubeId.hasMatch(id)) return null;
    final start = _seconds(
      link.queryParameters['t'] ?? link.queryParameters['start'],
    );
    return InlineEmbed(
      provider: 'youtube',
      id: id,
      embedUrl: Uri.https('www.youtube-nocookie.com', '/embed/$id', {
        'autoplay': '1',
        'playsinline': '1',
        'rel': '0',
        // Lets [pauseScript] reach the player.
        'enablejsapi': '1',
        'origin': InlineEmbedPlayer.origin,
        if (start != null && start > 0) 'start': '$start',
      }),
      aspectRatio: 16 / 9,
      pauseScript: _postToFrame(
        '{"event":"command","func":"pauseVideo","args":""}',
      ),
    );
  }

  static final _digits = RegExp(r'^\d+$');

  /// A Vimeo video: `vimeo.com/<id>`, an unlisted one's
  /// `vimeo.com/<id>/<hash>`, or `player.vimeo.com/video/<id>`, in Vimeo's
  /// player with Do Not Track on (`dnt=1`), which keeps it from tracking
  /// the session.
  static InlineEmbed? _vimeo(Uri link) {
    final host = link.host.toLowerCase();
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    String? id;
    String? hash;
    if ((host == 'vimeo.com' || host == 'www.vimeo.com') &&
        segments.isNotEmpty &&
        segments.length <= 2 &&
        _digits.hasMatch(segments.first)) {
      id = segments.first;
      if (segments.length == 2) {
        if (!RegExp(r'^[0-9a-f]+$').hasMatch(segments.last)) return null;
        hash = segments.last;
      }
    } else if (host == 'player.vimeo.com' &&
        segments.length == 2 &&
        segments.first == 'video' &&
        _digits.hasMatch(segments.last)) {
      id = segments.last;
      hash = link.queryParameters['h'];
    }
    if (id == null) return null;
    return InlineEmbed(
      provider: 'vimeo',
      id: id,
      embedUrl: Uri.https('player.vimeo.com', '/video/$id', {
        'h': ?hash,
        'dnt': '1',
        'autoplay': '1',
        'playsinline': '1',
      }),
      aspectRatio: 16 / 9,
      pauseScript: _postToFrame('{"method":"pause"}'),
    );
  }

  static const _spotifyKinds = {'track', 'album', 'playlist', 'episode'};
  static final _spotifyId = RegExp(r'^[A-Za-z0-9]{22}$');

  /// A Spotify track, album, playlist or podcast episode on
  /// `open.spotify.com` (with or without an `intl-xx` language prefix), in
  /// Spotify's compact embed player, 152 pixels high. It plays a preview,
  /// or the whole thing for a listener signed in to Spotify in the web
  /// view.
  static InlineEmbed? _spotify(Uri link) {
    if (link.host.toLowerCase() != 'open.spotify.com') return null;
    var segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty && segments.first.startsWith('intl-')) {
      segments = segments.sublist(1);
    }
    if (segments.length != 2 ||
        !_spotifyKinds.contains(segments.first) ||
        !_spotifyId.hasMatch(segments.last)) {
      return null;
    }
    final [kind, id] = segments;
    return InlineEmbed(
      provider: 'spotify',
      id: id,
      embedUrl: Uri.https('open.spotify.com', '/embed/$kind/$id'),
      height: 152,
      // The embed's own message for pausing, as Spotify's iFrame API sends
      // it.
      pauseScript:
          "document.querySelector('iframe')?.contentWindow"
          "?.postMessage({command: 'pause'}, '*');",
    );
  }

  static const _appleMusicKinds = {'album', 'playlist', 'song'};

  /// An Apple Music album, playlist or song on `music.apple.com`
  /// (`/<country>/<kind>/<name>/<id>`, an album's track picked with `?i=`),
  /// in Apple's embed player at its compact height, 175 pixels. It plays
  /// previews, or whole songs for a listener signed in to Apple Music in
  /// the web view.
  static InlineEmbed? _appleMusic(Uri link) {
    if (link.host.toLowerCase() != 'music.apple.com') return null;
    final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length < 3 ||
        segments.length > 4 ||
        segments.first.length != 2 ||
        !_appleMusicKinds.contains(segments[1])) {
      return null;
    }
    final track = link.queryParameters['i'];
    return InlineEmbed(
      provider: 'applemusic',
      id: track ?? segments.last,
      embedUrl: Uri.https('embed.music.apple.com', segments.join('/'), {
        'i': ?track,
      }),
      height: 175,
      pauseScript: null,
    );
  }

  /// Seconds from a YouTube time: `90`, `90s` or `1h2m3s`.
  static int? _seconds(String? value) {
    if (value == null) return null;
    final plain = int.tryParse(value);
    if (plain != null) return plain;
    final match = RegExp(
      r'^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$',
    ).firstMatch(value);
    if (match == null || match.group(0)!.isEmpty) return null;
    int part(int group) => int.tryParse(match.group(group) ?? '') ?? 0;
    return part(1) * 3600 + part(2) * 60 + part(3);
  }

  /// A script that posts [message] to the player's iframe.
  static String _postToFrame(String message) =>
      "document.querySelector('iframe')?.contentWindow"
      '?.postMessage(${jsonEncode(message)}, "*");';
}

/// Lets a card pause the player it shows, as when the player scrolls out of
/// view.
class InlineEmbedHandle {
  Future<void> Function()? _pause;

  /// Called by the player once it can be paused.
  void attach(Future<void> Function() pause) => _pause = pause;

  void detach() => _pause = null;

  Future<void> pause() async => _pause?.call();
}

typedef InlineEmbedPlayerBuilder =
    Widget Function(
      BuildContext context,
      InlineEmbed embed,
      InlineEmbedHandle handle,
    );

/// The player a card shows in place of its picture once its play button is
/// tapped: the provider's embed page in a system web view
/// (webview_flutter), which has one on Android, iOS and macOS. Elsewhere
/// ([supported] false) the card opens the link in the browser instead.
class InlineEmbedPlayer {
  /// The origin the embed pages are loaded from. YouTube's player refuses
  /// to play in a page that sends no referrer.
  static const String origin = 'https://312.dev';

  /// Overrides [supported] in tests.
  @visibleForTesting
  static bool? debugSupported;

  /// Builds a stand-in player in tests, which have no web view.
  @visibleForTesting
  static InlineEmbedPlayerBuilder? debugBuilder;

  /// Whether a card plays [embed] in place on this platform: a provider's
  /// page where there is a web view, a video file wherever the app plays
  /// videos (all but Linux).
  static bool supportedFor(InlineEmbed embed) =>
      debugSupported ??
      (embed.isFile
          ? PlatformInfos.supportsVideoPlayer
          : !kIsWeb &&
                (PlatformInfos.isAndroid ||
                    PlatformInfos.isIOS ||
                    PlatformInfos.isMacOS));

  static Widget build(
    BuildContext context,
    InlineEmbed embed,
    InlineEmbedHandle handle,
  ) =>
      debugBuilder?.call(context, embed, handle) ??
      (embed.isFile
          ? _FileVideo(embed: embed, handle: handle)
          : _WebViewEmbed(embed: embed, handle: handle));
}

class _WebViewEmbed extends StatefulWidget {
  final InlineEmbed embed;
  final InlineEmbedHandle handle;

  const _WebViewEmbed({required this.embed, required this.handle});

  @override
  State<_WebViewEmbed> createState() => _WebViewEmbedState();
}

class _WebViewEmbedState extends State<_WebViewEmbed> {
  late final WebViewController _controller;
  bool _fullScreen = false;

  @override
  void initState() {
    super.initState();
    final platform = WebViewPlatform.instance;
    final params = platform is WebKitWebViewPlatform
        // Plays in the bubble on an iPhone, which otherwise takes every
        // video full screen, and starts without a second tap.
        ? WebKitWebViewControllerCreationParams(
            allowsInlineMediaPlayback: true,
            mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
          )
        : const PlatformWebViewControllerCreationParams();
    _controller = WebViewController.fromPlatformCreationParams(params)
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            // The player's own frame may go where it likes; a link in it
            // that would take over the whole page (the provider's logo, a
            // title) opens in the browser.
            if (!request.isMainFrame ||
                request.url == 'about:blank' ||
                request.url.startsWith(InlineEmbedPlayer.origin)) {
              return NavigationDecision.navigate;
            }
            UrlLauncher(context, request.url).launchUrl();
            return NavigationDecision.prevent;
          },
        ),
      );
    final android = _controller.platform;
    if (android is AndroidWebViewController) {
      android
        ..setMediaPlaybackRequiresUserGesture(false)
        // The player's full-screen button hands over its video view, which
        // is shown on a route of its own until the player takes it back.
        ..setCustomWidgetCallbacks(
          onShowCustomWidget: _showFullScreen,
          onHideCustomWidget: _hideFullScreen,
        );
    }
    _controller.loadHtmlString(
      _page(widget.embed),
      baseUrl: InlineEmbedPlayer.origin,
    );
    final pauseScript = widget.embed.pauseScript;
    if (pauseScript != null) {
      widget.handle.attach(() => _controller.runJavaScript(pauseScript));
    }
  }

  static String _page(InlineEmbed embed) {
    final src = const HtmlEscape().convert(embed.embedUrl.toString());
    return '<!DOCTYPE html><html><head>'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}'
        'iframe{border:0;width:100%;height:100%}</style></head><body>'
        '<iframe src="$src" allow="autoplay; encrypted-media; fullscreen; '
        'picture-in-picture" allowfullscreen></iframe></body></html>';
  }

  void _showFullScreen(Widget view, void Function() onHidden) {
    _fullScreen = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    Navigator.of(context, rootNavigator: true)
        .push(
          PageRouteBuilder<void>(
            opaque: true,
            pageBuilder: (_, _, _) => ColoredBox(
              color: Colors.black,
              child: Center(child: view),
            ),
          ),
        )
        .then((_) {
          // Back pressed while full screen: the player is told to leave it.
          if (_fullScreen) onHidden();
          _fullScreen = false;
          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        });
  }

  void _hideFullScreen() {
    if (!_fullScreen) return;
    _fullScreen = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  @override
  void dispose() {
    widget.handle.detach();
    // A chat that closes stops the sound with it.
    _controller.loadHtmlString('');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}

/// A page's video file played by the app's own video player (video_player,
/// as chat videos are): it starts on its own, a tap pauses and resumes it,
/// and the bar under it seeks.
class _FileVideo extends StatefulWidget {
  final InlineEmbed embed;
  final InlineEmbedHandle handle;

  const _FileVideo({required this.embed, required this.handle});

  @override
  State<_FileVideo> createState() => _FileVideoState();
}

class _FileVideoState extends State<_FileVideo> {
  late final VideoPlayerController _controller =
      VideoPlayerController.networkUrl(
        widget.embed.embedUrl,
        viewType: eventVideoViewType,
      );
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    widget.handle.attach(_controller.pause);
    _controller.initialize().then(
      (_) {
        if (!mounted) return;
        setState(() {});
        _controller.play();
      },
      onError: (Object e, StackTrace s) {
        Logs().w('Could not play ${widget.embed.embedUrl}', e, s);
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  void dispose() {
    widget.handle.detach();
    _controller.dispose();
    super.dispose();
  }

  void _toggle() =>
      _controller.value.isPlaying ? _controller.pause() : _controller.play();

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (_failed) {
      child = const Center(
        child: Icon(Icons.error_outline, color: Colors.white70),
      );
    } else if (!_controller.value.isInitialized) {
      child = const Center(child: CircularProgressIndicator.adaptive());
    } else {
      child = GestureDetector(
        onTap: _toggle,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: _controller.value.aspectRatio,
                child: VideoPlayer(_controller),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _controller,
              builder: (context, value, _) => value.isPlaying
                  ? const SizedBox.shrink()
                  : const Center(
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 48,
                      ),
                    ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(
                _controller,
                allowScrubbing: true,
                padding: const EdgeInsets.only(top: 12),
              ),
            ),
          ],
        ),
      );
    }
    return ColoredBox(color: Colors.black, child: child);
  }
}
