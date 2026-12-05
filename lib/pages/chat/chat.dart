// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:emoji_picker_flutter/locales/default_emoji_set_locale.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat_details_network_sheet.dart';
import 'package:fluffychat/pages/chat/chat_view.dart';
import 'package:fluffychat/pages/chat/effects/message_effect_picker.dart'
    as effects;
import 'package:fluffychat/pages/chat/event_info_dialog.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/reactors_sheet.dart';
import 'package:fluffychat/pages/chat/failed_send_sheet.dart';
import 'package:fluffychat/pages/chat/input_bar.dart';
import 'package:fluffychat/pages/chat/mention_controller.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/pages/chat/start_poll_bottom_sheet.dart';
import 'package:fluffychat/pages/chat/trust_user_key_dialog.dart';
import 'package:fluffychat/pages/chat/utils/web_file_to_x_file.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/android_direct_share.dart';
import 'package:fluffychat/utils/bridge_send_status.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/clipboard_gif.dart';
import 'package:fluffychat/utils/combined_camera.dart';
import 'package:fluffychat/utils/composer_enter.dart';
import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/embedded_photo_picker.dart';
import 'package:fluffychat/utils/emoticons.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/failed_send.dart';
import 'package:fluffychat/utils/feedback_cues.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/forward_content.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/merged_timeline.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/merged_contacts/same_member.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/ogg_opus_remuxer.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:fluffychat/utils/pasted_file_type.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/utils/read_up_to.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/room_unread.dart';
import 'package:fluffychat/utils/scheduled_messages.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:fluffychat/utils/send_warning/inbound.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:fluffychat/utils/send_warning/send_choices.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/unread_start.dart';
import 'package:fluffychat/utils/windows_clipboard.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/chat_windows_host.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:universal_html/universal_html.dart' as web;

import '../../utils/account_bundles.dart';
import '../../utils/localized_exception_extension.dart';
import '../../utils/stream_extension.dart';
import 'send_location_dialog.dart';

/// How a chat shows inside the share sheet ([ChatPage.sheet]) instead of as
/// a page: under the sheet's own header, which takes the chat's network
/// switcher, with no app bar. Whatever is sent from it is the share: as it
/// starts going out the sheet is told, and it puts Seam behind the app that
/// shared while files go on uploading.
class ChatInSheet {
  /// The sheet's header, given the chat's network switcher to show in it.
  final Widget Function(BuildContext context, Widget networkSwitcher) header;

  /// Called as the message starts going out, with the room it goes to and
  /// the chat's name.
  final void Function(Room target, String name) onShareSent;

  /// Called when the chat leaves the sheet with nothing sent, with the text
  /// and files its composer held, for whatever takes its place.
  final void Function(String text, List<XFile> files)? onLeave;

  const ChatInSheet({
    required this.header,
    required this.onShareSent,
    this.onLeave,
  });
}

class ChatPage extends StatelessWidget {
  final String roomId;

  /// Shared files and text staged in the composer when the page opens.
  final SharedDraft? share;
  final String? eventId;
  final Timeline? timeline;

  /// Set to show a merged contact: all of its rooms in one timeline. Then
  /// [roomId] is unused.
  final String? contactId;

  /// The room [eventId] is in, when known, so a merged timeline opens it
  /// there without asking each room.
  final String? eventRoomId;

  /// Set when the chat shows inside the share sheet.
  final ChatInSheet? sheet;

  const ChatPage({
    super.key,
    required this.roomId,
    this.eventId,
    this.share,
    this.timeline,
    this.contactId,
    this.eventRoomId,
    this.sheet,
  });

  @override
  Widget build(BuildContext context) {
    final page = _buildPage(context);
    // On desktop a chat looks the same wherever it shows. Beside the chat
    // list (TwoColumnLayout) and in a chat window (ChatWindowPane) it takes
    // the pane's theme, and on its own in a main window too narrow for two
    // columns it takes it here. The theme is the same there, so the Theme
    // is always in the tree and a change of layout does not rebuild the
    // chat below it.
    if (!PlatformInfos.isDesktop || sheet != null) return page;
    return Theme(
      data: FluffyThemes.cardPaneTheme(Theme.of(context)),
      child: page,
    );
  }

  Widget _buildPage(BuildContext context) {
    final contactId = this.contactId;
    if (contactId != null) return _buildMerged(context, contactId);
    final room =
        timeline?.room ?? Matrix.of(context).client.getRoomById(roomId);
    if (room == null) {
      return Scaffold(
        appBar: AppBar(title: Text(L10n.of(context).oopsSomethingWentWrong)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(L10n.of(context).youAreNoLongerParticipatingInThisChat),
          ),
        ),
      );
    }

    return ChatPageWithRoom(
      key: Key('chat_page_${roomId}_$eventId'),
      room: room,
      share: share,
      eventId: eventId,
      timeline: timeline,
      sheet: sheet,
    );
  }

  Widget _buildMerged(BuildContext context, String contactId) {
    final client = Matrix.of(context).client;
    final store = MergedContactsStore.forClient(client);
    return ValueListenableBuilder(
      valueListenable: store.revision,
      builder: (context, _, _) {
        final entry = store.contactById(contactId);
        final contact = entry == null
            ? null
            : MergedContact.resolve(client, entry);
        if (contact == null) {
          // Until the first sync the contacts may not be known yet.
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: client.prevBatch == null
                  ? const CircularProgressIndicator.adaptive()
                  : Text(L10n.of(context).contactWasUnmerged),
            ),
          );
        }
        return ChatPageWithRoom(
          // The page stays the same while the contact's default network
          // changes, which only changes widget.room.
          key: Key('chat_page_contact_${contactId}_$eventId'),
          room: contact.sendViaRoom,
          contactId: contactId,
          share: share,
          eventId: eventId,
          eventRoomId: eventRoomId,
          sheet: sheet,
        );
      },
    );
  }
}

class ChatPageWithRoom extends StatefulWidget {
  /// The room shown, or for a merged contact its default room.
  final Room room;
  final SharedDraft? share;
  final String? eventId;
  final Timeline? timeline;

  /// Set when this shows a merged contact (see [ChatPage.contactId]).
  final String? contactId;
  final String? eventRoomId;

  /// Set when the chat shows inside the share sheet (see [ChatPage.sheet]).
  final ChatInSheet? sheet;

  const ChatPageWithRoom({
    super.key,
    required this.room,
    this.share,
    this.eventId,
    this.timeline,
    this.contactId,
    this.eventRoomId,
    this.sheet,
  });

  @override
  ChatController createState() => ChatController();
}

class ChatController extends State<ChatPageWithRoom>
    with WidgetsBindingObserver {
  Room get room => isMerged
      ? mergedContact?.roomById(roomId) ?? widget.room
      : sendingClient.getRoomById(roomId) ?? widget.room;

  late Client sendingClient;

  Timeline? timeline;

  String? activeThreadId;

  late final Set<String> bigEmojis;

  /// The event the "new messages" line is drawn at, or empty for none. A
  /// merged contact's is only known once its timeline has loaded.
  String readMarkerEventId = '';

  /// The room new messages go to. For a merged contact that is the target
  /// network, which the send-via button and the contact's send mode change, so
  /// everything reading [room] (encryption, permissions, the composer)
  /// follows the target.
  String get roomId => isMerged ? sendRouter.newMessageRoomId : widget.room.id;

  /// Whether this screen shows a merged contact's rooms in one timeline.
  bool get isMerged => widget.contactId != null;

  (int, MergedContact?)? _mergedContact;

  /// The merged contact shown, or the one the shown room belongs to. Kept
  /// until the contacts change: [room] asks for it on every read, and
  /// resolving rooms walks the account's room list.
  MergedContact? get mergedContact {
    final client = widget.room.client;
    final revision = MergedContactsStore.forClient(client).revision.value;
    final cached = _mergedContact;
    if (cached != null && cached.$1 == revision) return cached.$2;
    final contactId = widget.contactId;
    final MergedContact? contact;
    if (contactId == null) {
      contact = MergedContact.ofRoom(client, widget.room.id);
    } else {
      final entry = MergedContactsStore.forClient(
        client,
      ).contactById(contactId);
      contact = entry == null ? null : MergedContact.resolve(client, entry);
    }
    _mergedContact = (revision, contact);
    return contact;
  }

  /// A network picked on the send-via button for the next message only.
  String? _oneOffRoomId;

  /// Decides where everything sent from this screen goes (see SendRouter).
  /// A single room sends everything new to itself. A merged contact sends
  /// to the one-off pick, else per its send mode.
  SendRouter get sendRouter {
    final contact = isMerged ? mergedContact : null;
    if (contact == null) return SendRouter.single(widget.room.id);
    return SendRouter.contact(
      contact.entry,
      lastReceivedRoomId: contact.lastReceivedRoom?.id,
      oneOffRoomId: _oneOffRoomId,
    );
  }

  /// Where drafts are kept: per contact for a merged contact, so the draft
  /// survives switching networks.
  String get _draftKey => isMerged
      ? 'draft_contact_${widget.contactId}'
      : 'draft_${widget.room.id}';

  /// A new message left the composer: a network picked for it was for that
  /// message only.
  void _afterNewMessage() {
    if (_oneOffRoomId != null) setState(() => _oneOffRoomId = null);
  }

  /// The room of the thread being shown, found from its root message.
  String? get activeThreadRoomId {
    final threadId = activeThreadId;
    if (threadId == null) return null;
    return timeline?.events
            .firstWhereOrNull((event) => event.eventId == threadId)
            ?.roomId ??
        room.id;
  }

  /// Where the composer sends, and whether that is locked to the network of
  /// a message being edited, replied to or answered in a thread.
  SendTarget get composerTarget => sendRouter.composerTarget(
    editRoomId: editEvent?.roomId,
    replyRoomId: replyEvent?.roomId,
    threadRoomId: activeThreadRoomId,
  );

  /// The room the composer's next message, attachment, voice message,
  /// sticker, location or poll goes to.
  Room get composerRoom => _resolveRoom(composerTarget.roomId);

  /// The room [action] on [event] goes to: always the event's own room.
  Room roomForEvent(Event event, SendAction action) {
    final roomId = sendRouter.route(action, eventRoomId: event.roomId);
    return roomId == event.room.id ? event.room : _resolveRoom(roomId);
  }

  Room _resolveRoom(String roomId) =>
      roomId == room.id ? room : sendingClient.getRoomById(roomId) ?? room;

  /// The room typing notifications were last sent to, so they stop there
  /// even when the composer's target has moved on.
  Room? _typingRoom;

  /// The send-via button picked [roomId] for the next message. A merged
  /// contact just changes the target; a single room shown on its own
  /// switches to the contact's other room.
  void pickSendViaRoom(String roomId) {
    if (isMerged) {
      setState(() => _oneOffRoomId = roomId);
      return;
    }
    context.go('/rooms/$roomId?single=1');
  }

  (int, String, List<MergedNetwork>)? _mergedNetworks;

  /// The networks of this chat's merged contact for the send-via button, or
  /// null when the chat is not merged. Kept until the contacts change, as
  /// finding each room's space walks every room of the account.
  List<MergedNetwork>? mergedNetworks(MatrixLocals locals) {
    final contact = mergedContact;
    if (contact == null) return null;
    final revision = MergedContactsStore.forClient(room.client).revision.value;
    final cached = _mergedNetworks;
    if (cached != null && cached.$1 == revision && cached.$2 == contact.id) {
      return cached.$3;
    }
    final networks = MergedNetwork.of(contact, locals);
    _mergedNetworks = (revision, contact.id, networks);
    return networks;
  }

  /// The merged contact's default network.
  String? get mergedDefaultRoomId => mergedContact?.sendViaRoom.id;

  /// Makes [roomId] the merged contact's default network.
  Future<void> setMergedSendVia(String roomId) async {
    final contact = mergedContact;
    if (contact == null) return;
    await MergedContactsStore.forClient(
      room.client,
    ).setSendVia(contact.id, roomId);
  }

  /// The key the send warnings keep this chat's choices under.
  String get _conversationKey => SendChoices.conversationKey(
    contactId: widget.contactId,
    roomId: widget.room.id,
  );

  /// The user picked [roomId], one of the merged contact's networks, in the
  /// network button or with the network warning's filled button: the next
  /// message goes out on it and it becomes the contact's default. For a
  /// one-to-one contact it also counts as chosen on purpose, which keeps
  /// the network warning quiet about it until the other person writes
  /// again (see [confirmSendTarget]).
  void switchNetwork(String roomId) {
    final contact = mergedContact;
    if (contact != null && !contact.isGroup) {
      SendChoices.recordNetwork(
        _conversationKey,
        roomId,
        lastInboundInMemory(
          contact.rooms,
          loaded: timeline?.events ?? const [],
        ),
      );
    }
    setMergedSendVia(roomId);
    pickSendViaRoom(roomId);
  }

  /// Asks the send warnings about a message the composer would send to
  /// [target] (see [confirmSendTarget]), and returns the room to send it
  /// to: [target], or the other person's network when the user switched to
  /// it. Null when nothing may be sent, and the composer keeps what it
  /// holds. An edit is never asked about. Only a new message in a merged
  /// one-to-one contact is asked about its network: an answer to a message
  /// goes out on that message's network, which no other can take.
  Future<Room?> askBeforeSending(Room target) async {
    if (editEvent != null) return target;
    final locals = MatrixLocals(L10n.of(context));
    final contact = isMerged ? mergedContact : null;
    final networks = contact == null || contact.isGroup || composerTarget.locked
        ? null
        : mergedNetworks(locals);
    final sendOn = await confirmSendTarget(
      context,
      target: target.id,
      name: contact?.displayName(locals) ?? target.chatDisplayname(locals),
      roomOf: (id) => id == target.id ? target : sendingClient.getRoomById(id),
      switchNetwork: switchNetwork,
      subject: contact == null || networks == null || networks.length < 2
          ? null
          : NetworkSubject(
              conversation: _conversationKey,
              name: contact.displayName(locals),
              networks: [
                for (final network in networks)
                  SendNetwork(
                    id: network.room.id,
                    room: network.room,
                    name: network.name,
                  ),
              ],
            ),
      loaded: timeline?.events ?? const [],
    );
    if (sendOn == null || !mounted) return null;
    return sendOn == target.id ? target : _resolveRoom(sendOn);
  }

  final AutoScrollController scrollController = AutoScrollController();

  late final FocusNode inputFocus;

  Timer? typingCoolDown;
  Timer? typingTimeout;
  bool currentlyTyping = false;
  bool dragging = false;

  final GlobalKey inputBarKey = GlobalKey();

  void onDragEntered(_) => setState(() => dragging = true);

  void onDragExited(_) => setState(() => dragging = false);

  Future<void> onDragDone(DropDoneDetails details) async {
    setState(() => dragging = false);
    if (details.files.isEmpty) return;

    addPendingAttachments(details.files);
  }

  bool get canSaveSelectedEvent =>
      actionEvents.length == 1 &&
      {
        MessageTypes.Video,
        MessageTypes.Image,
        MessageTypes.Sticker,
        MessageTypes.Audio,
        MessageTypes.File,
      }.contains(actionEvents.single.messageType);

  void saveSelectedEvent(BuildContext context) =>
      selectedEvents.single.saveFile(context);

  List<Event> selectedEvents = [];

  final Set<String> unfolded = {};

  Event? replyEvent;

  Event? editEvent;

  /// Whether the timeline is scrolled away from the newest message. Only
  /// the chat's Scaffold listens, for the scroll down button, so the flip
  /// at the start of a scroll does not rebuild the timeline.
  final ValueNotifier<bool> scrolledUp = ValueNotifier(false);

  bool get showScrollDownButton =>
      scrolledUp.value || timeline?.allowNewEvent == false;

  bool get selectMode => selectedEvents.isNotEmpty;

  final int _loadHistoryCount = 100;

  String pendingText = '';

  /// The mentions in [pendingText].
  List<ComposerMention> _pendingMentions = const [];

  bool showEmojiPicker = false;

  /// Whether the add button's attachment panel is open in place of the
  /// keyboard.
  bool showAttachmentPanel = false;

  /// Whether the add button opens a menu instead of the attachment panel:
  /// on desktop, and in a window wide enough for two columns, where there
  /// is no on-screen keyboard for the panel to stand in for.
  bool usesAttachMenu(BuildContext context) =>
      !PlatformInfos.isMobile || FluffyThemes.isColumnMode(context);

  /// Whether the homeserver can hold a message to send later, asked once
  /// when the chat opens. The add button's actions offer Schedule message
  /// only then.
  bool canSchedule = false;

  /// Files staged in the composer, sent ahead of the text on the next send.
  final List<XFile> pendingAttachments = [];

  /// Whether the staged files were picked to send at full quality.

  void addPendingAttachments(Iterable<XFile> files) {
    setState(() => pendingAttachments.addAll(files));
    _returnToKeyboard();
  }

  /// Takes the composer back to keyboard mode once media is staged: the
  /// attachment panel closes and the text field is focused, its cursor at
  /// the end of what is typed. Left alone while the emoji picker is open
  /// (it keeps its own behaviour), once another page is on top of the chat
  /// and while the app is in the background, where focus is not the
  /// chat's to take.
  void _returnToKeyboard() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || showEmojiPicker) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      if (showAttachmentPanel) setState(() => showAttachmentPanel = false);
      sendController.selection = TextSelection.collapsed(
        offset: sendController.text.length,
      );
      inputFocus.requestFocus();
    });
  }

  /// Runs [action] once the app is resumed: at once if it is (or has no
  /// state yet), else at the next resume within a second (a later one is
  /// the user coming back to the app, not the picker letting go of input).
  void _whenResumed(VoidCallback action) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == null || lifecycle == AppLifecycleState.resumed) {
      action();
      return;
    }
    late final AppLifecycleListener listener;
    final timeout = Timer(const Duration(seconds: 1), () => listener.dispose());
    listener = AppLifecycleListener(
      onResume: () {
        timeout.cancel();
        listener.dispose();
        if (mounted) action();
      },
    );
  }

  /// Gives the text field its focus back after a pick that came back with
  /// nothing, when it had it before the picker opened.
  void _restoreFocus(bool hadFocus) {
    if (hadFocus && mounted) inputFocus.requestFocus();
  }

  void removePendingAttachment(XFile file) {
    // A picked file still copying stops, and its partial copy goes.
    cancelStaged(file);
    setState(() => pendingAttachments.remove(file));
    // Unpicked in the panel's picker too, while it is open.
    if (file is PendingPickFile) {
      final key = file.pickerKey;
      if (key != null) unawaited(embeddedPicker.deselect([key]));
    }
  }

  /// Whether the attachment panel shows the embedded system photo picker
  /// ([EmbeddedPhotoPicker]), asked once when the chat opens; false again
  /// once the picker failed in this chat, so the panel falls back to its
  /// buttons.
  bool embeddedPickerSupported = false;

  /// Whether the attachment panel fills most of the screen, the embedded
  /// picker expanded in it.
  bool attachmentPanelExpanded = false;

  /// The panel's embedded picker: what it picks is staged at once, and what
  /// the user unpicks in it leaves the composer.
  late final embeddedPicker = EmbeddedPhotoPickerController(
    onGranted: (picks) {
      final picker = EarlyMediaPicker.instance;
      if (picker == null || !mounted) return;
      final known = embeddedPickKeys.toSet();
      final fresh = [
        for (final pick in picks)
          if (known.add(pick.key)) pick,
      ];
      stagePicked(
        [for (final pick in fresh) pick.media],
        picker,
        keys: [for (final pick in fresh) pick.key],
      );
    },
    onRevoked: (keys) {
      if (!mounted) return;
      final gone = pendingAttachments
          .where((f) => f is PendingPickFile && keys.contains(f.pickerKey))
          .toList();
      if (gone.isEmpty) return;
      gone.forEach(cancelStaged);
      setState(() => pendingAttachments.removeWhere(gone.contains));
    },
    onSelectionComplete: () {
      if (!mounted || !showAttachmentPanel) return;
      // While the user works in the picker its own window has input, so the
      // app reads as inactive until the picker is gone: the panel closes
      // now, and the keyboard comes back once the app is resumed.
      setState(() {
        showAttachmentPanel = false;
        attachmentPanelExpanded = false;
      });
      _whenResumed(_returnToKeyboard);
    },
    onError: (message) {
      Logs().w('The embedded photo picker failed: $message');
      if (mounted) setState(() => embeddedPickerSupported = false);
    },
  );

  /// The picker keys of the files staged from the panel's embedded picker,
  /// which it shows as picked when it opens again.
  List<String> get embeddedPickKeys => [
    for (final file in pendingAttachments)
      if (file is PendingPickFile && file.pickerKey != null) file.pickerKey!,
  ];

  /// Expands the attachment panel to fill most of the screen, or brings it
  /// back to the keyboard's height.
  void toggleAttachmentPanelExpanded() {
    setState(() => attachmentPanelExpanded = !attachmentPanelExpanded);
    unawaited(embeddedPicker.setExpanded(attachmentPanelExpanded));
  }

  /// Closes the attachment panel, as back or a swipe down does, without
  /// raising the keyboard in its place.
  void closeAttachmentPanel() {
    setState(() {
      showAttachmentPanel = false;
      attachmentPanelExpanded = false;
    });
  }

  /// The account and chat a gallery pick opened here belongs to.
  String get _pickOwner => pickOwnerKey(
    userId: widget.room.client.userID,
    contactId: widget.contactId,
    roomId: widget.room.id,
  );

  /// Stages what the gallery picker returned, each as a tile that shows its
  /// thumbnail while the file is copied. A file that cannot be read leaves
  /// its tile with a notice.
  ///
  /// With [keys], the picker's names for the [picked] items, they come from
  /// the panel's embedded picker, which stays open for more: the composer
  /// does not go back to the keyboard.
  void stagePicked(
    List<PickedMedia> picked,
    EarlyMediaPicker picker, {
    List<String>? keys,
  }) {
    if (picked.isEmpty) return;
    final files = [
      for (var i = 0; i < picked.length; i++)
        PendingPickFile(picked[i], picker, pickerKey: keys?[i]),
    ];
    if (keys == null) {
      addPendingAttachments(files);
    } else {
      setState(() => pendingAttachments.addAll(files));
    }
    for (final file in files) {
      file.start();
      file.ready.then<void>(
        (_) {},
        onError: (Object e) {
          if (e is PickCancelled || !mounted) return;
          if (pendingAttachments.remove(file)) setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(L10n.of(context).couldntReadPickedMedia)),
          );
        },
      );
    }
  }

  void toggleAttachmentPanel() {
    if (showAttachmentPanel) {
      inputFocus.requestFocus();
    } else {
      inputFocus.unfocus();
    }
    setState(() {
      showAttachmentPanel = !showAttachmentPanel;
      attachmentPanelExpanded = false;
      showEmojiPicker = false;
    });
  }

  /// Runs [pick], an entry of the attachment panel, then closes the panel
  /// and gives the text field its focus back, whether the picker returned
  /// files or was cancelled. What was picked is staged in the composer,
  /// above the text, ready for a caption.
  ///
  /// With [media] set, staged files take the composer back to the keyboard
  /// (see [addPendingAttachments]) and a pick that returned nothing closes
  /// the panel without raising the keyboard.
  Future<void> attachFromPanel(
    Future<void> Function() pick, {
    bool media = false,
  }) async {
    try {
      await pick();
    } finally {
      if (mounted) {
        if (showAttachmentPanel) setState(() => showAttachmentPanel = false);
        if (!media) inputFocus.requestFocus();
      }
    }
  }

  /// Opens the sheet that starts a poll, completing when it closes.
  Future<void> startPollAction() => showAdaptiveBottomSheet(
    context: context,
    builder: (context) => StartPollBottomSheet(room: composerRoom),
  );

  void _onAttachmentError(Object error, StackTrace stackTrace) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.toLocalizedString(context))));
  }

  /// Picks files and stages them in the composer.
  Future<void> pickFilesToComposer({FileType type = FileType.any}) async {
    final files = await selectFiles(context, allowMultiple: true, type: type);
    if (files.isEmpty || !mounted) return;
    addPendingAttachments(files);
  }

  /// The colour of the user's bubbles for messages in [roomId], one of
  /// this chat's rooms (see [NetworkColors.bubbleColorOf]): in a merged
  /// contact's chat that of the room's network, in any other bridged chat
  /// that of its own network.
  Color? networkColorFor(String roomId) =>
      NetworkColors.bubbleColorOf(room.client.getRoomById(roomId) ?? room);

  /// The send button's background and foreground, the colours the
  /// message's bubble will have (see [networkColorFor]): the network's
  /// colour in a bridged chat, else the theme's own bubble colours.
  (Color, Color) sendButtonColors(BuildContext context) =>
      Theme.of(context).ownBubbleColors(networkColorFor(composerTarget.roomId));

  int emojiPickerInitialTab = 0;

  final UndoHistoryController undoController = UndoHistoryController();

  /// Converts emoticons in the composer as they are typed.
  final EmoticonFormatter emoticonFormatter = EmoticonFormatter();

  /// The composer's suggestions, for Enter and Tab to pick from.
  final ComposerSuggestions composerSuggestions = ComposerSuggestions();

  String? get threadLastEventId {
    final threadId = activeThreadId;
    if (threadId == null) return null;
    return timeline?.events
        .filterByVisibleInGui(threadId: threadId)
        .firstOrNull
        ?.eventId;
  }

  void enterThread(String eventId) => setState(() {
    activeThreadId = eventId;
    selectedEvents.clear();
  });

  void closeThread() => setState(() {
    activeThreadId = null;
    selectedEvents.clear();
  });

  Future<void> recreateChat() async {
    final room = this.room;
    final userId = room.directChatMatrixID;
    if (userId == null) {
      throw Exception(
        'Try to recreate a room with is not a DM room. This should not be possible from the UI!',
      );
    }
    await showFutureLoadingDialog(
      context: context,
      future: () => room.invite(userId),
    );
  }

  Future<void> joinChat() async {
    final success = await showFutureLoadingDialog(
      context: context,
      future: () async {
        await room.join(waitForSync: true);
      },
    );
    if (!mounted) return;
    if (success.error != null) return;
    if (room.isSpace) {
      context.go('/rooms?spaceId=${room.id}');
      return;
    }
    await _tryLoadTimeline();
  }

  Future<void> leaveChat() async {
    if (room.membership == .invite) {
      final blockConsent = await showOkCancelAlertDialog(
        context: context,
        title: L10n.of(context).declineInvitation,
        message: L10n.of(context).doYouAlsoWantToBlock,
        cancelLabel: L10n.of(context).decline,
        okLabel: L10n.of(context).declineAndBlock,
        isDestructive: true,
      );
      if (blockConsent == null) return;
      if (!mounted) return;
      if (blockConsent == .ok) {
        final inviteEvent = room.getState(
          EventTypes.RoomMember,
          room.client.userID!,
        );
        context.go(
          '/rooms/settings/security/ignorelist',
          extra: inviteEvent?.senderId,
        );
        return;
      }
    }
    final success = await showFutureLoadingDialog(
      context: context,
      future: room.leave,
    );
    if (!mounted) return;
    if (success.error != null) return;
    context.go('/rooms');
  }

  /// The chat window this chat moves to, or null inside one and where
  /// there are no chat windows.
  ChatWindowTarget? get chatWindowTarget {
    if (!ChatWindows.instance.isSupported ||
        ChatWindowScope.isChatWindow(context)) {
      return null;
    }
    final contactId = widget.contactId;
    if (contactId != null) return ChatWindowTarget.contact(contactId);
    return ChatWindowTarget.room(widget.room.id);
  }

  /// Moves this chat to a chat window, or brings its window to the front,
  /// and returns the main window to the chat list.
  void openInNewWindow() {
    final target = chatWindowTarget;
    if (target == null) return;
    final i18n = MatrixLocals(L10n.of(context));
    ChatWindows.instance.open(
      target,
      title: isMerged
          ? mergedContact?.displayName(i18n) ??
                widget.room.chatDisplayname(i18n)
          : widget.room.chatDisplayname(i18n),
    );
    context.go('/rooms');
  }

  Future<void> requestHistory([_]) async {
    final timeline = this.timeline;
    // Nothing older shows once the point the user deleted up to is loaded.
    if (timeline == null || clearedCut(timeline.events).cut) return;
    Logs().v('Requesting history...');
    await timeline.requestHistory(historyCount: _loadHistoryCount);
  }

  Future<void> requestFuture() async {
    final timeline = this.timeline;
    if (timeline == null) return;
    Logs().v('Requesting future...');

    final mostRecentEvent = timeline.events.filterByVisibleInGui().firstOrNull;

    await timeline.requestFuture(historyCount: _loadHistoryCount);

    if (mostRecentEvent != null) {
      setReadMarker(eventId: mostRecentEvent.eventId);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final index = timeline.events.filterByVisibleInGui().indexOf(
          mostRecentEvent,
        );
        if (index >= 0) {
          scrollController.scrollToIndex(
            index,
            preferPosition: AutoScrollPosition.begin,
          );
        }
      });
    }
  }

  void _updateScrollController() {
    if (!mounted) {
      return;
    }
    if (!scrollController.hasClients) return;
    if (timeline?.allowNewEvent == false ||
        scrollController.position.pixels > 0) {
      // A ValueNotifier only notifies when the flag actually flips; this
      // listener runs on every scroll frame.
      scrolledUp.value = true;
    } else if (scrollController.position.pixels <= 0 && scrolledUp.value) {
      scrolledUp.value = false;
      setReadMarker();
    }
  }

  /// Who the composer's mention of [userId] stands for in the room the next
  /// message goes to: the same person's member there, on another network of
  /// a merged chat, or null when they have no one there (see
  /// sameMemberIn).
  String? _memberWhereSent(String userId) {
    final target = composerRoom;
    return sameMemberIn(
      target,
      isMerged ? mergedContact?.rooms ?? [room] : [room],
      userId,
      identifiersOf: MergeSuggestionService.forClient(
        target.client,
      ).identifiersOfUser,
    );
  }

  /// Where a draft's mentions are kept, next to its text.
  String get _draftMentionsKey => '$_draftKey.mentions';

  void _loadDraft() {
    final prefs = Matrix.of(context).store;
    final draft = prefs.getString(_draftKey);
    if (draft != null && draft.isNotEmpty) {
      // A draft kept before mentions were bound has none.
      sendController.setTextWithMentions(
        draft,
        ComposerMention.listFromJson(prefs.getString(_draftMentionsKey)),
      );
    }
  }

  /// Forgets the chat's draft and its mentions.
  void _removeDraft() {
    final store = Matrix.of(context).store;
    store.remove(_draftKey);
    store.remove(_draftMentionsKey);
  }

  /// Whether the composer holds a share from [ChatPageWithRoom.share] that
  /// was not sent yet. Drafts are not stored meanwhile, so the shared text
  /// never replaces the chat's own draft.
  bool _holdsShare = false;

  /// Stages [ChatPageWithRoom.share] in the composer: files as attachments,
  /// text in the text field. Nothing is sent until the user presses send.
  /// Forwarded messages go through the compose screen, not here.
  void _stageShare() {
    final share = widget.share;
    if (share == null || share.items.isEmpty) {
      // In the share sheet whatever is sent is the share.
      if (widget.sheet != null) _holdsShare = true;
      return;
    }
    if (!room.otherPartyCanReceiveMessages) {
      final theme = Theme.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: theme.colorScheme.errorContainer,
          closeIconColor: theme.colorScheme.onErrorContainer,
          content: Text(
            L10n.of(context).otherPartyNotLoggedIn,
            style: TextStyle(color: theme.colorScheme.onErrorContainer),
          ),
          showCloseIcon: true,
        ),
      );
    }
    final text = share.text;
    setState(() {
      _holdsShare = true;
      pendingAttachments.addAll(share.files);
      if (text.isNotEmpty) {
        sendController.text = text;
        inputTextIsEmpty.value = false;
      }
    });
    if (share.files.isNotEmpty) _returnToKeyboard();
  }

  /// After the staged share went out: a share from the share sheet puts
  /// Seam behind the app that shared, with a toast naming the chat and
  /// network. Inside the share sheet ([ChatPageWithRoom.sheet]) the sheet
  /// is told instead, as files start uploading (see [send]).
  Future<void> _afterShareSent(Room target, Future<void>? textSent) async {
    if (!_holdsShare) return;
    _holdsShare = false;
    final sheet = widget.sheet;
    if (sheet == null && widget.share?.fromShareIntent != true) return;
    final l10n = L10n.of(context);
    final name =
        mergedContact?.displayName(MatrixLocals(l10n)) ??
        target.chatDisplayname(MatrixLocals(l10n));
    final toast = shareSentToast(l10n, target, name);
    try {
      await textSent;
    } catch (e, s) {
      Logs().w('Unable to send the shared text', e, s);
      return;
    }
    if (sheet != null) {
      sheet.onShareSent(target, name);
      return;
    }
    await AndroidDirectShare.returnToSourceApp(toast: toast);
  }

  void _toggleEmojiPickerTab(int tab) {
    if (showEmojiPicker && emojiPickerInitialTab == tab) {
      emojiPickerAction();
    } else if (showEmojiPicker) {
      // Already open on a different tab — close and reopen on the new tab
      setState(() {
        showEmojiPicker = false;
        emojiPickerInitialTab = tab;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        emojiPickerAction();
      });
    } else {
      emojiPickerInitialTab = tab;
      emojiPickerAction();
    }
  }

  void _wrapSelectedText(String prefix, String suffix) {
    final selection = sendController.selection;
    final text = sendController.text;
    final selectedText = selection.textInside(text);

    final replacement = '$prefix$selectedText$suffix';
    final newText = text.replaceRange(
      selection.start,
      selection.end,
      replacement,
    );
    final cursorOffset = selectedText.isEmpty
        ? selection.start + prefix.length
        : selection.start + replacement.length;

    sendController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
  }

  KeyEventResult _customEnterKeyHandling(FocusNode node, KeyEvent evt) {
    // Enter or Tab picks the highlighted suggestion while the composer
    // shows suggestions, rather than sending or moving focus.
    if (composerSuggestions.open &&
        !HardwareKeyboard.instance.isShiftPressed &&
        (evt.logicalKey == LogicalKeyboardKey.enter ||
            evt.logicalKey == LogicalKeyboardKey.numpadEnter ||
            evt.logicalKey == LogicalKeyboardKey.tab)) {
      if (evt is KeyDownEvent) composerSuggestions.pickHighlighted();
      return KeyEventResult.handled;
    }
    if (evt is KeyDownEvent &&
        evt.logicalKey == LogicalKeyboardKey.arrowUp &&
        !PlatformInfos.isMobile &&
        editEvent == null &&
        replyEvent == null &&
        sendController.text.isEmpty) {
      _editLastSentMessage();
      return KeyEventResult.handled;
    }

    if (evt is KeyDownEvent &&
        (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed)) {
      // Bold and italic only where the composer's room keeps them; in a
      // bridged chat whose network drops them the keys do nothing.
      final composerFeatures = RoomFeatures.of(composerRoom);
      if (evt.logicalKey == LogicalKeyboardKey.keyB &&
          composerFeatures.allowsFormatting(FormattingFeature.bold)) {
        _wrapSelectedText('**', '**');
        return KeyEventResult.handled;
      }
      if (evt.logicalKey == LogicalKeyboardKey.keyI &&
          composerFeatures.allowsFormatting(FormattingFeature.italic)) {
        _wrapSelectedText('*', '*');
        return KeyEventResult.handled;
      }
      if (evt.logicalKey == LogicalKeyboardKey.keyE) {
        _toggleEmojiPickerTab(0);
        return KeyEventResult.handled;
      }
      if (evt.logicalKey == LogicalKeyboardKey.keyS) {
        _toggleEmojiPickerTab(1);
        return KeyEventResult.handled;
      }
      if (evt.logicalKey == LogicalKeyboardKey.keyY) {
        undoController.redo();
        return KeyEventResult.handled;
      }
    }

    if (evt is KeyDownEvent && evt.logicalKey == LogicalKeyboardKey.escape) {
      if (showEmojiPicker) {
        hideEmojiPicker();
        inputFocus.requestFocus();
        return KeyEventResult.handled;
      }
      if (editEvent != null) {
        _cancelEditWithConfirmation();
        return KeyEventResult.handled;
      }
    }

    // Enter sends or starts a new line as ComposerEnter decides. A new line
    // in a Markdown list or checklist starts the next item; otherwise the
    // text field types the line break, or the composer does where the field
    // would take it for its send action (ComposerEnter.typesLineBreak).
    if (ComposerEnter.sends(evt)) {
      if (evt is KeyDownEvent) {
        send();
      }
      return KeyEventResult.handled;
    } else if (ComposerEnter.isEnter(evt) && evt is KeyDownEvent) {
      final currentLineNum =
          sendController.text
              .substring(0, sendController.selection.baseOffset)
              .split('\n')
              .length -
          1;
      final currentLine = sendController.text.split('\n')[currentLineNum];

      for (final pattern in [
        '- [ ] ',
        '- [x] ',
        '* [ ] ',
        '* [x] ',
        '- ',
        '* ',
        '+ ',
      ]) {
        if (currentLine.startsWith(pattern)) {
          if (currentLine == pattern) {
            return _lineBreak(evt);
          }
          sendController.text += '\n$pattern';
          return KeyEventResult.handled;
        }
      }

      return _lineBreak(evt);
    } else {
      return KeyEventResult.ignored;
    }
  }

  /// Leaves the line break of [evt], an Enter that does not send, to the
  /// text field, or types it where the field would send instead (see
  /// [ComposerEnter.typesLineBreak]).
  KeyEventResult _lineBreak(KeyEvent evt) {
    final value = sendController.value;
    if (!ComposerEnter.typesLineBreak(evt, composerInputAction, value)) {
      return KeyEventResult.ignored;
    }
    sendController.value = value.replaced(value.selection, '\n');
    return KeyEventResult.handled;
  }

  /// The composer's text input action: the on-screen keyboard's Return
  /// sends on a phone with Send on enter on, and otherwise starts a new
  /// line.
  TextInputAction? get composerInputAction =>
      AppSettings.sendOnEnter.value == true && PlatformInfos.isMobile
      ? TextInputAction.send
      : null;

  @override
  void initState() {
    sendController.memberWhereSent = _memberWhereSent;
    inputFocus = FocusNode(onKeyEvent: _customEnterKeyHandling);

    // A gallery pick the Android activity received while it was being
    // recreated.
    final early = EarlyMediaPicker.instance;
    if (early != null) {
      final owner = _pickOwner;
      early.takeLost(owner: owner).then((lost) {
        if (mounted && owner == _pickOwner) stagePicked(lost, early);
      });
    }

    scrollController.addListener(_updateScrollController);
    inputFocus.addListener(_inputFocusListener);
    _ownSends = widget.room.client.onTimelineEvent.stream
        .where(_isOwnNewMessage)
        .listen((_) => _revealOwnSend());

    _loadDraft();
    widget.room.client.canScheduleMessages.then((can) {
      if (mounted && can != canSchedule) setState(() => canSchedule = can);
    });
    EmbeddedPhotoPicker.isSupported().then((supported) {
      if (mounted && supported && EarlyMediaPicker.instance != null) {
        setState(() => embeddedPickerSupported = true);
      }
    });
    FeedbackCues.instance.warmUp();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stageShare();
    });
    web.window.addEventListener('paste', _handleClipboardFilePasteWeb);
    HardwareKeyboard.instance.addHandler(_escapeClearsSelection);

    super.initState();
    _displayChatDetailsColumn = ValueNotifier(
      AppSettings.displayChatDetailsColumn.value,
    );

    bigEmojis = defaultEmojiSet.fold(
      <String>{},
      (emojis, category) =>
          emojis..addAll(category.emoji.map((emoji) => emoji.emoji)),
    );

    sendingClient = Matrix.of(context).client;
    final lastEventThreadId =
        room.lastEvent?.relationshipType == RelationshipTypes.thread
        ? room.lastEvent?.relationshipEventId
        : null;
    if (!isMerged) {
      readMarkerEventId = room.hasNewMessages
          ? lastEventThreadId ?? room.fullyRead
          : '';
    }
    WidgetsBinding.instance.addObserver(this);
    _tryLoadTimeline();
  }

  /// Runs of system events the user has unfolded, by the event ID of each
  /// run's oldest event (which stays put as newer events arrive), so a run
  /// scrolled away and back comes back as it was left.
  final Set<String> expandedStateGroups = {};

  Future<void> _tryLoadTimeline() async {
    if (room.membership == .invite) return;

    final initialEventId = widget.eventId;
    loadTimelineFuture = _getTimeline();
    try {
      await loadTimelineFuture;
      if (!mounted || this.timeline == null) return;
      final timeline = this.timeline;
      if (timeline is MergedTimeline) {
        final contact = mergedContact;
        readMarkerEventId =
            timeline.readMarkerEventId({
              for (final room in contact?.rooms ?? const <Room>[])
                if (room.hasNewMessages) room.id: room.fullyRead,
            }) ??
            '';
      }
      // We launched the chat with a given initial event ID:
      if (initialEventId != null) {
        scrollToEventId(initialEventId, openThread: true);
        return;
      }

      var readMarkerEventIndex = readMarkerEventId.isEmpty
          ? -1
          : timeline!.events
                .filterByVisibleInGui(
                  exceptionEventId: readMarkerEventId,
                  threadId: activeThreadId,
                )
                .indexWhere((e) => e.eventId == readMarkerEventId);

      // Read marker is existing but not found in first events. Try a single
      // requestHistory call before opening timeline on event context:
      if (readMarkerEventId.isNotEmpty && readMarkerEventIndex == -1) {
        try {
          await timeline?.requestHistory(historyCount: _loadHistoryCount);
        } catch (e, s) {
          // Best effort only. We show the scroll up banner instead.
          Logs().w('Unable to request history to find read marker', e, s);
        }
        readMarkerEventIndex = timeline!.events
            .filterByVisibleInGui(
              exceptionEventId: readMarkerEventId,
              threadId: activeThreadId,
            )
            .indexWhere((e) => e.eventId == readMarkerEventId);
      }

      if (readMarkerEventIndex != -1) {
        final visible = timeline!.events.filterByVisibleInGui(
          exceptionEventId: readMarkerEventId,
          threadId: activeThreadId,
        );
        final unreadStart = unreadStartIndex(
          visible,
          readMarkerEventIndex,
          room.client.userID,
        );
        if (unreadStart == null) {
          // Nothing from anyone else is unread: the chat opens at the
          // bottom, without a divider.
          setState(() => readMarkerEventId = '');
          readMarkerEventIndex = -1;
        } else if (unreadStart != readMarkerEventIndex) {
          setState(() => readMarkerEventId = visible[unreadStart].eventId);
          readMarkerEventIndex = unreadStart;
        }
      }

      if (readMarkerEventIndex > 1) {
        Logs().v('Land on the read marker', readMarkerEventId);
        _landOnReadMarker(readMarkerEventIndex);
      } else if (readMarkerEventId.isNotEmpty && readMarkerEventIndex == -1) {
        _showScrollUpMaterialBanner(readMarkerEventId);
      }

      // Mark room as read on first visit if requirements are fulfilled
      setReadMarker();

      if (!mounted) return;
    } catch (e, s) {
      ErrorReporter(context, 'Unable to load timeline').onErrorCallback(e, s);
      rethrow;
    }
  }

  /// The key of the "New messages" divider, by which the chat finds it
  /// to land on it.
  final GlobalKey readMarkerKey = GlobalKey();

  /// Whether the chat still holds the divider where it landed. Pictures,
  /// link cards and video posters can grow once they load, and the unread
  /// messages under the divider growing would push it up out of view, so
  /// until the user scrolls the chat moves back by however much it shifted.
  bool _holdingReadMarker = false;

  /// The space between the top of the timeline, under the app bar, and the
  /// divider the chat lands on.
  static const double readMarkerGap = 8;

  /// Lets the reading position go, as the user scrolling does: the chat
  /// no longer holds the divider in place.
  void releaseReadMarker() => _holdingReadMarker = false;

  /// What a message has under its bubble (reaction chips, assist chips, the
  /// status line) opened or closed. The divider held at a chat's bottom
  /// (see [_placeReadMarker]) is let go when the view is at the bottom, so
  /// the chat stays at the bottom with the new space in view rather than
  /// moving back to keep the divider in place and hiding it behind the
  /// composer. Runs during layout, so it only lets the hold go. A view away
  /// from the bottom is not touched.
  void belowBubbleChanged() {
    if (_heldReadMarkerY == null || !scrollController.hasClients) return;
    if (scrollController.position.pixels <= 0) releaseReadMarker();
  }

  /// Opens the chat on the divider above the unread messages (the event
  /// at [eventIndex] of the visible events) and holds it there.
  void _landOnReadMarker(int eventIndex) {
    _holdingReadMarker = true;
    _framesWithoutReadMarker = 0;
    _heldReadMarkerY = null;
    _bringReadMarkerIntoView(eventIndex);
    _holdReadMarker();
  }

  /// Brings the divider under the event at [eventIndex] of the visible
  /// events into the built part of the list, from which [_holdReadMarker]
  /// places it exactly. A jump, not an animation: the chat opens where it
  /// lands.
  void _bringReadMarkerIntoView(int eventIndex) =>
      scrollController.scrollToIndex(
        eventIndex + 1,
        duration: const Duration(milliseconds: 1),
        preferPosition: AutoScrollPosition.middle,
      );

  /// Frames the chat has waited for the divider to be built, after landing
  /// or after something below it grew by more than the list builds beyond
  /// the screen; past [_maxFramesWithoutReadMarker] it stops waiting.
  int _framesWithoutReadMarker = 0;
  static const _maxFramesWithoutReadMarker = 120;

  /// Moves the timeline so that the divider's top sits [readMarkerGap]
  /// under the app bar, or as near as the list's ends allow. Returns false
  /// when the divider is not built.
  bool _placeReadMarker() {
    final divider = readMarkerKey.currentContext?.findRenderObject();
    if (divider is! RenderBox || !divider.attached) return false;
    if (!scrollController.hasClients) return false;
    final position = scrollController.position;
    final scrollable = position.context.notificationContext;
    final viewport = scrollable?.findRenderObject();
    if (scrollable == null || viewport is! RenderBox) return false;
    final target =
        _heldReadMarkerY ??
        MediaQuery.paddingOf(scrollable).top + readMarkerGap;
    final y = divider.localToGlobal(Offset.zero, ancestor: viewport).dy;
    // The timeline is reversed: more pixels moves its content down.
    final wanted = position.pixels + target - y;
    final pixels = wanted.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((pixels - position.pixels).abs() >= 0.5) {
      position.jumpTo(pixels);
    } else if (_heldReadMarkerY == null && wanted < position.minScrollExtent) {
      // Too few unread messages to bring the divider up that far: the
      // chat stays at the bottom, and the divider is held where that
      // leaves it rather than pulled up once something below it grows.
      _heldReadMarkerY = y;
    }
    return true;
  }

  /// Where the divider is held when the chat landed at the bottom short
  /// of [readMarkerGap] under the app bar, in the timeline's coordinates.
  double? _heldReadMarkerY;

  /// Puts the divider back after every frame while [_holdingReadMarker].
  /// Waits for frames rather than asking for them, so a settled chat
  /// costs nothing.
  void _holdReadMarker() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_holdingReadMarker) return;
    if (_placeReadMarker()) {
      _framesWithoutReadMarker = 0;
    } else {
      if (++_framesWithoutReadMarker > _maxFramesWithoutReadMarker) {
        _holdingReadMarker = false;
        return;
      }
      // Lost from the built part of the list: fetch it back once.
      if (_framesWithoutReadMarker == 1) {
        final index = timeline?.events
            .filterByVisibleInGui(
              exceptionEventId: readMarkerEventId,
              threadId: activeThreadId,
            )
            .indexWhere((e) => e.eventId == readMarkerEventId);
        if (index != null && index >= 0) _bringReadMarkerIntoView(index);
      }
    }
    _holdReadMarker();
  });

  String? scrollUpBannerEventId;

  void discardScrollUpBannerEventId() => setState(() {
    scrollUpBannerEventId = null;
  });

  void _showScrollUpMaterialBanner(String eventId) => setState(() {
    scrollUpBannerEventId = eventId;
  });

  String? animateInEventId;

  /// Whether the timeline has finished opening, from when events joining it
  /// are new ones rather than the history it opened with (see FeedbackCues).
  bool _timelineLive = false;

  Future<void> _insert(int index) async {
    final inserted = timeline?.events;
    if (inserted != null && index < inserted.length) {
      FeedbackCues.instance.eventArrived(
        inserted[index],
        timelineLive:
            _timelineLive &&
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
        lookup: (id) => inserted.firstWhereOrNull((e) => e.eventId == id),
      );
    }
    if (index > 0) return;
    final firstEvent = timeline?.events.firstOrNull;
    final eventId = firstEvent?.transactionId ?? firstEvent?.eventId;
    animateInEventId = eventId;
    await Future.delayed(FluffyThemes.animationDuration);
    if (animateInEventId == eventId) animateInEventId = null;
  }

  void updateView() {
    if (!mounted) return;
    setReadMarker();
    ReactionChanges.notify(timeline);
    setState(() {});
  }

  Future<void>? loadTimelineFuture;

  Future<void> _getTimeline({String? eventContextId}) async {
    final matrix = Matrix.of(context);
    await matrix.client.roomsLoading;
    await matrix.client.accountDataLoading;
    if (eventContextId != null &&
        (!eventContextId.isValidMatrixIdStrict() ||
            eventContextId.sigil != '\$')) {
      eventContextId = null;
    }
    final contact = isMerged ? mergedContact : null;
    _timelineLive = false;
    try {
      timeline?.cancelSubscriptions();
      timeline =
          widget.timeline ??
          (contact != null
              ? await MergedTimeline.open(
                  contact.rooms,
                  onUpdate: updateView,
                  onInsert: _insert,
                  eventContextId: eventContextId,
                  eventContextRoomId: eventContextId == widget.eventId
                      ? widget.eventRoomId
                      : null,
                )
              : await room.getTimeline(
                  onUpdate: updateView,
                  onInsert: _insert,
                  eventContextId: eventContextId,
                ));
    } catch (e, s) {
      Logs().w('Unable to load timeline on event ID $eventContextId', e, s);
      if (!mounted) return;
      timeline = contact != null
          ? await MergedTimeline.open(contact.rooms, onUpdate: updateView)
          : await room.getTimeline(onUpdate: updateView);
      if (!mounted) return;
      if (e is TimeoutException || e is IOException) {
        _showScrollUpMaterialBanner(eventContextId!);
      }
    }
    _timelineLive = true;
    timeline!.requestKeys(onlineKeyBackupOnly: false);
    for (final room in contact?.rooms ?? [room]) {
      if (room.markedUnread) room.markUnread(false);
    }

    return;
  }

  /// The message the chat last jumped to, whose bubble brightens for a
  /// moment (see BubbleHighlight). Forgotten once that is over, so the
  /// message is not lit again when it is built anew.
  String? scrollToEventIdMarker;
  Timer? _forgetMarker;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!mounted) return;
    setReadMarker();
  }

  String? _setReadMarkerEventId;

  void setReadMarker({String? eventId}) {
    // Do not send read markers when app is not in foreground
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }

    final timeline = this.timeline;
    if (timeline is MergedTimeline) {
      _setMergedReadMarkers(timeline, eventId);
      return;
    }

    final setOnLatestEvent = eventId == null;

    // We only set read marker if we are at the bottom
    if (scrolledUp.value && setOnLatestEvent) return;

    // We do not set read marker if we offer user the scroll up banner
    if (scrollUpBannerEventId != null) return;

    // We do not set read marker if timeline is empty
    if (timeline == null || timeline.events.isEmpty) return;

    eventId ??= timeline.events.firstWhereOrNull((event) {
      if (event.eventId == room.lastEvent?.eventId) return true;
      if (room.client.pushruleEvaluator.match(event).notify) {
        return true;
      }
      final original = event.originalSource;
      if (original != null &&
          room.client.pushruleEvaluator
              .match(Event.fromMatrixEvent(original, room))
              .notify) {
        return true;
      }
      return false;
    })?.eventId;

    if (setOnLatestEvent && (room.hasNewMessages || room.isUnread)) {
      eventId ??=
          room.lastEvent?.eventId ?? timeline.events.firstOrNull?.eventId;
    }

    // There is no event we could place a read marker
    if (eventId == null) return;

    // This is a sending event, we do not set a readmarker yet
    if (eventId.isValidMatrixIdStrict() == false) return;

    // We are already setting a read marker on this event
    if (_setReadMarkerEventId == eventId) return;

    // Already set a read marker on this event
    if (room.fullyRead == eventId && !setOnLatestEvent) return;

    // Set a readmarker on a specific event, not latest, but room is not unread
    // at all.
    if (setOnLatestEvent &&
        !room.hasNewMessages &&
        room.notificationCount == 0) {
      return;
    }

    Logs().d('Set read marker...', eventId);
    _setReadMarkerEventId = eventId;
    // ignore: unawaited_futures
    timeline
        .setReadMarker(
          eventId: eventId,
          public: AppSettings.sendPublicReadReceipts.value,
        )
        .whenComplete(() {
          if (_setReadMarkerEventId == eventId) _setReadMarkerEventId = null;
        });
  }

  /// Read markers in progress per room of a merged contact.
  final Map<String, String> _mergedReadMarkers = {};

  /// A merged contact's rooms are each marked read up to their own newest
  /// shown event (or [eventId], in its own room only). Same conditions as
  /// for one room: at the bottom, no jump banner, only rooms with something
  /// unread.
  void _setMergedReadMarkers(MergedTimeline timeline, String? eventId) {
    if (eventId == null && scrolledUp.value) return;
    if (scrollUpBannerEventId != null) return;
    final targets = <Timeline, Event>{};
    if (eventId != null) {
      final event = timeline.events.firstWhereOrNull(
        (e) => e.eventId == eventId,
      );
      final child = event == null ? null : timeline.childOf(event);
      if (event != null && child != null) targets[child] = event;
    } else {
      targets.addAll(timeline.newestShownPerRoom);
    }
    for (final MapEntry(key: child, value: shown) in targets.entries) {
      final room = child.room;
      // An unread reaction is newer than the newest shown message, and a
      // receipt on that message would leave the reaction unread.
      final reaction = eventId == null && room.hasUnreadReaction
          ? room.lastEvent
          : null;
      final event = reaction ?? shown;
      if (!event.eventId.isValidMatrixIdStrict()) continue;
      if (eventId == null &&
          !room.hasNewMessages &&
          room.notificationCount == 0) {
        continue;
      }
      if (room.fullyRead == event.eventId) continue;
      if (_mergedReadMarkers[room.id] == event.eventId) continue;
      _mergedReadMarkers[room.id] = event.eventId;
      child
          .setReadMarker(
            eventId: event.eventId,
            public: AppSettings.sendPublicReadReceipts.value,
          )
          .whenComplete(() {
            if (_mergedReadMarkers[room.id] == event.eventId) {
              _mergedReadMarkers.remove(room.id);
            }
          });
    }
  }

  @override
  void dispose() {
    _ownSends?.cancel();
    _forgetMarker?.cancel();
    timeline?.cancelSubscriptions();
    timeline = null;
    _storeInputTimeoutTimer?.cancel();
    typingCoolDown?.cancel();
    typingTimeout?.cancel();
    // Leaving the share sheet unsent: what the composer held goes on.
    if (_holdsShare) {
      widget.sheet?.onLeave?.call(
        sendController.text,
        List.of(pendingAttachments),
      );
    }
    sendController.dispose();
    scrollController.dispose();
    inputFocus.removeListener(_inputFocusListener);
    inputFocus.dispose();
    _emojiPanelWatcher?.cancel();
    _displayChatDetailsColumn.dispose();
    inputBarHeight.dispose();
    scrolledUp.dispose();
    inputTextIsEmpty.dispose();
    web.window.removeEventListener('paste', _handleClipboardFilePasteWeb);
    HardwareKeyboard.instance.removeHandler(_escapeClearsSelection);
    undoController.dispose();
    if (currentlyTyping) _typingRoom?.setTyping(false);
    // Files still copying for staged tiles the chat leaves behind stop;
    // those already sent are waited for by their send.
    pendingAttachments.forEach(cancelStaged);
    MxcImage.clearCache(widget.room.id);
    super.dispose();
  }

  /// The composer's text, with the mentions picked into it.
  MentionController sendController = MentionController();

  void setSendingClient(Client c) {
    // first cancel typing with the old sending client
    if (currentlyTyping) {
      // no need to have the setting typing to false be blocking
      typingCoolDown?.cancel();
      typingCoolDown = null;
      _typingRoom?.setTyping(false);
      currentlyTyping = false;
    }
    // then cancel the old timeline
    // fixes bug with read reciepts and quick switching
    loadTimelineFuture = _getTimeline(eventContextId: room.fullyRead).onError(
      ErrorReporter(
        context,
        'Unable to load timeline after changing sending Client',
      ).onErrorCallback,
    );

    // then set the new sending client
    setState(() => sendingClient = c);
  }

  void setActiveClient(Client c) => setState(() {
    Matrix.of(context).setActiveClient(c);
  });

  /// Offers scheduling for the typed message and the list of scheduled ones.
  Future<void> openSendOptions() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    if (!await room.client.canScheduleMessages) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.scheduledMessagesUnsupported)),
      );
      return;
    }
    if (!mounted) return;
    final action = await showModalActionPopup<bool>(
      context: context,
      actions: [
        if (sendController.text.trim().isNotEmpty)
          AdaptiveModalAction(
            value: true,
            label: l10n.scheduleMessage,
            icon: const Icon(Icons.schedule_send_outlined),
          ),
        AdaptiveModalAction(
          value: false,
          label: l10n.scheduledMessages,
          icon: const Icon(Icons.pending_actions_outlined),
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action) {
      await _scheduleTypedMessage();
    } else {
      await _showScheduledMessages();
    }
  }

  /// Why Schedule message cannot be used right now, or null when it can:
  /// only typed text is scheduled, so it needs text and no staged files.
  String? scheduleUnavailableReason(L10n l10n) {
    if (pendingAttachments.isNotEmpty) return l10n.scheduleTextOnly;
    if (sendController.text.trim().isEmpty) return l10n.scheduleNeedsText;
    return null;
  }

  /// Schedule message from the add button's actions: picks a time for the
  /// typed text, or says why it cannot be scheduled.
  Future<void> scheduleFromAttach() async {
    final reason = scheduleUnavailableReason(L10n.of(context));
    if (reason != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    await _scheduleTypedMessage();
  }

  Future<void> _scheduleTypedMessage() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      initialDate: now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
    );
    if (time == null || !mounted) return;
    final sendAt = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    final text = sendController.text;
    final store = Matrix.of(context).store;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => composerRoom.scheduleTextMessage(store, text, sendAt),
    );
    if (result.error != null || !mounted) return;
    _removeDraft();
    setState(() {
      sendController.clear();
      inputTextIsEmpty.value = true;
    });
    scaffoldMessenger.showSnackBar(
      SnackBar(
        content: Text(
          l10n.messageScheduledFor(DateFormat.yMMMd().add_jm().format(sendAt)),
        ),
      ),
    );
  }

  Future<void> _showScheduledMessages() async {
    final l10n = L10n.of(context);
    final store = Matrix.of(context).store;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => room.client.scheduledMessages(store, roomId: roomId),
    );
    final messages = result.result;
    if (messages == null || !mounted) return;
    if (messages.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.noScheduledMessages)));
      return;
    }
    final picked = await showModalActionPopup<ScheduledMessage>(
      context: context,
      title: l10n.scheduledMessages,
      actions: [
        for (final message in messages)
          AdaptiveModalAction(
            value: message,
            label:
                '${DateFormat.MMMd().add_jm().format(message.sendAt)}: '
                '${message.text}',
          ),
      ],
    );
    if (picked == null || !mounted) return;
    final sendNow = await showModalActionPopup<bool>(
      context: context,
      title: picked.text,
      actions: [
        AdaptiveModalAction(value: true, label: l10n.sendNow),
        AdaptiveModalAction(
          value: false,
          label: l10n.cancel,
          isDestructive: true,
        ),
      ],
    );
    if (sendNow == null || !mounted) return;
    await showFutureLoadingDialog(
      context: context,
      future: () => sendNow
          ? room.client.sendScheduledMessageNow(store, picked.delayId)
          : room.client.cancelScheduledMessage(store, picked.delayId),
    );
  }

  /// What a long press on the send button does: the effect picker in a
  /// chat on the iMessage bridge, which previews the staged attachments
  /// and the text together, and the scheduling options elsewhere and while
  /// a message is being edited. The picker's own schedule button is
  /// switched off on a homeserver without delayed events. [bubbleColor]
  /// and [onBubbleColor] are the send button's, the colours the message's
  /// bubble will have.
  Future<void> onSendLongPress(Color bubbleColor, Color onBubbleColor) =>
      effects.onSendLongPress(
        context,
        effectsAvailable:
            editEvent == null && canSendMessageEffects(composerRoom),
        text: sendController.text,
        media: List.of(pendingAttachments),
        bubbleColor: bubbleColor,
        onBubbleColor: onBubbleColor,
        send: (effect) => send(effect: effect),
        fallback: openSendOptions,
        canSchedule: () => room.client.canScheduleMessages,
      );

  /// Sends what is in the composer, with [effect] when one is given, once
  /// the send warnings allow it ([askBeforeSending]). Text typed with
  /// staged attachments is their caption and goes out on the last of them,
  /// with the reply, as one message (see [sendAttachments]).
  Future<void> send({MessageEffect? effect}) async {
    // Taken once: the reply, edit or picked network can change while the
    // dialogs below are open, and the message must go where the composer
    // showed when the user pressed send, or where a send warning switched
    // it to. The warnings come first, so one dismissed leaves the composer
    // as it was.
    final hasContent =
        sendController.text.trim().isNotEmpty || pendingAttachments.isNotEmpty;
    final target = hasContent
        ? await askBeforeSending(composerRoom)
        : composerRoom;
    if (target == null || !mounted) return;
    // An emoticon the message ends with, which no space after it has
    // converted yet.
    if (AppSettings.convertEmoticons.value) {
      final text = convertTrailingEmoticon(sendController.text);
      if (text != sendController.text) {
        sendController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    }
    final proceed = await showTrustUserInRoomDialog(context, target);
    if (!mounted || !proceed) return;
    final sentAttachments = pendingAttachments.isNotEmpty;
    if (sentAttachments) {
      final files = List.of(pendingAttachments);
      final caption = editEvent == null && sendController.text.trim().isNotEmpty
          ? sendController.text
          : null;
      // Taken now: the composer is emptied before the files go.
      final captionMentions = sendController.mentionsWhereSent;
      // A reply with files sends them as the reply, the caption with the
      // last of them.
      final inReplyTo = editEvent == null ? replyEvent : null;
      // One tap for the whole send, however many files and the caption.
      FeedbackCues.instance.messageSent();
      setState(() {
        pendingAttachments.clear();
        showAttachmentPanel = false;
      });
      if (caption != null) {
        _storeInputTimeoutTimer?.cancel();
        if (!_holdsShare) _removeDraft();
        _clearComposerAfterSend();
      } else if (inReplyTo != null) {
        setState(() => replyEvent = null);
      }
      // In the share sheet the sheet folds away as the upload starts; the
      // files go on uploading behind it under SendKeepAlive, the caption
      // with them.
      if (widget.sheet != null) unawaited(_afterShareSent(target, null));
      await sendAttachments(
        room: target,
        files: files,
        caption: caption,
        captionMentions: captionMentions,
        inReplyTo: inReplyTo,
        effect: effect,
        threadRootEventId: activeThreadId,
        threadLastEventId: threadLastEventId,
        scaffoldMessenger: ScaffoldMessenger.of(context),
        l10n: L10n.of(context),
        onError: _onAttachmentError,
      );
      if (!mounted) return;
    }
    if (sendController.text.trim().isEmpty) {
      await _afterShareSent(target, null);
      return;
    }
    if (!sentAttachments) FeedbackCues.instance.messageSent();
    _storeInputTimeoutTimer?.cancel();
    // The chat's own draft stays for later while the text is a share.
    if (!_holdsShare) _removeDraft();
    var parseCommands = true;

    final commandMatch = RegExp(r'^\/(\w+)').firstMatch(sendController.text);
    if (commandMatch != null &&
        !sendingClient.commands.keys.contains(commandMatch[1]!.toLowerCase())) {
      final l10n = L10n.of(context);
      final dialogResult = await showOkCancelAlertDialog(
        context: context,
        title: l10n.commandInvalid,
        message: l10n.commandMissing(commandMatch[0]!),
        okLabel: l10n.sendAsText,
        cancelLabel: l10n.cancel,
      );
      if (dialogResult == OkCancelResult.cancel) return;
      parseCommands = false;
    }

    final Future<void> textSent;
    final isCommand = parseCommands && sendController.text.startsWith('/');
    if (editEvent == null && !isCommand) {
      // In the room's send queue: a text typed while photos upload goes out
      // after them (see SendQueue).
      textSent = sendMessageInOrder(
        target,
        effect != null
            ? target.textContentWithEffect(
                sendController.text,
                effect,
                mentions: sendController.mentionsWhereSent,
                inReplyTo: replyEvent,
              )
            : target.textContentWithMentions(
                sendController.text,
                mentions: sendController.mentionsWhereSent,
                inReplyTo: replyEvent,
              ),
        inReplyTo: replyEvent,
        threadRootEventId: activeThreadId,
      );
    } else {
      // Picked mentions go out bound to their members, and any "@[Name]"
      // reads "@Name" (see MentionContent).
      textSent = target.sendTextWithMentions(
        sendController.text,
        mentions: sendController.mentionsWhereSent,
        inReplyTo: replyEvent,
        editEventId: editEvent?.eventId,
        parseCommands: parseCommands,
        threadRootEventId: activeThreadId,
      );
    }
    // The chat shows the message as sending, and as failed with a retry,
    // so only a share waits for it.
    textSent.ignore();
    _clearComposerAfterSend();
    await _afterShareSent(target, textSent);
  }

  /// Empties the composer once its text went out: typing stops, the text
  /// held back while editing comes back, and the reply and edit are done.
  void _clearComposerAfterSend() {
    if (currentlyTyping) {
      typingCoolDown?.cancel();
      currentlyTyping = false;
      _typingRoom?.setTyping(false);
    }
    sendController.value = TextEditingValue(
      text: pendingText,
      selection: const TextSelection.collapsed(offset: 0),
    );
    setState(() {
      sendController.setTextWithMentions(pendingText, _pendingMentions);
      inputTextIsEmpty.value = pendingText.isEmpty;
      replyEvent = null;
      editEvent = null;
      pendingText = '';
      _pendingMentions = const [];
    });
    _afterNewMessage();
  }

  Future<void> sendFileAction({FileType type = FileType.any}) async {
    final files = await selectFiles(context, allowMultiple: true, type: type);
    if (files.isEmpty) return;
    if (!mounted) return;
    addPendingAttachments(files);
  }

  Future<void> sendImageFromClipBoard(Uint8List? image) async {
    if (image == null) return;
    addPendingAttachments([pastedImageData(image)]);
  }

  /// Picks photos and videos to stage in the composer. On Android this is
  /// the system Photo Picker and on iOS PHPickerViewController; neither
  /// needs a media or photo library permission.
  Future<void> openGalleryAction() async {
    final hadFocus = inputFocus.hasFocus;
    inputFocus.unfocus();
    // Android and iOS answer as soon as the choice is made, and the files
    // copy while their tiles show (see EarlyMediaPicker).
    final early = EarlyMediaPicker.instance;
    if (early != null) {
      final owner = _pickOwner;
      final picked = await early.pick(owner: owner);
      if (picked != null) {
        // Only the chat that opened the picker gets its choice, not one
        // this page has since come to show.
        if (mounted && owner == _pickOwner) stagePicked(picked, early);
        if (picked.isEmpty) _restoreFocus(hadFocus);
        return;
      }
    }
    // Without this flag image_picker opens the generic document picker on
    // Android rather than the Photo Picker.
    final platform = ImagePickerPlatform.instance;
    if (platform is ImagePickerAndroid) platform.useAndroidPhotoPicker = true;
    final files = await ImagePicker().pickMultipleMedia(
      requestFullMetadata: false,
    );
    if (files.isEmpty) return _restoreFocus(hadFocus);
    if (!mounted) return;

    addPendingAttachments(files);
  }

  /// The attachment panel's Camera entry, for a photo or a video. On iOS
  /// it opens Apple's camera, whose own switcher chooses between the two
  /// ([openCombinedCameraAction]); elsewhere a sheet asks which first, then
  /// the system camera opens for it ([openCameraAction],
  /// [openVideoCameraAction]). Completes once the camera is done, or at once
  /// when the sheet is dismissed.
  Future<void> openCameraChooserAction() async {
    if (PlatformInfos.isIOS) return openCombinedCameraAction();
    final l10n = L10n.of(context);
    final video = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(l10n.photo),
              onTap: () => Navigator.of(context).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: Text(l10n.video),
              onTap: () => Navigator.of(context).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (video == null || !mounted) return;
    return video ? openVideoCameraAction() : openCameraAction();
  }

  /// Apple's camera with its Photo and Video switcher ([CombinedCamera]),
  /// staging what was taken. A build without the native side falls back to
  /// image_picker's photo camera.
  Future<void> openCombinedCameraAction() async {
    final hadFocus = inputFocus.hasFocus;
    inputFocus.unfocus();
    final XFile? file;
    try {
      file = await CombinedCamera.instance.capture();
    } on MissingPluginException {
      return openCameraAction();
    } on PlatformException catch (e, s) {
      _onAttachmentError(e, s);
      return _restoreFocus(hadFocus);
    }
    if (file == null) return _restoreFocus(hadFocus);
    if (!mounted) return;

    addPendingAttachments([file]);
  }

  Future<void> openCameraAction() async {
    final hadFocus = inputFocus.hasFocus;
    inputFocus.unfocus();
    final file = await ImagePicker().pickImage(source: ImageSource.camera);
    if (file == null) return _restoreFocus(hadFocus);
    if (!mounted) return;

    addPendingAttachments([file]);
  }

  Future<void> _handleClipboardFilePasteWeb(web.Event event) async {
    if (event is! web.ClipboardEvent) return;

    final clipboardFiles = event.clipboardData?.files;
    final length = clipboardFiles?.length ?? 0;
    if (clipboardFiles == null || length < 1) return;

    // Browser will clear clipboardData when we await!
    // We MUST extract the files synchronously first.
    final localFiles = clipboardFiles.toList();

    if (localFiles.isEmpty) return;

    event.preventDefault();
    event.stopPropagation();

    final xFilesResult = await showFutureLoadingDialog(
      context: context,
      future: () async {
        // Convert one after another seems to be more stable
        final xFiles = <XFile>[];
        for (final file in localFiles) {
          xFiles.add(await webToXFile(file));
        }
        return xFiles;
      },
    );
    final xFiles = xFilesResult.result;
    if (xFiles == null || xFiles.isEmpty) return;

    if (!mounted) return;
    addPendingAttachments(xFiles);
  }

  /// The emoji panel GIF staged last, and when. One pick in the panel can
  /// reach the composer twice within moments: as the clipboard write
  /// [_watchEmojiPanel] sees and as a paste, or as two writes the watcher
  /// sees one after the other.
  ({Uri link, DateTime at})? _panelGif;

  /// How soon the same emoji panel GIF counts as the same pick.
  static const _panelGifRepeat = Duration(seconds: 2);

  /// Stages the GIF linked from the clipboard, returning false when the
  /// clipboard holds no such GIF. A GIF from the emoji panel that was just
  /// staged is not staged again.
  Future<bool> _pasteClipboardGif() async {
    final link = await clipboardGifLink();
    if (link == null) return false;
    final fromPanel = WindowsClipboard.holdsEmojiPanelContent;
    if (fromPanel) {
      final now = clock.now();
      final last = _panelGif;
      if (last != null &&
          last.link == link &&
          now.difference(last.at) < _panelGifRepeat) {
        return true;
      }
      // Claimed before the download, which the other path may race.
      _panelGif = (link: link, at: now);
    }
    final gif = await downloadGif(link);
    if (gif == null) {
      if (fromPanel) _panelGif = null;
      return false;
    }
    if (!mounted) return true;
    addPendingAttachments([gif]);
    return true;
  }

  Future<void> _handleClipboardImagePaste() async {
    if (await _pasteClipboardGif()) return;
    final paths = await Pasteboard.files();
    if (paths.isNotEmpty) {
      final files = await Future.wait(paths.map(pastedFile));
      if (!mounted) return;
      addPendingAttachments(files);
      return;
    }
    final image = await Pasteboard.image;
    if (image != null) {
      await sendImageFromClipBoard(image);
      return;
    }
    // No image in clipboard — fall back to pasting text
    final textData = await Clipboard.getData('text/plain');
    if (textData?.text != null) {
      final selection = sendController.selection;
      final text = sendController.text;
      final newText = text.replaceRange(
        selection.start,
        selection.end,
        textData!.text!,
      );
      sendController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(
          offset: selection.start + textData.text!.length,
        ),
      );
      onInputBarChanged(sendController.text);
    }
  }

  Future<void> openVideoCameraAction() async {
    final hadFocus = inputFocus.hasFocus;
    inputFocus.unfocus();
    final file = await ImagePicker().pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(minutes: 1),
    );
    if (file == null) return _restoreFocus(hadFocus);
    if (!mounted) return;

    addPendingAttachments([file]);
  }

  Future<void> onVoiceMessageSend(
    String path,
    int duration,
    List<int> waveform,
    String fileName,
  ) async {
    final target = await askBeforeSending(composerRoom);
    if (target == null || !mounted) return;
    final proceed = await showTrustUserInRoomDialog(context, target);
    if (!mounted || !proceed) return;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    final bytesResult = await showFutureLoadingDialog(
      context: context,
      future: () => XFile(path).readAsBytes(),
    );
    var bytes = bytesResult.result;
    if (bytes == null) return;

    // Android's MediaMuxer writes broken Ogg containers:
    if (PlatformInfos.isAndroid && fileName.endsWith('.ogg')) {
      bytes = remuxOggOpus(bytes);
    }

    final mimeType = lookupMimeType(fileName, headerBytes: bytes);
    final extension = mimeType == null ? null : extensionFromMime(mimeType);
    if (extension != null) {
      fileName =
          'voice_message_${DateTime.now().millisecondsSinceEpoch}.$extension';
    }

    final file = MatrixAudioFile(
      bytes: bytes,
      name: fileName,
      mimeType: mimeType,
    );

    try {
      // Voice messages are only checked against the room's bridge: one it
      // would refuse, or over its size limit, is not sent.
      await adaptMediaForRoom(
        features: await RoomFeatures.load(target),
        file: file,
        msgType: CapabilityMsgType.voice,
        allowFileFallback: false,
      );
      FeedbackCues.instance.messageSent();
      await target.sendFileEvent(
        file,
        inReplyTo: replyEvent,
        threadRootEventId: activeThreadId,
        extraContent: {
          'info': {...file.info, 'duration': duration},
          'org.matrix.msc3245.voice': {},
          'org.matrix.msc1767.audio': {
            'duration': duration,
            'waveform': waveform,
          },
        },
      );
    } catch (e) {
      if (!mounted) return;
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(e.toLocalizedString(context))),
      );
      return;
    }
    setState(() {
      replyEvent = null;
    });
    _afterNewMessage();
    return;
  }

  void hideEmojiPicker() {
    setState(() => showEmojiPicker = false);
  }

  /// Closes the emoji popover, if it is open, and gives the composer focus.
  void closeEmojiPopover() {
    if (showEmojiPicker) emojiPickerAction();
  }

  /// Whether the composer shows an emoji button: on the desktops, and on
  /// phones and tablets, whose keyboards have the emoji, where the chat
  /// offers stickers, which only the app's own picker lists.
  bool get emojiButtonShown => PlatformInfos.isDesktop || _stickersOffered;

  /// Whether the emoji picker opens as a popover anchored to the emoji
  /// button (EmojiPopover), on the desktops and on a tablet showing two
  /// columns, rather than as the panel in the keyboard's place.
  bool get emojiPickerAsPopover =>
      PlatformInfos.isDesktop || FluffyThemes.isColumnMode(context);

  /// The composer's pill, which the emoji popover opens above.
  final composerPillKey = GlobalKey();

  bool get _stickersOffered => MatrixFeatures.forClient(
    room.client,
  ).isRelevant(MatrixFeature.customEmotes, room: room);

  /// Opens or closes the emoji picker. The composer gives up focus while it
  /// is open and takes it back when it closes.
  void emojiPickerAction() {
    if (showEmojiPicker) {
      inputFocus.requestFocus();
    } else {
      inputFocus.unfocus();
    }
    setState(() {
      showEmojiPicker = !showEmojiPicker;
      showAttachmentPanel = false;
    });
  }

  void _inputFocusListener() {
    if ((showEmojiPicker || showAttachmentPanel) && inputFocus.hasFocus) {
      setState(() {
        showEmojiPicker = false;
        showAttachmentPanel = false;
      });
    }
    if (PlatformInfos.isWindows) _watchEmojiPanel(inputFocus.hasFocus);
  }

  Timer? _emojiPanelWatcher;

  /// The Windows emoji panel (Win+.) copies a picked GIF to the clipboard,
  /// since Flutter's text field cannot take it directly. While the composer
  /// has focus, a GIF the panel copies is staged as if the user had pasted
  /// it; should a paste follow, [_pasteClipboardGif] does not stage it twice.
  void _watchEmojiPanel(bool composerFocused) {
    _emojiPanelWatcher?.cancel();
    _emojiPanelWatcher = null;
    if (!composerFocused) return;
    var sequence = WindowsClipboard.sequenceNumber;
    _emojiPanelWatcher = Timer.periodic(const Duration(milliseconds: 300), (_) {
      final current = WindowsClipboard.sequenceNumber;
      if (current == sequence) return;
      sequence = current;
      if (WindowsClipboard.holdsEmojiPanelContent) {
        _pasteClipboardGif();
      }
    });
  }

  Future<void> sendLocationAction() async {
    await showAdaptiveDialog(
      context: context,
      builder: (c) => SendLocationDialog(room: composerRoom),
    );
  }

  String _getSelectedEventString() {
    var copyString = '';
    final events = actionEvents;
    if (events.length == 1) {
      return events.first.getDisplayEvent(timeline!).body;
    }
    for (final event in events) {
      if (copyString.isNotEmpty) copyString += '\n\n';
      copyString += event.getDisplayEvent(timeline!).body;
    }
    return copyString;
  }

  /// Copies the selected messages. Copying a message reads it, so each room
  /// they are in is marked read up to its newest copied one (see
  /// [markReadUpTo]), also where [setReadMarker] holds back: opened at a
  /// message, scrolled up, or with the window in the background.
  void copyEventsAction() {
    Clipboard.setData(ClipboardData(text: _getSelectedEventString()));
    final newestPerRoom = <String, Event>{};
    for (final event in actionEvents) {
      final newest = newestPerRoom[event.room.id];
      if (newest == null ||
          event.originServerTs.isAfter(newest.originServerTs)) {
        newestPerRoom[event.room.id] = event;
      }
    }
    for (final event in newestPerRoom.values) {
      markReadUpTo(event).catchError(
        (Object e, StackTrace s) =>
            Logs().w('Unable to mark a copied message read', e, s),
      );
    }
    setState(() {
      showEmojiPicker = false;
      _endAction();
    });
  }

  Future<void> reportEventAction() async {
    final event = actionEvents.single;
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    if (!mounted) return;
    final reason = await showTextInputDialog(
      context: context,
      title: l10n.whyDoYouWantToReportThis,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      hintText: l10n.reason,
    );
    if (reason == null || reason.isEmpty) return;
    if (!mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => Matrix.of(
        context,
      ).client.reportEvent(event.roomId!, event.eventId, reason: reason),
    );
    if (result.error != null) return;
    if (!mounted) return;
    setState(() {
      showEmojiPicker = false;
      _endAction();
    });
    scaffoldMessenger.showSnackBar(
      SnackBar(content: Text(l10n.contentHasBeenReported)),
    );
  }

  /// Whether the single selected message came from someone this account
  /// can still block: not someone on a bridged network, whom blocking in
  /// Matrix would only hide here (see NetworkColors.isFromBridge).
  bool get canBlockSelectedSender {
    if (actionEvents.length != 1) return false;
    final event = actionEvents.single;
    final senderId = event.senderId;
    final client = room.client;
    return senderId != client.userID &&
        senderId.sigil == '@' &&
        !client.ignoredUsers.contains(senderId) &&
        !NetworkColors.isFromBridge(event);
  }

  /// Whether the single selected message can be reported to the account's
  /// server: one that was sent, by someone other than the user, and not by
  /// someone on a bridged network, whose network the report would not
  /// reach.
  bool get canReportSelectedEvent =>
      actionEvents.length == 1 &&
      actionEvents.single.status.isSent &&
      actionEvents.single.senderId != actionEvents.single.room.client.userID &&
      !NetworkColors.isFromBridge(actionEvents.single);

  /// Blocks the selected message's sender after a confirmation: the same
  /// ignore list as Settings > Security > Blocked users.
  Future<void> blockSenderAction() async {
    final event = actionEvents.single;
    final l10n = L10n.of(context);
    final sender = event.senderFromMemoryOrFallback;
    final consent = await showOkCancelAlertDialog(
      context: context,
      title: l10n.blockUserQuestion(sender.calcDisplayname()),
      message: l10n.blockListDescription,
      okLabel: l10n.block,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    if (consent != OkCancelResult.ok || !mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => room.client.ignoreUser(event.senderId),
    );
    if (result.error != null || !mounted) return;
    setState(() {
      showEmojiPicker = false;
      _endAction();
    });
  }

  Future<void> deleteErrorEventsAction() async {
    try {
      if (selectedEvents.any((event) => event.status != EventStatus.error)) {
        throw Exception(
          'Tried to delete failed to send events but one event is not failed to sent',
        );
      }
      for (final event in selectedEvents) {
        await event.cancelSend();
      }
      setState(selectedEvents.clear);
    } catch (e, s) {
      if (!mounted) return;
      ErrorReporter(
        context,
        'Error while delete error events action',
      ).onErrorCallback(e, s);
    }
  }

  /// Redacts [actionEvents] after asking for a reason, under the title of
  /// [redactLabel], or, [forMe], after a question that says the message
  /// goes for the user alone (the Delete action, see
  /// [canDeleteSelectedEventsForMe]).
  Future<void> redactEventsAction({bool forMe = false}) async {
    final events = List<Event>.of(actionEvents);
    final title = redactLabel(L10n.of(context));
    final reasonInput = forMe
        ? await _confirmDeleteForMe()
        : events.any((event) => event.status.isSent)
        ? await showTextInputDialog(
            context: context,
            title: title,
            message: L10n.of(context).redactMessageDescription,
            isDestructive: true,
            hintText: L10n.of(context).optionalRedactReason,
            maxLength: 255,
            maxLines: 3,
            minLines: 1,
            okLabel: L10n.of(context).remove,
            cancelLabel: L10n.of(context).cancel,
          )
        : null;
    if (reasonInput == null) return;
    final reason = reasonInput.isEmpty ? null : reasonInput;
    if (!mounted) return;
    await showFutureLoadingDialog(
      context: context,
      futureWithProgress: (onProgress) async {
        final count = events.length;
        for (final (i, event) in events.indexed) {
          onProgress(i / count);
          if (event.status.isSent) {
            if (event.canRedact) {
              await event.redactEvent(reason: reason);
            } else {
              final client = currentRoomBundle.firstWhere(
                (cl) => events.first.senderId == cl!.userID,
                orElse: () => null,
              );
              if (client == null) {
                return;
              }
              final room = client.getRoomById(
                sendRouter.route(
                  SendAction.redaction,
                  eventRoomId: event.roomId,
                ),
              )!;
              await Event.fromJson(
                event.toJson(),
                room,
              ).redactEvent(reason: reason);
            }
          } else {
            await event.cancelSend();
          }
        }
      },
    );
    setState(() {
      showEmojiPicker = false;
      _endAction();
    });
  }

  /// Asks before deleting for the user alone: an empty reason once the user
  /// agrees, null when they do not.
  Future<String?> _confirmDeleteForMe() async {
    final l10n = L10n.of(context);
    final consent = await showOkCancelAlertDialog(
      context: context,
      title: l10n.deleteForMe,
      message: l10n.deleteForMeDescription,
      okLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    return consent == OkCancelResult.ok ? '' : null;
  }

  List<Client?> get currentRoomBundle {
    final clients = Matrix.of(context).currentBundle!;
    clients.removeWhere((c) => c!.getRoomById(roomId) == null);
    return clients;
  }

  /// Whether Undo send (Remove, on someone else's message) is offered for
  /// [actionEvents]: each is sent, the user may redact it, and its room's
  /// bridge deletes it for everyone on the network now (see
  /// [RoomFeatures.allowsDeleteOf]).
  bool get canRedactSelectedEvents => _mayRedactSelectedEvents(
    (event) => RoomFeatures.of(event.room).allowsDeleteOf(event.originServerTs),
  );

  /// What the redaction of [actionEvents] is called: Undo send when they
  /// are all the user's own messages, Remove when any is someone else's,
  /// which only a moderator may redact.
  String redactLabel(L10n l10n) =>
      actionEvents.every(
        (event) => currentRoomBundle.any((cl) => cl?.userID == event.senderId),
      )
      ? l10n.undoSend
      : l10n.removeMessage;

  /// Whether Delete, for the user alone, is offered for [actionEvents]:
  /// each is sent, the user may redact it, and its room's bridge deletes
  /// messages for the user alone rather than for everyone (see
  /// [RoomFeatures.allowsDeleteForMe]). It redacts, as Undo send does.
  bool get canDeleteSelectedEventsForMe => _mayRedactSelectedEvents(
    (event) => RoomFeatures.of(event.room).allowsDeleteForMe,
  );

  /// Whether every one of [actionEvents] is sent, the user may redact it,
  /// and [bridgeTakes] it.
  bool _mayRedactSelectedEvents(bool Function(Event event) bridgeTakes) {
    if (isArchived) return false;
    final clients = Matrix.of(context).currentBundle;
    for (final event in actionEvents) {
      if (!event.status.isSent) return false;
      if (event.canRedact == false &&
          !(clients!.any((cl) => event.senderId == cl!.userID))) {
        return false;
      }
      if (!bridgeTakes(event)) return false;
    }
    return true;
  }

  bool get canPinSelectedEvents {
    final events = actionEvents;
    if (isArchived ||
        events.length != 1 ||
        !roomForEvent(
          events.single,
          SendAction.pin,
        ).canChangeStateEvent(EventTypes.RoomPinnedEvents) ||
        !events.single.status.isSent ||
        activeThreadId != null) {
      return false;
    }
    return true;
  }

  /// Whether Edit is offered for [actionEvents]: one sent message of the
  /// user's that its room's bridge takes an edit of now (see
  /// [bridgeAllowsEdit]).
  bool get canEditSelectedEvents {
    final events = actionEvents;
    if (isArchived || events.length != 1 || !events.first.status.isSent) {
      return false;
    }
    return currentRoomBundle.any((cl) => events.first.senderId == cl!.userID) &&
        bridgeAllowsEdit(events.first);
  }

  /// Whether the bridge of [event]'s room takes an edit of it now: edits
  /// are supported, and [event] is within the room's `edit_max_age` and
  /// has had fewer than `edit_max_count` edits from its sender (see
  /// [RoomFeatures.allowsEditOf]). True in a room without a bridge's
  /// features.
  bool bridgeAllowsEdit(Event event) {
    final features = RoomFeatures.of(event.room);
    final timeline = this.timeline;
    final editCount = features.editMaxCount == null || timeline == null
        ? 0
        : event
              .aggregatedEvents(timeline, RelationshipTypes.edit)
              .where((edit) => edit.senderId == event.senderId)
              .length;
    return features.allowsEditOf(event.originServerTs, editCount: editCount);
  }

  Future<void> forwardEventsAction() async {
    if (actionEvents.isEmpty) return;
    final timeline = this.timeline;
    if (timeline == null) return;

    final forwardEvents = List<Event>.from(
      actionEvents,
    ).map((event) => event.getDisplayEvent(timeline)).toList();

    setState(_endAction);
    // The compose screen asks who to forward to, with the messages staged
    // in its composer.
    context.push(
      '/rooms/newprivatechat',
      extra: SharedDraft([
        for (final event in forwardEvents)
          ContentShareItem(forwardableContent(event.content)),
      ]),
    );
  }

  /// Whether a failed [event] may be sent through another network: in a
  /// merged contact, any message that is not an edit can (see
  /// [FailedSend.canMoveToOtherRoom]).
  bool canMoveToOtherNetwork(Event event) =>
      isMerged &&
      event.status == EventStatus.error &&
      FailedSend.canMoveToOtherRoom(event);

  /// The networks a failed [event] can be sent through instead: every other
  /// network of the merged contact, or none (see [canMoveToOtherNetwork]).
  List<MergedNetwork> failedSendTargets(Event event) {
    if (!canMoveToOtherNetwork(event)) return const [];
    return [
      for (final network
          in mergedNetworks(MatrixLocals(L10n.of(context))) ??
              const <MergedNetwork>[])
        if (network.room.id != event.roomId) network,
    ];
  }

  /// The name of the network [event] was sent through in a chat linked
  /// across networks, or null in a chat with one network.
  String? networkNameOf(Event event) => mergedNetworks(
    MatrixLocals(L10n.of(context)),
  )?.firstWhereOrNull((network) => network.room.id == event.roomId)?.name;

  /// Opens the options for a failed [event], or for one its bridge did not
  /// deliver (see [FailedSendSheet]).
  Future<void> showFailedSendOptions(Event event) async {
    final timeline = this.timeline;
    if (timeline == null) return;
    final bridgeFailure = event.status.isError
        ? null
        : BridgeSendFailures.of(timeline.events).of(event);
    if (!event.status.isError && bridgeFailure == null) return;
    final network = networkNameOf(event);
    final choice = await showAdaptiveBottomSheet<FailedSendChoice>(
      context: context,
      builder: (context) => FailedSendSheet(
        preview: failedSendPreview(context, event),
        network: network,
        networkColor: NetworkColors.bubbleColorOf(event.room),
        bridgeFailure: bridgeFailure,
        others: [
          for (final other in failedSendTargets(event))
            FailedSendTarget(
              room: other.room,
              name: other.name,
              color: NetworkColors.bubbleColorOf(other.room),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case RetryFailedSend():
        FailedSend.retry(event, timeline);
      case ResendFailedVia(:final room):
        await resendVia(event, room);
      case CancelFailedSend():
        await FailedSend.cancel(event, timeline);
      case SendFailedAgain():
        await FailedSend.sendAgain(event.getDisplayEvent(timeline));
      case null:
        break;
    }
  }

  /// The room the selection bar and context menu offer for a failed
  /// [event]: the next network of the merged contact, or null for no offer.
  Room? fallbackRoomFor(Event event) {
    final roomId = event.roomId;
    final contact = mergedContact;
    if (!canMoveToOtherNetwork(event) || contact == null || roomId == null) {
      return null;
    }
    final next = sendRouter.nextRoomAfter(roomId);
    return next == null ? null : contact.roomById(next);
  }

  /// The name of the network [fallbackRoomFor] offers for [event].
  String? fallbackNetworkName(Event event) {
    final target = fallbackRoomFor(event);
    if (target == null) return null;
    return mergedNetworks(
      MatrixLocals(L10n.of(context)),
    )?.firstWhereOrNull((network) => network.room == target)?.name;
  }

  /// Sends the failed [event] again through the next network and drops the
  /// failed copy. Only on the user's request, never by itself.
  Future<void> resendViaFallback(Event event) async {
    final target = fallbackRoomFor(event);
    if (target == null) return;
    setState(selectedEvents.clear);
    await resendVia(event, target);
  }

  /// Sends the failed [event] through [target] and drops the failed copy,
  /// after the check that [target]'s people are trusted.
  Future<void> resendVia(Event event, Room target) async {
    final timeline = this.timeline;
    if (timeline == null) return;
    final proceed = await showTrustUserInRoomDialog(context, target);
    if (!mounted || !proceed) return;
    try {
      await FailedSend.resendVia(event, target, timeline);
    } catch (e, s) {
      if (!mounted) return;
      ErrorReporter(
        context,
        'Error while sending a failed message through another network',
      ).onErrorCallback(e, s);
    }
  }

  void sendAgainAction() {
    final timeline = this.timeline;
    if (timeline != null) FailedSend.retry(selectedEvents.first, timeline);
    setState(() => selectedEvents.clear());
  }

  void replyAction({Event? replyTo}) {
    setState(() {
      replyEvent = replyTo ?? selectedEvents.first;
      selectedEvents.clear();
    });
    inputFocus.requestFocus();
  }

  /// Scrolls the timeline to [eventId]. A thread reply is shown as its
  /// thread's root in the main timeline, unless [openThread] is set, which
  /// opens the thread and scrolls to the reply inside it.
  Future<void> scrollToEventId(
    String eventId, {
    bool highlightEvent = true,
    bool timelineReloaded = false,
    bool openThread = false,
  }) async {
    if (!mounted) return;
    releaseReadMarker();
    final foundEvent = timeline!.events.firstWhereOrNull(
      (event) => event.eventId == eventId,
    );

    final threadRootId =
        foundEvent?.relationshipType == RelationshipTypes.thread
        ? foundEvent?.relationshipEventId
        : null;
    if (activeThreadId == null && threadRootId != null) {
      if (!openThread) {
        return scrollToEventId(threadRootId, highlightEvent: highlightEvent);
      }
      enterThread(threadRootId);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => scrollToEventId(eventId, highlightEvent: highlightEvent),
      );
      return;
    }

    final eventIndex = foundEvent == null
        ? -1
        : timeline!.events
              .filterByVisibleInGui(
                exceptionEventId: eventId,
                threadId: activeThreadId,
              )
              .indexOf(foundEvent);

    if (eventIndex == -1) {
      if (foundEvent != null || timelineReloaded) return;
      setState(() {
        timeline = null;
        scrolledUp.value = false;
        loadTimelineFuture = _getTimeline(eventContextId: eventId).onError(
          ErrorReporter(
            context,
            'Unable to load timeline after scroll to ID',
          ).onErrorCallback,
        );
      });
      await loadTimelineFuture;
      WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
        scrollToEventId(
          eventId,
          highlightEvent: highlightEvent,
          timelineReloaded: true,
          openThread: openThread,
        );
      });
      return;
    }
    if (highlightEvent) {
      setState(() {
        scrollToEventIdMarker = eventId;
      });
      _forgetMarker?.cancel();
      _forgetMarker = Timer(BubbleHighlight.duration, () {
        if (!mounted || scrollToEventIdMarker != eventId) return;
        setState(() => scrollToEventIdMarker = null);
      });
    }
    await scrollController.scrollToIndex(
      eventIndex + 1,
      duration: FluffyThemes.animationDuration,
      preferPosition: AutoScrollPosition.middle,
    );
    _updateScrollController();
  }

  /// Watches for the local echo of every message this device sends into
  /// the chat, whichever way it went out (composer, attachment, sticker,
  /// voice, location, poll, resend), so [_revealOwnSend] can bring it into
  /// view. Messages from anyone else, or from the user's other devices,
  /// leave the reading position alone.
  StreamSubscription<Event>? _ownSends;

  /// The events that add a message to the chat. A reaction, an edit or a
  /// redaction is sent too, but changes a message already there, so it
  /// leaves the reading position alone.
  static const _newMessageTypes = {
    EventTypes.Message,
    EventTypes.Sticker,
    PollEventContent.startType,
  };

  bool _isOwnNewMessage(Event event) =>
      event.status.isSending &&
      _newMessageTypes.contains(event.type) &&
      event.relationshipType != RelationshipTypes.edit &&
      event.senderId == widget.room.client.userID &&
      (event.roomId == widget.room.id ||
          (mergedContact?.rooms.any((room) => room.id == event.roomId) ??
              false));

  /// Scrolls to the newest message after the user sent one, loading the
  /// newest messages first when the chat was showing a stretch of older
  /// history.
  Future<void> _revealOwnSend() async {
    if (!mounted || timeline == null) return;
    releaseReadMarker();
    if (timeline?.allowNewEvent == false) {
      await scrollDown();
      return;
    }
    if (!scrollController.hasClients || scrollController.position.pixels <= 0) {
      return;
    }
    await scrollController.animateTo(
      0,
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
    );
  }

  Future<void> scrollDown() async {
    releaseReadMarker();
    if (!timeline!.allowNewEvent) {
      setState(() {
        timeline = null;
        scrolledUp.value = false;
        loadTimelineFuture = _getTimeline().onError(
          ErrorReporter(
            context,
            'Unable to load timeline after scroll down',
          ).onErrorCallback,
        );
      });
      await loadTimelineFuture;
    }
    scrollController.jumpTo(0);
    // The list's first layout at the new offset can correct it by a few
    // pixels as the rows at the bottom are measured, leaving the newest
    // message partly under the composer. Jump again once that has run.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scrollController.hasClients && scrollController.position.pixels > 0) {
        scrollController.jumpTo(0);
      }
    });
  }

  void onEmojiSelected(_, Emoji? emoji) {
    typeEmoji(emoji);
    onInputBarChanged(sendController.text);
  }

  void typeEmoji(Emoji? emoji) {
    if (emoji == null) return;
    final text = sendController.text;
    final selection = sendController.selection;
    final start = selection.baseOffset == -1 ? 0 : selection.baseOffset;
    final newText = sendController.text.isEmpty
        ? emoji.emoji
        : text.replaceRange(selection.start, selection.end, emoji.emoji);
    sendController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        // don't forget an UTF-8 combined emoji might have a length > 1
        offset: start + emoji.emoji.length,
      ),
    );
  }

  void emojiPickerBackspace() {
    sendController
      ..text = sendController.text.characters.skipLast(1).toString()
      ..selection = TextSelection.fromPosition(
        TextPosition(offset: sendController.text.length),
      );
  }

  /// Escape leaves selection mode wherever focus is in the chat. A dialog or
  /// menu on top keeps the key for itself.
  bool _escapeClearsSelection(KeyEvent evt) {
    if (evt is! KeyDownEvent ||
        evt.logicalKey != LogicalKeyboardKey.escape ||
        !mounted ||
        selectedEvents.isEmpty) {
      return false;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        ModalRoute.of(focusContext) != ModalRoute.of(context)) {
      return false;
    }
    clearSelectedEvents();
    return true;
  }

  /// The message whose menu is open (see showMessageContextMenu), opened by
  /// a right click or a long press. While there is one, the selection's
  /// actions, and whether each is offered, are about it alone, and the
  /// selection, if any, stays as it is.
  Event? _menuEvent;

  /// The messages the selection's actions run on: the message whose menu
  /// is open, or else the selected ones.
  List<Event> get actionEvents {
    final menuEvent = _menuEvent;
    return menuEvent == null ? selectedEvents : [menuEvent];
  }

  /// Points the selection's actions at [event] for its menu, until
  /// [closeMenu].
  void openMenuFor(Event event) => _menuEvent = event;

  void closeMenu() => _menuEvent = null;

  /// Ends an action on [actionEvents]: one from a message's menu leaves the
  /// selection as it is; one from the selection clears it.
  void _endAction() {
    if (_menuEvent != null) {
      _menuEvent = null;
    } else {
      selectedEvents.clear();
    }
  }

  /// Whether a message's menu is open. Its reaction pill stands in for the
  /// picker under the selected message meanwhile.
  bool messageMenuOpen = false;

  void setMessageMenuOpen(bool open) => setState(() => messageMenuOpen = open);

  void clearSelectedEvents() => setState(() {
    selectedEvents.clear();
    showEmojiPicker = false;
  });

  void clearSingleSelectedEvent() {
    if (selectedEvents.length <= 1) {
      clearSelectedEvents();
    }
  }

  void _startEditingEvent(Event event, {bool clearSelection = false}) {
    final timeline = this.timeline;
    if (timeline == null) return;

    final client = currentRoomBundle.firstWhere(
      (c) => c?.userID == event.senderId,
      orElse: () => null,
    );
    if (client == null) return;

    setSendingClient(client);
    setState(() {
      pendingText = sendController.text;
      _pendingMentions = sendController.mentions;
      editEvent = event;
      // Its mentions come back bound, as they were picked.
      final edited = _textToEdit(event, timeline);
      sendController.setTextWithMentions(edited.text, edited.mentions);
      if (clearSelection) selectedEvents.clear();
    });
    inputFocus.requestFocus();
  }

  /// The text and mentions of [event] as the composer holds them to edit it.
  ({String text, List<ComposerMention> mentions}) _textToEdit(
    Event event,
    Timeline timeline,
  ) {
    final shown = event.getDisplayEvent(timeline);
    return mentionsToEdit(
      shown,
      shown.calcLocalizedBody(MatrixLocals(L10n.of(context)), hideReply: true),
    );
  }

  void editSelectedEventAction() {
    // The edit goes to the composer, which selection mode hides, so it
    // ends a selection even from a message's menu.
    _startEditingEvent(actionEvents.first, clearSelection: true);
  }

  void _editLastSentMessage() {
    final timeline = this.timeline;
    if (timeline == null) return;

    final events = timeline.events.filterByVisibleInGui(
      threadId: activeThreadId,
    );

    final lastOwnMessage = events.firstWhereOrNull(
      (e) =>
          e.type == EventTypes.Message &&
          e.messageType == MessageTypes.Text &&
          e.status.isSent &&
          !e.redacted &&
          currentRoomBundle.any((c) => c?.userID == e.senderId),
    );

    // Where the bridge takes no edit of it, Up does nothing, as the
    // message's menu then has no Edit.
    if (lastOwnMessage == null || !bridgeAllowsEdit(lastOwnMessage)) return;

    _startEditingEvent(lastOwnMessage);
  }

  Future<void> goToNewRoomAction() async {
    final result = await showFutureLoadingDialog(
      context: context,
      future: () async {
        final users = await room.requestParticipants(
          [Membership.join, Membership.leave],
          true,
          false,
        );
        users.sort((a, b) => a.powerLevel.level.compareTo(b.powerLevel.level));
        final via = users
            .map((user) => user.id.domain)
            .whereType<String>()
            .toSet()
            .take(10)
            .toList();
        return room.client.joinRoom(
          room
              .getState(EventTypes.RoomTombstone)!
              .parsedTombstoneContent
              .replacementRoom,
          via: via,
        );
      },
    );
    if (result.error != null) return;
    if (!mounted) return;
    context.go('/rooms/${result.result!}');

    await showFutureLoadingDialog(context: context, future: room.leave);
  }

  /// The message whose time shows under its bubble after a tap, if any.
  String? timeRevealedEventId;

  /// Shows the time under [event]'s bubble, or hides it when it already
  /// shows. One message at a time shows its time this way.
  void toggleMessageTime(Event event) => setState(
    () => timeRevealedEventId = timeRevealedEventId == event.eventId
        ? null
        : event.eventId,
  );

  /// The edited message whose earlier versions are unfolded above it, if any.
  String? editHistoryEventId;

  /// Unfolds the earlier versions of [event] above it, or, with null, folds
  /// them away. One message at a time shows its history, and the rest of the
  /// timeline dims meanwhile.
  void showEditHistory(Event? event) =>
      setState(() => editHistoryEventId = event?.eventId);

  void onSelectMessage(Event event) {
    if (!event.redacted) {
      if (selectedEvents.contains(event)) {
        setState(() => selectedEvents.remove(event));
      } else {
        setState(() => selectedEvents.add(event));
      }
      selectedEvents.sort(
        (a, b) => a.originServerTs.compareTo(b.originServerTs),
      );
    }
  }

  int? findChildIndexCallback(Key key, Map<String, int> thisEventsKeyMap) {
    // this method is called very often. As such, it has to be optimized for speed.
    if (key is! ValueKey) {
      return null;
    }
    final eventId = key.value;
    if (eventId is! String) {
      return null;
    }
    // first fetch the last index the event was at
    final index = thisEventsKeyMap[eventId];
    if (index == null) {
      return null;
    }
    // we need to +1 as 0 is the typing thing at the bottom
    return index + 1;
  }

  void onInputBarSubmitted(String _) {
    send();
    FocusScope.of(context).requestFocus(inputFocus);
  }

  void onAddPopupMenuButtonSelected(AddPopupMenuActions choice) {
    room.client.getConfig();

    switch (choice) {
      case AddPopupMenuActions.file:
        sendFileAction();
        return;
      case AddPopupMenuActions.image:
        sendFileAction(type: FileType.image);
        return;
      case AddPopupMenuActions.video:
        sendFileAction(type: FileType.video);
        return;
      case AddPopupMenuActions.poll:
        startPollAction();
        return;
      case AddPopupMenuActions.photoCamera:
        openCameraAction();
        return;
      case AddPopupMenuActions.videoCamera:
        openVideoCameraAction();
        return;
      case AddPopupMenuActions.location:
        sendLocationAction();
        return;
    }
  }

  Future<void> unpinEvent(String eventId) async {
    final response = await showOkCancelAlertDialog(
      context: context,
      title: L10n.of(context).unpin,
      message: L10n.of(context).confirmEventUnpin,
      okLabel: L10n.of(context).unpin,
      cancelLabel: L10n.of(context).cancel,
    );
    if (!mounted) return;
    if (response == OkCancelResult.ok) {
      // The pinned bar lists the pins of the room shown.
      final events = room.pinnedEventIds
        ..removeWhere((oldEvent) => oldEvent == eventId);
      _setPinnedQuickly(room, events, L10n.of(context).couldntUnpinMessage);
    }
  }

  /// Shows [eventIds] as [room]'s pins at once and sends them behind; if
  /// the server refuses, the pins go back and a snack bar says [failure].
  Future<void> _setPinnedQuickly(
    Room room,
    List<String> eventIds,
    String failure,
  ) async {
    final change = room.setPinnedEventsQuickly(eventIds);
    setState(() {});
    final sent = await reportQuickActions(
      ScaffoldMessenger.of(context),
      failure,
      [change],
    );
    if (!sent && mounted) setState(() {});
  }

  void pinEvent() {
    // A pin is state of the room the message is in.
    final room = roomForEvent(actionEvents.first, SendAction.pin);
    final pinnedEventIds = room.pinnedEventIds;
    final selectedEventIds = actionEvents.map((e) => e.eventId).toSet();
    final unpin =
        selectedEventIds.length == 1 &&
        pinnedEventIds.contains(selectedEventIds.single);
    if (unpin) {
      pinnedEventIds.removeWhere(selectedEventIds.contains);
    } else {
      pinnedEventIds.addAll(selectedEventIds);
    }
    final l10n = L10n.of(context);
    _setPinnedQuickly(
      room,
      pinnedEventIds,
      unpin ? l10n.couldntUnpinMessage : l10n.couldntPinMessage,
    );
  }

  Timer? _storeInputTimeoutTimer;
  static const Duration _storeInputTimeout = Duration(milliseconds: 500);

  /// Height of the composer overlay as last laid out, which the timeline
  /// pads itself by, or null before its first layout.
  ///
  /// The composer changes height on every frame while the emoji picker,
  /// attachment panel or reply preview animates, so only the timeline's
  /// padding and the scroll-down button listen to this; the rest of the
  /// chat does not rebuild.
  final ValueNotifier<double?> inputBarHeight = ValueNotifier(null);

  Locale? _suggestionEmojisLocale;
  List<Emoji> _suggestionEmojis = const [];

  /// All emojis of [locale] for the composer's suggestions. The list has
  /// thousands of entries, so it is built once per locale rather than on
  /// every rebuild of the composer.
  List<Emoji> suggestionEmojisFor(Locale locale) {
    if (locale != _suggestionEmojisLocale) {
      _suggestionEmojisLocale = locale;
      _suggestionEmojis = getDefaultEmojiLocale(
        locale,
      ).fold(<Emoji>[], (emojis, category) => emojis..addAll(category.emoji));
    }
    return _suggestionEmojis;
  }

  Stream<bool>? _roomStateUpdates;
  Client? _roomStateUpdatesClient;
  String? _roomStateUpdatesRoomId;

  /// Rate limited state updates for this room, rebuilt only when the
  /// sending client or the room (a merged contact's target) changes. A
  /// stream created in [ChatView.build] would be resubscribed on every
  /// rebuild of the chat.
  Stream<bool> get roomStateUpdates {
    final client = room.client;
    final roomId = room.id;
    if (_roomStateUpdates == null ||
        _roomStateUpdatesClient != client ||
        _roomStateUpdatesRoomId != roomId) {
      _roomStateUpdatesClient = client;
      _roomStateUpdatesRoomId = roomId;
      _roomStateUpdates = client.onRoomState.stream
          .where((update) => update.roomId == roomId)
          .rateLimit(const Duration(seconds: 1));
    }
    return _roomStateUpdates!;
  }

  void onInputBarChanged(String text) {
    inputTextIsEmpty.value = text.isEmpty;

    _storeInputTimeoutTimer?.cancel();
    if (!_holdsShare) {
      _storeInputTimeoutTimer = Timer(_storeInputTimeout, () async {
        final prefs = Matrix.of(context).store;
        // The composer's text as it is now, which deleting a mention's last
        // word rewrites after the keyboard's change.
        await prefs.setString(_draftKey, sendController.text);
        if (sendController.mentions.isEmpty) {
          await prefs.remove(_draftMentionsKey);
        } else {
          await prefs.setString(_draftMentionsKey, sendController.mentionsJson);
        }
      });
    }
    if (text.endsWith(' ') && Matrix.of(context).hasComplexBundles) {
      final clients = currentRoomBundle;
      for (final client in clients) {
        final prefix = client!.sendPrefix;
        if ((prefix.isNotEmpty) &&
            text.toLowerCase() == '${prefix.toLowerCase()} ') {
          setSendingClient(client);
          setState(() {
            sendController.clear();
          });
          return;
        }
      }
    }
    if (AppSettings.sendTypingNotifications.value) {
      typingCoolDown?.cancel();
      typingCoolDown = Timer(const Duration(seconds: 2), () {
        if (!mounted) return;
        typingCoolDown = null;
        currentlyTyping = false;
        _typingRoom?.setTyping(false);
      });
      typingTimeout ??= Timer(const Duration(seconds: 30), () {
        typingTimeout = null;
        currentlyTyping = false;
      });
      final target = composerRoom;
      if (currentlyTyping && _typingRoom != target) {
        // The target changed while typing: stop in the old room first.
        _typingRoom?.setTyping(false);
        currentlyTyping = false;
      }
      if (!currentlyTyping) {
        currentlyTyping = true;
        _typingRoom = target;
        target.setTyping(
          true,
          timeout: const Duration(seconds: 30).inMilliseconds,
        );
      }
    }
  }

  /// Whether the composer's text was empty when it last changed.
  ///
  /// Only the attachment button and the send button look different with
  /// text in the composer, so they listen to this. Typing the first
  /// character or deleting the last one then rebuilds those two instead of
  /// the whole chat.
  final ValueNotifier<bool> inputTextIsEmpty = ValueNotifier(true);

  bool get isArchived =>
      {Membership.leave, Membership.ban}.contains(room.membership);

  void showEventInfo([Event? event]) =>
      (event ?? selectedEvents.single).showInfoDialog(context);

  void cancelReplyEventAction() => setState(() {
    if (editEvent != null) {
      sendController.setTextWithMentions(pendingText, _pendingMentions);
      pendingText = '';
      _pendingMentions = const [];
    }
    replyEvent = null;
    editEvent = null;
  });

  Future<void> _cancelEditWithConfirmation() async {
    final originalText = _textToEdit(editEvent!, timeline!).text;

    if (sendController.text != originalText) {
      final result = await showOkCancelAlertDialog(
        context: context,
        title: L10n.of(context).areYouSure,
        message: L10n.of(context).discardEdits,
        okLabel: L10n.of(context).ok,
        cancelLabel: L10n.of(context).cancel,
      );
      if (result == OkCancelResult.cancel) return;
    }

    cancelReplyEventAction();
  }

  late final ValueNotifier<bool> _displayChatDetailsColumn;

  /// Opens this chat's details from its title or menu: for a merged chat,
  /// the sheet that asks which network's details to open (see
  /// [openChatDetails]).
  void openDetails() => openChatDetails(
    context,
    room: room,
    mergedContact: isMerged ? mergedContact : null,
    toggleDetailsColumn: toggleDisplayChatDetailsColumn,
  );

  Future<void> toggleDisplayChatDetailsColumn() async {
    await AppSettings.displayChatDetailsColumn.setItem(
      !_displayChatDetailsColumn.value,
    );
    _displayChatDetailsColumn.value = !_displayChatDetailsColumn.value;
  }

  @override
  Widget build(BuildContext context) {
    final page = _buildPage(context);
    // Inside the share sheet, the sheet sees to leaving.
    if (widget.share?.fromShareIntent != true || widget.sheet != null) {
      return page;
    }
    // Leaving a share from the share sheet unsent drops it with the page
    // and goes back to the app that shared.
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _holdsShare) AndroidDirectShare.returnToSourceApp();
      },
      child: page,
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = Theme.of(context);
    return Actions(
      actions: kIsWeb
          ? {}
          : <Type, Action<Intent>>{
              PasteTextIntent: CallbackAction<PasteTextIntent>(
                onInvoke: (PasteTextIntent intent) =>
                    _handleClipboardImagePaste(),
              ),
            },
      child: Row(
        children: [
          Expanded(child: ChatView(this)),
          ValueListenableBuilder(
            valueListenable: _displayChatDetailsColumn,
            builder: (context, displayChatDetailsColumn, _) =>
                !FluffyThemes.isThreeColumnMode(context) ||
                    room.membership != Membership.join ||
                    !displayChatDetailsColumn
                ? const SizedBox(height: double.infinity, width: 0)
                : Container(
                    width: FluffyThemes.columnWidth,
                    clipBehavior: Clip.hardEdge,
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(width: 1, color: theme.dividerColor),
                      ),
                    ),
                    child: ChatDetails(
                      roomId: roomId,
                      embeddedCloseButton: IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: toggleDisplayChatDetailsColumn,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

enum AddPopupMenuActions {
  image,
  video,
  file,
  poll,
  photoCamera,
  videoCamera,
  location,
}
