// Environment start page: env + region strip, frequent sites from real
// history, search-history capsules with clear. Nothing seeded.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';

class BrowserStartPage extends StatefulWidget {
  const BrowserStartPage({super.key, required this.account, required this.label, required this.onOpen});

  final BrowserAccount account;
  final String label;
  final ValueChanged<Uri> onOpen;

  @override
  State<BrowserStartPage> createState() => _BrowserStartPageState();
}

class _BrowserStartPageState extends State<BrowserStartPage> {
  final _store = BrowserAccountStore();
  List<String> _history = const [];
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(BrowserStartPage old) {
    super.didUpdateWidget(old);
    if (old.account.id != widget.account.id) unawaited(_reload());
  }

  Future<void> _reload() async {
    final history = await _store.loadHistory(widget.account);
    if (mounted) setState(() => _history = history);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final account = widget.account;
    final region = [account.platform, account.note].where((v) => v.trim().isNotEmpty).join(' · ');
    final hosts = <String, String>{};
    for (final h in _history) {
      final uri = Uri.tryParse(h);
      if (uri != null && uri.host.isNotEmpty) hosts.putIfAbsent(uri.host, () => h);
    }
    // 内置快捷打底,真实常用跟上(同站不重复):没历史时也不空。
    final seeded = <String, String>{
      for (final (name, url) in browserShortcuts) name: url,
    };
    final frequent = <MapEntry<String, String>>[
      ...seeded.entries,
      for (final e in hosts.entries)
        if (!seeded.values.any((u) => Uri.parse(u).host == e.key)) e,
    ].take(7).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(AppIcons.allFeatures, size: 20),
                const SizedBox(width: 10),
                Text(widget.label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (region.isNotEmpty)
                  Flexible(
                    child: Text(
                      region,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 26),
        Text(l10n.browserFrequent, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 16,
          crossAxisSpacing: 8,
          childAspectRatio: 0.82,
          children: [
            for (final entry in frequent)
              InkWell(
                key: ValueKey('browser-frequent-${entry.key}'),
                borderRadius: BorderRadius.circular(16),
                onTap: () async {
                  if (_editing && _history.contains(entry.value)) {
                    await _store.removeHistory(widget.account, entry.value);
                    await _reload();
                  } else if (!_editing) {
                    final uri = Uri.tryParse(entry.value);
                    if (uri != null) widget.onOpen(uri);
                  }
                },
                child: Column(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, shape: BoxShape.circle),
                      child: SizedBox.square(
                        dimension: 56,
                        child: Center(
                          child: Text(
                            entry.key.characters.first.toUpperCase(),
                            style: theme.textTheme.titleLarge?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    if (_editing) Icon(AppIcons.close, size: 14, color: scheme.error),
                  ],
                ),
              ),
            InkWell(
              key: const ValueKey('browser-frequent-edit'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => setState(() => _editing = !_editing),
              child: Column(
                children: [
                  CustomPaint(
                    painter: _DashedCirclePainter(color: scheme.outlineVariant),
                    child: SizedBox.square(
                      dimension: 56,
                      child: Icon(AppIcons.edit, size: 22, color: scheme.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.commonEdit, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        if (_history.isNotEmpty) const SizedBox(height: 26),
        if (_history.isNotEmpty)
          Row(
            children: [
              Text(l10n.browserHistory, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const Spacer(),
            if (_history.isNotEmpty)
              TextButton(
                key: const ValueKey('browser-history-clear'),
                onPressed: () async {
                  await _store.clearHistory(widget.account);
                  await _reload();
                },
                child: Text(l10n.browserClear),
              ),
            ],
          ),
        if (_history.isNotEmpty) const SizedBox(height: 12),
        for (final h in _history.take(20))
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ActionChip(
                label: Text(h, maxLines: 1, overflow: TextOverflow.ellipsis),
                onPressed: () {
                  final uri = Uri.tryParse(h);
                  if (uri != null) widget.onOpen(uri);
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()..addOval(Offset.zero & size);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + 5), paint);
        distance += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedCirclePainter old) => old.color != color;
}
