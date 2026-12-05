// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The picture a bubble or tile showed of a message, handed to the viewer
/// it opens: [picture] is the widget it drew in a box [size] large, and
/// [aspectRatio] the shape (width over height) of the decoded image in it.
class ShownPicture {
  final Widget picture;
  final Size size;
  final double? aspectRatio;

  const ShownPicture({
    required this.picture,
    required this.size,
    this.aspectRatio,
  });

  /// What is drawn for [event] under [context], such as the bubble or tile
  /// it is opened from: the child of its [Hero], or null without one.
  static ShownPicture? of(BuildContext context, Event event) {
    Hero? hero;
    RenderBox? box;
    // The largest picture under the hero: a placeholder the bubble keeps
    // for its cross fade, such as a blur hash, is a tiny one.
    ui.Image? largest;
    void visit(Element element) {
      final widget = element.widget;
      final render = element.renderObject;
      if (hero == null) {
        if (widget is Hero && widget.tag == event.eventId) {
          hero = widget;
          if (render is RenderBox && render.hasSize) box = render;
        }
      } else if (widget is RawImage && render is RenderImage) {
        final image = render.image;
        if (image != null &&
            image.height > 0 &&
            image.width * image.height >
                (largest?.width ?? 0) * (largest?.height ?? 0)) {
          largest = image;
        }
      }
      element.visitChildren(visit);
    }

    if (context is! Element || !context.mounted) return null;
    context.visitChildren(visit);
    final found = hero;
    final size = box?.size;
    if (found == null || size == null || size.isEmpty) return null;
    return ShownPicture(
      picture: found.child,
      size: size,
      aspectRatio: largest == null ? null : largest!.width / largest!.height,
    );
  }
}

/// A picture in the phone's media viewer, as Google Photos opens one: from
/// the first frame a box of the picture's own shape, fitted to the screen,
/// showing what is already here of it until the picture itself is loaded
/// and fades in over it, filling the same box. The box never changes size
/// as the file arrives, so the hero flight from the bubble ends where the
/// picture settles.
///
/// What is already here is [shown], the very picture the bubble drew,
/// which needs no decoding, else the bytes the bubble's picture was loaded
/// from, kept under its message in its room's cache.
///
/// The box's shape comes from the size the event states, else the shape of
/// the picture [shown] holds, else a square, the shape of a bubble that
/// knows no size. With a stated size the picture is never drawn larger than
/// it is, as an [Image] would draw it.
class ViewerPicture extends StatelessWidget {
  final Event event;

  /// The picture the viewer was opened from, when it is [event]'s.
  final ShownPicture? shown;

  const ViewerPicture({required this.event, this.shown, super.key});

  /// The picture's size in logical pixels as the event states it, if it
  /// does.
  static Size? statedSize(Event event) {
    final width = event.infoMap.tryGet<num>('w');
    final height = event.infoMap.tryGet<num>('h');
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    return Size(width.toDouble(), height.toDouble());
  }

  /// The box [event]'s picture fills within [constraints].
  static Size fittedSize(
    Event event,
    BoxConstraints constraints, {
    double? aspectRatio,
  }) {
    final stated = statedSize(event);
    if (stated != null) {
      return constraints.constrainSizeAndAttemptToPreserveAspectRatio(stated);
    }
    final ratio = aspectRatio != null && aspectRatio.isFinite && aspectRatio > 0
        ? aspectRatio
        : 1.0;
    final biggest = constraints.biggest;
    // Fitted to the space, as large as it allows.
    return biggest.width / biggest.height > ratio
        ? Size(biggest.height * ratio, biggest.height)
        : Size(biggest.width, biggest.width / ratio);
  }

  /// What flies between a bubble and the viewer. Opening, the bubble's own
  /// picture, scaled to the box it flies in, lies under the viewer's
  /// picture, so the first frames show it while the viewer's picture still
  /// decodes, as a video's poster does. Closing, the viewer's picture flies
  /// alone.
  static Widget flight(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext from,
    BuildContext to,
  ) {
    final opening = direction == HeroFlightDirection.push;
    final viewer = (opening ? to : from).widget as Hero;
    if (!opening) return viewer.child;
    final bubble = from.widget as Hero;
    final bubbleBox = from.findRenderObject() as RenderBox?;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (bubbleBox != null && bubbleBox.hasSize)
          FittedBox(
            child: SizedBox.fromSize(size: bubbleBox.size, child: bubble.child),
          ),
        viewer.child,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = this.shown;
    // The bubble's picture, kept under its message's key in its room.
    final thumbnail = shown != null
        ? null
        : MxcImage.cachedBytes(
            event.room.id,
            event.transactionId ?? event.eventId,
          );
    final screen = MediaQuery.sizeOf(context);
    final decodeWidth =
        (screen.shortestSide * MediaQuery.devicePixelRatioOf(context)).round();
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox.fromSize(
        size: fittedSize(event, constraints, aspectRatio: shown?.aspectRatio),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (shown != null)
              FittedBox(
                child: SizedBox.fromSize(
                  size: shown.size,
                  child: shown.picture,
                ),
              )
            else if (thumbnail != null)
              Image(
                // Decoded no wider than the screen: a bubble without a
                // thumbnail holds the whole file.
                image: ResizeImage(
                  MemoryImage(thumbnail),
                  width: decodeWidth,
                  allowUpscaling: false,
                ),
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            MxcImage(
              event: event,
              // Fills the box from the first frame, so nothing moves when
              // the file arrives or decodes.
              width: double.infinity,
              height: double.infinity,
              centered: true,
              fit: BoxFit.contain,
              isThumbnail: false,
              animated: true,
              // Keeps a 12 MP photo from becoming a 48 MB texture; 4096 px
              // still leaves headroom for pinch zoom.
              maxDecodeDimension: 4096,
              // The default placeholder, a spinner, only when nothing of
              // the picture is shown under it.
              placeholder: shown != null || thumbnail != null
                  ? (_) => const SizedBox.shrink()
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
