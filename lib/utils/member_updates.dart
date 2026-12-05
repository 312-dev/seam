// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

extension MemberUpdates on Client {
  /// The ID of a room each time one of its member events changes in
  /// memory.
  ///
  /// A room loaded only in part, as every room is after a cold start, gets
  /// its members one at a time, as [Room.requestUser] loads each from the
  /// database or the server, and a sync does not add a member it does not
  /// hold yet. So a name taken from a member, such as that of a chat with
  /// no name of its own ([Room.getLocalizedDisplayname]), can change
  /// without any sync touching the room.
  Stream<String> get memberUpdates => onRoomState.stream
      .where((update) => update.state.type == EventTypes.RoomMember)
      .map((update) => update.roomId);
}
