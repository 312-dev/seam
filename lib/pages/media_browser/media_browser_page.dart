// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_channels.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

/// The kinds the browser shows, in the order of its sections and chips.
const mediaBrowserKinds = [
  MediaKind.image,
  MediaKind.video,
  MediaKind.link,
  MediaKind.file,
  MediaKind.audio,
  MediaKind.location,
];

extension MediaKindLabels on MediaKind {
  String label(L10n l10n) => switch (this) {
    MediaKind.image => l10n.images,
    MediaKind.video => l10n.videos,
    MediaKind.link => l10n.links,
    MediaKind.file => l10n.files,
    MediaKind.audio => l10n.audio,
    MediaKind.location => l10n.places,
  };

  IconData get icon => switch (this) {
    MediaKind.image => Icons.image_outlined,
    MediaKind.video => Icons.movie_outlined,
    MediaKind.link => Icons.link_rounded,
    MediaKind.file => Icons.insert_drive_file_outlined,
    MediaKind.audio => Icons.graphic_eq_rounded,
    MediaKind.location => Icons.place_outlined,
  };

  bool get isGrid => this == MediaKind.image || this == MediaKind.video;
}

/// "Media, links & files": every picture, video, link, file, voice message
/// and place of a chat, under a search bar and filter chips. Opened for one
/// room ([roomId]) or for every room of a linked chat ([contactId]), where
/// each item carries its channel's badge.
///
/// The overview shows the latest few of each kind; a chip or "See all"
/// narrows it to one kind, loaded a page at a time as it scrolls.
class MediaBrowserPage extends StatefulWidget {
  final String? roomId;
  final String? contactId;

  /// The source to show in place of the room's or contact's own, for tests.
  final MediaBrowserSource? source;

  /// The kind shown first; the overview when null.
  final MediaKind? initialKind;

  const MediaBrowserPage({
    this.roomId,
    this.contactId,
    this.source,
    this.initialKind,
    super.key,
  }) : assert(roomId != null || contactId != null);

  @override
  State<MediaBrowserPage> createState() => MediaBrowserPageState();
}

@visibleForTesting
class MediaBrowserPageState extends State<MediaBrowserPage> {
  MediaBrowserSource? _source;
  MediaTileScope? _scope;
  bool _resolved = false;
  late MediaKind? _kind = widget.initialKind;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  /// What the search found, by kind; null while nothing is searched for.
  Map<MediaKind, List<MediaItem>>? _results;
  int _searchRun = 0;
  final _loading = {
    for (final kind in MediaKind.values) kind: ValueNotifier(false),
  };

  /// The rooms shown: the one room, or the linked chat's.
  List<Room> _rooms(Client client) {
    final contactId = widget.contactId;
    if (contactId != null) {
      final entry = MergedContactsStore.forClient(
        client,
      ).contactById(contactId);
      final contact = entry == null
          ? null
          : MergedContact.resolve(client, entry);
      if (contact != null) return contact.rooms;
    }
    final room = client.getRoomById(widget.roomId ?? '');
    return [?room];
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_resolved) return;
    _resolved = true;
    final client = Matrix.of(context).client;
    final rooms = _rooms(client);
    final i18n = MatrixLocals(L10n.of(context));
    var source = widget.source;
    if (source == null && rooms.isNotEmpty) {
      final contactId = widget.contactId;
      final entry = contactId == null
          ? null
          : MergedContactsStore.forClient(client).contactById(contactId);
      final contact = entry == null
          ? null
          : MergedContact.resolve(client, entry);
      source = contact != null
          ? MediaBrowserSource.conversation(contact)
          : MediaBrowserSource.room(rooms.single);
    }
    _source = source;
    if (source == null) return;
    _scope = MediaTileScope(
      rooms.firstOrNull?.client ?? client,
      source,
      channels: MediaChannels.of(rooms, i18n),
    );
    for (final kind in mediaBrowserKinds) {
      if (source.items(kind).value.isEmpty) loadMore(kind, pageSize: 30);
    }
  }

  /// Loads the next page of [kind] unless one is on its way or there is
  /// nothing more.
  void loadMore(MediaKind kind, {int pageSize = 60}) {
    final source = _source;
    final loading = _loading[kind]!;
    if (source == null || loading.value || !source.hasMore(kind)) return;
    loading.value = true;
    source
        .loadMore(kind, pageSize: pageSize)
        .catchError((Object e, StackTrace s) {
          Logs().w('Could not load more ${kind.name} items', e, s);
        })
        .whenComplete(() {
          if (mounted) loading.value = false;
        });
  }

  void _select(MediaKind? kind) {
    if (kind == _kind) return;
    setState(() => _kind = kind);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    final run = ++_searchRun;
    if (query.trim().isEmpty) {
      setState(() => _results = null);
      return;
    }
    setState(() {});
    _searchDebounce = Timer(const Duration(milliseconds: 250), () async {
      final source = _source;
      if (source == null) return;
      try {
        final found = await source.search(query);
        if (!mounted || run != _searchRun) return;
        setState(
          () => _results = {
            for (final kind in mediaBrowserKinds)
              kind: [
                for (final item in found)
                  if (item.kind == kind) item,
              ],
          },
        );
      } catch (e, s) {
        Logs().w('Could not search the media', e, s);
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scrollController.dispose();
    _searchController.dispose();
    for (final loading in _loading.values) {
      loading.dispose();
    }
    if (widget.source == null) _source?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final source = _source;
    final scope = _scope;
    final kind = _kind;
    final results = _results;
    final kinds = kind == null ? mediaBrowserKinds : [kind];
    return PopScope(
      canPop: kind == null || kind == widget.initialKind,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(widget.initialKind);
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: source == null || scope == null
              ? Center(child: Text(l10n.youAreNoLongerParticipatingInThisChat))
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    return CustomScrollView(
                      controller: _scrollController,
                      // About two screens of tiles past the edge: enough to
                      // keep a fling fed, without decoding hundreds of images.
                      scrollCacheExtent: const ScrollCacheExtent.viewport(1),
                      slivers: [
                        SliverAppBar(
                          floating: true,
                          snap: true,
                          automaticallyImplyLeading: false,
                          toolbarHeight: 72,
                          titleSpacing: 16,
                          backgroundColor: theme.colorScheme.surface,
                          surfaceTintColor: Colors.transparent,
                          title: _SearchField(
                            controller: _searchController,
                            onChanged: _onSearchChanged,
                          ),
                          bottom: PreferredSize(
                            preferredSize: const Size.fromHeight(56),
                            child: _KindChips(
                              source: source,
                              selected: kind,
                              onSelected: _select,
                            ),
                          ),
                        ),
                        if (results != null) ...[
                          for (final kind in kinds)
                            _KindSection(
                              key: ValueKey(('found', kind)),
                              kind: kind,
                              items: _Fixed(results[kind]!),
                              hasMore: () => false,
                              scope: scope,
                              width: width,
                              overview: _kind == null,
                              onSeeAll: () => _select(kind),
                              onLoadMore: loadMore,
                              loading: const _Fixed(false),
                            ),
                          if (kinds.every((kind) => results[kind]!.isEmpty))
                            const _EmptyNotice(searching: true),
                        ] else ...[
                          for (final kind in kinds)
                            _KindSection(
                              key: ValueKey((_kind == null, kind)),
                              kind: kind,
                              items: source.items(kind),
                              hasMore: () => source.hasMore(kind),
                              scope: scope,
                              width: width,
                              overview: _kind == null,
                              onSeeAll: () => _select(kind),
                              onLoadMore: loadMore,
                              loading: _loading[kind]!,
                            ),
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              for (final kind in kinds) ...[
                                source.items(kind),
                                _loading[kind],
                              ],
                            ]),
                            builder: (context, _) =>
                                kinds.every(
                                  (kind) =>
                                      source.items(kind).value.isEmpty &&
                                      !_loading[kind]!.value,
                                )
                                ? const _EmptyNotice(searching: false)
                                : const SliverToBoxAdapter(),
                          ),
                        ],
                        const SliverPadding(
                          padding: EdgeInsets.only(bottom: 24),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// The search bar across the top, with the way back at its start.
class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SearchField({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return SearchBar(
      controller: controller,
      onChanged: onChanged,
      hintText: l10n.searchMedia,
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(
        theme.colorScheme.surfaceContainerHigh,
      ),
      constraints: const BoxConstraints(minHeight: 56, maxHeight: 56),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 4),
      ),
      leading: const BackButton(),
      trailing: [
        if (controller.text.isNotEmpty)
          IconButton(
            tooltip: l10n.clear,
            icon: const Icon(Icons.close_rounded),
            onPressed: () {
              controller.clear();
              onChanged('');
            },
          ),
      ],
    );
  }
}

/// A chip per kind that has anything, which narrows the browser to it.
class _KindChips extends StatelessWidget {
  final MediaBrowserSource source;
  final MediaKind? selected;
  final ValueChanged<MediaKind?> onSelected;

  const _KindChips({
    required this.source,
    required this.selected,
    required this.onSelected,
  });

  bool _has(MediaKind kind) =>
      kind == selected ||
      source.items(kind).value.isNotEmpty ||
      source.hasMore(kind) ||
      (source.knownCount(kind) ?? 0) > 0;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        for (final kind in mediaBrowserKinds) source.items(kind),
      ]),
      builder: (context, _) {
        final kinds = mediaBrowserKinds.where(_has).toList();
        return SizedBox(
          height: 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: kinds.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final kind = kinds[i];
              final isSelected = kind == selected;
              return FilterChip(
                avatar: Icon(kind.icon),
                label: Text(kind.label(l10n)),
                selected: isSelected,
                showCheckmark: false,
                onSelected: (on) => onSelected(on ? kind : null),
              );
            },
          ),
        );
      },
    );
  }
}

/// The horizontal inset that keeps content at most [maxWidth] wide.
double _inset(double width, {double maxWidth = 840}) =>
    max(16, (width - maxWidth) / 2);

/// One kind's items: in the overview a header with "See all" over the
/// latest few, else all of them, loading more as the end nears. Rebuilds
/// only when this kind's items change.
class _KindSection extends StatelessWidget {
  final MediaKind kind;
  final ValueListenable<List<MediaItem>> items;
  final bool Function() hasMore;
  final MediaTileScope scope;

  /// The width of the scroll view, passed in and not read from the sliver
  /// constraints: those change on every scrolled frame and would rebuild
  /// every tile alive with them.
  final double width;
  final bool overview;
  final VoidCallback? onSeeAll;
  final void Function(MediaKind kind, {int pageSize}) onLoadMore;
  final ValueListenable<bool> loading;

  const _KindSection({
    required this.kind,
    required this.items,
    required this.hasMore,
    required this.scope,
    required this.width,
    required this.overview,
    required this.onLoadMore,
    required this.loading,
    this.onSeeAll,
    super.key,
  });

  /// How many rows of tiles, or how many cards, the overview shows.
  static const _overviewRows = 2;
  static const _overviewListItems = 3;

  /// How close to the end of what is loaded a built item makes the next
  /// page load, in items.
  static const _loadAhead = 24;

  static const _gap = 2.0;

  void _maybeLoadMore(int index, int length) {
    if (overview || index < length - _loadAhead) return;
    if (!hasMore()) return;
    // Not during build: loading notifies listeners.
    WidgetsBinding.instance.addPostFrameCallback((_) => onLoadMore(kind));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return ValueListenableBuilder<List<MediaItem>>(
      valueListenable: items,
      builder: (context, items, _) {
        if (items.isEmpty) {
          if (overview) return const SliverToBoxAdapter();
          return _LoadingFooter(loading: loading);
        }
        {
          final inset = _inset(width);
          final innerWidth = width - inset * 2;
          final columns = (innerWidth / 100).floor().clamp(4, 10);
          final limit = !overview
              ? items.length
              : kind.isGrid
              ? min(items.length, columns * _overviewRows)
              : min(items.length, _overviewListItems);
          final more = items.length > limit || hasMore();
          return SliverMainAxisGroup(
            slivers: [
              if (overview)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 16, inset - 8, 4),
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              kind.label(l10n),
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ),
                        if (more)
                          TextButton(
                            onPressed: onSeeAll,
                            child: Text(l10n.seeAll),
                          )
                        else
                          const SizedBox(height: 48),
                      ],
                    ),
                  ),
                )
              else
                const SliverPadding(padding: EdgeInsets.only(top: 8)),
              SliverPadding(
                // Rows carry their own 16 px of padding, so their ink
                // reaches the edges while their icons line up with the
                // grids and cards.
                padding: EdgeInsets.symmetric(
                  horizontal: kind.isGrid || kind == MediaKind.link
                      ? inset
                      : inset - 16,
                ),
                sliver: _items(items, limit, columns, innerWidth),
              ),
              if (!overview) _LoadingFooter(loading: loading),
            ],
          );
        }
      },
    );
  }

  Widget _items(
    List<MediaItem> items,
    int limit,
    int columns,
    double innerWidth,
  ) {
    if (kind.isGrid) {
      final extent = (innerWidth - _gap * (columns - 1)) / columns;
      return SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: _gap,
          crossAxisSpacing: _gap,
          mainAxisExtent: extent,
        ),
        delegate: SliverChildBuilderDelegate((context, i) {
          _maybeLoadMore(i, items.length);
          final item = items[i];
          return MediaThumbTile(
            key: ValueKey(item.eventId),
            item: item,
            extent: extent,
            scope: scope,
            borderRadius: _cornerRadius(i, limit, columns),
          );
        }, childCount: limit),
      );
    }
    if (kind == MediaKind.link) {
      const gap = 8.0;
      return SliverFixedExtentList(
        itemExtent: MediaLinkCard.height + gap,
        delegate: SliverChildBuilderDelegate((context, i) {
          _maybeLoadMore(i, items.length);
          final item = items[i];
          return Padding(
            key: ValueKey(item.eventId),
            padding: const EdgeInsets.only(bottom: gap),
            child: MediaLinkCard(item: item, scope: scope),
          );
        }, childCount: limit),
      );
    }
    return SliverFixedExtentList(
      itemExtent: MediaFileRow.height,
      delegate: SliverChildBuilderDelegate((context, i) {
        _maybeLoadMore(i, items.length);
        final item = items[i];
        return MediaFileRow(
          key: ValueKey(item.eventId),
          item: item,
          scope: scope,
        );
      }, childCount: limit),
    );
  }

  /// Rounds the outer corners of a grid of [count] tiles in [columns]
  /// columns, so the grid reads as one rounded block.
  static BorderRadius _cornerRadius(int index, int count, int columns) {
    const r = Radius.circular(16);
    final lastRowStart = (count - 1) ~/ columns * columns;
    final lastColumn = min(columns, count) - 1;
    return BorderRadius.only(
      topLeft: index == 0 ? r : Radius.zero,
      topRight: index == lastColumn ? r : Radius.zero,
      bottomLeft: index == lastRowStart ? r : Radius.zero,
      bottomRight: index == count - 1 ? r : Radius.zero,
    );
  }
}

class _LoadingFooter extends StatelessWidget {
  final ValueListenable<bool> loading;

  const _LoadingFooter({required this.loading});

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: ValueListenableBuilder(
      valueListenable: loading,
      builder: (context, loading, _) => loading
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator.adaptive()),
            )
          : const SizedBox.shrink(),
    ),
  );
}

/// "Nothing shared yet", or "Nothing matches your search".
class _EmptyNotice extends StatelessWidget {
  final bool searching;

  const _EmptyNotice({required this.searching});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Icon(
                searching
                    ? Icons.search_off_rounded
                    : Icons.perm_media_outlined,
                size: 48,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              Text(
                searching ? l10n.noMediaMatches : l10n.noMediaYet,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A value that never changes, for search results, which do not page.
class _Fixed<T> implements ValueListenable<T> {
  @override
  final T value;

  const _Fixed(this.value);

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
