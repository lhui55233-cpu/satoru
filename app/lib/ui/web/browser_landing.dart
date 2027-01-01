import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';

bool isBrowserUrl(Uri url) => (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty;

/// Both the browser entry and an empty window use the same local artwork.
class BrowserBanner extends StatelessWidget {
  const BrowserBanner({super.key, required this.title, required this.subtitle, this.child});

  final String title;
  final String subtitle;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ink = colors.onPrimaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.primaryContainer, Color.lerp(colors.primaryContainer, colors.tertiaryContainer, .46)!],
        ),
        borderRadius: BorderRadius.circular(26),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(color: ink, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: ink),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: MediaQuery.sizeOf(context).width < 360 ? 72 : 104,
                  height: 84,
                  child: CustomPaint(painter: _OrbitPainter(ink)),
                ),
              ],
            ),
            if (child != null) ...[const SizedBox(height: 12), child!],
          ],
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(math.min(size.width / 104, size.height / 84));
    canvas.rotate(-.42);
    final brush = Paint()..color = ink.withValues(alpha: .1);
    canvas.drawCircle(Offset.zero, 31, brush);
    brush
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = ink.withValues(alpha: .58);
    canvas.drawCircle(Offset.zero, 31, brush);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 30, height: 62), brush);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 62, height: 24), brush);
    brush
      ..color = ink
      ..strokeWidth = 1.8;
    canvas.drawArc(Rect.fromCenter(center: Offset.zero, width: 100, height: 35), -.88, math.pi + 1.76, false, brush);
    brush.style = PaintingStyle.fill;
    canvas.drawCircle(const Offset(43, 9), 4.5, brush);
    canvas.drawCircle(const Offset(-30, -26), 2.5, brush);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) => oldDelegate.ink != ink;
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
      final columns = sites ? (width >= (large ? 500 : 308) ? 4 : 2) : (width >= (large ? 560 : 308) ? 2 : 1);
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
        color: colors.surfaceContainerLow,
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
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: remove ? colors.errorContainer : fill,
                  child: Icon(
                    remove ? AppIcons.remove : icon,
                    color: remove ? colors.onErrorContainer : ink,
                    size: 21,
                    semanticLabel: remove ? context.l10n.commonDelete : null,
                  ),
                ),
                const SizedBox(height: 8),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium),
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
