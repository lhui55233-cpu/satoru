import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';

bool isBrowserUrl(Uri url) => (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty;

/// Stable local illustrations give windows a visual identity without storing page captures.
class BrowserCover extends StatelessWidget {
  const BrowserCover({super.key, required this.seed, required this.private});
  final String seed;
  final bool private;
  @override
  Widget build(BuildContext context) {
    final index = seed.codeUnits.fold<int>(0, (h, c) => (31 * h + c) & 0xffff);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = private
        ? const Color(0xff69658c)
        : const [
            Color(0xff5681be),
            Color(0xff489689),
            Color(0xff9b72ac),
            Color(0xffd48061),
            Color(0xff548fa3),
            Color(0xffab814a),
          ][index % 6];
    return CustomPaint(
      painter: _Landscape(index, tint, dark),
      child: private
          ? Center(child: Icon(AppIcons.hideSecret, size: 29, color: dark ? Colors.white : const Color(0xff423d64)))
          : null,
    );
  }
}

class _Landscape extends CustomPainter {
  const _Landscape(this.index, this.tint, this.dark);
  final int index;
  final Color tint;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final tone = dark ? const Color(0xff12151c) : Colors.white;
    Color shade(double k) => Color.lerp(tone, tint, k)!;
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [shade(dark ? .42 : .31), shade(.08)],
        ).createShader(rect),
    );
    if (index.isOdd) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    final cx = w * (.59 + (index % 5) * .052), cy = h * (.33 + (index % 4) * .045);
    final sun = Offset(cx, cy);
    canvas.drawCircle(sun, 25, Paint()..color = Colors.white.withValues(alpha: .11));
    canvas.drawCircle(sun, 16, Paint()..color = dark ? const Color(0xffeee3c9) : const Color(0xfffffbeb));
    final rise = (index % 7) * .055;
    canvas.drawPath(
      Path()
        ..moveTo(0, h * .55)
        ..cubicTo(w * .27, h * (.10 + rise), w * .62, h * 1.02, w, h * .43)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = shade(.34),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, h * .79)
        ..cubicTo(w * .46, h * (1.14 - rise), w * .66, h * .22, w, h * .71)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = shade(.53),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, h * (.63 + rise * .4))
        ..cubicTo(w * .4, h * .53, w * .57, h * 1.17, w, h * .84)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = shade(.8),
    );
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round
      ..color = shade(.95);
    if (w > 100) {
      for (final (x, y, r) in [(w * .24, h * .29, 5.0), (w * .32, h * .21, 3.0)]) {
        canvas.drawPath(
          Path()
            ..moveTo(x - r, y)
            ..quadraticBezierTo(x - r * .3, y, x, y + r * .5)
            ..quadraticBezierTo(x + r * .4, y - r * .15, x + r, y - r * .2),
          pen,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Landscape oldDelegate) =>
      index != oldDelegate.index || dark != oldDelegate.dark || tint != oldDelegate.tint;
}

class BrowserSection extends StatelessWidget {
  const BrowserSection(this.title, {super.key, this.action});
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (action != null) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 112), child: action),
      ],
    ),
  );
}

/// Equal widths, intrinsic heights. A fixed grid aspect ratio clips scaled labels.
class BrowserGrid extends StatelessWidget {
  const BrowserGrid({super.key, required this.children, this.sites = false});
  final List<Widget> children;
  final bool sites;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final large = MediaQuery.textScalerOf(context).scale(14) > 18;
      final width = constraints.maxWidth;
      final columns = sites ? (width >= (large ? 500 : 308) ? 4 : 2) : (width >= (large ? 500 : 280) ? 2 : 1);
      final itemWidth = (width - (columns - 1) * 10) / columns;
      return Wrap(
        spacing: 10,
        runSpacing: 12,
        children: [for (final child in children) SizedBox(width: itemWidth, child: child)],
      );
    },
  );
}

/// Local symbols avoid contacting sites in the background, outside the WebView profile.
class BrowserShortcuts extends StatelessWidget {
  const BrowserShortcuts({
    super.key,
    required this.onOpen,
    this.recent = const {},
    this.onRemove,
    this.editing = false,
    this.start = false,
  });
  final ValueChanged<Uri> onOpen;
  final Map<String, Uri> recent;
  final ValueChanged<Uri>? onRemove;
  final bool editing;
  final bool start;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget site(String label, Uri uri, {bool builtIn = false}) {
      final (icon, fill, ink) = switch (label) {
        'Google' => (AppIcons.search, colors.primaryContainer, colors.onPrimaryContainer),
        'GitHub' => (AppIcons.code, colors.inverseSurface, colors.onInverseSurface),
        'X' => (AppIcons.close, colors.secondaryContainer, colors.onSecondaryContainer),
        'ChatGPT' => (AppIcons.chat, colors.tertiaryContainer, colors.onTertiaryContainer),
        _ => (AppIcons.web, colors.surfaceContainerHighest, colors.onSurface),
      };
      final remove = editing && !builtIn;
      return Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: ValueKey('browser-${start ? 'frequent' : 'shortcut'}-$label'),
          borderRadius: BorderRadius.circular(18),
          onTap: remove
              ? () => onRemove!(uri)
              : editing
              ? null
              : () => onOpen(uri),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 23,
                  backgroundColor: remove ? colors.errorContainer : fill,
                  child: Icon(
                    remove ? AppIcons.remove : icon,
                    color: remove ? colors.onErrorContainer : ink,
                    size: 21,
                    semanticLabel: remove ? context.l10n.commonDelete : null,
                  ),
                ),
                const SizedBox(height: 8),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      );
    }

    return BrowserGrid(
      sites: true,
      children: [
        for (final (name, url) in browserShortcuts) site(name, Uri.parse(url), builtIn: true),
        for (final e in recent.entries) site(e.key, e.value),
      ],
    );
  }
}
