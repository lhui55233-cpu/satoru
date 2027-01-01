import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/work_account_runtime.dart';
import '../../state/work_accounts.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'quota_countdown.dart';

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

  List<WorkAccount> _visible(List<WorkAccount> accounts) {
    final query = _query.trim().toLowerCase();
    final visible = [
      for (final a in accounts)
        if (query.isEmpty || '${a.provider} ${a.label} ${a.workspace} ${a.plan}'.toLowerCase().contains(query)) a,
    ];
    return switch (_sort) {
      'name' =>
        visible
          ..sort((a, b) => '${a.provider}${a.label}'.toLowerCase().compareTo('${b.provider}${b.label}'.toLowerCase())),
      'status' => visible..sort((a, b) => a.health.compareTo(b.health)),
      _ => accountsByQuota(visible),
    };
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(workAccountsProvider);
    final now = DateTime.now();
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
                data: (accounts) => accounts.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: Text('还没有登记账号,点右上加一个')),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                            child: TextField(
                              decoration: const InputDecoration(
                                isDense: true,
                                prefixIcon: Icon(Icons.search),
                                hintText: '搜索账号、工作空间或套餐',
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (value) => setState(() => _query = value),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                            child: Row(
                              children: [
                                const Text('排序'),
                                const SizedBox(width: 8),
                                DropdownButton<String>(
                                  value: _sort,
                                  items: const [
                                    DropdownMenuItem(value: 'quota', child: Text('剩余配额')),
                                    DropdownMenuItem(value: 'name', child: Text('名称')),
                                    DropdownMenuItem(value: 'status', child: Text('状态')),
                                  ],
                                  onChanged: (value) => setState(() => _sort = value ?? 'quota'),
                                ),
                                const Spacer(),
                                Text('${_visible(accounts).length}/${accounts.length}'),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: _visible(accounts).isEmpty
                                      ? null
                                      : () async {
                                          for (final a in _visible(accounts)) {
                                            if (context.mounted) await _refreshAccount(context, ref, a, accounts);
                                          }
                                        },
                                  icon: const Icon(Icons.refresh, size: 15),
                                  label: const Text('批量刷新'),
                                ),
                              ],
                            ),
                          ),
                          if (_visible(accounts).isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(child: Text('当前筛选无账号')),
                            )
                          else
                            for (final a in _visible(accounts)) _AccountCard(account: a, now: now),
                        ],
                      ),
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
        minLines: 4,
        maxLines: 8,
        decoration: const InputDecoration(labelText: '粘贴 JSON,密钥只进本机安全存储'),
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
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('JSON 格式不对')));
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
    final now = DateTime.now();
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
                        row('接口地址', account.baseUrl),
                        row('模型', account.model),
                        row('密钥', account.maskedKey),
                        row('刷新令牌', account.maskedRefreshToken),
                        row(
                          '登录态',
                          account.loginExpiresAt == null ? '' : (loginNeedsRenewal(account, now) ? '待续期' : '有效'),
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
                        value: account.autoWakeup,
                        onChanged: (v) => notifier.toggleAutomation(account.id, wakeup: v),
                      ),
                      SwitchListTile(
                        title: const Text('自动刷新额度'),
                        value: account.autoRefresh,
                        onChanged: (v) => notifier.toggleAutomation(account.id, refresh: v),
                      ),
                      SwitchListTile(
                        title: const Text('MFA 已登记'),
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
                        onPressed: () => notifier.renewLogin(account.id, 30),
                        child: const Text('登录态续期 30 天'),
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
      if (account.loginExpiresAt != null) loginNeedsRenewal(account, now) ? '登录态待续期' : '登录态有效',
      if (account.mfaEnabled) 'MFA 已登记',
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
              if (account.primaryRemainingPercent >= 0) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Text('5小时剩余', style: TextStyle(fontSize: 12)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: account.primaryRemainingPercent / 100,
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
                      '${account.primaryRemainingPercent}%',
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
                      () => WorkAccountRuntime().wakeup(
                        account,
                        bridge: ref.read(activeConnectionProvider).value?.client,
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
  await ref.read(workAccountsProvider.notifier).activate(account.id);
  final bridge = ref.read(activeConnectionProvider).value?.client;
  if (bridge == null) return;
  try {
    final all = ref.read(workAccountsProvider).value ?? [account];
    await switchViaBridge(bridge, account.copyWith(isActive: true), all);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('本机已切换,bridge 同步失败:$e')));
    }
  }
}

Future<void> _refreshAccount(BuildContext context, WidgetRef ref, WorkAccount account, List<WorkAccount> all) => _run(
  context,
  ref,
  () => WorkAccountRuntime().refreshQuota(
    account,
    bridge: ref.read(activeConnectionProvider).value?.client,
    all: all,
    onTokens: (access, refresh) async {
      final current =
          (ref.read(workAccountsProvider).value ?? all).where((a) => a.id == account.id).firstOrNull ?? account;
      await ref.read(workAccountsProvider.notifier).replace(current.copyWith(apiKey: access, refreshToken: refresh));
    },
  ),
);

Future<void> _run(BuildContext context, WidgetRef ref, Future<WorkAccount> Function() action) async {
  try {
    final updated = await action();
    await ref.read(workAccountsProvider.notifier).replace(updated);
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(updated.lastStatus)));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceFirst('Bad state: ', ''))));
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
