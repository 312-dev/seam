// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Whether [event] is a photo or video with a caption, whose text shows in
/// a [MediaCaption] bubble of its own under the media.
bool hasMediaCaption(Event event) =>
    !event.redacted &&
    const {
      MessageTypes.Image,
      MessageTypes.Video,
    }.contains(event.messageType) &&
    event.fileDescription != null;

/// The caption of a photo or video, in a bubble of its own under the media:
/// the media sits in no bubble, so the caption is a text message of its
/// own, in [color] with [textColor] on it, shaped by [borderRadius].
class MediaCaption extends StatelessWidget {
  final Event event;
  final Color color;
  final Color textColor;
  final Color linkColor;
  final BorderRadius borderRadius;

  const MediaCaption(
    this.event, {
    required this.color,
    required this.textColor,
    required this.linkColor,
    required this.borderRadius,
    super.key,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: color, borderRadius: borderRadius),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Linkify(
        text: event.fileDescription ?? '',
        textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
        style: TextStyle(color: textColor, fontSize: AppConfig.messageFontSize),
        options: const LinkifyOptions(humanize: false),
        linkStyle: TextStyle(
          color: linkColor,
          fontSize: AppConfig.messageFontSize,
          decoration: TextDecoration.underline,
          decorationColor: linkColor,
        ),
        onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
      ),
    ),
  );
}
