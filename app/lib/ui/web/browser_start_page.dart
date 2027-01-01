import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_landing.dart';

class BrowserStartPage extends StatefulWidget {
  const BrowserStartPage({super.key, required this.account, required this.label, required this.onOpen, this.onSwitch});

  final BrowserAccount account;
  final String label;
  final ValueChanged<Uri> onOpen;
  final VoidCallback? onSwitch;

  @override
  State<BrowserStartPage> createState() => _BrowserStartPageState();
}

class _BrowserStartPageState extends State<BrowserStartPage> {
  final _store = BrowserAccountStore();
  List<String> _history = const [];
  bool _editing = false;
  bool _all = false;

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
      _all = false;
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
        if (history.length <= 4) _all = false;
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
              Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  key: const ValueKey('browser-profile-bar'),
                  onTap: widget.onSwitch,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
                    child: Row(
                      children: [
                        Icon(
                          account.encrypted ? AppIcons.hideSecret : AppIcons.browser,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (region.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              region,
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                        if (widget.onSwitch != null) ...[
                          const SizedBox(width: 8),
                          const Icon(AppIcons.expand, size: 16),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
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
                for (final uri in visits.take(_all ? visits.length : 4))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Material(
                        color: scheme.surfaceContainerLow,
                        shape: const StadiumBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _editing ? () => _remove(uri) : () => widget.onOpen(uri),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_editing) ...[
                                  Icon(
                                    AppIcons.remove,
                                    size: 18,
                                    color: scheme.error,
                                    semanticLabel: l10n.commonDelete,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text.rich(
                                    TextSpan(
                                      text: uri.origin,
                                      children: [
                                        if (uri.path.length > 1)
                                          TextSpan(
                                            text: uri.path,
                                            style: TextStyle(color: scheme.onSurfaceVariant),
                                          ),
                                      ],
                                    ),
                                    textDirection: TextDirection.ltr,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (visits.length > 4)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('browser-history-more'),
                      onPressed: () => setState(() => _all = !_all),
                      icon: Icon(_all ? AppIcons.collapse : AppIcons.expand, size: 16),
                      label: Text(_all ? l10n.commonCollapse : l10n.commonMore),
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
