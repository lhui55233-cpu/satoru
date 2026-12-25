// The built-in browser's account manager, in the shape of a fingerprint
// browser's: title + account count, search, add; accounts grouped by
// platform as card rows (platform mark, name, 已登录/待确认 tag, last
// opened), the active one clearly selected. Tapping a row opens that
// account's window (browser_page.dart); adding/editing is its own page.
// No long stacked page: list, window and add are three layers.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'browser_accounts.dart';
import 'browser_agent.dart';
import 'browser_page.dart';

class BrowserAccountsPage extends StatefulWidget {
  const BrowserAccountsPage({super.key});

  @override
  State<BrowserAccountsPage> createState() => _BrowserAccountsPageState();
}

class _BrowserAccountsPageState extends State<BrowserAccountsPage> {
  final _store = BrowserAccountStore();
  final _search = TextEditingController();
  BrowserAccounts? _accounts;
  Map<String, List<String>> _histories = const {};
  String _query = '';
  bool _grid = true;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final accounts = await _store.load();
    final histories = <String, List<String>>{for (final a in accounts.accounts) a.id: await _store.loadHistory(a)};
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _histories = histories;
      });
    }
  }

  Future<void> _openUrl(Uri uri) async {
    final account = _accounts!.active;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserPage(url: uri, accountId: account.id),
      ),
    );
    await _reload();
  }

  String _label(BrowserAccount account) =>
      account.name.trim().isEmpty ? context.l10n.commonDefault : account.name.trim();

  String _groupOf(BrowserAccount account) =>
      account.platform.trim().isEmpty ? context.l10n.webBrowserWebGroup : account.platform.trim();

  Future<void> _open(BrowserAccount account) async {
    final accounts = _accounts!.select(account.id).touch(account.id);
    setState(() => _accounts = accounts);
    await _store.save(accounts);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BrowserPage(accountId: account.id)));
    await _reload();
  }

  Future<void> _openAddress() async {
    final raw = _search.text.trim();
    if (raw.isEmpty || _accounts == null) return;
    final uri = raw.contains('://') || raw.contains('.')
        ? Uri.tryParse(raw.contains('://') ? raw : 'https://$raw')
        : Uri.https('www.google.com', '/search', {'q': raw});
    if (uri == null) return;
    final account = _accounts!.active;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserPage(url: uri, accountId: account.id),
      ),
    );
    await _reload();
  }

  Future<void> _add() async {
    final result = await Navigator.of(context)
        .push<(BrowserAccount, Uri?)>(MaterialPageRoute(builder: (_) => const BrowserAccountEditPage()));
    if (result == null || !mounted) return;
    final (created, start) = result;
    final accounts = _accounts!.add(created);
    setState(() => _accounts = accounts);
    await _store.save(accounts);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserPage(url: start, accountId: created.id),
      ),
    );
    await _reload();
  }

  Future<void> _edit(BrowserAccount account) async {
    final result = await Navigator.of(context)
        .push<(BrowserAccount, Uri?)>(MaterialPageRoute(builder: (_) => BrowserAccountEditPage(account: account)));
    if (result == null || !mounted) return;
    final edited = result.$1;
    final accounts = _accounts!.update(account.id, name: edited.name, note: edited.note, platform: edited.platform);
    setState(() => _accounts = accounts);
    await _store.save(accounts);
  }

  void _toast(String text) {
    if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  /// 删 profile 的结果说人话:清干净了就明说,没清成说清为什么。
  /// 文案中文硬编码(l10n 生成器不在快照里,与新对话设置同先例)。
  String _deleteResultText(ProfileDeleteResult result, {required bool deletedAccount}) => switch (result) {
    ProfileDeleteResult.deleted => deletedAccount ? '环境已删除，登录数据已清干净' : '登录数据已清干净',
    ProfileDeleteResult.unsupported =>
      deletedAccount ? '环境已删除。这台设备不支持环境隔离，登录数据和其它环境共用，没法单独清' : '这台设备不支持环境隔离，登录数据和其它环境共用，没法单独清',
    ProfileDeleteResult.inUse => '还有页面在用这个环境，登录数据没清掉。关掉相关页面后再试一次',
    ProfileDeleteResult.failed => '登录数据没清掉，再试一次',
  };

  Future<void> _delete(BrowserAccount account) async {
    final l10n = context.l10n;
    final last = _accounts!.accounts.length == 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.webBrowserDeleteAccount),
        content: Text(last ? '「${_label(account)}」的登录数据和历史会清干净。删完会自动新建一个空的默认环境。' : '「${_label(account)}」的登录数据和历史会清干净。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonDelete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // 后台页占着 profile 时原生侧拒绝删除,先收掉再删。
    await BrowserAgent.closeIfUsing(account.id);
    final accounts = _accounts!.remove(account.id, fallbackId: BrowserAccountStore.newId());
    setState(() => _accounts = accounts);
    await _store.save(accounts);
    await _store.purgeAccount(account.id);
    final result = await WebProfileChannel.deleteProfileWithRetry(account.profileName, clearSharedIfUnsupported: last);
    await _reload();
    _toast(
      result == ProfileDeleteResult.deleted && last
          ? '环境已删除，登录数据已清干净，已新建空的默认环境'
          : _deleteResultText(result, deletedAccount: true),
    );
  }

  /// 不删环境,只清它的登录数据和历史(默认环境也行)。
  Future<void> _clearData(BrowserAccount account) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清除登录数据'),
        content: Text('「${_label(account)}」会退出登录，历史和上次地址一并清掉，环境本身保留。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('清除')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await BrowserAgent.closeIfUsing(account.id);
    await _store.purgeAccount(account.id);
    final result = await WebProfileChannel.deleteProfileWithRetry(
      account.profileName,
      clearSharedIfUnsupported: _accounts!.accounts.length == 1,
    );
    if (result == ProfileDeleteResult.deleted) {
      final accounts = _accounts!.markSignedOut(account.id);
      setState(() => _accounts = accounts);
      await _store.save(accounts);
    }
    await _reload();
    _toast(_deleteResultText(result, deletedAccount: false));
  }

  String _lastOpened(BrowserAccount account) {
    final l10n = context.l10n;
    if (account.lastOpenedAt == 0) return l10n.webBrowserNeverOpened;
    final diff = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(account.lastOpenedAt));
    final time = switch (diff) {
      _ when diff.inMinutes < 1 => l10n.webBrowserJustNow,
      _ when diff.inMinutes < 60 => l10n.webBrowserMinutesAgo(diff.inMinutes),
      _ when diff.inHours < 24 => l10n.webBrowserHoursAgo(diff.inHours),
      _ => l10n.webBrowserDaysAgo(diff.inDays),
    };
    return l10n.webBrowserLastOpened(time);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accounts = _accounts;
    final query = _query.trim().toLowerCase();
    final shown = accounts == null
        ? const <BrowserAccount>[]
        : [
            for (final a in accounts.accounts)
              if (query.isEmpty ||
                  _label(a).toLowerCase().contains(query) ||
                  _groupOf(a).toLowerCase().contains(query) ||
                  a.note.toLowerCase().contains(query))
                a,
          ];
    Widget card(BrowserAccount account) => _EnvCard(
      account: account,
      label: _label(account),
      group: _groupOf(account),
      selected: account.id == accounts!.activeId,
      lastOpened: _lastOpened(account),
      recent: _histories[account.id] ?? const [],
      onTap: () => unawaited(_open(account)),
      onEdit: () => unawaited(_edit(account)),
      onDelete: () => unawaited(_delete(account)),
      onClearData: () => unawaited(_clearData(account)),
    );
    return Scaffold(
      body: SafeArea(
        child: accounts == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(AppIcons.close),
                        tooltip: l10n.commonClose,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const Spacer(),
                      Text(
                        l10n.webBrowserAccountCount(accounts.accounts.length),
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                        child: SizedBox.square(
                          dimension: 56,
                          child: Icon(AppIcons.browser, size: 28, color: scheme.onPrimary),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.webBrowserTitle,
                            style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DecoratedBox(
                                decoration: const BoxDecoration(color: Color(0xFF2E9E5B), shape: BoxShape.circle),
                                child: const SizedBox.square(dimension: 8),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                l10n.browserStatusLine,
                                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    key: const ValueKey('browser-address'),
                    controller: _search,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    onChanged: (v) => setState(() => _query = v),
                    onSubmitted: (_) => unawaited(_openAddress()),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: scheme.surface,
                      hintText: l10n.browserUrlHint,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
                      suffixIcon: Padding(
                        padding: const EdgeInsets.all(6),
                        child: FilledButton(
                          key: const ValueKey('browser-address-go'),
                          style: FilledButton.styleFrom(shape: const CircleBorder(), padding: EdgeInsets.zero),
                          onPressed: () => unawaited(_openAddress()),
                          child: const Icon(AppIcons.search, size: 20),
                        ),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: scheme.outlineVariant),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                  ),
                  const SizedBox(height: 26),
                  _RecentAndShortcuts(
                    history: _histories[accounts.activeId] ?? const [],
                    onOpen: (uri) => unawaited(_openUrl(uri)),
                    onClear: () async {
                      await _store.clearHistory(accounts.active);
                      await _reload();
                    },
                  ),
                  const SizedBox(height: 26),
                  Row(
                    children: [
                      Text(
                        l10n.browserAllProfiles,
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const Spacer(),
                      IconButton(
                        key: const ValueKey('browser-view-toggle'),
                        icon: Icon(_grid ? AppIcons.menu : AppIcons.allFeatures),
                        tooltip: l10n.browserAllProfiles,
                        onPressed: () => setState(() => _grid = !_grid),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_grid)
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.82,
                      children: [
                        _AddEnvCard(onTap: () => unawaited(_add())),
                        for (final account in shown) card(account),
                      ],
                    )
                  else ...[
                    _AddEnvCard(onTap: () => unawaited(_add())),
                    const SizedBox(height: 12),
                    for (final account in shown) ...[card(account), const SizedBox(height: 12)],
                  ],
                  if (shown.isEmpty && query.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Center(child: Text(l10n.webBrowserNoMatch)),
                    ),
                ],
              ),
      ),
    );
  }
}

/// 最近访问(当前环境真实历史,可点回、可清)+ 内置站点快捷;没历史时
/// 只出快捷,空状态不留大片空白。点开都在当前环境。
class _RecentAndShortcuts extends StatelessWidget {
  const _RecentAndShortcuts({required this.history, required this.onOpen, required this.onClear});

  final List<String> history;
  final ValueChanged<Uri> onOpen;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget chip(String key, String label, String url) => ActionChip(
      key: ValueKey(key),
      avatar: Image.network(
        'https://${Uri.parse(url).host}/favicon.ico',
        width: 16,
        height: 16,
        errorBuilder: (_, _, _) => Text(label.characters.first.toUpperCase()),
      ),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onPressed: () {
        final uri = Uri.tryParse(url);
        if (uri != null) onOpen(uri);
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              history.isEmpty ? l10n.browserFrequent : l10n.browserHistory,
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            if (history.isNotEmpty)
              TextButton(
                key: const ValueKey('browser-recent-clear'),
                onPressed: onClear,
                child: Text(l10n.browserClear),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (name, url) in browserShortcuts) chip('browser-shortcut-$name', name, url),
            for (final h in history.take(6))
              if (Uri.tryParse(h)?.host.isNotEmpty == true) chip('browser-recent-$h', Uri.parse(h).host, h),
          ],
        ),
        if (history.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              l10n.browserStatusLine,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

class _AddEnvCard extends StatelessWidget {
  const _AddEnvCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return CustomPaint(
      painter: _DashedBorderPainter(color: scheme.outlineVariant),
      child: InkWell(
        key: const ValueKey('browser-add-account'),
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: SizedBox.square(
                  dimension: 64,
                  child: Icon(AppIcons.add, size: 30, color: scheme.onPrimaryContainer),
                ),
              ),
              const SizedBox(height: 16),
              Text(l10n.browserNewProfile, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                l10n.browserNewProfileHint,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(24)));
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(metric.extractPath(distance, distance + 6), paint);
        distance += 11;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}

class _EnvCard extends StatelessWidget {
  const _EnvCard({
    required this.account,
    required this.label,
    required this.group,
    required this.selected,
    required this.lastOpened,
    required this.recent,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    required this.onClearData,
  });

  final BrowserAccount account;
  final String label;
  final String group;
  final bool selected;
  final String lastOpened;
  final List<String> recent;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onClearData;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tag = [group, if (account.note.trim().isNotEmpty) account.note.trim()].join(' · ');
    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        key: ValueKey('browser-account-${account.id}'),
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 0.6),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text(l10n.browserOneWindow, style: theme.textTheme.labelMedium),
                    ),
                  ),
                  const Spacer(),
                  if (selected)
                    DecoratedBox(
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(999)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Text(
                          l10n.browserCurrent,
                          style: theme.textTheme.labelMedium?.copyWith(color: scheme.onPrimary),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(14)),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 网页预览:最近站点图标 + 域名;没访问过是平台首字。
                        if (recent.isNotEmpty && Uri.tryParse(recent.first)?.host.isNotEmpty == true) ...[
                          Image.network(
                            'https://${Uri.parse(recent.first).host}/favicon.ico',
                            width: 36,
                            height: 36,
                            errorBuilder: (_, _, _) => Text(
                              group.characters.first.toUpperCase(),
                              style: theme.textTheme.headlineMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              Uri.parse(recent.first).host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ] else
                          Text(
                            group.characters.first.toUpperCase(),
                            style: theme.textTheme.headlineMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          account.signedIn ? l10n.webBrowserSignedIn : l10n.webBrowserPending,
                          style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 10),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Flexible(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: Text(
                          tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PopupMenuButton<String>(
                    icon: const Icon(AppIcons.more, size: 20),
                    tooltip: label,
                    onSelected: (v) => v == 'edit'
                        ? onEdit()
                        : v == 'clear'
                        ? onClearData()
                        : onDelete(),
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'edit', child: Text(l10n.commonRename)),
                      const PopupMenuItem(value: 'clear', child: Text('清除登录数据')),
                      PopupMenuItem(value: 'delete', child: Text(l10n.commonDelete)),
                    ],
                  ),
                ],
              ),
              Text(
                lastOpened,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Add / edit one account: name, platform, note, and (when adding) an
/// optional start address the new window opens on.
class BrowserAccountEditPage extends StatefulWidget {
  const BrowserAccountEditPage({super.key, this.account});

  final BrowserAccount? account;

  @override
  State<BrowserAccountEditPage> createState() => _BrowserAccountEditPageState();
}

class _BrowserAccountEditPageState extends State<BrowserAccountEditPage> {
  late final _name = TextEditingController(text: widget.account?.name ?? '');
  late final _platform = TextEditingController(text: widget.account?.platform ?? '');
  late final _note = TextEditingController(text: widget.account?.note ?? '');
  final _address = TextEditingController();
  bool _encrypted = false;
  bool _custom = false;

  @override
  void dispose() {
    _name.dispose();
    _platform.dispose();
    _note.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save({bool oneClick = false}) {
    final raw = _address.text.trim();
    Uri? start;
    if (raw.isNotEmpty) {
      final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
      if (uri != null && uri.host.isNotEmpty) start = uri;
    }
    Navigator.of(context).pop((
      BrowserAccount(
        id: widget.account?.id ?? BrowserAccountStore.newId(),
        name: oneClick ? '' : _name.text.trim(),
        note: oneClick ? '' : _note.text.trim(),
        platform: oneClick ? '' : _platform.text.trim(),
        lastOpenedAt: widget.account?.lastOpenedAt ?? 0,
        signedIn: widget.account?.signedIn ?? false,
        encrypted: _encrypted,
      ),
      start,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final adding = widget.account == null;
    if (!adding || _custom) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(AppIcons.back),
            tooltip: l10n.commonBack,
            onPressed: () => adding ? setState(() => _custom = false) : Navigator.of(context).pop(),
          ),
          title: Text(adding ? l10n.envCustom : l10n.commonRename),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.webBrowserAccountName, border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _platform,
              decoration: InputDecoration(
                labelText: l10n.envDevice,
                hintText: l10n.webBrowserPlatformHint,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _note,
              decoration: InputDecoration(labelText: l10n.envRegion, border: const OutlineInputBorder()),
            ),
            if (adding) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _address,
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(labelText: l10n.webBrowserStartAddress, border: const OutlineInputBorder()),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey('browser-account-save'),
              onPressed: () => _save(),
              child: Text(l10n.commonSave),
            ),
          ],
        ),
      );
    }
    final features = [
      (AppIcons.allFeatures, l10n.envBasics),
      (AppIcons.computer, l10n.envDeviceInfo),
      (AppIcons.verified, l10n.envPrivacy),
      (AppIcons.browser, l10n.envNetworkRegion),
      (AppIcons.fingerprint, l10n.envFingerprint),
    ];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                IconButton(
                  icon: const Icon(AppIcons.back),
                  tooltip: l10n.commonBack,
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Text(l10n.envCreateTitle, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 18),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(l10n.envDefault)),
                ButtonSegment(value: true, label: Text(l10n.envEncrypted)),
              ],
              selected: {_encrypted},
              onSelectionChanged: (v) => setState(() => _encrypted = v.first),
            ),
            const SizedBox(height: 18),
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(22)),
                      child: SizedBox.square(
                        dimension: 76,
                        child: Icon(AppIcons.fingerprint, size: 40, color: scheme.onPrimary),
                      ),
                    ),
                    const SizedBox(height: 20),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: ListTile(
                        leading: Icon(AppIcons.refresh, color: scheme.onPrimaryContainer),
                        title: Text(_encrypted ? l10n.envEncrypted : l10n.envDefaultMode),
                        subtitle: Text(l10n.envIsolatedHint),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        for (final (icon, label) in features)
                          Expanded(
                            child: Column(
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: SizedBox.square(dimension: 52, child: Icon(icon, size: 24)),
                                ),
                                const SizedBox(height: 8),
                                Text(label, textAlign: TextAlign.center, style: theme.textTheme.labelSmall),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      key: const ValueKey('env-one-click'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(58),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      ),
                      onPressed: () => _save(oneClick: true),
                      child: Text(l10n.envOneClick, style: theme.textTheme.titleMedium),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
              child: InkWell(
                key: const ValueKey('env-custom'),
                borderRadius: BorderRadius.circular(28),
                onTap: () => setState(() => _custom = true),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.envCustom, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text(
                        l10n.envCustomHint,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final label in [
                            l10n.envBasics,
                            l10n.envDeviceInfo,
                            l10n.envNetworkRegion,
                            l10n.envPrivacy,
                            l10n.envFingerprintCheck,
                          ])
                            Chip(label: Text(label), visualDensity: VisualDensity.compact),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
