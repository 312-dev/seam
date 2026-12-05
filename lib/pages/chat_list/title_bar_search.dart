// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/client_chooser_button.dart';
import 'package:fluffychat/pages/chat_list/search_open_motion.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Links a window title bar that holds the chat list's search field and
/// account button to the chat list they act on. The title bar sits above
/// the app's router, so the list registers itself here, and the field's
/// text and focus live here rather than in any one list: the list is built
/// anew when the window crosses into or out of the column layout, and it is
/// not built at all while settings fill the column layout.
class TitleBarSearch {
  /// Brings the chat list on screen, from wherever the app is.
  final VoidCallback showChatList;

  TitleBarSearch({required this.showChatList});

  final TextEditingController textController = TextEditingController();
  final FocusNode focusNode = FocusNode(debugLabel: 'title bar search');

  /// The chat list the title bar acts on: the one registered last that is
  /// still up, or null while there is none.
  final ValueNotifier<ChatListController?> list = ValueNotifier(null);

  /// Changes after the chat list rebuilds, for the parts of the title bar
  /// that show its search state.
  final ValueNotifier<int> listState = ValueNotifier(0);

  final _lists = <ChatListController>[];
  bool _publishScheduled = false;
  bool _disposed = false;

  /// The title bar search above [context], if there is one.
  static TitleBarSearch? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TitleBarSearchScope>()?.search;

  void register(ChatListController controller) {
    _lists.add(controller);
    _publish();
  }

  void unregister(ChatListController controller) {
    _lists.remove(controller);
    _publish();
  }

  /// Called by the chat list whenever it rebuilds.
  void listChanged() => _publish();

  /// Passes changes on after the current frame. Lists register, rebuild and
  /// go away while the tree is being built or torn down, when the title bar
  /// cannot be rebuilt.
  void _publish() {
    if (_publishScheduled || _disposed) return;
    _publishScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _publishScheduled = false;
        if (_disposed) return;
        final current = _lists.lastOrNull;
        if (list.value != current) {
          list.value = current;
          // Text typed while no list was up, or in the list this one
          // replaces, carries on as this list's search.
          final text = textController.text;
          if (current != null && text.isNotEmpty) current.onSearchEnter(text);
        }
        listState.value++;
      })
      ..ensureVisualUpdate();
  }

  /// Whether the chat list is up and in view, rather than covered by
  /// another page in the single column layout or not built at all.
  bool get listOnScreen {
    final controller = list.value;
    if (controller == null || !controller.mounted) return false;
    final context = controller.context;
    if (FluffyThemes.isColumnMode(context)) return true;
    return GoRouter.of(context).routerDelegate.currentConfiguration.uri.path ==
        '/rooms';
  }

  void _showListIfHidden() {
    if (!listOnScreen) showChatList();
  }

  /// Puts the cursor in the field with its text selected, bringing the chat
  /// list on screen for the results.
  void focus() {
    _showListIfHidden();
    focusNode.requestFocus();
    textController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: textController.text.length,
    );
  }

  void _onTap() => _showListIfHidden();

  void _onChanged(String text) {
    _showListIfHidden();
    final controller = list.value;
    if (controller != null && controller.mounted) {
      controller.onSearchEnter(text);
    }
  }

  /// Ends the search: clears the field, leaves it and shows the list as it
  /// was.
  void cancel() {
    final controller = list.value;
    if (controller != null && controller.mounted) {
      controller.cancelSearch();
      return;
    }
    textController.clear();
    focusNode.unfocus();
  }

  void dispose() {
    _disposed = true;
    textController.dispose();
    focusNode.dispose();
    list.dispose();
    listState.dispose();
  }
}

/// Makes [search] available to the chat list below.
class TitleBarSearchScope extends InheritedWidget {
  final TitleBarSearch search;

  const TitleBarSearchScope({
    required this.search,
    required super.child,
    super.key,
  });

  @override
  bool updateShouldNotify(TitleBarSearchScope oldWidget) =>
      search != oldWidget.search;
}

/// The search field of a title bar: a 32 high pill with a search icon, the
/// hint, and at its end the Ctrl+K shortcut. Typing searches the chat list
/// as its own field does, and clearing the text keeps the search open;
/// Escape and the close button end it, and Ctrl+K anywhere in the window
/// comes here.
///
/// Its hints fade out as the window narrows it, before they would be cut
/// off: the Ctrl+K hint from [shortcutWidth] wide to 300, the hint from
/// [hintWidth] to [iconOnlyWidth], the search icon moving to the middle as
/// the hint goes. Under [hintWidth] it is a button, down to a round one as
/// high as the field, that opens into the field across the bar: the title
/// bar widens it to [openWidth] as [open] runs through [SearchOpenMotion],
/// and the search icon, staying where it was, turns into the close button
/// at the field's end.
class TitleBarSearchField extends StatefulWidget {
  final TitleBarSearch search;

  /// The field's width at rest.
  final double restWidth;

  /// The field's width open, while it is a button at rest (under
  /// [hintWidth]).
  final double openWidth;

  /// How far through [SearchOpenMotion] the field is, 0 at rest and 1 open,
  /// and the motion's easing of it.
  final double open;
  final double grown;

  const TitleBarSearchField({
    required this.search,
    required this.restWidth,
    required this.openWidth,
    this.open = 0,
    this.grown = 0,
    super.key,
  });

  static const double height = 32;

  /// From this width down the Ctrl+K hint fades out, gone at 300.
  static const double shortcutWidth = 360;

  /// The narrowest the field shows its whole hint at. Under it the field is
  /// a button that opens into the field, and the hint fades out.
  static const double hintWidth = 136;

  /// From this width down the field shows only its search icon.
  static const double iconOnlyWidth = 96;

  @override
  State<TitleBarSearchField> createState() => _TitleBarSearchFieldState();
}

class _TitleBarSearchFieldState extends State<TitleBarSearchField> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Ctrl+K, unless it went to another window.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyK ||
        !mounted) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        View.maybeOf(focusContext) != View.maybeOf(context)) {
      return false;
    }
    widget.search.focus();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final search = widget.search;
    final onField = theme.colorScheme.onSurfaceVariant;
    final textStyle = theme.textTheme.bodyMedium!.copyWith(
      fontSize: 14,
      color: theme.colorScheme.onSurface,
    );
    final rest = widget.restWidth;
    final button = rest < TitleBarSearchField.hintWidth;
    final open = button ? widget.open : 0.0;
    final contentIn = button ? SearchOpenMotion.contentIn.transform(open) : 1.0;
    final hint =
        ((rest - TitleBarSearchField.iconOnlyWidth) /
                (TitleBarSearchField.hintWidth -
                    TitleBarSearchField.iconOnlyWidth))
            .clamp(0.0, 1.0);
    final hintStyle = textStyle.copyWith(color: onField);
    // 12 in from the start beside the hint, in the middle without it.
    final iconInset = ui.lerpDouble((rest - 20) / 2, 12, hint)!;
    // The search icon's middle, from the field's end: where it is at rest,
    // and in a button moving to the close button's place as the field
    // opens.
    final iconEnd = ui.lerpDouble(
      rest - iconInset - 10,
      _closeEnd,
      button ? widget.grown : 0,
    )!;
    final icon = Icon(Icons.search_outlined, size: 20, color: onField);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // A click beside the text still lands in the field; a button at
        // rest opens it.
        onTap: search.focus,
        mouseCursor: button && open == 0
            ? SystemMouseCursors.click
            : SystemMouseCursors.text,
        // A button's growth into the field is its feedback; a ripple would
        // stay where the click was while the field grows past it.
        splashFactory: button ? NoSplash.splashFactory : null,
        child: SizedBox(
          height: TitleBarSearchField.height,
          child: Stack(
            children: [
              // Laid out at its full width from the start and revealed from
              // the end, so nothing in it moves while the field opens.
              Positioned.fill(
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerEnd,
                  minWidth: button ? widget.openWidth : rest,
                  maxWidth: button ? widget.openWidth : rest,
                  child: Opacity(
                    opacity: contentIn,
                    child: Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: button ? 12 : iconInset + 30,
                        end: button ? 2 * _closeEnd : 12,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: CallbackShortcuts(
                              bindings: {
                                const SingleActivator(
                                  LogicalKeyboardKey.escape,
                                ): search.cancel,
                              },
                              child: TextField(
                                controller: search.textController,
                                focusNode: search.focusNode,
                                textInputAction: TextInputAction.search,
                                textAlignVertical: TextAlignVertical.center,
                                style: textStyle,
                                onTap: search._onTap,
                                onChanged: search._onChanged,
                                decoration: InputDecoration.collapsed(
                                  hintText: L10n.of(context).search,
                                  hintStyle: hintStyle,
                                ),
                              ),
                            ),
                          ),
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              search.list,
                              search.listState,
                              search.textController,
                            ]),
                            builder: (context, _) =>
                                _trailing(context, button: button),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // A button's hint at rest, fading as the window narrows it
              // and giving way to the open field's.
              if (button && hint > 0 && contentIn < 1)
                PositionedDirectional(
                  start: iconInset + 30,
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: Opacity(
                        opacity: hint * (1 - contentIn),
                        child: Center(
                          child: Text(
                            L10n.of(context).search,
                            maxLines: 1,
                            softWrap: false,
                            style: hintStyle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              PositionedDirectional(
                end: iconEnd - 10,
                top: 0,
                bottom: 0,
                child: ExcludeSemantics(
                  child: button ? SearchOpenMotion.button(open, icon) : icon,
                ),
              ),
              if (button && open > 0)
                PositionedDirectional(
                  end: iconEnd - 12,
                  top: 4,
                  width: 24,
                  height: 24,
                  child: SearchOpenMotion.close(open, _close(context)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The close button's middle, from the field's end, in a field that
  /// opened from a button.
  static const double _closeEnd = 16;

  Widget _close(BuildContext context) => IconButton(
    tooltip: L10n.of(context).cancel,
    onPressed: widget.search.cancel,
    iconSize: 18,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 24, height: 24),
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    icon: const Icon(Icons.close_outlined),
  );

  /// The end of the field: progress while the list searches the server,
  /// the server the search goes to, and a clear button while there is text
  /// or the search is open; else the shortcut hint. A field opened from a
  /// button shows only the progress here, its close button being where its
  /// search icon was.
  Widget _trailing(BuildContext context, {required bool button}) {
    final theme = Theme.of(context);
    final search = widget.search;
    final controller = search.list.value;
    final searching = controller != null && controller.mounted;
    final hasText = search.textController.text.isNotEmpty;
    final progress = searching && controller.isSearching
        ? const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
          )
        : null;
    if (button) return progress ?? const SizedBox.shrink();
    if (!hasText && !(searching && controller.isSearchMode)) {
      final shortcut =
          ((widget.restWidth - 300) / (TitleBarSearchField.shortcutWidth - 300))
              .clamp(0.0, 1.0);
      if (shortcut == 0) return const SizedBox.shrink();
      return Opacity(
        opacity: shortcut,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            'Ctrl+K',
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: theme.colorScheme.outline,
            ),
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (progress != null)
          progress
        else if (searching &&
            controller.isSearchMode &&
            widget.restWidth >= 520 &&
            MatrixFeatures.forClient(
              Matrix.of(controller.context).client,
            ).isRelevant(MatrixFeature.explore))
          // The server whose public rooms the search lists, as the chat
          // list's own field offers it, while public rooms are searched.
          // Only the widest field has room.
          TextButton.icon(
            onPressed: controller.setServer,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 24),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 12),
            ),
            icon: const Icon(Icons.edit_outlined, size: 14),
            label: Text(
              controller.searchServer ??
                  Result(
                    () => Matrix.of(controller.context).client.homeserver?.host,
                  ).asValue?.value ??
                  '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        _close(context),
      ],
    );
  }
}

/// The account button of a title bar: the chat list's [ClientChooserButton]
/// at [size]. While no chat list is up, a click brings it on screen and
/// then opens the menu.
class TitleBarAccountButton extends StatelessWidget {
  final TitleBarSearch search;
  final double size;

  const TitleBarAccountButton({
    required this.search,
    this.size = 32,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: search.list,
    builder: (context, controller, _) => ClientChooserButton(
      controller,
      size: size,
      onPressedWithoutList: search.showChatList,
    ),
  );
}
