import 'dart:ui' as ui;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../media/gallery.dart' show imageProviderBytes;
import '../../../state/attachments.dart';
import '../../common/edge_fade.dart';
import '../../common/pressable.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../usage_sheet.dart' show formatPercent;
import 'context_ring.dart';
import 'image_actions.dart';
import 'image_gallery.dart';
import 'photo_deck.dart';
import 'plus_panel.dart';

export 'plus_panel.dart' show AttachSource;

/// The ＋ panel's tiles alone: without [files] (DSH Remote stages no files)
/// the two photo ones. The chat page opens the whole panel ([showPlusPanel]).
Future<AttachSource?> showAttachMenu(BuildContext context, {bool files = true}) async {
  final choice = await showPlusPanel(context, files: files);
  return choice is AttachChoice ? choice.source : null;
}

/// Tap for attachments. Only the main chat also offers hold-to-expand.
class AttachButton extends StatefulWidget {
  const AttachButton({super.key, required this.onPressed, this.onExpand, this.contextFraction});

  final VoidCallback? onPressed;
  final VoidCallback? onExpand;

  /// How full the context is: a ring along the key's edge; null for none.
  final double? contextFraction;

  @override
  State<AttachButton> createState() => _AttachButtonState();
}

class _AttachButtonState extends State<AttachButton> {
  bool _armed = false;

  void _cancel() {
    if (_armed) setState(() => _armed = false);
  }

  @override
  void didUpdateWidget(AttachButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onExpand == null) _armed = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final expand = widget.onExpand;
    final canAttach = widget.onPressed != null;
    final enabled = canAttach || expand != null;
    final keyShape = DshThemeStyle.of(context).keyShape;
    final fill = _armed ? scheme.primaryContainer : scheme.onSurface.withValues(alpha: 0.06);
    final key = InkResponse(
      onTap: widget.onPressed == null
          ? null
          : () {
              Feel.tick();
              widget.onPressed!();
            },
      radius: 20,
      child: ContextRing(
        fraction: _armed ? null : widget.contextFraction,
        child: Container(
          width: 36,
          height: 36,
          decoration: keyShape == null
              ? BoxDecoration(color: fill, shape: BoxShape.circle)
              : ShapeDecoration(color: fill, shape: keyShape),
          child: Icon(
            _armed ? AppIcons.scrollToTop : AppIcons.add,
            size: 22,
            color: _armed ? scheme.onPrimaryContainer : scheme.onSurface.withValues(alpha: canAttach ? 1 : 0.38),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: l10n.chatAddAttachment,
      value: switch (widget.contextFraction) {
        final fraction? => l10n.chatKeyContextSemantics(formatPercent(fraction)),
        null => null,
      },
      onLongPress: expand,
      onLongPressHint: expand == null ? null : l10n.viewAppFullscreen,
      child: Tooltip(
        message: l10n.chatAddAttachment,
        triggerMode: expand == null ? null : TooltipTriggerMode.manual,
        child: Pressable(
          enabled: enabled,
          behavior: HitTestBehavior.translucent,
          child: expand == null
              ? key
              : GestureDetector(
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: (_) {
                    Feel.tick();
                    setState(() => _armed = true);
                  },
                  onLongPressMoveUpdate: (details) {
                    // Allow a little drift, but sliding away disarms this hold for good.
                    if (details.offsetFromOrigin.distance > 32) _cancel();
                  },
                  onLongPressCancel: _cancel,
                  onLongPressEnd: (_) {
                    if (!_armed) return;
                    _cancel();
                    expand();
                  },
                  child: key,
                ),
        ),
      ),
    );
  }
}

/// Picked-but-unsent attachments, in a strip above the composer's text.
class ComposerTray extends StatelessWidget {
  const ComposerTray({super.key, required this.items, required this.onRemove, this.labels = const []});

  final List<DraftAttachment> items;
  final ValueChanged<DraftAttachment> onRemove;

  /// A small label on the tile at the same position (generation mode's
  /// 首帧 / 尾帧), 6 in from its bottom-left corner.
  final List<Widget?> labels;

  static const height = 56 + _overhang;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final images = items.where((a) => a.isImage).toList();
    final gallery = _draftGallery(images);
    return SizedBox(
      height: height,
      child: HorizontalEdgeFade(
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final a = items[i];
            final tile = a.isImage
                ? _Thumb(
                    size: const Size.square(56),
                    heroTag: 'draft-${a.id}',
                    image: MemoryImage(a.bytes),
                    onTap: () => openAttachmentGallery(context, gallery, initialPage: images.indexOf(a)),
                  )
                : FileCard(name: a.name, bytes: a.size, height: 56, tinted: true);
            final label = i < labels.length ? labels[i] : null;
            return _Removable(
              onRemove: () => onRemove(a),
              label: l10n.chatRemoveAttachment(a.name),
              child: label == null
                  ? tile
                  : Stack(
                      children: [
                        tile,
                        Positioned(left: 6, bottom: 6, child: label),
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }
}

List<ViewerImage> _draftGallery(Iterable<DraftAttachment> images) => [
  for (final image in images)
    ViewerImage(
      name: image.name,
      image: MemoryImage(image.bytes),
      heroTag: 'draft-${image.id}',
      width: imagePixelSize(image.bytes)?.width,
      height: imagePixelSize(image.bytes)?.height,
    ),
];

/// Pixel size read from the file header alone (PNG / JPEG / GIF / WebP), so
/// a lone picture knows its shape — long or not — without decoding it.
/// Null when the header is not one of those.
({int width, int height})? imagePixelSize(Uint8List b) {
  int be32(int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  int be16(int o) => (b[o] << 8) | b[o + 1];
  int le16(int o) => b[o] | (b[o + 1] << 8);
  int le24(int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
  if (b.length >= 24 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
    return (width: be32(16), height: be32(20));
  }
  if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    return (width: le16(6), height: le16(8));
  }
  if (b.length >= 30 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    final kind = String.fromCharCodes(b.sublist(12, 16));
    if (kind == 'VP8X') return (width: le24(24) + 1, height: le24(27) + 1);
    if (kind == 'VP8L' && b.length >= 25) {
      final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
      return (width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1);
    }
    if (kind == 'VP8 ' && b.length >= 30) {
      return (width: le16(26) & 0x3FFF, height: le16(28) & 0x3FFF);
    }
    return null;
  }
  if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
    var o = 2;
    while (o + 9 < b.length) {
      if (b[o] != 0xFF) return null;
      final marker = b[o + 1];
      if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
        return (width: be16(o + 7), height: be16(o + 5));
      }
      o += 2 + be16(o + 2);
    }
  }
  return null;
}

/// How far the remove badge sticks out past a tray tile's corner.
const _overhang = 8.0;

class _Removable extends StatelessWidget {
  const _Removable({required this.child, required this.onRemove, required this.label});

  final Widget child;
  final VoidCallback onRemove;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The badge overhangs the tile's corner; the inset keeps all of it inside
    // the stack, so the whole circle is tappable.
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: _overhang, right: _overhang),
          child: child,
        ),
        Positioned(
          top: 0,
          right: 0,
          child: Semantics(
            container: true,
            button: true,
            label: label,
            child: GestureDetector(
              onTap: onRemove,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.surface, width: 1.5),
                  ),
                  child: Icon(AppIcons.close, size: 13, color: scheme.surface),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A sent picture kept somewhere (a DSH session, an external agent's
/// conversation): [watch] follows its bytes while shown, [read] fetches them
/// for the viewer; [tag] is its hero tag.
typedef HeldPicture = ({
  String tag,
  String? name,
  int? width,
  int? height,
  AsyncValue<Uint8List?> Function(WidgetRef ref) watch,
  Future<Uint8List?> Function(ProviderContainer container) read,
});

/// Attachments of one user message, right-aligned above its bubble: local
/// bytes while the message is in flight, then the session's stored copies.
class SentAttachments extends StatelessWidget {
  const SentAttachments.pending(this.drafts, {super.key})
    : sessionId = null,
      images = const [],
      files = const [],
      held = const [];

  const SentAttachments.echoed({super.key, required String this.sessionId, required this.images, required this.files})
    : drafts = const [],
      held = const [];

  /// Pictures kept elsewhere than a DSH session ([HeldPicture]).
  const SentAttachments.held(this.held, {super.key, this.files = const []})
    : drafts = const [],
      sessionId = null,
      images = const [];

  final List<DraftAttachment> drafts;
  final String? sessionId;
  final List<ImageAttachment> images;
  final List<FileAttachment> files;
  final List<HeldPicture> held;

  bool get isEmpty => drafts.isEmpty && images.isEmpty && files.isEmpty && held.isEmpty;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final draftImages = drafts.where((d) => d.isImage).toList();
    final gallery = _draftGallery(draftImages);
    // One image shows large at its own aspect; several pile into a stack
    // (tap opens the gallery with every picture, swipe through them all).
    final total = draftImages.length + images.length + held.length;
    final single = total == 1;
    final sessionPictures = <HeldPicture>[
      for (final image in images)
        (
          tag: 'img-$sessionId-${image.attachmentId}',
          name: image.name,
          width: image.width,
          height: image.height,
          watch: (ref) => ref.watch(sessionImageProvider((sessionId!, image))),
          read: (container) => container.read(sessionImageProvider((sessionId!, image)).future),
        ),
    ];
    // Builders, not widgets: a deck only ever shows its top three, so the
    // rest are not fetched until flipped to or paged to in the gallery.
    // [size] is the deck's card box; null is a lone picture's own aspect.
    final pictures = <Widget Function(Size? size)>[
      for (var i = 0; i < draftImages.length; i++)
        (size) => _Thumb(
          size: size,
          foldLong: size != null,
          heroTag: 'draft-${draftImages[i].id}',
          image: MemoryImage(draftImages[i].bytes),
          pixelWidth: imagePixelSize(draftImages[i].bytes)?.width,
          pixelHeight: imagePixelSize(draftImages[i].bytes)?.height,
          onTap: () => openAttachmentGallery(context, gallery, initialPage: i),
          onLongPress: () => showImageActions(
            context,
            image: MemoryImage(draftImages[i].bytes),
            load: () async => draftImages[i].bytes,
            name: draftImages[i].name,
          ),
        ),
      for (var i = 0; i < sessionPictures.length; i++)
        (size) => _HeldImage(pictures: sessionPictures, index: i, single: single, size: size),
      for (var i = 0; i < held.length; i++) (size) => _HeldImage(pictures: held, index: i, single: single, size: size),
    ];
    void openHeld(List<HeldPicture> list, int index) {
      final container = ProviderScope.containerOf(context, listen: false);
      openAttachmentGallery(context, [
        for (final image in list)
          ViewerImage.lazy(
            name: image.name ?? '',
            heroTag: image.tag,
            width: image.width,
            height: image.height,
            load: () async => MemoryImage((await image.read(container))!),
          ),
      ], initialPage: index);
    }

    final openers = <VoidCallback>[
      for (var i = 0; i < draftImages.length; i++) () => openAttachmentGallery(context, gallery, initialPage: i),
      for (var i = 0; i < sessionPictures.length; i++) () => openHeld(sessionPictures, i),
      for (var i = 0; i < held.length; i++) () => openHeld(held, i),
    ];
    final children = <Widget>[
      // One picture is the deck's single-card form, several its fan or
      // pile: one language for every count (Hark).
      if (total >= 1)
        PhotoDeck(
          count: total,
          deckId: draftImages.isNotEmpty
              ? 'draft-${draftImages.first.id}'
              : sessionPictures.isNotEmpty
              ? sessionPictures.first.tag
              : held.first.tag,
          aspectAt: (index) {
            if (index < draftImages.length) {
              final px = imagePixelSize(draftImages[index].bytes);
              return px == null || px.height == 0 ? null : px.width / px.height;
            }
            final heldPic = index < draftImages.length + sessionPictures.length
                ? sessionPictures[index - draftImages.length]
                : held[index - draftImages.length - sessionPictures.length];
            final w = heldPic.width, h = heldPic.height;
            return w == null || h == null || h == 0 ? null : w / h;
          },
          pictureAt: (index, size) => pictures[index](size),
          onOpen: (index) => openers[index](),
        ),
      for (final d in drafts)
        if (!d.isImage) FileCard(name: d.name, bytes: d.size),
      for (final f in files) FileCard(name: f.name ?? l10n.chatFile, bytes: f.bytes),
    ];
    return Wrap(alignment: WrapAlignment.end, spacing: 4, runSpacing: 4, children: children);
  }
}

/// Largest side of a lone image in a message.
const _singleMax = 208.0;

/// The long-image fold threshold and footprint are shared with the deck
/// ([longImageAspect] / [longImageFoldSize] in photo_deck.dart), so a long
/// image folds the same alone or piled with others.

/// Side of one picture in a stack (plus its white print frame).
const _stackThumb = 116.0;

class _Thumb extends StatefulWidget {
  const _Thumb({
    required this.image,
    required this.heroTag,
    this.size,
    this.aspect,
    this.pixelWidth,
    this.pixelHeight,
    this.foldLong = false,
    this.onTap,
    this.onLongPress,
  });

  final ImageProvider image;
  final Object heroTag;

  /// Fixed box (cover); null = a lone picture in a message.
  final Size? size;

  /// Known width / height when [size] is null, so the box doesn't jump on load.
  final double? aspect;

  /// Pixel size when known: decides the long-image fold and its label.
  final int? pixelWidth;
  final int? pixelHeight;

  /// Fold a long image even inside a fixed [size] box: the deck hands a
  /// long card the folded footprint, and the plane renders in it. Fixed
  /// tiles that are not message pictures (the composer tray) leave this
  /// off and keep their square.
  final bool foldLong;
  final VoidCallback? onTap;

  /// 「保存到相册」 / 「分享」 (sent images).
  final VoidCallback? onLongPress;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  /// Shape learned by resolving a small decode, only when nothing else
  /// knew it (a lone picture from a source without dimensions).
  double? _resolvedAspect;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  double? get _aspect {
    if (widget.aspect case final a? when a > 0) return a;
    final w = widget.pixelWidth, h = widget.pixelHeight;
    if (w != null && h != null && h > 0) return w / h;
    return _resolvedAspect;
  }

  bool get _long => (widget.size == null || widget.foldLong) && (_aspect ?? 1) < longImageAspect;

  @override
  void initState() {
    super.initState();
    _resolveIfNeeded();
  }

  @override
  void didUpdateWidget(_Thumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolvedAspect = null;
      _resolveIfNeeded();
    }
  }

  void _resolveIfNeeded() {
    if ((widget.size != null && !widget.foldLong) || _aspect != null || _stream != null) return;
    final stream = ResizeImage(
      widget.image,
      width: 96,
      policy: ResizeImagePolicy.fit,
    ).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      if (mounted && info.image.height > 0) {
        setState(() => _resolvedAspect = info.image.width / info.image.height);
      }
    }, onError: (_, _) {});
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  void dispose() {
    if (_listener case final listener?) _stream?.removeListener(listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(scheme.primary, Colors.black, dark ? 0.2 : 0.55)!;
    final placeholder = scheme.surface;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final size = widget.size;
    final decodeWidth = ((size?.width ?? _singleMax) * dpr).round();
    final long = _long;
    Widget picture = Image(
      image: ResizeImage(widget.image, width: decodeWidth, policy: ResizeImagePolicy.fit),
      fit: long ? BoxFit.cover : BoxFit.contain,
      alignment: long ? Alignment.topCenter : Alignment.center,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, sync) =>
          frame == null && !sync ? ColoredBox(color: placeholder, child: const SizedBox.expand()) : child,
    );
    if (long) {
      // In the deck [size] is already the folded footprint; the plane
      // fills it the same as it stands alone.
      picture = LongImagePlane(picture: picture, pixelWidth: widget.pixelWidth, pixelHeight: widget.pixelHeight);
    } else if (size case final s?) {
      picture = SizedBox.fromSize(size: s, child: picture);
    } else if (_aspect case final a? when a > 0) {
      final w = a >= 1 ? _singleMax : _singleMax * a;
      picture = SizedBox(width: w, height: w / a, child: picture);
    } else {
      picture = ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _singleMax, maxHeight: _singleMax, minWidth: 48, minHeight: 48),
        child: picture,
      );
    }
    // No white print frame (Hark): the picture runs to the card's edge.
    // A folded long image is the exception: the plane floats on the chat
    // background itself, transparent, with only its own soft shadow.
    final framed = long
        ? picture
        : size == null
        ? Container(
            decoration: ShapeDecoration(
              color: scheme.surface,
              shape: Squircle.border(AppShape.lg),
              shadows: AppShadow.photo(ink, dark: dark),
            ),
            child: Squircle.clip(radius: AppShape.lg, child: picture),
          )
        : Squircle.clip(radius: size.width > 100 ? AppShape.lg : AppShape.md, child: picture);
    final dims = widget.pixelWidth != null && widget.pixelHeight != null
        ? '${widget.pixelWidth}×${widget.pixelHeight}'
        : null;
    return Semantics(
      image: true,
      button: widget.onTap != null,
      // 「长图」 (the shared long-image string) plus its pixel size.
      label: long ? '${l10n.tavernStorybookImage}${dims == null ? '' : ' $dims'}' : l10n.chatImage,
      child: Pressable(
        enabled: widget.onTap != null,
        behavior: HitTestBehavior.translucent,
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: Hero(
            tag: widget.heroTag,
            // The folded card unfolds on its way to full screen: a quiet
            // perspective turn, gone entirely under reduced motion.
            flightShuttleBuilder: !AppMotion.reduced(context)
                ? (context, animation, direction, fromContext, toContext) => AnimatedBuilder(
                    animation: animation,
                    builder: (context, child) {
                      final t = AppMotion.glide.transform(animation.value.clamp(0.0, 1.0));
                      final matrix = Matrix4.identity()
                        ..setEntry(3, 2, 0.0016)
                        ..rotateX(long ? (1 - t) * -1.05 : 0)
                        ..rotateY(long ? 0 : (1 - t) * -0.55);
                      return Transform(alignment: Alignment.center, transform: matrix, child: child);
                    },
                    child: direction == HeroFlightDirection.push ? toContext.widget : fromContext.widget,
                  )
                : null,
            child: framed,
          ),
        ),
      ),
    );
  }
}

/// A long image folded into a paper plane: the picture itself is the paper,
/// its texture running across the facets, each fold shaded so the plane
/// reads folded from this very image. No card behind it — the ground is
/// transparent, only the plane, its shadow and a quiet 长图 · 宽×高 label.
/// Tap unfolds it full-screen.
class LongImagePlane extends StatelessWidget {
  const LongImagePlane({super.key, required this.picture, this.pixelWidth, this.pixelHeight});

  final Widget picture;
  final int? pixelWidth;
  final int? pixelHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final l10n = context.l10n;
    final dims = pixelWidth != null && pixelHeight != null ? '$pixelWidth×$pixelHeight' : null;
    const planeSize = Size(172, 102);
    return SizedBox.fromSize(
      key: const ValueKey('sent-image-long-card'),
      size: longImageFoldSize,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: 8,
            top: 0,
            width: planeSize.width,
            height: planeSize.height,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _PaperPlaneShadow(dark: dark)),
                ClipPath(clipper: const _PaperPlaneClipper(), child: picture),
                CustomPaint(painter: _PaperPlaneFolds(scheme.onSurface, scheme.primary, dark: dark)),
              ],
            ),
          ),
          Positioned(
            left: 2,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: ShapeDecoration(color: scheme.surface.withValues(alpha: 0.88), shape: AppShape.pill),
              child: Text(
                dims == null ? l10n.tavernStorybookImage : '${l10n.tavernStorybookImage} · $dims',
                style: AppType.tabular(
                  TextStyle(color: scheme.onSurfaceVariant, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The folded plane's geometry, shared by the picture clip, its shadow and
/// the fold shading. Three planes only, like a hand-drawn paper plane: one
/// big bright wing, one blue-grey shadow fold under the centre crease, and
/// the small keel fin hanging below. Few faces, each unmistakable.
abstract final class _PlaneShape {
  static Offset nose(Size s) => Offset(s.width * 0.008, s.height * 0.44);
  static Offset tailTop(Size s) => Offset(s.width * 0.992, s.height * 0.04);
  static Offset notch(Size s) => Offset(s.width * 0.74, s.height * 0.48);
  static Offset tailBottom(Size s) => Offset(s.width * 0.93, s.height * 0.63);
  static Offset keelTip(Size s) => Offset(s.width * 0.66, s.height * 0.88);

  static Path silhouette(Size s) =>
      Path()..addPolygon([nose(s), tailTop(s), notch(s), tailBottom(s), keelTip(s)], true);
}

class _PaperPlaneClipper extends CustomClipper<Path> {
  const _PaperPlaneClipper();

  @override
  Path getClip(Size size) => _PlaneShape.silhouette(size);

  @override
  bool shouldReclip(_PaperPlaneClipper oldClipper) => false;
}

/// One soft shadow under the folded picture, so it floats on the chat
/// background without a card behind it.
class _PaperPlaneShadow extends CustomPainter {
  const _PaperPlaneShadow({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(3, 6);
    canvas.drawPath(
      _PlaneShape.silhouette(size),
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.38 : 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PaperPlaneShadow oldDelegate) => oldDelegate.dark != dark;
}

/// Fold shading laid over the picture: the big wing stays bright, the fold
/// under the centre crease takes one clean blue-grey shadow, the keel a
/// step darker. The picture texture still shows through every face.
class _PaperPlaneFolds extends CustomPainter {
  const _PaperPlaneFolds(this.ink, this.accent, {required this.dark});

  final Color ink;
  final Color accent;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final nose = _PlaneShape.nose(size);
    final tailTop = _PlaneShape.tailTop(size);
    final notch = _PlaneShape.notch(size);
    final tailBottom = _PlaneShape.tailBottom(size);
    final keelTip = _PlaneShape.keelTip(size);

    void facet(List<Offset> points, List<Color> colors) {
      final path = Path()..addPolygon(points, true);
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: colors,
          ).createShader(path.getBounds()),
      );
    }

    // Shadow tint: blue-grey like the reference drawing, warmed a touch by
    // the theme accent so it belongs to the current palette.
    final shadow = Color.lerp(const Color(0xFF5B7A99), accent, 0.18)!;
    facet(
      [nose, tailTop, notch],
      [Colors.white.withValues(alpha: dark ? 0.20 : 0.40), Colors.white.withValues(alpha: dark ? 0.06 : 0.14)],
    );
    facet([nose, notch, tailBottom], [shadow.withValues(alpha: 0.34), shadow.withValues(alpha: 0.52)]);
    facet([nose, tailBottom, keelTip], [shadow.withValues(alpha: 0.52), shadow.withValues(alpha: 0.68)]);

    // Two creases only: the centre fold and the keel fold.
    for (final end in [notch, tailBottom]) {
      canvas.drawLine(
        nose,
        end,
        Paint()
          ..color = ink.withValues(alpha: dark ? 0.40 : 0.34)
          ..strokeWidth = 1.1
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawPath(
      _PlaneShape.silhouette(size),
      Paint()
        ..color = ink.withValues(alpha: dark ? 0.46 : 0.40)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_PaperPlaneFolds oldDelegate) =>
      oldDelegate.ink != ink || oldDelegate.accent != accent || oldDelegate.dark != dark;
}

/// One of a message's sent pictures, fetched when shown (a DSH session's
/// stored copy, an agent's).
class _HeldImage extends ConsumerWidget {
  const _HeldImage({required this.pictures, required this.index, required this.single, this.size});

  final List<HeldPicture> pictures;
  final int index;
  final bool single;

  /// The deck's card box; null keeps the lone-picture sizing.
  final Size? size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final attachment = pictures[index];
    final bytes = attachment.watch(ref);
    final w = attachment.width, h = attachment.height;
    final aspect = (w != null && h != null && h > 0) ? w / h : null;
    final box = size ?? (single ? null : const Size.square(_stackThumb));
    final tag = attachment.tag;
    void open() {
      // The bubble may unmount while the viewer is open. Its lazy pages must
      // read through the captured container, never a disposed WidgetRef.
      final container = ProviderScope.containerOf(context, listen: false);
      final gallery = [
        for (final image in pictures)
          ViewerImage.lazy(
            name: image.name ?? '',
            heroTag: image.tag,
            width: image.width,
            height: image.height,
            load: () async => MemoryImage((await image.read(container))!),
          ),
      ];
      openAttachmentGallery(context, gallery, initialPage: index);
    }

    return switch (bytes) {
      AsyncData(value: final value?) => _Thumb(
        size: box,
        foldLong: size != null,
        aspect: aspect,
        pixelWidth: w,
        pixelHeight: h,
        heroTag: tag,
        image: sessionThumbnail(value, ((box?.width ?? _singleMax) * MediaQuery.devicePixelRatioOf(context)).round()),
        onTap: open,
        onLongPress: () =>
            showImageActions(context, image: MemoryImage(value), load: () async => value, name: attachment.name),
      ),
      _ => Semantics(
        image: true,
        button: true,
        label: context.l10n.chatImage,
        child: GestureDetector(
          onTap: open,
          behavior: HitTestBehavior.opaque,
          // Data without bytes: it is gone (an agent's, past its session).
          child: _ImagePlaceholder(
            size: box,
            aspect: aspect,
            foldLong: size != null,
            failed: bytes.hasError || bytes is AsyncData,
          ),
        ),
      ),
    };
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder({required this.size, required this.aspect, this.foldLong = false, this.failed = false});

  final Size? size;
  final double? aspect;
  final bool foldLong;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final a = aspect ?? 1.0;
    final long = (size == null || foldLong) && a < longImageAspect;
    final w = size?.width ?? (long ? longImageFoldSize.width : (a >= 1 ? _singleMax : _singleMax * a));
    final h = size?.height ?? (long ? longImageFoldSize.height : w / a);
    // A folded long image has no card, not even while loading: its ground
    // stays transparent until the plane itself lands.
    if (long && !failed) return SizedBox.fromSize(size: longImageFoldSize);
    // A white card first, the picture fills it when it lands (Hark): the
    // deck's form is already there, only the picture is missing.
    return Container(
      width: w,
      height: h,
      decoration: ShapeDecoration(color: scheme.surface, shape: Squircle.border(AppShape.lg)),
      child: Icon(failed ? AppIcons.imageBroken : AppIcons.image, size: 22, color: DshColors.of(context).textTertiary),
    );
  }
}

/// A file attachment: type badge, name, "PDF · 1.2 MB".
class FileCard extends StatelessWidget {
  const FileCard({super.key, required this.name, this.bytes, this.height = 56, this.tinted = false});

  final String name;
  final int? bytes;
  final double height;

  /// On the composer's glass (a faint fill) rather than a bubble-coloured card.
  final bool tinted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final dsh = DshColors.of(context);
    final ext = _extension(name);
    final (icon, tint) = _iconFor(ext);
    final badge = dsh.identity[tint % dsh.identity.length];
    final onBadge = dsh.onIdentity[tint % dsh.onIdentity.length];
    final meta = [if (ext != null) ext.toUpperCase(), if (bytes != null) formatBytes(bytes!)].join(' · ');
    // 外圆角 16、内边距 8、类型块圆角 8:内外同心(16 − 8)。
    return Container(
      height: height,
      constraints: const BoxConstraints(minWidth: 140, maxWidth: 220),
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      decoration: ShapeDecoration(
        color: tinted ? theme.colorScheme.onSurface.withValues(alpha: 0.05) : surfaces.userBubble,
        shape: Squircle.border(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: height - 16,
            height: height - 16,
            decoration: ShapeDecoration(color: badge, shape: Squircle.border(8)),
            child: Icon(icon, size: 20, color: onBadge),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
                if (meta.isNotEmpty)
                  Text(
                    meta,
                    maxLines: 1,
                    style: AppType.tabular(
                      theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String? _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return null;
    final ext = name.substring(dot + 1);
    return ext.length > 6 ? null : ext.toLowerCase();
  }

  static (IconData, int) _iconFor(String? ext) => switch (ext) {
    'pdf' => (AppIcons.pdf, 1),
    'doc' || 'docx' || 'odt' || 'rtf' => (AppIcons.document, 0),
    'xls' || 'xlsx' || 'csv' || 'tsv' || 'ods' => (AppIcons.spreadsheet, 3),
    'ppt' || 'pptx' || 'key' => (AppIcons.slides, 2),
    'zip' || 'tar' || 'gz' || 'tgz' || 'xz' || '7z' || 'rar' => (AppIcons.zip, 5),
    'md' || 'txt' || 'log' => (AppIcons.plainText, 0),
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'heic' || 'bmp' || 'svg' => (AppIcons.image, 2),
    'mp3' || 'wav' || 'm4a' || 'flac' || 'ogg' => (AppIcons.audio, 4),
    'mp4' || 'mov' || 'mkv' || 'webm' => (AppIcons.video, 4),
    'py' ||
    'js' ||
    'ts' ||
    'dart' ||
    'json' ||
    'yaml' ||
    'yml' ||
    'sh' ||
    'java' ||
    'kt' ||
    'c' ||
    'cpp' ||
    'h' ||
    'go' ||
    'rs' ||
    'html' ||
    'css' ||
    'sql' ||
    'toml' ||
    'xml' => (AppIcons.code, 3),
    _ => (AppIcons.file, 5),
  };
}

/// Backwards-compatible entry point for a single full-resolution picture.
Future<void> openImageViewer(BuildContext context, ImageProvider image, {required Object heroTag, String? name}) =>
    openAttachmentGallery(context, [ViewerImage(name: name ?? '', image: image, heroTag: heroTag)]);

/// Pictures of one draft/message, including stored pictures not loaded yet.
Future<void> openAttachmentGallery(BuildContext context, List<ViewerImage> images, {int initialPage = 0}) {
  if (images.isEmpty) return Future.value();
  // Returning from a picture must not restore the composer's hidden keyboard.
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black.withValues(alpha: 0.38),
      transitionDuration: AppMotion.of(context, AppMotion.standard),
      reverseTransitionDuration: AppMotion.of(context, AppMotion.quick),
      pageBuilder: (context, animation, _) => FadeTransition(
        opacity: animation,
        child: _ImageViewer(images: List.unmodifiable(images), initialPage: initialPage.clamp(0, images.length - 1)),
      ),
    ),
  );
}

class _ImageViewer extends StatefulWidget {
  const _ImageViewer({required this.images, required this.initialPage});

  final List<ViewerImage> images;
  final int initialPage;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late int _page = widget.initialPage;
  final _loads = <int, Future<ImageProvider>>{};

  /// Pixel sizes learned by resolving, for pages that arrived without them.
  final _sizes = <int, Size>{};
  final _sizing = <int>{};

  bool _isTall(int index) {
    final item = widget.images[index];
    if (item.isTall) return true;
    final size = _sizes[index];
    return size != null && size.width > 0 && size.height > size.width * 2;
  }

  Size? _pixelSize(int index) {
    final item = widget.images[index];
    if (item.width != null && item.height != null) {
      return Size(item.width!.toDouble(), item.height!.toDouble());
    }
    return _sizes[index];
  }

  void _learnSize(int index, ImageProvider provider) {
    if (_pixelSize(index) != null || !_sizing.add(index)) return;
    final stream = ResizeImage(provider, width: 96, policy: ResizeImagePolicy.fit).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      if (mounted) {
        setState(() => _sizes[index] = Size(info.image.width.toDouble(), info.image.height.toDouble()));
      }
    }, onError: (_, _) => stream.removeListener(listener));
    stream.addListener(listener);
  }

  Future<ImageProvider> _image(int index) => _loads.putIfAbsent(index, () async {
    final item = widget.images[index];
    return item.image ?? await item.load!();
  });

  Future<Uint8List> _bytes(int index) async => imageProviderBytes(await _image(index));

  Future<void> _menu(int index) async {
    final ImageProvider image;
    try {
      image = await _image(index);
    } catch (_) {
      return; // A failed page keeps its placeholder, without an unhandled error.
    }
    if (!mounted || _page != index) return;
    final name = widget.images[index].name;
    await showImageActions(context, image: image, load: () => _bytes(index), name: name.isEmpty ? null : name);
  }

  Widget _placeholder(int index, {bool failed = false}) => Center(
    child: failed
        ? Icon(AppIcons.imageBroken, key: ValueKey('attachment-gallery-error-$index'), size: 36, color: Colors.white54)
        : const CircularProgressIndicator(color: Colors.white70),
  );

  Widget _picture(BuildContext context, int index) {
    Widget picture = FutureBuilder<ImageProvider>(
      future: _image(index),
      initialData: widget.images[index].image,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _placeholder(index, failed: true);
        final image = snapshot.data;
        if (image == null) return _placeholder(index);
        _learnSize(index, image);
        if (_isTall(index)) return _tallPicture(context, index, image);
        // The picture stays a rounded card near full-screen (Hark), no
        // white frame, no count or name over it.
        return LayoutBuilder(
          builder: (context, constraints) {
            final px = _pixelSize(index);
            final aspect = px == null || px.height == 0 ? 0.75 : px.width / px.height;
            var w = constraints.maxWidth - 24;
            var h = w / aspect;
            final maxH = constraints.maxHeight - 104;
            if (h > maxH) {
              h = maxH;
              w = h * aspect;
            }
            final dark = Theme.of(context).brightness == Brightness.dark;
            return Center(
              child: Container(
                width: w,
                height: h,
                decoration: ShapeDecoration(
                  color: Colors.white,
                  shape: Squircle.border(AppShape.lg),
                  shadows: AppShadow.photo(Colors.black, dark: dark),
                ),
                child: Squircle.clip(
                  radius: AppShape.lg,
                  child: Image(
                    key: ValueKey('attachment-gallery-image-$index'),
                    image: image,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => _placeholder(index, failed: true),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (widget.images[index].heroTag case final tag?) {
      picture = Hero(tag: tag, child: picture);
    }
    return picture;
  }

  /// A long image full-screen: laid out at screen width and scrolled
  /// vertically (pinch still zooms, pan still moves), decoded at screen
  /// width so the text stays sharp without holding the whole bitmap.
  Widget _tallPicture(BuildContext context, int index, ImageProvider image) {
    final size = _pixelSize(index)!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          onLongPress: () => _menu(index),
          child: InteractiveViewer(
            key: ValueKey('attachment-gallery-tall-$index'),
            constrained: false,
            alignment: Alignment.topLeft,
            boundaryMargin: EdgeInsets.zero,
            minScale: 1,
            maxScale: ZoomableImage.maxScale,
            child: SizedBox(
              width: width,
              height: width * size.height / size.width,
              child: Image(
                key: ValueKey('attachment-gallery-image-$index'),
                image: ResizeImage(image, width: (width * dpr).round(), policy: ResizeImagePolicy.fit),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                errorBuilder: (_, _, _) => _placeholder(index, failed: true),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final padding = MediaQuery.paddingOf(context);
    final index = _page;
    final name = widget.images[index].name;
    // Its own (see-through) Scaffold keeps save notices above the dark veil.
    return Theme(
      data: buildDarkTheme(accent: DshSurfaces.of(context).accent, glassBlur: DshSurfaces.of(context).blurEnabled),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
          ),
          child: Stack(
            children: [
              // The chat stays behind, blurred: the viewer is a layer over
              // the conversation, not a trip to a black room.
              Positioned.fill(
                child: DshSurfaces.of(context).blurEnabled
                    ? BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: ColoredBox(color: Colors.black.withValues(alpha: 0.42)),
                      )
                    : ColoredBox(color: Colors.black.withValues(alpha: 0.78)),
              ),
              Positioned.fill(
                child: ImagePager(
                  itemCount: widget.images.length,
                  initialPage: widget.initialPage,
                  itemBuilder: _picture,
                  directPages: {
                    for (var i = 0; i < widget.images.length; i++)
                      if (_isTall(i)) i,
                  },
                  onPageChanged: (page) => setState(() => _page = page),
                  onTap: () => Navigator.of(context).maybePop(),
                  onLongPress: _menu,
                ),
              ),
              // Hark's top bar: close on the left, share on the right,
              // nothing between them.
              Positioned(
                top: padding.top + 6,
                left: 12,
                right: 12,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GlassIconButton(
                      icon: AppIcons.close,
                      tooltip: l10n.commonClose,
                      grouped: false,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    GlassIconButton(
                      icon: AppIcons.share,
                      tooltip: l10n.commonShare,
                      grouped: false,
                      onPressed: () => shareImageFile(context, () => _bytes(index), name: name.isEmpty ? null : name),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
