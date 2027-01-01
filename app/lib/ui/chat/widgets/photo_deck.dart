// Several pictures as a deck of physical cards (the Hark language), shared
// by sent attachments, assistant tool pictures and generated media. The
// form follows the count, as in Hark: one big card; two side by side, the
// left higher, mostly visible; three fanned like a hand of cards, the
// middle highest; four or more a rotating pile showing three. Every card
// keeps its picture's own aspect (mixed aspects share a middle line, never
// a common crop), no white print frame, a deep shadow. The front card
// follows the finger on any diagonal with a perspective turn to edge-on,
// flies out on a spring carrying the fling's velocity while the rest
// shuffle into place; a tap on a peeking card brings it forward. No count
// in the message. Tap opens the viewer at the front card.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// Below this width/height a picture is a particularly long image (more
/// than three times as tall as wide, e.g. a stitched scrolling
/// screenshot): shown whole it either shrinks to an unreadable strip or
/// eats half the screen, so in a message it folds — a lone one into the
/// paper-plane card, a deck card into the same small footprint. Ordinary
/// pictures stay unfolded, including portrait photos (9:16 ≈ 0.56) and
/// normal phone screenshots (9:19.5 ≈ 0.46).
const longImageAspect = 1 / 3;

/// The folded long image's footprint in a message.
const longImageFoldSize = Size(202, 112);

class PhotoDeck extends StatefulWidget {
  const PhotoDeck({
    super.key,
    required this.count,
    required this.pictureAt,
    required this.onOpen,
    this.aspectAt,
    this.deckId,
  });

  final int count;

  /// Builds picture [index] in its card [size] (fetched only when shown).
  /// A picture not here yet builds its white placeholder card in the same
  /// box, so the deck's form never jumps as pictures land one by one.
  final Widget Function(int index, Size size) pictureAt;

  /// Width / height of picture [index] when known; null gets a portrait card.
  final double? Function(int index)? aspectAt;

  /// Opens the viewer at picture [index].
  final ValueChanged<int> onOpen;

  /// Stable id of this deck (its message): the front card is remembered
  /// under it, so scrolling away and back keeps the flipped-to card.
  final String? deckId;

  /// Front card per [deckId], for the app run.
  static final Map<String, int> _fronts = {};

  @override
  State<PhotoDeck> createState() => _PhotoDeckState();
}

class _PhotoDeckState extends State<PhotoDeck> with SingleTickerProviderStateMixin {
  late int _front = _remembered();
  Offset _drag = Offset.zero;
  double _velocity = 0;
  late final AnimationController _anim = AnimationController.unbounded(vsync: this);
  Offset _animFrom = Offset.zero;
  Offset _animTo = Offset.zero;

  /// +1 / -1 while the front card flies out right / left, else 0.
  int _flying = 0;

  /// Where the deck lands after the flight (a tapped back card, or the
  /// neighbour in the swipe direction).
  int? _landing;

  int _remembered() {
    final id = widget.deckId;
    if (id == null || widget.count <= 0) return 0;
    return (PhotoDeck._fronts[id] ?? 0) % widget.count;
  }

  void _remember() {
    final id = widget.deckId;
    if (id != null) PhotoDeck._fronts[id] = _front;
  }

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      // The spring overshoots past 1 on a settle: the card swings a touch
      // past home and comes back, instead of stopping dead on a curve.
      setState(() => _drag = Offset.lerp(_animFrom, _animTo, _anim.value)!);
    });
    _anim.addStatusListener((status) {
      if (status != AnimationStatus.completed) return;
      if (_flying != 0) {
        _front = _landing ?? (_front - _flying) % widget.count;
        _landing = null;
        _flying = 0;
        _remember();
        Feel.tick();
      }
      setState(() => _drag = Offset.zero);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  /// Spring [from] the current drag [to] its target, seeded with the
  /// finger's [velocity] (px/s along x) so a hard fling leaves fast and a
  /// gentle release settles soft. Underdamped: a little overshoot.
  void _spring(Offset to, {int flying = 0, int? landing, double velocity = 0}) {
    _animFrom = _drag;
    _animTo = to;
    _flying = flying;
    _landing = landing;
    final span = (to - _drag).dx;
    final seed = span.abs() < 1 ? 0.0 : (velocity / span).clamp(-6.0, 6.0);
    _anim.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 190, damping: 15),
        0,
        1,
        seed,
        tolerance: const Tolerance(distance: 0.001, velocity: 0.01),
      ),
    );
  }

  void _flip(int direction, double cardWidth, {int? landing, double velocity = 0}) {
    // direction: -1 = swipe left = next, +1 = swipe right = previous.
    if (widget.count < 2) return;
    if (AppMotion.reduced(context)) {
      setState(() {
        _front = landing ?? (_front - direction) % widget.count;
        _drag = Offset.zero;
      });
      _remember();
      Feel.tick();
      return;
    }
    _spring(
      Offset(direction * (cardWidth + 110), _drag.dy * 0.6 - 22),
      flying: direction,
      landing: landing,
      velocity: velocity,
    );
  }

  /// A peeking back card tapped: the front flies toward its side and it
  /// lands in front.
  void _bringForward(int index, int depth, double cardWidth) {
    if (index == _front || _flying != 0) return;
    // Depth 2 sits on the right in a fan of three; everything else peeks
    // from the left.
    final side = widget.count == 3 && depth == 2 ? 1 : -1;
    _flip(side, cardWidth, landing: index);
  }

  /// Pose of the card [depth] behind the front one (0 = front), in a deck
  /// [room] wide. The Hark forms: two side by side (left higher, tilted
  /// against each other, overlapping by a strip); three fanned (middle
  /// highest, sides lower and leaning out); four or more a pile with the
  /// next two peeking from behind the front card's shoulders.
  ({Offset offset, double angle, double scale}) _pose(int depth, double room) {
    return switch ((widget.count, depth)) {
      (1, _) => (offset: Offset.zero, angle: 0.0, scale: 1.0),
      (2, 0) => (offset: Offset(-room * 0.235, -12), angle: -0.045, scale: 1.0),
      (2, _) => (offset: Offset(room * 0.235, 12), angle: 0.045, scale: 0.99),
      (3, 0) => (offset: const Offset(0, -16), angle: 0.0, scale: 1.0),
      (3, 1) => (offset: Offset(-room * 0.29, 14), angle: -0.07, scale: 0.98),
      (3, _) => (offset: Offset(room * 0.29, 14), angle: 0.07, scale: 0.98),
      (_, 0) => (offset: const Offset(0, -12), angle: 0.0, scale: 1.0),
      (_, 1) => (offset: Offset(-room * 0.27, 12), angle: -0.06, scale: 0.97),
      _ => (offset: Offset(room * 0.27, 16), angle: 0.06, scale: 0.95),
    };
  }

  /// Card box for picture [index] in a deck [room] wide: its own aspect,
  /// whole picture visible. A lone square or landscape card takes most of
  /// the width; a lone portrait stands tall; in a fan each card is about
  /// a third of the room so the hand spreads across the bubble.
  Size _cardSize(int index, double room, double screenWidth) {
    final aspect = widget.aspectAt?.call(index);
    // A long image in the deck folds to the lone one's footprint instead
    // of standing tall over the conversation; the caller renders the
    // folded card inside this box, tap still opens the full picture.
    if (aspect != null && aspect > 0 && aspect < longImageAspect) {
      final w = math.min(longImageFoldSize.width, room);
      return Size(w, longImageFoldSize.height * w / longImageFoldSize.width);
    }
    final a = (aspect == null || aspect <= 0) ? 0.75 : aspect.clamp(0.35, 2.4);
    final (targetWidth, maxHeight) = switch (widget.count) {
      1 => (a >= 0.9 ? math.min(room, screenWidth * 0.8) : math.min(room * 0.66, 252.0), 430.0),
      2 => (room * 0.545, 380.0),
      3 => (room * 0.43, 360.0),
      _ => (room * 0.52, 380.0),
    };
    var w = math.min(targetWidth, room);
    var h = w / a;
    if (h > maxHeight) {
      h = maxHeight;
      w = h * a;
    }
    return Size(w, h);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(scheme.primary, Colors.black, dark ? 0.2 : 0.55)!;
    final reduced = AppMotion.reduced(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth.isFinite ? constraints.maxWidth : 372.0;
        final shown = math.min(3, widget.count);
        final sizes = [for (var d = 0; d < shown; d++) _cardSize((_front + d) % widget.count, room, screenWidth)];
        final poses = [for (var d = 0; d < shown; d++) _pose(d, room)];
        // The box hugs the painted deck: spread forms take the whole room,
        // a lone card only its own width plus shadow air.
        final boxWidth = widget.count == 1 ? math.min(room, sizes.first.width + 16) : room;
        final tallest = sizes.map((s) => s.height).reduce(math.max);
        final spreadY = poses.map((p) => p.offset.dy).reduce(math.max) - poses.map((p) => p.offset.dy).reduce(math.min);
        final boxHeight = tallest + spreadY + 30;
        final progress = reduced ? 0.0 : (_drag.dx.abs() / 110).clamp(0.0, 1.0);

        Widget card(int depth) {
          final index = (_front + depth) % widget.count;
          final size = sizes[depth];
          final pose = poses[depth];
          // The whole hand shuffles as the front leaves: each back card
          // travels toward the pose ahead of it, not just the front moving.
          final ahead = depth == 0 ? pose : poses[depth - 1];
          final offset = Offset.lerp(pose.offset, ahead.offset, progress)!;
          final angle = pose.angle + (ahead.angle - pose.angle) * progress;
          final scale = pose.scale + (ahead.scale - pose.scale) * progress;
          final isFront = depth == 0;
          // Perspective turn to edge-on midway through the drag (Hark),
          // not only at the very end of it.
          final turn = isFront && !reduced ? (_drag.dx / size.width * 1.9).clamp(-1.45, 1.45) : 0.0;
          // Tilt follows the drag and its speed, like a card in the hand.
          final tilt = isFront && !reduced
              ? _drag.dx * 0.0007 + _velocity.clamp(-1600, 1600) * 0.00004 + _drag.dy * 0.0002
              : 0.0;
          final matrix = Matrix4.identity()
            ..setEntry(3, 2, 0.0016)
            ..rotateY(turn)
            ..rotateZ(angle + tilt);
          // No white print frame: the picture runs to the card's edge over
          // a deep shadow. The surface behind it is the placeholder card a
          // picture fills when it lands. A folded long image is the one
          // exception: its paper plane floats on the chat ground itself,
          // so no surface, clip or card shadow behind it at all.
          final aspect = widget.aspectAt?.call(index);
          final folded = aspect != null && aspect > 0 && aspect < longImageAspect;
          Widget framed = folded
              ? SizedBox.fromSize(size: size, child: widget.pictureAt(index, size))
              : Container(
                  width: size.width,
                  height: size.height,
                  decoration: ShapeDecoration(
                    color: scheme.surface,
                    shape: Squircle.border(AppShape.lg),
                    shadows: AppShadow.photo(ink, dark: dark),
                  ),
                  child: Squircle.clip(radius: AppShape.lg, child: widget.pictureAt(index, size)),
                );
          if (!isFront) {
            // A peeking card's tap brings it forward; the picture's own
            // tap (open the viewer) must not win over it.
            framed = GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _bringForward(index, depth, size.width),
              child: ExcludeSemantics(child: AbsorbPointer(child: framed)),
            );
          }
          return Positioned(
            left: (boxWidth - size.width) / 2 + offset.dx + (isFront ? _drag.dx : 0),
            // Centre-aligned: cards of different aspects share one middle
            // line instead of stair-stepping from a common top edge.
            top: 15 + (tallest - size.height) / 2 + offset.dy - poses.first.offset.dy + (isFront ? _drag.dy : 0),
            child: Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: Transform.scale(scale: scale * (isFront ? 1 - 0.04 * progress : 1), child: framed),
            ),
          );
        }

        return Semantics(
          container: true,
          label: l10n.chatImage,
          value: '${_front + 1} / ${widget.count}',
          increasedValue: '${(_front + 1) % widget.count + 1} / ${widget.count}',
          decreasedValue: '${(_front - 1) % widget.count + 1} / ${widget.count}',
          onIncrease: () {
            _flip(-1, sizes.first.width);
          },
          onDecrease: () {
            _flip(1, sizes.first.width);
          },
          child: RawGestureDetector(
            gestures: {
              if (widget.count > 1 && !reduced)
                _DiagonalDragRecognizer: GestureRecognizerFactoryWithHandlers<_DiagonalDragRecognizer>(
                  () => _DiagonalDragRecognizer(debugOwner: this),
                  (recognizer) {
                    recognizer
                      ..onStart = () {
                        _anim.stop();
                        _velocity = 0;
                      }
                      ..onUpdate = (delta, velocity) {
                        setState(() {
                          _velocity = velocity;
                          _drag = Offset(
                            (_drag.dx + delta.dx).clamp(-sizes.first.width, sizes.first.width),
                            (_drag.dy + delta.dy).clamp(-90.0, 90.0),
                          );
                        });
                      }
                      ..onEnd = (velocity) {
                        _velocity = velocity;
                        if (_drag.dx.abs() > 52 || velocity.abs() > 480) {
                          _flip(
                            _drag.dx != 0 ? _drag.dx.sign.toInt() : velocity.sign.toInt(),
                            sizes.first.width,
                            velocity: velocity,
                          );
                        } else if (_drag != Offset.zero) {
                          _spring(Offset.zero, velocity: velocity);
                        }
                      }
                      ..onCancel = () {
                        if (_drag != Offset.zero) _spring(Offset.zero);
                      };
                  },
                ),
            },
            child: SizedBox(
              key: const ValueKey('sent-image-stack'),
              width: boxWidth,
              height: boxHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var depth = shown - 1; depth >= 0; depth--) card(depth),
                  if (widget.count > 1)
                    Positioned(
                      // A folded front card's plane fills the right side;
                      // the badge drops to the empty lower-left instead of
                      // sitting on the plane.
                      left: (widget.aspectAt?.call(_front) ?? 1) < longImageAspect ? 2 : null,
                      right: (widget.aspectAt?.call(_front) ?? 1) < longImageAspect ? null : 2,
                      bottom: 2,
                      child: Semantics(
                        button: true,
                        label: l10n.viewAppFullscreen,
                        child: Pressable(
                          onTap: () => widget.onOpen(_front),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: scheme.surface.withValues(alpha: 0.88),
                              shape: BoxShape.circle,
                              boxShadow: AppShadow.card(ink, dark: dark),
                            ),
                            child: Icon(AppIcons.fullscreen, size: AppIconSize.sm, color: scheme.onSurface),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Grabs the card on any diagonal, as Hark does, without stealing the
/// chat's vertical scroll: a mostly-vertical start rejects itself and the
/// scrollable wins; anything with a real horizontal lean claims the drag.
class _DiagonalDragRecognizer extends OneSequenceGestureRecognizer {
  _DiagonalDragRecognizer({super.debugOwner});

  void Function()? onStart;
  void Function(Offset delta, double velocityX)? onUpdate;
  void Function(double velocityX)? onEnd;
  void Function()? onCancel;

  Offset _start = Offset.zero;
  Offset _last = Offset.zero;
  VelocityTracker _tracker = VelocityTracker.withKind(PointerDeviceKind.touch);
  bool _claimed = false;

  @override
  void addPointer(PointerDownEvent event) {
    if (_claimed) {
      resolve(GestureDisposition.rejected);
      return;
    }
    _start = event.position;
    _last = event.position;
    _tracker = VelocityTracker.withKind(event.kind)..addPosition(event.timeStamp, event.position);
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _tracker.addPosition(event.timeStamp, event.position);
      final total = event.position - _start;
      if (!_claimed) {
        if (total.distance < kTouchSlop * 0.8) return;
        // Steep diagonal or straight down: that is the chat scrolling.
        if (total.dx.abs() < total.dy.abs() * 0.55) {
          resolve(GestureDisposition.rejected);
          stopTrackingPointer(event.pointer);
          return;
        }
        _claimed = true;
        resolve(GestureDisposition.accepted);
        onStart?.call();
      }
      final delta = event.position - _last;
      _last = event.position;
      onUpdate?.call(delta, _tracker.getVelocity().pixelsPerSecond.dx);
    } else if (event is PointerUpEvent) {
      if (_claimed) onEnd?.call(_tracker.getVelocity().pixelsPerSecond.dx);
      _claimed = false;
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      if (_claimed) onCancel?.call();
      _claimed = false;
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _claimed = false;
  }

  @override
  String get debugDescription => 'photo deck diagonal drag';
}
