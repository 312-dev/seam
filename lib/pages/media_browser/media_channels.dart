// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// One room of a linked chat as the media browser marks it: the network's
/// name, its space's avatar and its bubble colour.
class MediaChannel {
  final String roomId;
  final String name;
  final Uri? avatar;
  final Color? color;

  const MediaChannel({
    required this.roomId,
    required this.name,
    this.avatar,
    this.color,
  });
}

/// The channels of a linked chat by room ID, worked out once per screen so
/// that a tile only looks its badge up.
class MediaChannels {
  final Map<String, MediaChannel> byRoom;

  const MediaChannels(this.byRoom);

  /// The channels of [rooms]; null for a single room, whose items need no
  /// badge.
  static MediaChannels? of(List<Room> rooms, MatrixLocalizations i18n) {
    if (rooms.length < 2) return null;
    final spaces = spacesByChild(rooms.first.client);
    return MediaChannels({
      for (final room in rooms)
        room.id: MediaChannel(
          roomId: room.id,
          name: networkName(room, spaces[room.id], i18n),
          avatar: spaces[room.id]?.avatar,
          color: NetworkColors.colorFor(NetworkColors.bridgeIdOfRoom(room)),
        ),
    });
  }

  MediaChannel? operator [](String roomId) => byRoom[roomId];
}

/// A small round mark of the channel an item came from, ringed in the
/// surface colour so it reads on top of a picture.
class MediaChannelBadge extends StatelessWidget {
  final MediaChannel channel;
  final double size;

  const MediaChannelBadge(this.channel, {this.size = 18, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final avatar = channel.avatar;
    final color = channel.color ?? theme.colorScheme.secondary;
    final inner = size - 3;
    return Tooltip(
      message: channel.name,
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          shape: BoxShape.circle,
        ),
        child: avatar != null
            ? Avatar(
                mxContent: avatar,
                name: channel.name,
                size: inner,
                borderRadius: BorderRadius.circular(inner / 2),
              )
            : DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Center(
                  child: Text(
                    channel.name.characters.firstOrNull?.toUpperCase() ?? '',
                    style: TextStyle(
                      fontSize: inner * 0.55,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      color: NetworkColors.foregroundOn(color),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
