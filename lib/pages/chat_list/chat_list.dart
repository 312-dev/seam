// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: experimental_member_use

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list_body.dart';
import 'package:fluffychat/pages/chat_list/chat_list_header.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/chat_list_view.dart';
import 'package:fluffychat/pages/chat_list/chat_peek.dart';
import 'package:fluffychat/pages/chat_list/merged_contact_actions.dart';
import 'package:fluffychat/pages/chat_list/merged_contact_list.dart';
import 'package:fluffychat/pages/chat_list/room_updates_builder.dart';
import 'package:fluffychat/pages/chat_list/search_scope.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/pages/share_sheet/share_sheet_page.dart';
import 'package:fluffychat/utils/android_direct_share.dart';
import 'package:fluffychat/utils/android_share_targets.dart';
import 'package:fluffychat/utils/chat_categories/category_list.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/firm_press.dart';
import 'package:fluffychat/utils/incoming_media.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_link_route.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/notification_snooze.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/optimistic.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/room_unread.dart';
import 'package:fluffychat/utils/self_update/update_prompt.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/utils/shared_media_intake.dart';
import 'package:fluffychat/utils/windows_activation.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_shortcuts_new/flutter_shortcuts_new.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as sdk;
import 'package:matrix/matrix.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../../utils/account_bundles.dart';
import '../../config/setting_keys.dart';
import '../../utils/url_launcher.dart';
import '../../widgets/matrix.dart';

/// The chats of [space] and of the spaces directly inside it, matching the
/// two levels the space's room directory shows.
Set<String> roomIdsInSpace(Client client, Room space) {
  final roomIds = <String>{};
  for (final child in space.spaceChildren) {
    final roomId = child.roomId;
    if (roomId == null) continue;
    final room = client.getRoomById(roomId);
    if (room != null && room.isSpace) {
      roomIds.addAll(room.spaceChildren.map((child) => child.roomId).nonNulls);
    } else {
      roomIds.add(roomId);
    }
  }
  return roomIds;
}

enum ActiveFilter { allChats, unread, groups, messages, tag }

extension LocalizedActiveFilter on ActiveFilter {
  String toLocalizedString(BuildContext context) {
    switch (this) {
      case ActiveFilter.allChats:
        return L10n.of(context).all;
      // One-to-one chats. Named for the people in them, which keeps it
      // apart from the Messages section of the search.
      case ActiveFilter.messages:
        return L10n.of(context).chatListPeople;
      case ActiveFilter.unread:
        return L10n.of(context).unread;
      case ActiveFilter.groups:
        return L10n.of(context).groups;
      case ActiveFilter.tag:
        throw 'Tags should not directly be displayed!';
    }
  }
}

class ChatList extends StatefulWidget {
  final String? activeChat;
  final String? activeSpace;
  final bool displayNavigationRail;

  const ChatList({
    super.key,
    required this.activeChat,
    this.activeSpace,
    this.displayNavigationRail = false,
  });

  @override
  ChatListController createState() => ChatListController();
}

class ChatListController extends State<ChatList>
    with TickerProviderStateMixin, RouteAware {
  StreamSubscription? _intentDataStreamSubscription;

  StreamSubscription? _intentFileStreamSubscription;

  late ActiveFilter activeFilter;
  String? activeTag;

  /// The category whose chats the list shows, opened from its row (see
  /// `CategoryListItem`); null for the whole list.
  ChatCategory? openCategory;

  void openChatCategory(ChatCategory? category) {
    if (mounted) setState(() => openCategory = category);
  }

  /// Whether the list folds chats outside Personal into a row per category:
  /// all chats, outside search and spaces, with categories switched on.
  bool get showsCategories =>
      activeFilter == ActiveFilter.allChats &&
      !isSearchMode &&
      activeSpaceId == null &&
      ChatCategorySettings.of(Matrix.of(context).client).enabled;

  /// The category [room] is listed in (see [ChatCategorizer]). A merged
  /// contact is a person the user linked, so it counts as a saved contact.
  ChatCategory categoryOf(Room room) => ChatCategorizer.forClient(
    Matrix.of(context).client,
  ).categoryOf(room, savedContact: mergedContactFor(room) != null);

  ChatCategorizer? _watchedCategorizer;

  /// Rebuilds the list when a chat's category may have changed: a count of
  /// sent messages read, or a switch or correction synced. Follows the
  /// active account.
  void _watchCategorizer(Client client) {
    final categorizer = ChatCategorizer.forClient(client);
    if (identical(categorizer, _watchedCategorizer)) return;
    _watchedCategorizer?.removeListener(_onCategoriesChanged);
    _watchedCategorizer = categorizer..addListener(_onCategoriesChanged);
  }

  void _onCategoriesChanged() {
    if (mounted) setState(() {});
  }

  String? _activeSpaceId;

  String? get activeSpaceId => _activeSpaceId;

  Future<void> setActiveSpace(String spaceId) async {
    await Matrix.of(context).client.getRoomById(spaceId)!.postLoad();
    if (!mounted) return;
    if (!FluffyThemes.isColumnMode(context) &&
        !AppSettings.displayNavigationRail.value) {
      await AppSettings.displayNavigationRail.setItem(true);
    }

    setState(() {
      _activeSpaceId = spaceId;
      _spaceDirectoryOpen = false;
    });
  }

  void clearActiveSpace() => setState(() {
    _activeSpaceId = null;
    _spaceDirectoryOpen = false;
  });

  String? _sourceSpaceId;

  /// The network (a space) the chat list is narrowed to from the filter
  /// menu's Networks section, on top of the Unread / Groups / People
  /// filters. Null shows every network.
  String? get sourceSpaceId => _sourceSpaceId;

  void setSourceSpace(String? spaceId) => setState(() {
    _sourceSpaceId = spaceId;
  });

  bool _spaceDirectoryOpen = false;

  /// Whether the active space shows its room directory, which lists every
  /// room in the space including ones not joined yet, rather than the chat
  /// list filtered to the space.
  bool get spaceDirectoryOpen => _spaceDirectoryOpen;

  void setSpaceDirectoryOpen(bool open) => setState(() {
    _spaceDirectoryOpen = open;
  });

  /// Opens [room]'s row: in the main window, or in its chat window when it
  /// has one, which comes to the front.
  Future<void> onChatTap(Room room) async {
    final target = chatWindowTarget(room);
    if (target != null && ChatWindows.instance.focus(target)) return;
    final contact = mergedContactFor(room);
    if (contact != null) {
      openMergedContact(context, contact);
      return;
    }
    if (room.membership == Membership.leave) {
      context.go('/rooms/left/${room.id}');
      return;
    }

    if (room.membership == .join && room.isSpace) {
      setActiveSpace(room.id);
      return;
    }

    context.go('/rooms/${room.id}');
  }

  bool Function(Room) getRoomFilterByActiveFilter(ActiveFilter activeFilter) {
    switch (activeFilter) {
      case ActiveFilter.allChats:
        return (room) => true;
      case ActiveFilter.messages:
        return (room) => room.isOneToOne;
      case ActiveFilter.groups:
        return (room) => room.isGroupChat;
      case ActiveFilter.unread:
        return (room) => room.countsAsUnread;
      case ActiveFilter.tag:
        return (room) => room.tags.keys.contains(activeTag);
    }
  }

  List<Room> get filteredRooms => Matrix.of(
    context,
  ).client.rooms.where(getRoomFilterByActiveFilter(activeFilter)).toList();

  MergedChatList _mergedChatList = const MergedChatList([], {});

  MergedContactsStore? _watchedMergedContacts;

  /// Rebuilds the list when merged contacts change, since merging or
  /// unmerging changes which tiles exist. Follows the active account.
  void _watchMergedContacts(Client client) {
    final store = MergedContactsStore.forClient(client);
    if (identical(store, _watchedMergedContacts)) return;
    _unwatchMergedContacts();
    _watchedMergedContacts = store..revision.addListener(_onMergedContacts);
  }

  void _unwatchMergedContacts() {
    // The store of an account that logged out is already disposed.
    try {
      _watchedMergedContacts?.revision.removeListener(_onMergedContacts);
    } catch (_) {}
    _watchedMergedContacts = null;
  }

  void _onMergedContacts() {
    if (mounted) setState(() {});
  }

  /// The chats to list under the active filter and [where], with each
  /// merged contact collapsed into one entry (see [MergedChatList]).
  /// Archived and deleted chats are left out until a fresh message brings
  /// them back (see [ChatVisibilityRoom.isHiddenFromChatList]); a search
  /// still finds archived ones.
  List<Room> listedChats(bool Function(Room room) where) {
    _watchMergedContacts(Matrix.of(context).client);
    _watchCategorizer(Matrix.of(context).client);
    final filter = getRoomFilterByActiveFilter(activeFilter);
    final search = isSearchMode;
    _mergedChatList = MergedChatList.build(
      Matrix.of(context).client,
      Matrix.of(context).client.rooms,
      (room) =>
          filter(room) &&
          where(room) &&
          (search ? !room.isDeletedForMe : !room.isHiddenFromChatList),
    );
    return _mergedChatList.rooms;
  }

  /// The archived chats, each merged contact once, for the Archived row at
  /// the top of the list.
  List<Room> get archivedChats {
    final client = Matrix.of(context).client;
    return MergedChatList.build(
      client,
      client.rooms,
      (room) => room.membership == Membership.join && room.isArchivedChat,
    ).rooms;
  }

  /// Rebuilds the list after chats were archived, deleted or brought back
  /// here, or a quick action changed one, ahead of the echo of their
  /// account data.
  void chatsChanged() {
    if (mounted) setState(() {});
  }

  /// The merged contact [room] stands for in the list, if it is one.
  MergedContact? mergedContactFor(Room room) =>
      _mergedChatList.contacts[room.id];

  /// How much taller than its usual height a listed chat's row is drawn,
  /// for estimates of row positions: a row offering to copy a one-time code
  /// has a button under its preview.
  double extraRowHeight(Room room) =>
      chatListOneTimeCode(room, mergedContactFor(room)) == null
      ? 0
      : ChatListItem.oneTimeCodeHeight;

  /// Whether a listed chat counts as unread, across all rooms of a contact.
  bool listedChatIsUnread(Room room) =>
      mergedContactFor(room)?.isUnread ?? room.countsAsUnread;

  /// Whether a listed chat belongs in the pinned row.
  bool listedChatIsPinned(Room room) =>
      mergedContactFor(room)?.isFavourite ?? room.isFavourite;

  /// Whether the chat list search [filter] (lower case) finds [room], by
  /// name as [nameContains] compares them.
  bool listedChatMatches(Room room, String filter, MatrixLocals locals) =>
      mergedContactFor(room)?.matchesSearch(filter, locals) ??
      nameContains(room.chatDisplayname(locals), filter);

  /// The chats picked by a long press on a row or a pinned chat,
  /// by [selectionKey]. While any are picked, the selection bar replaces
  /// the header and a tap on a chat picks or drops it instead of opening
  /// it.
  final Set<String> _selection = {};

  bool get selectionMode => _selection.isNotEmpty;

  /// What identifies a listed chat in the selection. A merged contact is
  /// keyed by its ID, since the room it is listed under changes with every
  /// new message.
  String selectionKey(Room room) {
    final contact = mergedContactFor(room);
    return contact == null ? room.id : 'contact:${contact.id}';
  }

  bool isSelected(Room room) => _selection.contains(selectionKey(room));

  void toggleSelection(Room room) {
    final key = selectionKey(room);
    setState(() {
      if (!_selection.remove(key)) _selection.add(key);
    });
  }

  void clearSelection() {
    if (_selection.isEmpty || !mounted) return;
    setState(_selection.clear);
  }

  /// Drops selected chats that are not among [shown], the chats the list
  /// shows now, for example after they were left or merged away.
  void keepSelectedOnly(Iterable<Room> shown) {
    if (_selection.isEmpty || !mounted) return;
    final keys = {for (final room in shown) selectionKey(room)};
    if (_selection.every(keys.contains)) return;
    setState(() => _selection.retainWhere(keys.contains));
  }

  /// The selected chats, in list order.
  List<SelectedChat> get selectedChats => [
    for (final room in _mergedChatList.rooms)
      if (_selection.contains(selectionKey(room)))
        SelectedChat(room, mergedContactFor(room)),
  ];

  /// Escape on a keyboard clears the selection, as back does, unless a
  /// dialog or menu is open over the list or the key went to another
  /// window.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !selectionMode ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        View.maybeOf(focusContext) != View.maybeOf(context)) {
      return false;
    }
    clearSelection();
    return true;
  }

  /// The chat window [room]'s row opens in: its merged contact's, else the
  /// room's own. Null for rows that open only in the main window (spaces
  /// and chats that were left) and where there are no chat windows.
  ChatWindowTarget? chatWindowTarget(Room room) {
    if (!ChatWindows.instance.isSupported) return null;
    final contact = mergedContactFor(room);
    if (contact != null) return ChatWindowTarget.contact(contact.id);
    if (room.isSpace || room.membership == Membership.leave) return null;
    return ChatWindowTarget.room(room.id);
  }

  /// Opens [room]'s row in a chat window, or brings its window to the
  /// front.
  void openInNewWindow(Room room) {
    final target = chatWindowTarget(room);
    if (target == null) return;
    final i18n = MatrixLocals(L10n.of(context));
    ChatWindows.instance.open(
      target,
      title:
          mergedContactFor(room)?.displayName(i18n) ??
          room.chatDisplayname(i18n),
    );
  }

  /// The row clicked last and where the main window was before, kept for
  /// [kDoubleTapTimeout] in case a second click makes it a double click.
  ({String roomId, String location})? _firstClick;
  Timer? _firstClickTimer;

  void _forgetFirstClick() {
    _firstClickTimer?.cancel();
    _firstClickTimer = null;
    _firstClick = null;
  }

  /// A tap on a listed chat: opens it, or while chats are selected, picks
  /// or drops it. Where there are chat windows, a second click on the same
  /// row within [kDoubleTapTimeout] opens it in its window instead. The
  /// first click still opens it at once, so a single click is not held
  /// back; the second one returns the main window to where it was.
  void onListedChatTap(Room room) {
    if (selectionMode) {
      toggleSelection(room);
      return;
    }
    final first = _firstClick;
    _forgetFirstClick();
    if (chatWindowTarget(room) != null) {
      final router = GoRouter.of(context);
      final location = router.routerDelegate.currentConfiguration.uri
          .toString();
      if (first != null && first.roomId == room.id) {
        openInNewWindow(room);
        if (location != first.location) router.go(first.location);
        return;
      }
      _firstClick = (roomId: room.id, location: location);
      _firstClickTimer = Timer(kDoubleTapTimeout, _forgetFirstClick);
    }
    onChatTap(room);
  }

  bool isSearchMode = false;

  /// What the phone's search looks through, picked in its field's Search in
  /// menu. Each search starts out looking through everything.
  SearchScope searchScope = SearchScope.all;

  void setSearchScope(SearchScope scope) {
    if (scope == searchScope) return;
    setState(() => searchScope = scope);
  }

  Future<QueryPublicRoomsResponse>? publicRoomsResponse;
  String? searchServer;
  Timer? _coolDown;
  SearchUserDirectoryResponse? userSearchResult;
  QueryPublicRoomsResponse? roomSearchResult;

  bool isSearching = false;
  static const String _serverStoreNamespace = 'im.fluffychat.search.server';

  Future<void> setServer() async {
    final matrix = Matrix.of(context);
    final l10n = L10n.of(context);
    final newServer = await showTextInputDialog(
      useRootNavigator: false,
      title: l10n.changeTheHomeserver,
      context: context,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      prefixText: 'https://',
      hintText: matrix.client.homeserver?.host,
      initialText: searchServer,
      keyboardType: TextInputType.url,
      autocorrect: false,
      validator: (server) =>
          server.contains('.') == true ? null : l10n.invalidServerName,
    );
    if (newServer == null) return;
    if (!mounted) return;
    matrix.store.setString(_serverStoreNamespace, newServer);
    setState(() {
      searchServer = newServer;
    });
    _coolDown?.cancel();
    _coolDown = Timer(const Duration(milliseconds: 500), _search);
  }

  /// The window title bar that holds this list's search field and account
  /// button (see [TitleBarSearch]), if there is one. The list then shows
  /// neither itself.
  TitleBarSearch? titleBarSearch;

  /// The search field's text and focus: the title bar's while there is one,
  /// which outlive this list.
  late final TextEditingController searchController =
      titleBarSearch?.textController ?? TextEditingController();
  late final FocusNode searchFocusNode =
      titleBarSearch?.focusNode ?? FocusNode();

  Future<void> _search() async {
    final client = Matrix.of(context).client;
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    if (!isSearching) {
      setState(() {
        isSearching = true;
      });
    }
    SearchUserDirectoryResponse? userSearchResult;
    QueryPublicRoomsResponse? roomSearchResult;
    final searchQuery = searchController.text.trim();
    // Without Matrix contacts to find, the search stays with the user's own
    // chats and messages: no public rooms, no user directory, and only a
    // typed room address is looked up.
    final explore = MatrixFeatures.forClient(
      client,
    ).isRelevant(MatrixFeature.explore);
    try {
      roomSearchResult = explore
          ? await client.queryPublicRooms(
              server: searchServer,
              filter: PublicRoomQueryFilter(genericSearchTerm: searchQuery),
              limit: 20,
            )
          : QueryPublicRoomsResponse(chunk: []);

      if (searchQuery.isValidMatrixIdStrict() &&
          searchQuery.sigil == '#' &&
          roomSearchResult.chunk.any(
                (room) => room.canonicalAlias == searchQuery,
              ) ==
              false) {
        final response = await client.getRoomIdByAlias(searchQuery);
        final roomId = response.roomId;
        if (roomId != null) {
          roomSearchResult.chunk.add(
            PublishedRoomsChunk(
              name: searchQuery,
              guestCanJoin: false,
              numJoinedMembers: 0,
              roomId: roomId,
              worldReadable: false,
              canonicalAlias: searchQuery,
            ),
          );
        }
      }
      if (explore) {
        userSearchResult = await client.searchUserDirectory(
          searchController.text,
          limit: 20,
        );
      }
    } catch (e, s) {
      Logs().w('Searching has crashed', e, s);
      if (!mounted) return;
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(e.toLocalizedString(context))),
      );
    }
    // Search ended, or the text changed while the server answered: a later
    // search (or none, for cleared text) owns the results.
    if (!isSearchMode || searchController.text.trim() != searchQuery) return;
    setState(() {
      isSearching = false;
      this.roomSearchResult = roomSearchResult;
      this.userSearchResult = userSearchResult;
    });
  }

  /// Searches for [text] as it is typed. Clearing the text keeps search
  /// open and focused, with no server results, as Google Messages does:
  /// the phone shows the recent people again, and a wide layout lists every
  /// chat. Only [cancelSearch] (the close button, back or Escape) ends it.
  void onSearchEnter(String text, {bool globalSearch = true}) {
    _coolDown?.cancel();
    if (text.isEmpty) {
      setState(() {
        isSearchMode = true;
        roomSearchResult = userSearchResult = null;
        isSearching = false;
      });
      return;
    }

    setState(() {
      isSearchMode = true;
    });
    if (globalSearch) {
      _coolDown = Timer(const Duration(milliseconds: 500), _search);
    }
  }

  void openNavrail() {
    setState(() {
      AppSettings.displayNavigationRail.setItem(
        !AppSettings.displayNavigationRail.value,
      );
    });
  }

  void startSearch() {
    setState(() {
      isSearchMode = true;
      // Set here rather than when search ends, so the field keeps showing
      // the scope while it folds away.
      searchScope = SearchScope.all;
    });
    searchFocusNode.requestFocus();
    _coolDown?.cancel();
    _coolDown = Timer(const Duration(milliseconds: 500), _search);
  }

  void cancelSearch({bool unfocus = true}) {
    setState(() {
      searchController.clear();
      isSearchMode = false;
      roomSearchResult = userSearchResult = null;
      isSearching = false;
    });
    if (unfocus) searchFocusNode.unfocus();
  }

  BoxConstraints? snappingSheetContainerSize;

  final ScrollController scrollController = ScrollController();

  /// The list's scroll view for each account, so a different account starts
  /// from fresh tile state. Global, so the view moves when a change of
  /// layout wraps it in a scrollbar or unwraps it: a view built anew
  /// attaches to [scrollController] while the old one is still attached,
  /// and [ScrollController.position] fails until the old one is gone.
  final _scrollViewKeys = <String?, GlobalKey>{};

  GlobalKey scrollViewKey(Client client) => _scrollViewKeys.putIfAbsent(
    client.userID,
    () => GlobalKey(debugLabel: 'chat list of ${client.userID}'),
  );

  /// The content of the phone's header, kept through the rebuild of the bar
  /// that pins it while searching.
  final GlobalKey phoneTitleKey = GlobalKey(debugLabel: 'phone title');

  /// Marks the bar at the top of the list, so what sits below it can find
  /// how much of it is on screen.
  final GlobalKey headerKey = GlobalKey(debugLabel: 'chat list header');

  /// The chats the list currently shows below the pins, in order, and
  /// whether the pinned row is shown above them.
  final listedRooms = ValueNotifier<({List<Room> rooms, bool pins})>((
    rooms: const [],
    pins: false,
  ));
  final ValueNotifier<bool> scrolledToTop = ValueNotifier(true);

  final StreamController<Client> _clientStream = StreamController.broadcast();

  Stream<Client> get clientStream => _clientStream.stream;

  void addAccountAction() => context.go('/rooms/settings/addaccount');

  void _onScroll() {
    final newScrolledToTop = scrollController.position.pixels <= 0;
    if (newScrolledToTop != scrolledToTop.value) {
      scrolledToTop.value = newScrolledToTop;
    }
  }

  Future<void> editSpace(BuildContext context, String spaceId) async {
    await Matrix.of(context).client.getRoomById(spaceId)!.postLoad();
    if (!context.mounted) return;
    context.push('/rooms/$spaceId/details');
  }

  // Needs to match GroupsSpacesEntry for 'separate group' checking.
  List<Room> get spaces =>
      Matrix.of(context).client.rooms.where((r) => r.isSpace).toList();

  String? get activeChat => widget.activeChat;

  /// Counts the changes that can alter what every chat tile shows: every
  /// setState of this controller, and every sync with account data or
  /// to-device events (see [noteRoomSync]). A sync that touches only some
  /// rooms marks just those rooms, in [_roomSyncs].
  ///
  /// The router hands this page a new [ChatList] whenever the location
  /// changes, for example when a chat is closed, and that rebuilds the whole
  /// list. The header and the tiles built since the last change are handed
  /// back as the same widget instances, which the framework skips, so such a
  /// rebuild only redoes the tiles whose active state changed. They still
  /// rebuild on their own when an inherited widget they read changes.
  int _viewGeneration = 0;

  @override
  void setState(VoidCallback fn) {
    _viewGeneration++;
    super.setState(fn);
    titleBarSearch?.listChanged();
  }

  /// Counts the syncs that touched a room, for the header, which is built
  /// again after each of them.
  int _roomUpdates = 0;

  /// Called before the chat list rebuilds for a sync that touched the rooms,
  /// so the header is built again with the new room data.
  void markRoomsUpdated() => _roomUpdates++;

  /// Numbers the syncs [noteRoomSync] has seen.
  int _syncSerial = 0;

  /// The serial of the last sync that could change any tile.
  int _globalSync = 0;

  /// The serial of the last sync that touched each room, by room ID.
  final Map<String, int> _roomSyncs = {};

  /// Records which rooms [sync] touched, for every sync that touches one,
  /// so that the next rebuild builds again only the tiles showing them.
  ///
  /// Account data (direct chats, push rules, merged contacts) and to-device
  /// events (room keys, which decrypt a newest message) can change any
  /// tile, as can a change to a space, whose name and avatar tiles show in
  /// their badges. Those count for every tile.
  void noteRoomSync(SyncUpdate sync) {
    if (!mounted) return;
    final serial = ++_syncSerial;
    if ((sync.accountData?.isNotEmpty ?? false) ||
        (sync.toDevice?.isNotEmpty ?? false)) {
      _globalSync = serial;
    }
    final rooms = sync.rooms;
    for (final id in [
      ...?rooms?.join?.keys,
      ...?rooms?.invite?.keys,
      ...?rooms?.knock?.keys,
      ...?rooms?.leave?.keys,
    ]) {
      _roomSyncs[id] = serial;
      final room = Matrix.of(context).client.getRoomById(id);
      if (room == null || room.isSpace) _globalSync = serial;
    }
  }

  /// The serial of the newest sync that can have changed the tile of [room]
  /// below [space], standing for [contact] when given.
  int _tileSync(Room room, Room? space, MergedContact? contact) {
    var newest = _globalSync;
    for (final id in [
      room.id,
      ?space?.id,
      ...?contact?.rooms.map((room) => room.id),
    ]) {
      final serial = _roomSyncs[id];
      if (serial != null && serial > newest) newest = serial;
    }
    return newest;
  }

  /// What a tile for [room] below [space], standing for [contact] when
  /// given, shows beyond its own fields: the view, the syncs touching its
  /// rooms and the merged contacts. While it stays equal, a tile built
  /// earlier can be handed back as is.
  Object tileRevision(Room room, Room? space, MergedContact? contact) => (
    _viewGeneration,
    _tileSync(room, space, contact),
    MergedContactsStore.forClient(room.client).revision.value,
  );

  (int, int, Widget?)? _header;

  /// The list's app bar: the search header, or the selection bar while
  /// chats are selected. Null under the title bar, which holds the search
  /// field, and where a selection floats in a toolbar instead (see
  /// [ChatListSelectionToolbar]).
  Widget? get header {
    final cached = _header;
    if (cached != null &&
        cached.$1 == _viewGeneration &&
        cached.$2 == _roomUpdates) {
      return cached.$3;
    }
    final header = titleBarSearch != null
        ? null
        : selectionMode
        ? RoomUpdatesBuilder(
            client: Matrix.of(context).client,
            builder: (context) => ChatListSelectionBar(controller: this),
          )
        : ChatListHeader(controller: this);
    _header = (_viewGeneration, _roomUpdates, header);
    return header;
  }

  /// Built tiles, reused while nothing they show has changed: the view,
  /// the syncs touching its rooms (see [_tileSync]), merged contacts, the
  /// room and its space, whether it is the open chat, whether network
  /// badges are shown, and the search text marked in the name.
  final Map<
    String,
    (int, int, int, Room, Room?, bool, bool, String?, ChatListItem)
  >
  _tiles = {};

  /// The rows built around tiles, by room ID, with the tile and the
  /// localizations each was built with.
  final Map<String, (ChatListItem, L10n, Widget)> _rows = {};

  /// The list row [build] makes around [tile], the tile of [room]: handed
  /// back as built before while the tile is the same one, as the swipe
  /// actions a row adds show the same chat state the tile does. A change of
  /// the swipe settings rebuilds the row from inside it.
  Widget chatListRow(Room room, ChatListItem tile, Widget Function() build) {
    final l10n = L10n.of(context);
    final cached = _rows[room.id];
    if (cached != null &&
        identical(cached.$1, tile) &&
        identical(cached.$2, l10n)) {
      return cached.$3;
    }
    final row = build();
    _rows[room.id] = (tile, l10n, row);
    return row;
  }

  /// The chat list tile for [room], shown below [space] when it has one.
  /// A room standing for a merged contact gets the contact's tile, with a
  /// badge for each of its rooms' spaces found in [spaces]. The search text
  /// [highlight] is marked where the name contains it.
  ChatListItem chatListTile(
    Room room,
    Room? space, {
    Map<String, Room> spaces = const {},
    String? highlight,
  }) {
    final contact = mergedContactFor(room);
    final active = contact == null
        ? activeChat == room.id
        : isMergedContactActive(contact, activeChat);
    final mergedRevision = MergedContactsStore.forClient(
      room.client,
    ).revision.value;
    final badges = AppSettings.chatListNetworkBadges.value;
    final tileSync = _tileSync(room, space, contact);
    final cached = _tiles[room.id];
    if (cached != null &&
        cached.$1 == _viewGeneration &&
        cached.$2 == tileSync &&
        cached.$3 == mergedRevision &&
        identical(cached.$4, room) &&
        identical(cached.$5, space) &&
        cached.$6 == active &&
        cached.$7 == badges &&
        cached.$8 == highlight) {
      return cached.$9;
    }
    final tile = ChatListItem(
      room,
      space: space,
      contact: contact,
      networks: contact == null ? const [] : contact.networks(spaces),
      key: ValueKey(room.id),
      onTap: () => onListedChatTap(room),
      // A right-click (which brings a position) opens the chat's menu, unless
      // chats are being selected, when it picks this one too.
      onLongPress: (context, [position]) => position != null && !selectionMode
          ? showChatContextMenu(this, room, position)
          : toggleSelection(room),
      // A firm press on the row peeks at the chat, unless chats are being
      // selected, when a long press picks it (and a firm press is not told
      // apart from it).
      canPeek: () => !selectionMode,
      onPeek: (context, pointer, position) => showChatPeek(
        this,
        room,
        context,
        pointer: pointer,
        pointerPosition: position,
      ),
      activeChat: active,
      selected: isSelected(room),
      highlight: highlight,
    );
    _tiles[room.id] = (
      _viewGeneration,
      tileSync,
      mergedRevision,
      room,
      space,
      active,
      badges,
      highlight,
      tile,
    );
    return tile;
  }

  /// Opens the target of a matrix.to link the app was started with: the chat
  /// of a joined room or of a user, else the join, profile and lookup flows
  /// that tapping the link in a message opens.
  Future<void> _openMatrixToLink(String link) async {
    final client = Matrix.of(context).client;
    final route = matrixToRoute(
      link,
      roomIdOf: (id) =>
          (id.startsWith('#')
                  ? client.getRoomByAlias(id)
                  : client.getRoomById(id))
              ?.id,
      directChatOf: client.getDirectChatFromUserId,
    );
    if (route != null) {
      context.go(route);
      return;
    }
    await UrlLauncher(context, link).launchUrl();
  }

  Future<void> _processIncomingSharedMedia(List<SharedMediaFile> files) async {
    // Links the app opens itself are not shared content: deep links, matrix:
    // links (matrix.to ones are opened below), and the address a
    // notification bubble starts with (one per conversation, see
    // bubbleActivity in third_party/flutter_local_notifications), which the
    // plugin reports as shared text because it reads every VIEW intent's
    // data.
    files.removeWhere(
      (file) =>
          file.path.startsWith(AppConfig.deepLinkPrefix) ||
          const {
            'matrix',
            'fluffychat-bubble',
          }.contains(Uri.tryParse(file.path)?.scheme),
    );
    if (files.isEmpty) return;

    final incoming = incomingMediaItems(files);
    if (incoming.hadUnreadable) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(L10n.of(context).couldntOpenSharedFile)),
      );
    }
    if (incoming.matrixLinks.isNotEmpty) {
      await _openMatrixToLink(incoming.matrixLinks.first);
      if (!mounted) return;
    }
    final items = incoming.items;
    if (items.isEmpty) return;

    // A chat picked in the system's share sheet skips the To field.
    final shortcutId = await AndroidDirectShare.takeTargetShortcutId();
    if (!mounted) return;
    final client = Matrix.of(context).client;
    final store = MergedContactsStore.forClient(client);
    final targetRoute = shortcutId == null
        ? null
        : shareTargetRoute(
            shortcutId,
            hasRoom: (roomId) => client.getRoomById(roomId) != null,
            hasContact: (contactId) => store.contactById(contactId) != null,
            contactIdOf: (roomId) => store.contactForRoom(roomId)?.id,
          );
    final share = SharedDraft(items, fromShareIntent: true);
    if (ShareSheetPage.opensInApp) {
      await _shareInSheet(share, shortcutId);
      return;
    }
    // The chat a Direct Share picked opens with the share staged; else the
    // compose screen does, for the user to say who it goes to.
    context.go(targetRoute ?? '/rooms/newprivatechat', extra: share);
  }

  /// Whether the share sheet is up, which a second share leaves as it is.
  bool _shareSheetShowing = false;

  /// Shows the share sheet for [share] over the page the app is on, with
  /// the conversation [target] in the To field when one was picked.
  Future<void> _shareInSheet(SharedDraft share, String? target) async {
    if (_shareSheetShowing) return;
    _shareSheetShowing = true;
    try {
      await ShareSheetPage.presentInApp(
        context,
        share,
        target: target,
        openChat: (route) {
          if (mounted) context.go(route);
        },
      );
    } finally {
      _shareSheetShowing = false;
    }
  }

  void _initReceiveSharingIntent() {
    // Shares come through the plugin on Android, and from the share
    // extension on iOS and macOS; Windows hands them over through
    // WindowsActivation.
    if (!PlatformInfos.isAndroid && !ShareSheetPage.receivesFromExtension) {
      return;
    }

    // On Android shares go to the share sheet over the app that shared.
    _intentFileStreamSubscription = listenForSharedMedia(
      _processIncomingSharedMedia,
      when: () => !ShareSheet.active.value,
    );

    if (PlatformInfos.isAndroid) {
      final shortcuts = FlutterShortcuts();
      shortcuts.initialize().then(
        (_) => shortcuts.listenAction((action) {
          if (!mounted) return;
          UrlLauncher(context, action).launchUrl();
        }),
      );
    }
  }

  StreamSubscription? _onRoomTagUpdate;

  /// Rebuilds the list when a quick action changes a chat or puts it back
  /// (see [Optimistic]): its tiles are otherwise handed back unchanged until
  /// a sync touches them.
  StreamSubscription<void>? _quickActions;

  @override
  void didUpdateWidget(covariant ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeSpace != null &&
        widget.activeSpace != oldWidget.activeSpace) {
      setActiveSpace(widget.activeSpace!);
    }
  }

  /// The chat a phone's search opened, as the path of its page, while that
  /// page covers the list.
  List<String>? _openedFromSearch;

  /// Whether the search closes at once rather than folding away, as it does
  /// behind a chat opened from it. Read by the header and the list while
  /// they rebuild for the closed search.
  bool get closesSearchInstantly => _closesSearchInstantly;
  bool _closesSearchInstantly = false;

  /// A chat opened from the phone's search closes the search behind it:
  /// going back lands on the normal list, scrolled to that chat, without
  /// the field or the keyboard. The search closes as the list is uncovered,
  /// in the frame before it shows. Beside the chat in a wide window the
  /// list stays as it was.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    if (!current) {
      final path = GoRouter.of(
        context,
      ).routerDelegate.currentConfiguration.uri.pathSegments;
      // Only a page of its own: a menu or dialog over the list, such as
      // the Search in menu, leaves the location as it was.
      if (isSearchMode &&
          !FluffyThemes.isColumnMode(context) &&
          path.length >= 2) {
        _openedFromSearch = path;
      }
      return;
    }
    final opened = _openedFromSearch;
    _openedFromSearch = null;
    if (opened == null || !isSearchMode) return;
    searchScope = SearchScope.all;
    _closesSearchInstantly = true;
    cancelSearch();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _closesSearchInstantly = false;
      // After the frame's other callbacks, one of which hands the rows of
      // the normal list to listedRooms.
      scheduleMicrotask(() => _scrollToOpened(opened));
    });
  }

  /// Scrolls the list so that the chat at [path] (`rooms/<id>` or
  /// `rooms/contact/<id>`) is a third of the way down the screen, or to the
  /// top when it is pinned or not listed.
  void _scrollToOpened(List<String> path) {
    if (!mounted || !scrollController.hasClients) return;
    final client = Matrix.of(context).client;
    final contactId = path.length >= 3 && path[1] == 'contact' ? path[2] : null;
    final roomId = contactId == null && path.length >= 2 ? path[1] : null;
    bool opened(Room room) {
      final contact = mergedContactFor(room);
      if (contactId != null) return contact?.id == contactId;
      return room.id == roomId ||
          (contact?.rooms.any((room) => room.id == roomId) ?? false);
    }

    var target = 0.0;
    final room = roomId == null ? null : client.getRoomById(roomId);
    final pinned = room != null && listedChatIsPinned(room);
    if (!pinned) {
      for (final row in listedRowPositions(context, this)) {
        if (!opened(row.room)) continue;
        final position = scrollController.position;
        target = (row.top - position.viewportDimension / 3).clamp(
          0.0,
          position.maxScrollExtent,
        );
        break;
      }
    }
    scrollController.jumpTo(target);
  }

  @override
  void initState() {
    titleBarSearch = TitleBarSearch.maybeOf(context)?..register(this);
    FirmPress.instance.ensureInitialized().ignore();
    _initReceiveSharingIntent();

    scrollController.addListener(_onScroll);
    HardwareKeyboard.instance.addHandler(_onKey);
    _quickActions = Optimistic.changes.listen((_) => chatsChanged());
    _waitForFirstSync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.activeSpace != null) {
        setActiveSpace(widget.activeSpace!);
      }
      if (mounted) {
        searchServer = Matrix.of(
          context,
        ).store.getString(_serverStoreNamespace);
        Matrix.of(context).backgroundPush?.setupPush(context);
        UpdatePrompt.checkAtStart(context);
        // matrix: links Windows opened Seam with, and what its share sheet
        // handed Seam, now and later.
        if (PlatformInfos.isWindows) {
          WindowsActivation.attach(_openMatrixToLink);
          WindowsActivation.attachShares(_processIncomingSharedMedia);
        }
      }

      // Workaround for system UI overlay style not applied on app start
      SystemChrome.setSystemUIOverlayStyle(
        Theme.of(context).appBarTheme.systemOverlayStyle!,
      );
    });

    _updateRoomTags();
    _onRoomTagUpdate = Matrix.of(context).client.onSync.stream
        .where(
          (syncUpdate) =>
              syncUpdate.rooms?.join?.values.any(
                (roomUpdate) =>
                    roomUpdate.accountData?.any(
                      (accountData) => accountData.type == 'm.tag',
                    ) ??
                    false,
              ) ??
              false,
        )
        .listen(_updateRoomTags);

    if (roomTags.containsKey(AppSettings.chatFilter.value)) {
      activeFilter = ActiveFilter.tag;
      activeTag = AppSettings.chatFilter.value;
    } else {
      activeFilter =
          ActiveFilter.values.singleWhereOrNull(
            (filter) => AppSettings.chatFilter.value == filter.name,
          ) ??
          ActiveFilter.allChats;
    }

    _processPushHelperCrashReport();

    super.initState();
  }

  @override
  void dispose() {
    WindowsActivation.detach(_openMatrixToLink);
    WindowsActivation.detachShares(_processIncomingSharedMedia);
    _intentDataStreamSubscription?.cancel();
    _intentFileStreamSubscription?.cancel();
    _onRoomTagUpdate?.cancel();
    _quickActions?.cancel();
    _unwatchMergedContacts();
    _watchedCategorizer?.removeListener(_onCategoriesChanged);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _firstClickTimer?.cancel();
    // A search still waiting for typing to pause would run without a page.
    _coolDown?.cancel();
    scrollController.removeListener(_onScroll);
    final titleBarSearch = this.titleBarSearch;
    if (titleBarSearch == null) {
      searchController.dispose();
      searchFocusNode.dispose();
    } else {
      titleBarSearch.unregister(this);
    }
    scrollController.dispose();
    scrolledToTop.dispose();
    _clientStream.close();
    super.dispose();
  }

  void _processPushHelperCrashReport() {
    if (AppSettings.autoSendErrorReports.value != true) return;
    final store = Matrix.of(context).store;
    final report = store.getStringList(AppConfig.pushHelperCrashReportKey);
    if (report == null) return;
    store.remove(AppConfig.pushHelperCrashReportKey);
    ErrorReporter(
      context,
      'Push Helper has been crashed',
    ).onErrorCallback(report.first, StackTrace.fromString(report.last));
  }

  Map<String, int> roomTags = {};

  void _updateRoomTags([_]) {
    roomTags.clear();
    for (final room in Matrix.of(context).client.rooms) {
      for (final tag in room.tags.keys) {
        if (tag.startsWith('u.')) roomTags[tag] = (roomTags[tag] ?? 0) + 1;
      }
    }
    setState(() {
      if (activeTag != null && !roomTags.keys.contains(activeTag)) {
        activeTag = null;
        activeFilter = ActiveFilter.allChats;
      }
    });
  }

  /// The chats [markAllAsRead] would mark: every unread joined chat of the
  /// active account, or only those of [space] and the spaces in it.
  List<Room> unreadChats([Room? space]) {
    final client = Matrix.of(context).client;
    final among = space == null ? null : roomIdsInSpace(client, space);
    return client.rooms
        .where(
          (room) =>
              room.membership == Membership.join &&
              (room.isUnread || room.markedUnread) &&
              (among == null || among.contains(room.id)),
        )
        .toList();
  }

  /// Marks every unread chat of the active account read, or those of
  /// [space] only: at once, sending behind (see [QuickActions]).
  Future<void> markAllAsRead([Room? space]) async {
    final rooms = unreadChats(space);
    if (rooms.isEmpty) return;
    await reportQuickActions(
      ScaffoldMessenger.of(context),
      L10n.of(context).couldntMarkRead,
      [for (final room in rooms) room.markReadQuickly()],
    );
  }

  /// Marks every unread chat listed in [category] read, as
  /// [markAllAsRead] does.
  Future<void> markCategoryRead(ChatCategory category) async {
    final rooms = unreadChats()
        .where((room) => categoryOf(room) == category)
        .toList();
    if (rooms.isEmpty) return;
    await reportQuickActions(
      ScaffoldMessenger.of(context),
      L10n.of(context).couldntMarkRead,
      [for (final room in rooms) room.markReadQuickly()],
    );
  }

  /// Takes [space] off the rail (see [AppSettings.railHiddenSpaces]),
  /// leaving it first if it is the one open.
  Future<void> hideFromRail(Room space) async {
    await AppSettings.railHiddenSpaces.setItem([
      ...AppSettings.railHiddenSpaces.value.where((id) => id != space.id),
      space.id,
    ]);
    if (!mounted) return;
    if (activeSpaceId == space.id) {
      clearActiveSpace();
    } else {
      setState(() {});
    }
  }

  /// Resumes notifications when snoozed, and otherwise asks for how long to
  /// snooze them.
  Future<void> toggleNotificationSnooze() async {
    final l10n = L10n.of(context);
    if (notificationsSnoozedUntil != null) {
      await snoozeNotificationsUntil(null);
      return;
    }
    final now = DateTime.now();
    final until = await showModalActionPopup<DateTime>(
      context: context,
      title: l10n.snoozeNotifications,
      actions: [
        AdaptiveModalAction(
          value: now.add(const Duration(hours: 1)),
          label: l10n.snoozeForOneHour,
        ),
        AdaptiveModalAction(
          value: now.add(const Duration(hours: 8)),
          label: l10n.snoozeForEightHours,
        ),
        AdaptiveModalAction(
          value: nextMorning,
          label: l10n.snoozeUntilTomorrow,
        ),
      ],
    );
    if (until == null || !mounted) return;
    await snoozeNotificationsUntil(until);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n.notificationsSnoozedUntil(
            DateFormat.MMMd().add_jm().format(until),
          ),
        ),
      ),
    );
  }

  Future<void> setStatus() async {
    final l10n = L10n.of(context);
    final client = Matrix.of(context).client;
    final currentPresence = await client.fetchCurrentPresence(client.userID!);
    if (!mounted) return;
    final input = await showTextInputDialog(
      useRootNavigator: false,
      context: context,
      title: l10n.setStatus,
      message: l10n.leaveEmptyToClearStatus,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      hintText: l10n.statusExampleMessage,
      maxLines: 6,
      minLines: 1,
      maxLength: 255,
      initialText: currentPresence.statusMsg,
    );
    if (input == null) return;
    if (!mounted) return;
    // Shown at once, as the server will tell everyone, and sent behind.
    // The SDK's presence cache is where the screens read the user's own.
    final me = client.userID!;
    final presence = OnlineStatus.ownPresence(null) ?? PresenceType.online;
    await reportQuickActions(
      ScaffoldMessenger.of(context),
      l10n.couldntSetStatus,
      [
        Optimistic.apply<CachedPresence>(
          key: '${identityHashCode(client)}|status',
          read: () => currentPresence,
          write: (shown) {
            // ignore: deprecated_member_use
            client.presences[me] = shown;
            client.onPresenceChanged.add(shown);
          },
          value: CachedPresence.fromJson({
            ...currentPresence.toJson(),
            'user_id': me,
            'presence': presence.name,
            'status_msg': input,
          }),
          send: (_) => client.setPresence(me, presence, statusMsg: input),
        ),
      ],
    );
  }

  bool waitForFirstSync = false;

  Future<void> _waitForFirstSync() async {
    final router = GoRouter.of(context);
    final client = Matrix.of(context).client;
    await client.roomsLoading;
    await client.accountDataLoading;
    await client.userDeviceKeysLoading;
    if (client.prevBatch == null) {
      await client.onSyncStatus.stream.firstWhere(
        (status) => status.status == SyncStatus.finished,
      );

      if (!mounted) return;
      setState(() {
        waitForFirstSync = true;
      });
    }
    if (!mounted) return;
    setState(() {
      waitForFirstSync = true;
    });

    // What's new after an update waits for the list to be ready, and for a
    // start the user made rather than one a notification, link or share
    // made.
    WhatsNew.checkAtStart(context);

    // Other sessions being unverified is not something this install can act
    // on, so only its own device is checked.
    final thisDevice =
        client.userDeviceKeys[client.userID!]?.deviceKeys[client.deviceID];
    if (thisDevice != null && !thisDevice.verified && !thisDevice.blocked) {
      late final ScaffoldFeatureController controller;
      final theme = Theme.of(context);
      controller = ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 15),
          // A snack bar with an action stays until dismissed unless told.
          persist: false,
          showCloseIcon: true,
          backgroundColor: theme.colorScheme.errorContainer,
          closeIconColor: theme.colorScheme.onErrorContainer,
          content: Text(
            L10n.of(context).thisDeviceIsNotVerified,
            style: TextStyle(color: theme.colorScheme.onErrorContainer),
          ),
          action: SnackBarAction(
            onPressed: () {
              controller.close();
              router.go('/rooms/settings/devices');
            },
            textColor: theme.colorScheme.onErrorContainer,
            label: L10n.of(context).settings,
          ),
        ),
      );
    }
  }

  void setActiveFilter(ActiveFilter filter, String? tag) {
    if (filter == ActiveFilter.tag && tag == null) {
      throw ('Must set a tag when setting filter to tags!');
    }
    setState(() {
      activeTag = tag;
      activeFilter = filter;
    });
    AppSettings.chatFilter.setItem(
      filter == ActiveFilter.tag ? tag! : filter.name,
    );
  }

  void setActiveClient(Client client) {
    context.go('/rooms');
    setState(() {
      activeFilter = ActiveFilter.allChats;
      _activeSpaceId = null;
      Matrix.of(context).setActiveClient(client);
    });
    _clientStream.add(client);
  }

  void setActiveBundle(String bundle) {
    context.go('/rooms');
    setState(() {
      _activeSpaceId = null;
      Matrix.of(context).activeBundle = bundle;
      if (!Matrix.of(
        context,
      ).currentBundle!.any((client) => client == Matrix.of(context).client)) {
        Matrix.of(
          context,
        ).setActiveClient(Matrix.of(context).currentBundle!.first);
      }
    });
  }

  Future<void> editBundlesForAccount(
    String? userId,
    String? activeBundle,
  ) async {
    final l10n = L10n.of(context);
    final client = Matrix.of(
      context,
    ).widget.clients[Matrix.of(context).getClientIndexByMatrixId(userId!)];
    final action = await showModalActionPopup<EditBundleAction>(
      context: context,
      title: L10n.of(context).editBundlesForAccount,
      cancelLabel: L10n.of(context).cancel,
      actions: [
        AdaptiveModalAction(
          value: EditBundleAction.addToBundle,
          label: L10n.of(context).addToBundle,
        ),
        if (activeBundle != client.userID)
          AdaptiveModalAction(
            value: EditBundleAction.removeFromBundle,
            label: L10n.of(context).removeFromBundle,
          ),
      ],
    );
    if (action == null) return;
    switch (action) {
      case EditBundleAction.addToBundle:
        if (!mounted) return;
        final bundle = await showTextInputDialog(
          context: context,
          title: l10n.bundleName,
          hintText: l10n.bundleName,
        );
        if (bundle == null || bundle.isEmpty || bundle.isEmpty) return;
        if (!mounted) return;
        await showFutureLoadingDialog(
          context: context,
          future: () => client.setAccountBundle(bundle),
        );
        break;
      case EditBundleAction.removeFromBundle:
        if (!mounted) return;
        await showFutureLoadingDialog(
          context: context,
          future: () => client.removeFromAccountBundle(activeBundle!),
        );
    }
  }

  bool get displayBundles =>
      Matrix.of(context).hasComplexBundles &&
      Matrix.of(context).accountBundles.keys.length > 1;

  String? get secureActiveBundle {
    if (Matrix.of(context).activeBundle == null ||
        !Matrix.of(
          context,
        ).accountBundles.keys.contains(Matrix.of(context).activeBundle)) {
      return Matrix.of(context).accountBundles.keys.first;
    }
    return Matrix.of(context).activeBundle;
  }

  void resetActiveBundle() {
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      setState(() {
        Matrix.of(context).activeBundle = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) => ChatListView(this);

  Future<void> dehydrate() => Matrix.of(context).dehydrateAction(context);
}

enum EditBundleAction { addToBundle, removeFromBundle }
