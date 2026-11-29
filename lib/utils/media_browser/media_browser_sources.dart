// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import 'media_browser_source.dart';

class RoomMediaBrowserSource implements MediaBrowserSource {
  RoomMediaBrowserSource.ofRoom(Room room);

  @override
  ValueListenable<List<MediaItem>> items(MediaKind kind) =>
      throw UnimplementedError();
  @override
  bool hasMore(MediaKind kind) => throw UnimplementedError();
  @override
  Future<void> loadMore(MediaKind kind, {int pageSize = 60}) =>
      throw UnimplementedError();
  @override
  int? knownCount(MediaKind kind) => throw UnimplementedError();
  @override
  Future<List<MediaItem>> search(String query) => throw UnimplementedError();
  @override
  Event? eventFor(MediaItem item) => throw UnimplementedError();
  @override
  void dispose() {}
}

class ConversationMediaBrowserSource implements MediaBrowserSource {
  ConversationMediaBrowserSource.ofContact(MergedContact contact);

  @override
  ValueListenable<List<MediaItem>> items(MediaKind kind) =>
      throw UnimplementedError();
  @override
  bool hasMore(MediaKind kind) => throw UnimplementedError();
  @override
  Future<void> loadMore(MediaKind kind, {int pageSize = 60}) =>
      throw UnimplementedError();
  @override
  int? knownCount(MediaKind kind) => throw UnimplementedError();
  @override
  Future<List<MediaItem>> search(String query) => throw UnimplementedError();
  @override
  Event? eventFor(MediaItem item) => throw UnimplementedError();
  @override
  void dispose() {}
}
