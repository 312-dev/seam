// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_details/chat_details_view.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/pages/settings/settings.dart';
import 'package:fluffychat/utils/file_selector.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

class ChatDetails extends StatefulWidget {
  final String roomId;
  final Widget? embeddedCloseButton;

  const ChatDetails({
    super.key,
    required this.roomId,
    this.embeddedCloseButton,
  });

  @override
  ChatDetailsController createState() => ChatDetailsController();
}

class ChatDetailsController extends State<ChatDetails> {
  bool displaySettings = false;

  void toggleDisplaySettings() =>
      setState(() => displaySettings = !displaySettings);

  String? get roomId => widget.roomId;

  /// Makes the media source of the details' media card, in place of the
  /// room's own, for tests and screenshots.
  @visibleForTesting
  static MediaBrowserSource Function(Room room)? debugMediaSource;

  final scrollController = ScrollController();

  /// Whether the large avatar and name have scrolled away, so the app bar
  /// shows a small copy of them.
  final titleCollapsed = ValueNotifier(false);

  /// How far the page scrolls before the app bar takes the title.
  static const collapseOffset = 200.0;

  /// The media of the room, for the media card; null until the room is
  /// known.
  MediaBrowserSource? mediaSource;
  MediaTileScope? mediaScope;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    titleCollapsed.value = scrollController.offset > collapseOffset;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (mediaSource != null) return;
    final room = Matrix.of(context).client.getRoomById(widget.roomId);
    if (room == null) return;
    final source = mediaSource =
        debugMediaSource?.call(room) ?? MediaBrowserSource.room(room);
    mediaScope = MediaTileScope(room.client, source);
  }

  @override
  void dispose() {
    scrollController.dispose();
    titleCollapsed.dispose();
    mediaSource?.dispose();
    super.dispose();
  }

  /// Opens the media browser of this room, on [kind] or on its overview.
  void openMediaBrowser(MediaKind? kind) => context.push(
    kind == null
        ? '/rooms/${widget.roomId}/media'
        : '/rooms/${widget.roomId}/media?kind=${kind.name}',
  );

  Future<void> setDisplaynameAction() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final room = Matrix.of(context).client.getRoomById(roomId!)!;
    final input = await showTextInputDialog(
      context: context,
      title: l10n.changeTheNameOfTheGroup,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      initialText: room.chatDisplayname(MatrixLocals(l10n)),
    );
    if (input == null) return;
    if (!mounted) return;
    final success = await showFutureLoadingDialog(
      context: context,
      future: () => room.setName(input),
    );
    if (!mounted) return;
    if (success.error == null) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.displaynameHasBeenChanged)),
      );
    }
  }

  Future<void> setTopicAction() async {
    final l10n = L10n.of(context);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final room = Matrix.of(context).client.getRoomById(roomId!)!;
    final input = await showTextInputDialog(
      context: context,
      title: l10n.setChatDescription,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      hintText: l10n.noChatDescriptionYet,
      initialText: room.topic,
      minLines: 4,
      maxLines: 8,
    );
    if (input == null) return;
    if (!mounted) return;
    final success = await showFutureLoadingDialog(
      context: context,
      future: () => room.setDescription(input),
    );
    if (!mounted) return;
    if (success.error == null) {
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.chatDescriptionHasBeenChanged)),
      );
    }
  }

  Future<void> setAvatarAction(AvatarAction action) async {
    final room = Matrix.of(context).client.getRoomById(roomId!);
    if (action == AvatarAction.remove) {
      await showFutureLoadingDialog(
        context: context,
        future: () => room!.setAvatar(null),
      );
      return;
    }
    MatrixFile file;
    if (action == AvatarAction.camera) {
      final result = await ImagePicker().pickImage(source: ImageSource.camera);
      if (result == null) return;
      file = MatrixFile(bytes: await result.readAsBytes(), name: result.path);
    } else {
      if (!mounted) return;
      final picked = await selectFiles(
        context,
        allowMultiple: false,
        type: FileType.image,
      );
      final pickedFile = picked.firstOrNull;
      if (pickedFile == null) return;
      file = MatrixFile(
        bytes: await pickedFile.readAsBytes(),
        name: pickedFile.name,
      );
    }
    if (!mounted) return;
    await showFutureLoadingDialog(
      context: context,
      future: () => room!.setAvatar(file),
    );
  }

  /// Leaves the group after the user confirms, and goes back to the chat
  /// list. A chat bridged to another network is deleted, as the chat menu
  /// says.
  Future<void> leaveGroupAction() async {
    final room = Matrix.of(context).client.getRoomById(roomId!);
    if (room == null) return;
    final l10n = L10n.of(context);
    final router = GoRouter.of(context);
    final plumbing = MatrixFeatures.forClient(
      room.client,
    ).isRelevant(MatrixFeature.roomPlumbing, room: room);
    final confirmed = await showOkCancelAlertDialog(
      context: context,
      title: l10n.areYouSure,
      message: plumbing
          ? l10n.archiveRoomDescription
          : l10n.deleteConversationDescription,
      okLabel: plumbing ? l10n.leave : l10n.deleteConversation,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    if (confirmed != OkCancelResult.ok || !mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: room.leave,
    );
    if (result.error == null) router.go('/rooms');
  }

  static const fixedWidth = 360.0;

  (Client, String, Stream<Object?>, Stream<Object?>)? _updateStreams;

  void _ensureUpdateStreams(Room room) {
    final cached = _updateStreams;
    if (cached != null &&
        identical(cached.$1, room.client) &&
        cached.$2 == room.id) {
      return;
    }
    final roomId = room.id;
    _updateStreams = (
      room.client,
      roomId,
      room.client.onRoomState.stream.where((update) => update.roomId == roomId),
      room.client.onSync.stream.where(
        (s) =>
            s.accountData?.any((data) => data.type == 'm.push_rules') ?? false,
      ),
    );
  }

  /// State updates of [room]. Created once per room and kept here: a
  /// StreamBuilder handed a stream made in build subscribes again on every
  /// rebuild of the page.
  Stream<Object?> roomStateUpdates(Room room) {
    _ensureUpdateStreams(room);
    return _updateStreams!.$3;
  }

  /// Syncs that change the push rules, kept like [roomStateUpdates].
  Stream<Object?> pushRuleUpdates(Room room) {
    _ensureUpdateStreams(room);
    return _updateStreams!.$4;
  }

  @override
  Widget build(BuildContext context) => ChatDetailsView(this);
}
