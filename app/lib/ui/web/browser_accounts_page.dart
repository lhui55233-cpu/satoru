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
import 'browser_landing.dart';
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
    if (uri == null || !isBrowserUrl(uri)) return;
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
    if (accounts == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final query = _query.trim().toLowerCase();
    final shown = [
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
      selected: account.id == accounts.activeId,
      lastOpened: _lastOpened(account),
      recent: _histories[account.id] ?? const [],
      onTap: () => unawaited(_open(account)),
      onEdit: () => unawaited(_edit(account)),
      onDelete: () => unawaited(_delete(account)),
      onClearData: () => unawaited(_clearData(account)),
    );
    final history = _histories[accounts.activeId] ?? const [];
    final current = accounts.active;
    final field = OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(AppIcons.close),
                      tooltip: l10n.commonClose,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Text(
                        l10n.webBrowserAccountCount(accounts.accounts.length),
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                BrowserBanner(
                  title: l10n.webBrowserTitle,
                  subtitle: [
                    l10n.browserCurrent,
                    _label(current),
                    if (current.encrypted) l10n.envEncrypted,
                  ].join(' · '),
                  child: TextField(
                    key: const ValueKey('browser-address'),
                    controller: _search,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.go,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (v) => setState(() => _query = v),
                    onSubmitted: (_) => unawaited(_openAddress()),
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: scheme.surface,
                      hintText: l10n.browserUrlHint,
                      hintMaxLines: 1,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                      suffixIcon: Padding(
                        padding: const EdgeInsets.all(4),
                        child: IconButton.filled(
                          key: const ValueKey('browser-address-go'),
                          tooltip: l10n.commonOpen,
                          onPressed: () => unawaited(_openAddress()),
                          icon: Icon(AppIcons.forward, size: 20, color: scheme.onPrimary),
                          style: IconButton.styleFrom(backgroundColor: scheme.primary),
                        ),
                      ),
                      border: field,
                      enabledBorder: field,
                      focusedBorder: field.copyWith(borderSide: BorderSide(color: scheme.primary, width: 1.6)),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                BrowserSection(l10n.browserFrequent),
                BrowserShortcuts(onOpen: _openUrl),
                if (history.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  BrowserSection(
                    l10n.searchRecent,
                    action: TextButton(
                      key: const ValueKey('browser-recent-clear'),
                      onPressed: () async {
                        await _store.clearHistory(current);
                        if (mounted) await _reload();
                      },
                      child: Text(l10n.browserClear),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (index, uri)
                            in history.map(Uri.tryParse).whereType<Uri>().where(isBrowserUrl).take(6).indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              key: ValueKey('browser-recent-$index'),
                              avatar: const Icon(AppIcons.history, size: 16),
                              label: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 164),
                                child: Text(uri.host, maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                              onPressed: () => unawaited(_openUrl(uri)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                BrowserSection(
                  l10n.browserAllProfiles,
                  action: IconButton(
                    key: const ValueKey('browser-view-toggle'),
                    icon: Icon(_grid ? AppIcons.menu : AppIcons.featuresGrid),
                    tooltip: l10n.browserAllProfiles,
                    onPressed: () => setState(() => _grid = !_grid),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('browser-add-account'),
                  onPressed: () => unawaited(_add()),
                  icon: const Icon(AppIcons.add, size: 19),
                  label: Text(l10n.browserNewProfile),
                ),
                const SizedBox(height: 12),
                if (_grid)
                  BrowserGrid(children: [for (final account in shown) card(account)])
                else
                  for (final account in shown)
                    Padding(padding: const EdgeInsets.only(bottom: 12), child: card(account)),
                if (shown.isEmpty && query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: Center(child: Text(l10n.webBrowserNoMatch)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
    final host = recent.isEmpty ? null : Uri.tryParse(recent.first)?.host;
    final accent = selected ? scheme.primary : scheme.onSurfaceVariant;
    final detail = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Material(
      color: selected ? Color.lerp(scheme.surface, scheme.primaryContainer, .28) : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 1.4 : .65),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('browser-account-${account.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 10, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(selected ? AppIcons.radioOn : AppIcons.browser, color: accent, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      selected ? l10n.browserCurrent : l10n.browserOneWindow,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(color: accent),
                    ),
                  ),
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
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
              Text(tag, maxLines: 1, overflow: TextOverflow.ellipsis, style: detail),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(account.encrypted ? AppIcons.hideSecret : AppIcons.web, size: 16, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      account.encrypted ? l10n.envEncrypted : host ?? l10n.browserStartPage,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(lastOpened, style: detail),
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
      if (uri != null && isBrowserUrl(uri)) start = uri;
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
                Expanded(
                  child: Text(
                    l10n.envCreateTitle,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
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
                      ),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 10,
                      runSpacing: 12,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final (icon, label) in features)
                          SizedBox(
                            width: MediaQuery.textScalerOf(context).scale(14) > 18 ? 96 : 62,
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
