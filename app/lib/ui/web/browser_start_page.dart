import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_landing.dart';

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
    if (old.account.id != widget.account.id) {
      _history = const [];
      _editing = false;
      unawaited(_reload());
    }
  }

  Future<void> _reload() async {
    final account = widget.account;
    final history = await _store.loadHistory(account);
    if (mounted && account.id == widget.account.id) {
      setState(() {
        _history = history;
        if (history.isEmpty) _editing = false;
      });
    }
  }

  Future<void> _remove(Uri uri) async {
    await _store.removeHistory(widget.account, uri.toString());
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final account = widget.account;
    final region = [
      if (account.encrypted) l10n.envEncrypted,
      account.platform,
      account.note,
    ].where((v) => v.trim().isNotEmpty).join(' · ');
    final pinned = {for (final (_, url) in browserShortcuts) Uri.parse(url).host};
    final recent = <String, Uri>{};
    final visits = _history.map(Uri.tryParse).whereType<Uri>().where(isBrowserUrl).toList();
    for (final uri in visits) {
      if (!pinned.contains(uri.host)) recent.putIfAbsent(uri.host, () => uri);
      if (recent.length == 3) break;
    }
    return SafeArea(
      top: false,
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              BrowserBanner(title: widget.label, subtitle: region.isEmpty ? l10n.browserStartPage : region),
              const SizedBox(height: 24),
              BrowserSection(
                l10n.browserFrequent,
                action: visits.isEmpty
                    ? null
                    : TextButton(
                        key: const ValueKey('browser-frequent-edit'),
                        onPressed: () => setState(() => _editing = !_editing),
                        child: Text(_editing ? l10n.commonDone : l10n.commonEdit),
                      ),
              ),
              BrowserShortcuts(
                start: true,
                onOpen: widget.onOpen,
                recent: recent,
                editing: _editing,
                onRemove: _remove,
              ),
              if (visits.isNotEmpty) ...[
                const SizedBox(height: 20),
                BrowserSection(
                  l10n.searchRecent,
                  action: TextButton(
                    key: const ValueKey('browser-history-clear'),
                    onPressed: () async {
                      await _store.clearHistory(account);
                      if (mounted) await _reload();
                    },
                    child: Text(l10n.browserClear),
                  ),
                ),
                Material(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final uri in visits.take(20))
                        InkWell(
                          onTap: _editing ? () => _remove(uri) : () => widget.onOpen(uri),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            child: Row(
                              children: [
                                Icon(AppIcons.history, size: 19, color: scheme.onSurfaceVariant),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        uri.origin,
                                        textDirection: TextDirection.ltr,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      if (uri.path.length > 1)
                                        Text(
                                          uri.path,
                                          textDirection: TextDirection.ltr,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  _editing ? AppIcons.remove : AppIcons.openLink,
                                  size: 18,
                                  color: _editing ? scheme.error : scheme.onSurfaceVariant,
                                  semanticLabel: _editing ? l10n.commonDelete : null,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
