// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where a `https://matrix.to/#/...` link opened from outside the app goes.
library;

import 'package:fluffychat/config/app_config.dart';
import 'package:matrix/matrix.dart';

/// Whether [url] is a matrix.to link, the kind the app registers as an
/// Android app link.
bool isMatrixToLink(String url) =>
    url.toLowerCase().startsWith(AppConfig.inviteLinkPrefix);

/// The route of the chat a matrix.to [url] names, or null when the link
/// names something the app is not in: an unknown room or alias, a user with
/// no direct chat, a malformed link. The caller then falls back to the
/// join, profile and new chat flows.
///
/// A room, an alias or an event link opens the room (`/rooms/<id>`, with
/// `?event=` for an event); the router sends a room that belongs to a merged
/// contact on to the contact's page. A user link opens the direct chat with
/// that user.
///
/// [roomIdOf] resolves a room ID or alias to the ID of a room the account
/// has joined; [directChatOf] a user ID to its direct chat's room ID.
String? matrixToRoute(
  String url, {
  required String? Function(String roomIdOrAlias) roomIdOf,
  required String? Function(String userId) directChatOf,
}) {
  if (!isMatrixToLink(url)) return null;
  final parts = url.parseIdentifierIntoParts();
  if (parts == null) return null;
  final primary = parts.primaryIdentifier;
  switch (primary.sigil) {
    case '!' || '#':
      final roomId = roomIdOf(primary);
      if (roomId == null) return null;
      final event = parts.secondaryIdentifier;
      return Uri(
        path: '/rooms/$roomId',
        queryParameters: event == null ? null : {'event': event},
      ).toString();
    case '@':
      final roomId = directChatOf(primary);
      return roomId == null ? null : '/rooms/$roomId';
  }
  return null;
}

/// Where the router goes for [pushed], a location the platform pushes, when
/// [pushed] is a matrix.to link; null for any other location.
///
/// Android pushes the data of every VIEW intent to the router, as it does
/// for a link tapped while the app runs. The link itself is opened by the
/// chat list when the share plugin reports it, and the router would send the
/// pushed address, which names the root route, on to the chat list, undoing
/// that. So the router stays at [current], the page showing, or at the root
/// when nothing shows yet.
String? matrixToPushedLocation(Uri pushed, {required Uri? current}) =>
    isMatrixToLink(pushed.toString()) ? (current?.toString() ?? '/') : null;
