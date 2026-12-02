// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/pending_media_tile.dart';
import 'package:fluffychat/pages/chat/events/poll.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:fluffychat/utils/plain_mentions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../config/app_config.dart';
import '../../../utils/event_checkbox_extension.dart';
import '../../../utils/url_launcher.dart';
import 'audio_player.dart';
import 'cute_events.dart';
import 'html_message.dart';
import 'image_bubble.dart';
import 'link_preview_card.dart';
import 'map_bubble.dart';
import 'message_download_content.dart';
import 'sender_user_builder.dart';

class MessageContent extends StatelessWidget {
  final Event event;
  final Color textColor;
  final Color linkColor;
  final void Function(Event)? onInfoTab;
  final BorderRadius borderRadius;
  final Timeline timeline;
  final bool selected;
  final Set<String> bigEmojis;

  /// Whether the message began as a bridge's placeholder for an attachment
  /// ([PendingMedia]), so the media its edit brings swaps in for the tile
  /// with an animation ([PendingMediaSwitcher]).
  final bool fromPendingMedia;

  /// Whether a photo or video's caption is left out here, because the
  /// message shows it in a bubble of its own (see [MediaCaption]).
  final bool captionBelow;

  /// The room a message's text keeps from the edges of its bubble.
  static const EdgeInsets textPadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 8,
  );

  const MessageContent(
    this.event, {
    this.onInfoTab,
    this.fromPendingMedia = false,
    this.captionBelow = false,
    super.key,
    required this.timeline,
    required this.textColor,
    required this.linkColor,
    required this.borderRadius,
    required this.selected,
    required this.bigEmojis,
  });

  @override
  Widget build(BuildContext context) {
    final pending = PendingMedia.of(event);
    final content = pending == null
        ? _content(context)
        : pending.isTimedOut(DateTime.now())
        ? _timedOut(context, pending)
        : PendingMediaTile(media: pending, borderRadius: borderRadius);
    if (!fromPendingMedia) return content;
    return PendingMediaSwitcher(pending: pending != null, child: content);
  }

  /// A placeholder whose attachment is not coming ([PendingMedia.isTimedOut]):
  /// the message's own text, as an ordinary message would show it, with the
  /// label that its attachment did not arrive under it.
  Widget _timedOut(BuildContext context, PendingMedia media) {
    final theme = Theme.of(context);
    final hasText = media.text.isNotEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasText)
          _content(
            context,
            Event(
              content: {'msgtype': MessageTypes.Notice, 'body': media.text},
              type: event.type,
              eventId: event.eventId,
              senderId: event.senderId,
              originServerTs: event.originServerTs,
              room: event.room,
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, hasText ? 0 : 8, 16, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  L10n.of(context).attachmentDidNotArrive,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The content of [shown], or of [event] when none is given.
  Widget _content(BuildContext context, [Event? shown]) {
    final event = shown ?? this.event;
    const fontSize = AppConfig.messageFontSize;
    final buttonTextColor = textColor;
    switch (event.type) {
      case EventTypes.Message:
      case EventTypes.Encrypted:
      case EventTypes.Sticker:
        switch (event.messageType) {
          case MessageTypes.Image:
          case MessageTypes.Sticker:
            if (event.redacted) continue textmessage;
            final maxSize = event.messageType == MessageTypes.Sticker
                ? 128.0
                : 256.0;
            final w = event.content
                .tryGetMap<String, Object?>('info')
                ?.tryGet<int>('w');
            final h = event.content
                .tryGetMap<String, Object?>('info')
                ?.tryGet<int>('h');
            final known = w != null && h != null && w > 0 && h > 0;
            final size = imageBubbleSize(
              known ? w / h : null,
              maxSize: maxSize,
            );
            final width = size.width;
            final height = size.height;
            final fit = known || event.messageType == MessageTypes.Sticker
                ? BoxFit.contain
                : BoxFit.cover;
            return ImageBubble(
              event,
              width: width,
              height: height,
              fit: fit,
              borderRadius: borderRadius,
              timeline: timeline,
              textColor: captionBelow ? null : textColor,
              onTap: () => showImageViewer(context, event, timeline: timeline),
            );
          case CuteEventContent.eventType:
            return CuteContent(event);
          case MessageTypes.Audio:
            return AudioPlayerWidget(
              event,
              color: textColor,
              linkColor: linkColor,
              fontSize: fontSize,
            );
          case MessageTypes.Video:
            return EventVideoPlayer(
              event,
              textColor: captionBelow ? null : textColor,
              linkColor: captionBelow ? null : linkColor,
              timeline: timeline,
              playInline: true,
              borderRadius: borderRadius,
            );
          case MessageTypes.File:
            return MessageDownloadContent(
              event,
              textColor: textColor,
              linkColor: linkColor,
            );
          case MessageTypes.Location:
            final geoUri = Uri.tryParse(
              event.content.tryGet<String>('geo_uri')!,
            );
            if (geoUri != null && geoUri.scheme == 'geo') {
              final latlong = geoUri.path
                  .split(';')
                  .first
                  .split(',')
                  .map(double.tryParse)
                  .toList();
              if (latlong.length == 2 &&
                  latlong.first != null &&
                  latlong.last != null) {
                return MapBubble(
                  onTap: () =>
                      UrlLauncher(context, geoUri.toString()).launchUrl(),
                  latitude: latlong.first!,
                  longitude: latlong.last!,
                );
              }
            }
            continue textmessage;
          case MessageTypes.Text:
          case MessageTypes.Notice:
          case MessageTypes.Emote:
          case MessageTypes.None:
          textmessage:
          default:
            if (event.redacted) {
              return RedactionWidget(
                event: event,
                buttonTextColor: buttonTextColor,
                onInfoTab: onInfoTab,
                fontSize: fontSize,
              );
            }
            var html = AppSettings.renderHtml.value && event.isRichMessage
                ? effectBodyHtml(event, event.formattedText)
                // Plain text shows its "@Name" mentions as mentions too.
                : PlainMentions.htmlOf(
                    event,
                    event.calcUnlocalizedBody(
                      hideReply: event.inReplyToEventId() != null,
                    ),
                  );
            if (event.messageType == MessageTypes.Emote) {
              html = '* $html';
            }

            final bigEmotes =
                !event.isRichMessage && bigEmojis.contains(event.body);

            final text = Padding(
              padding: textPadding,
              child: HtmlMessage(
                html: html,
                textColor: textColor,
                room: event.room,
                fontSize: AppConfig.messageFontSize * (bigEmotes ? 5 : 1),
                linkStyle: TextStyle(
                  color: linkColor,
                  fontSize: AppConfig.messageFontSize,
                  decoration: TextDecoration.underline,
                  decorationColor: linkColor,
                ),
                onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
                eventId: event.eventId,
                incoming: event.senderId != event.room.client.userID,
                checkboxCheckedEvents: event.aggregatedEvents(
                  timeline,
                  EventCheckboxRoomExtension.relationshipType,
                ),
              ),
            );
            if (bigEmotes) return text;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                text,
                LinkPreviews(event: event, textColor: textColor),
              ],
            );
        }
      case PollEventContent.startType:
        if (event.redacted) {
          return RedactionWidget(
            event: event,
            buttonTextColor: buttonTextColor,
            onInfoTab: onInfoTab,
            fontSize: fontSize,
          );
        }
        return PollWidget(
          event: event,
          timeline: timeline,
          textColor: textColor,
          linkColor: linkColor,
        );
      default:
        return SenderUserBuilder(
          event: event,
          builder: (context, user) {
            return _ButtonContent(
              label: L10n.of(context).userSentUnknownEvent(
                user?.calcDisplayname() ??
                    event.senderFromMemoryOrFallback.calcDisplayname(),
                event.type,
              ),
              icon: 'ℹ️',
              textColor: buttonTextColor,
              onPressed: () => onInfoTab!(event),
              fontSize: fontSize,
            );
          },
        );
    }
  }
}

class RedactionWidget extends StatelessWidget {
  const RedactionWidget({
    super.key,
    required this.event,
    required this.buttonTextColor,
    required this.onInfoTab,
    required this.fontSize,
  });

  final Event event;
  final Color buttonTextColor;
  final void Function(Event p1)? onInfoTab;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return SenderUserBuilder(
      event: event.redactedBecause,
      builder: (context, user) {
        final reason = event.redactedBecause?.content.tryGet<String>('reason');
        final redactedBy =
            user?.calcDisplayname() ??
            event.redactedBecause?.senderId.localpart ??
            L10n.of(context).user;
        return _ButtonContent(
          label: reason == null
              ? L10n.of(context).redactedBy(redactedBy)
              : L10n.of(context).redactedByBecause(redactedBy, reason),
          icon: '🗑️',
          textColor: buttonTextColor.withAlpha(128),
          onPressed: () => onInfoTab!(event),
          fontSize: fontSize,
        );
      },
    );
  }
}

class _ButtonContent extends StatelessWidget {
  final void Function() onPressed;
  final String label;
  final String icon;
  final Color? textColor;
  final double fontSize;

  const _ButtonContent({
    required this.label,
    required this.icon,
    required this.textColor,
    required this.onPressed,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: InkWell(
        onTap: onPressed,
        child: Text(
          '$icon  $label',
          style: TextStyle(color: textColor, fontSize: fontSize),
        ),
      ),
    );
  }
}
