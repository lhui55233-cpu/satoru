import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/work_services.dart';
import '../../state/work_account_runtime.dart';
import '../../state/work_accounts.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'quota_countdown.dart';

final _clockProvider = Provider.autoDispose<DateTime>((ref) {
  final timer = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return clock.now();
});

enum _Filter {
  all('全部状态'),
  active('启用中'),
  pool('已入池'),
  low('低额度'),
  renewal('待续期'),
  abnormal('异常');

  const _Filter(this.label);
  final String label;
  bool matches(WorkAccount a, DateTime now) => switch (this) {
    all => true,
    active => a.isActive,
    pool => a.inApiPool,
    low => (accountRemaining(a) ?? 100) < 10,
    renewal => loginNeedsRenewal(a, now),
    abnormal => a.health.isNotEmpty && a.health != 'available',
  };
}

/// 二级:账号额度。搜索/排序/批量刷新 + 紧凑账号卡(双窗口/健康态/切换/入池)
/// -> 账号详情 / 登记 / 导入。网关、ACP、自动化、MFA 不在本页堆,各有二级页。
class WorkAccountsPage extends ConsumerStatefulWidget {
  const WorkAccountsPage({super.key});
  @override
  ConsumerState<WorkAccountsPage> createState() => _WorkAccountsPageState();
}

class _WorkAccountsPageState extends ConsumerState<WorkAccountsPage> {
  String _query = '';
  String _sort = 'quota';

  String? _platform;
  _Filter _filter = _Filter.all;
  bool _refreshing = false;

  Future<void> _refreshVisible(List<WorkAccount> visible) async {
    setState(() => _refreshing = true);
    final notifier = ref.read(workAccountsProvider.notifier);
    final runtime = ref.read(workRuntimeProvider);
    final bridge = ref.read(workBridgeProvider);
    var refreshed = 0;
    try {
      for (final item in visible) {
        if (!mounted) return;
        try {
          if (await refreshWorkAccount(notifier, runtime, bridge, item.id)) refreshed++;
        } catch (_) {
          // One provider being unavailable must not stop the rest of the batch.
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已刷新 $refreshed 个，未刷新 ${visible.length - refreshed} 个')));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Widget _accounts(List<WorkAccount> accounts, DateTime now) {
    if (accounts.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('还没有登记账号，点右上加一个')),
      );
    }
    final platforms = accounts.map((a) => a.provider).toSet().toList()..sort();
    final platform = platforms.contains(_platform) ? _platform : null;
    final query = _query.trim().toLowerCase();
    final matches = accounts
        .where(
          (a) =>
              (platform == null || a.provider == platform) &&
              _filter.matches(a, now) &&
              '${a.provider} ${a.label} ${a.workspace} ${a.instanceLabel} ${a.plan}'.toLowerCase().contains(query),
        )
        .toList();
    final visible = switch (_sort) {
      'name' => matches..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase())),
      'status' => matches..sort((a, b) => a.health.compareTo(b.health)),
      _ => accountsByQuota(matches),
    };
    final groups = <String, List<WorkAccount>>{};
    for (final a in visible) {
      (groups[a.provider] ??= []).add(a);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search),
              hintText: '搜索账号、实例、工作空间或套餐',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  hint: const Text('全部平台'),
                  value: platform,
                  items: [
                    const DropdownMenuItem(child: Text('全部平台')),
                    for (final p in platforms)
                      DropdownMenuItem(
                        value: p,
                        child: Text(p, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => _platform = v),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<_Filter>(
                  isExpanded: true,
                  value: _filter,
                  items: [
                    for (final f in _Filter.values)
                      DropdownMenuItem(
                        value: f,
                        child: Text(f.label, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setState(() => _filter = v ?? _Filter.all),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: _sort,
                  items: const [
                    DropdownMenuItem(value: 'quota', child: Text('剩余配额')),
                    DropdownMenuItem(value: 'name', child: Text('名称')),
                    DropdownMenuItem(value: 'status', child: Text('状态')),
                  ],
                  onChanged: (v) => setState(() => _sort = v ?? 'quota'),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(child: Text('筛选结果 ${visible.length}/${accounts.length}')),
              FilledButton.tonalIcon(
                onPressed: _refreshing || visible.isEmpty ? null : () => _refreshVisible(visible),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(_refreshing ? '刷新中…' : '批量刷新'),
              ),
            ],
          ),
        ),
        if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('当前筛选无账号')),
          ),
        for (final group in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Text('${group.key} · ${group.value.length}', style: Theme.of(context).textTheme.titleSmall),
          ),
          for (final a in group.value) _AccountCard(account: a, now: now),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(workAccountsProvider);
    final now = ref.watch(_clockProvider);
    return AppPage(
      title: '账号额度',
      showLargeTitle: false,
      actions: [
        GlassIconButton(
          icon: AppIcons.add,
          tooltip: '登记账号',
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkAccountCreatePage())),
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              accountsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => Padding(padding: const EdgeInsets.all(24), child: Text('账号库读不出来:$e')),
                data: (accounts) => _accounts(accounts, now),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 24),
                child: TextButton(onPressed: () => _importAccounts(context, ref), child: const Text('导入登录态 JSON')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> _importAccounts(BuildContext context, WidgetRef ref) async {
  final controller = TextEditingController();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('导入登录态'),
      content: TextField(
        controller: controller,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: const InputDecoration(
          labelText: '粘贴 JSON，密钥只进本机安全存储',
          helperText: '单个对象或数组，需提供 provider 和 label。可含 access_token 和 refresh_token。同一 ID 会覆盖原登记。',
          helperMaxLines: 5,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('导入')),
      ],
    ),
  );
  if (saved == true) {
    try {
      await ref
          .read(workAccountsProvider.notifier)
          .importAccounts(parseWorkAccountsImport(controller.text, DateTime.now()));
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请检查 JSON、平台、账号名和重复 ID')));
      }
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('导入失败，请检查安全存储')));
    }
  }
  controller.dispose();
}

/// 三级:账号详情。全字段 + 刷新/唤醒/续期/自动化与MFA开关/删除。
class WorkAccountDetailPage extends ConsumerWidget {
  const WorkAccountDetailPage({super.key, required this.accountId});
  final String accountId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(workAccountsProvider).value ?? const <WorkAccount>[];
    final account = accounts.where((a) => a.id == accountId).firstOrNull;
    if (account == null) {
      return const AppPage(
        title: '账号详情',
        showLargeTitle: false,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('账号不在了')),
            ),
          ),
        ],
      );
    }
    final now = ref.watch(_clockProvider);
    final notifier = ref.read(workAccountsProvider.notifier);
    Widget row(String k, String v, {Widget? value}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(k, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: value ?? Text(v.isEmpty ? '未登记' : v)),
        ],
      ),
    );
    return AppPage(
      title: '${account.provider} · ${account.label}',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AccountCard(account: account, now: now),
                Card(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        row('套餐', account.plan),
                        row('工作空间', account.workspace),
                        row('实例', account.instanceLabel),
                        row('代理备注', account.proxyNote),
                        row(
                          '5小时剩余',
                          '',
                          value: account.primaryRemainingPercent < 0
                              ? null
                              : QuotaCountdown(account.primaryResetAt, prefix: '${account.primaryRemainingPercent}% · '),
                        ),
                        row('健康状态', account.health),
                        if (canForward(account))
                          SelectableText(
                            '实例接口  ${workInstanceUrl(account)}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        row('接口地址', account.baseUrl),
                        row('模型', account.model),
                        row('密钥', account.maskedKey),
                        row('刷新令牌', account.maskedRefreshToken),
                        row(
                          '登录态',
                          account.loginExpiresAt == null
                              ? '到期时间未报告'
                              : '${account.loginExpiresAt!.toLocal().toString().substring(0, 16)} 到期',
                        ),
                        row('最近状态', account.lastStatus),
                      ],
                    ),
                  ),
                ),
                Card(
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text('自动唤醒'),
                        subtitle: const Text('前台每小时执行，模型请求可能计费'),
                        value: account.autoWakeup,
                        onChanged: (v) => notifier.toggleAutomation(account.id, wakeup: v),
                      ),
                      SwitchListTile(
                        title: const Text('自动刷新额度'),
                        subtitle: const Text('前台每小时刷新'),
                        value: account.autoRefresh,
                        onChanged: (v) => notifier.toggleAutomation(account.id, refresh: v),
                      ),
                      SwitchListTile(
                        title: const Text('MFA 备注'),
                        subtitle: const Text('仅手动登记，验证接口未报告'),
                        value: account.mfaEnabled,
                        onChanged: (v) => notifier.toggleAutomation(account.id, mfa: v),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.tonal(
                        onPressed: isCodexAccount(account) && account.refreshToken.isNotEmpty
                            ? () => _run(
                                context,
                                ref,
                                () => renewWorkLogin(ref.read(workBridgeProvider), account, accounts),
                                renewedFrom: account,
                              )
                            : null,
                        child: const Text('用刷新令牌续期'),
                      ),
                      TextButton(
                        onPressed: () async {
                          await notifier.remove(account.id);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        child: const Text('删除登记'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.account, required this.now});
  final WorkAccount account;
  final DateTime now;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final pct = account.weeklyRemainingPercent;
    final days = subscriptionDaysLeft(account.subscriptionEndsAt, now);
    final barColor = pct < 0
        ? scheme.outline
        : pct >= 30
        ? Colors.green.shade600
        : pct >= 10
        ? Colors.orange.shade700
        : scheme.error;
    final meta = [
      '重置 ${account.resetCount} 次',
      if (account.proxyNote.isNotEmpty) '代理 ${account.proxyNote}',
      '密钥 ${account.maskedKey}',
      if (loginNeedsRenewal(account, now)) '登录态待续期',
      if (account.mfaEnabled) 'MFA 手动备注',
      if (account.health.isNotEmpty && account.health != 'available') '状态 ${account.health}',
      if (account.lastStatus.isNotEmpty) account.lastStatus,
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => WorkAccountDetailPage(accountId: account.id))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.circle, size: 8, color: account.isActive ? Colors.green.shade600 : scheme.outline),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${account.provider} · ${account.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (account.plan.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(account.plan, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  if (account.isActive)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Text('启用中', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
              if (account.workspace.isNotEmpty || account.instanceLabel.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    [
                      if (account.workspace.isNotEmpty) '工作空间 ${account.workspace}',
                      if (account.instanceLabel.isNotEmpty) '实例 ${account.instanceLabel}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('每周剩余', style: TextStyle(fontSize: 12)),
                  const Spacer(),
                  Text(
                    pct < 0 ? '未登记' : '$pct%',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: barColor, height: 1),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: pct < 0 ? 0 : pct / 100,
                  minHeight: 6,
                  color: barColor,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              if (account.primaryRemainingPercent >= 0 || account.primaryResetAt != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Text('5小时剩余', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: account.primaryRemainingPercent < 0 ? 0 : account.primaryRemainingPercent / 100,
                          minHeight: 6,
                          color: account.primaryRemainingPercent >= 30
                              ? Colors.green.shade600
                              : account.primaryRemainingPercent >= 10
                              ? Colors.orange.shade700
                              : scheme.error,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      account.primaryRemainingPercent < 0 ? '未报告' : '${account.primaryRemainingPercent}%',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: QuotaCountdown(
                      account.resetAt,
                      prefix: '每周 · ',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ),
                  Text(
                    days == null
                        ? '订阅未登记'
                        : days >= 0
                        ? '订阅剩 $days 天${account.subscriptionEndsAt == null ? '' : ' · ${account.subscriptionEndsAt!.month}/${account.subscriptionEndsAt!.day} 到期'}'
                        : '订阅已到期',
                    style: TextStyle(
                      fontSize: 12,
                      color: days != null && days < 0 ? scheme.error : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (account.primaryRemainingPercent >= 0 || account.primaryResetAt != null)
                QuotaCountdown(
                  account.primaryResetAt,
                  prefix: '5小时 · ',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              const SizedBox(height: 4),
              Text(
                meta,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              const Divider(height: 16),
              Row(
                children: [
                  FilledButton.tonal(
                    onPressed: account.isActive ? null : () => _switchAccount(context, ref, account),
                    child: const Text('切换'),
                  ),
                  const SizedBox(width: 10),
                  const Text('入池', style: TextStyle(fontSize: 12)),
                  Switch(
                    value: account.inApiPool,
                    onChanged: (v) => ref.read(workAccountsProvider.notifier).togglePool(account.id, v),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () =>
                        _refreshAccount(context, ref, account, ref.read(workAccountsProvider).value ?? [account]),
                    child: const Text('刷新'),
                  ),
                  TextButton(
                    onPressed: () => _run(
                      context,
                      ref,
                      () => ref
                          .read(workRuntimeProvider)
                          .wakeup(
                            account,
                            bridge: ref.read(workBridgeProvider),
                            all: ref.read(workAccountsProvider).value ?? [account],
                          ),
                    ),
                    child: const Text('唤醒'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _switchAccount(BuildContext context, WidgetRef ref, WorkAccount account) async {
  try {
    await ref.read(workAccountsProvider.notifier).activate(account.id);
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('切换未保存，请检查本机存储')));
    return;
  }
  if (!context.mounted) return;
  final bridge = ref.read(workBridgeProvider);
  if (bridge == null) return;
  try {
    final all = ref.read(workAccountsProvider).value ?? [account];
    await switchViaBridge(bridge, account.copyWith(isActive: true), all);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('本机已切换，桥接同步失败。请重新连接本机引擎。')));
    }
  }
}

Future<void> _refreshAccount(BuildContext context, WidgetRef ref, WorkAccount account, List<WorkAccount> all) {
  final notifier = ref.read(workAccountsProvider.notifier);
  return _run(
    context,
    ref,
    () => ref
        .read(workRuntimeProvider)
        .refreshQuota(
          account,
          bridge: ref.read(workBridgeProvider),
          all: all,
          onTokens: (renewed) => notifier.replace(renewed, renewedFrom: account),
        ),
  );
}

Future<void> _run(
  BuildContext context,
  WidgetRef ref,
  Future<WorkAccount> Function() action, {
  WorkAccount? renewedFrom,
}) async {
  try {
    final notifier = ref.read(workAccountsProvider.notifier);
    final updated = await action();
    await notifier.replace(updated, renewedFrom: renewedFrom);
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(updated.lastStatus)));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e is StateError ? e.message : '请求失败，请检查本机引擎、网络和账号配置')));
    }
  }
}

class WorkAccountCreatePage extends ConsumerStatefulWidget {
  const WorkAccountCreatePage({super.key});
  @override
  ConsumerState<WorkAccountCreatePage> createState() => _WorkAccountCreatePageState();
}

class _WorkAccountCreatePageState extends ConsumerState<WorkAccountCreatePage> {
  String _provider = 'ChatGPT';
  final _label = TextEditingController();
  final _plan = TextEditingController();
  final _workspace = TextEditingController();
  final _percent = TextEditingController();
  final _resetDays = TextEditingController();
  final _subDays = TextEditingController();
  final _proxy = TextEditingController();
  final _key = TextEditingController();
  final _instance = TextEditingController();
  final _loginDays = TextEditingController();
  final _baseUrl = TextEditingController();
  final _model = TextEditingController();
  final _accountId = TextEditingController();
  final _refreshToken = TextEditingController();
  bool _inPool = false;
  @override
  void dispose() {
    for (final c in [
      _label,
      _plan,
      _workspace,
      _percent,
      _resetDays,
      _subDays,
      _proxy,
      _key,
      _instance,
      _loginDays,
      _baseUrl,
      _model,
      _accountId,
      _refreshToken,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: '登记账号',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section(context, '基本信息', Icons.badge_outlined, [
                  _row([
                    Expanded(flex: 2, child: _providerField(context)),
                    Expanded(
                      flex: 3,
                      child: _field(context, label: '账号标签', controller: _label, hint: '如 便宜号'),
                    ),
                  ]),
                  _row([
                    Expanded(
                      child: _field(context, label: '套餐徽标', controller: _plan, hint: 'BUSINESS'),
                    ),
                    Expanded(
                      child: _field(context, label: '工作空间', controller: _workspace, hint: '11-28'),
                    ),
                  ]),
                ]),
                _section(context, '额度', Icons.data_usage_outlined, [
                  _row([
                    Expanded(
                      child: _field(
                        context,
                        label: '每周剩余',
                        controller: _percent,
                        hint: '0–100',
                        suffix: '%',
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    Expanded(
                      child: _field(
                        context,
                        label: '重置',
                        controller: _resetDays,
                        hint: '几天后',
                        suffix: '天',
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    Expanded(
                      child: _field(
                        context,
                        label: '订阅剩余',
                        controller: _subDays,
                        hint: '天数',
                        suffix: '天',
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ]),
                ]),
                _section(context, '连接', Icons.link_outlined, [
                  _field(context, label: 'API 密钥 / 登录令牌', controller: _key, hint: '只存本机 · 只露掩码', obscureText: true),
                  _row([
                    Expanded(
                      flex: 3,
                      child: _field(context, label: '接口地址', controller: _baseUrl, hint: 'https://…/v1'),
                    ),
                    Expanded(
                      flex: 2,
                      child: _field(context, label: '模型名', controller: _model, hint: '唤醒 / 网关'),
                    ),
                  ]),
                  Row(
                    children: [
                      const Expanded(
                        child: Text('加入 API 池', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                      Switch(value: _inPool, onChanged: (v) => setState(() => _inPool = v)),
                    ],
                  ),
                ]),
                Card(
                  margin: EdgeInsets.zero,
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: const Icon(Icons.tune_outlined, size: 18),
                    title: const Text('高级', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    subtitle: const Text('代理 · 实例 · 登录态 · 令牌刷新', style: TextStyle(fontSize: 11)),
                    children: [
                      _row([
                        Expanded(
                          child: _field(context, label: '代理备注', controller: _proxy, hint: '可选'),
                        ),
                        Expanded(
                          child: _field(context, label: '实例名', controller: _instance, hint: '多开区分'),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      _row([
                        Expanded(
                          child: _field(
                            context,
                            label: '登录态有效',
                            controller: _loginDays,
                            hint: '天数',
                            suffix: '天',
                            keyboardType: TextInputType.number,
                          ),
                        ),
                        Expanded(
                          child: _field(context, label: 'ChatGPT 账号 ID', controller: _accountId, hint: '刷额度用 · 可空'),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      _field(
                        context,
                        label: 'Codex refresh token',
                        controller: _refreshToken,
                        hint: '可选 · 令牌过期自动刷新',
                        obscureText: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: () async {
                      if (_label.text.trim().isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('先填账号标签')));
                        return;
                      }
                      final now = DateTime.now();
                      final resetDays = int.tryParse(_resetDays.text.trim());
                      final subDays = int.tryParse(_subDays.text.trim());
                      try {
                        await ref
                            .read(workAccountsProvider.notifier)
                            .add(
                              WorkAccount(
                                id: '${now.microsecondsSinceEpoch}',
                                provider: _provider,
                                label: _label.text.trim(),
                                plan: _plan.text.trim().toUpperCase(),
                                workspace: _workspace.text.trim(),
                                weeklyRemainingPercent: (int.tryParse(_percent.text.trim()) ?? -1).clamp(-1, 100),
                                resetAt: resetDays == null ? null : now.add(Duration(days: resetDays)),
                                subscriptionEndsAt: subDays == null ? null : now.add(Duration(days: subDays)),
                                inApiPool: _inPool,
                                proxyNote: _proxy.text.trim(),
                                apiKey: _key.text.trim(),
                                refreshToken: _refreshToken.text.trim(),
                                baseUrl: _baseUrl.text.trim(),
                                model: _model.text.trim(),
                                accountId: _accountId.text.trim(),
                                instanceLabel: _instance.text.trim(),
                                loginExpiresAt: int.tryParse(_loginDays.text.trim()) == null
                                    ? null
                                    : now.add(Duration(days: int.parse(_loginDays.text.trim()))),
                              ),
                            );
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('登记失败，请检查本机安全存储')));
                        }
                        return;
                      }
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    child: const Text('登记账号'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(BuildContext context, String title, IconData icon, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18),
                  const SizedBox(width: 7),
                  Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 10), children[i]],
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(List<Widget> children) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 10), children[i]],
      ],
    );
  }

  InputDecoration _decoration(BuildContext context, String hint, {String? suffix}) {
    final scheme = Theme.of(context).colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      hintText: hint,
      hintStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
      suffixText: suffix,
      suffixStyle: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: BorderSide(color: scheme.primary)),
    );
  }

  Widget _labelled(BuildContext context, String label, Widget field) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        field,
      ],
    );
  }

  Widget _field(
    BuildContext context, {
    required String label,
    required TextEditingController controller,
    required String hint,
    String? suffix,
    TextInputType? keyboardType,
    bool obscureText = false,
  }) {
    return _labelled(
      context,
      label,
      TextField(
        controller: controller,
        keyboardType: keyboardType,
        obscureText: obscureText,
        style: const TextStyle(fontSize: 14),
        decoration: _decoration(context, hint, suffix: suffix),
      ),
    );
  }

  Widget _providerField(BuildContext context) {
    return _labelled(
      context,
      '平台',
      DropdownButtonFormField<String>(
        initialValue: _provider,
        isDense: true,
        isExpanded: true,
        decoration: _decoration(context, ''),
        selectedItemBuilder: (context) => [
          for (final p in kWorkPlatforms)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(p, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        items: [
          for (final p in kWorkPlatforms)
            DropdownMenuItem(
              value: p,
              child: Text(p, style: const TextStyle(fontSize: 14)),
            ),
        ],
        onChanged: (v) => setState(() => _provider = v ?? 'ChatGPT'),
      ),
    );
  }
}
