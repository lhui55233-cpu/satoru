import 'package:flutter/material.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/work_services.dart';
import '../../state/work_account_runtime.dart';
import '../../state/work_accounts.dart';
import '../remote/agent_custom_page.dart';
import '../shell/page_frame.dart';

/// 二级:网关与 ACP。本地网关启停/填密钥、ACP 本地 Agent 登记跳转。
class WorkServicesPage extends ConsumerStatefulWidget {
  const WorkServicesPage({super.key});
  @override
  ConsumerState<WorkServicesPage> createState() => _WorkServicesPageState();
}

class _WorkServicesPageState extends ConsumerState<WorkServicesPage> {
  bool _changing = false;

  Future<void> _toggleGateway(WorkGateway gateway) async {
    setState(() => _changing = true);
    try {
      if (gateway.running) {
        await gateway.stop();
      } else {
        await ref.read(startWorkGatewayProvider)();
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('网关启停失败，请检查本机存储和 8317 端口')));
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(workAccountsProvider).value ?? const <WorkAccount>[];
    final poolConfig = ref.watch(workPoolConfigProvider).value ?? const WorkPoolConfig();
    final gateway = ref.watch(workGatewayProvider);
    final keyState = ref.watch(workGatewayKeyProvider);
    final gatewayKey = keyState.value ?? '';
    final pool = accounts.where(canForward).length;
    final active = accounts.where((a) => a.isActive).length;
    return AppPage(
      title: '网关与 ACP',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: gateway.running ? Colors.green.shade600 : Theme.of(context).colorScheme.outline,
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text('API 服务 · 本地网关', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                            ),
                            TextButton(onPressed: _editGatewayKey, child: const Text('填密钥')),
                            FilledButton.tonal(
                              onPressed: _changing || !gateway.running && !keyState.hasValue
                                  ? null
                                  : () => _toggleGateway(gateway),
                              child: Text(gateway.running ? '停网关' : '启网关'),
                            ),
                          ],
                        ),
                        Text(
                          '可转发 $pool · 启用中 $active · 密钥 ${maskSecret(gatewayKey)} · ${gateway.running ? '运行中 127.0.0.1:${gateway.port}/v1 前台' : '8317 未启动'}',
                          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                        if (keyState.hasError) const Text('无法读取网关密钥，请检查本机安全存储'),
                        if (gatewayKey.isEmpty && keyState.hasValue) const Text('未设密钥时，本机其他应用也可调用。'),
                        const Text('通用接口使用账号池。实例接口仅使用该平台和实例下已启用的入池账号。'),
                        for (final a in accounts.where((a) => a.isActive && canForward(a)))
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${a.provider} · ${a.instanceLabel.isEmpty ? '默认实例' : a.instanceLabel} · ${a.label}',
                            ),
                            subtitle: SelectableText(workInstanceUrl(a)),
                          ),
                      ],
                    ),
                  ),
                ),
                _PoolConfigCard(accounts: accounts, config: poolConfig),
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: const Text('ACP 本地 Agent', style: TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: const Text('主机登记后进 Agent 引擎可选'),
                    trailing: FilledButton.tonal(
                      onPressed: () => Navigator.of(context).push(AgentCustomAgentsPage.route()),
                      child: const Text('登记/连接'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _editGatewayKey() async {
    final controller = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('本地网关密钥'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(labelText: '只存本机,不显示明文'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('保存')),
        ],
      ),
    );
    if (saved == true) {
      final gateway = ref.read(workGatewayProvider);
      try {
        await ref.read(workAccountsRepositoryProvider).saveGatewayKey(controller.text);
        gateway.updateKey(controller.text.trim());
        if (mounted) ref.invalidate(workGatewayKeyProvider);
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('密钥保存失败')));
      }
    }
    controller.dispose();
  }
}

/// 二级:自动化与 MFA。按账号开关 + bridge wakeup 任务(同步/运行/取消,
/// 运行是真执行);TOTP 生成未接,不假装。
class WorkAutomationPage extends ConsumerStatefulWidget {
  const WorkAutomationPage({super.key});
  @override
  ConsumerState<WorkAutomationPage> createState() => _WorkAutomationPageState();
}

class _WorkAutomationPageState extends ConsumerState<WorkAutomationPage> {
  List<Map<String, Object?>> _tasks = const [];
  String _taskStatus = '';

  Future<void> _syncTasks(List<WorkAccount> accounts) async {
    final bridge = ref.read(workBridgeProvider);
    if (bridge == null) {
      setState(() => _taskStatus = '没连上引擎,bridge 任务同步不了');
      return;
    }
    try {
      final state = await syncWakeupViaBridge(bridge, accounts);
      if (mounted) {
        setState(() {
          _tasks = state.tasks;
          _taskStatus = '已同步 ${_tasks.length} 个唤醒任务';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _taskStatus = '同步失败:$e');
    }
  }

  Future<void> _runTask(Map<String, Object?> task, List<WorkAccount> accounts) async {
    final account = accounts.where((a) => a.id == task['accountId']).firstOrNull;
    final bridge = ref.read(workBridgeProvider);
    if (account == null || bridge == null) return;
    try {
      final notifier = ref.read(workAccountsProvider.notifier);
      final updated = await ref.read(workRuntimeProvider).wakeup(account, bridge: bridge, all: accounts);
      await notifier.replace(updated);
      if (!mounted) return;
      await _syncTasks(ref.read(workAccountsProvider).value ?? accounts);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(updated.lastStatus)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e is StateError ? e.message : '唤醒未成功，请检查本机引擎和网络')));
      }
    }
  }

  Future<void> _cancelTask(Map<String, Object?> task, List<WorkAccount> accounts) async {
    final bridge = ref.read(workBridgeProvider);
    final id = task['id'];
    if (bridge == null || id is! String) return;
    try {
      final notifier = ref.read(workAccountsProvider.notifier);
      await bridge.cancelCockpitWakeupTask(id);
      await notifier.toggleAutomation(task['accountId'] as String, wakeup: false);
      if (mounted) await _syncTasks(ref.read(workAccountsProvider).value ?? accounts);
    } catch (e) {
      if (mounted) setState(() => _taskStatus = '取消失败:$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final accountsAsync = ref.watch(workAccountsProvider);
    return AppPage(
      title: '自动化与 MFA',
      showLargeTitle: false,
      slivers: [
        SliverToBoxAdapter(
          child: accountsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Padding(padding: const EdgeInsets.all(24), child: Text('账号库读不出来:$e')),
            data: (accounts) => accounts.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('还没有登记账号,先去账号额度加一个')),
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Wakeup 任务(bridge)',
                                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    FilledButton.tonal(
                                      onPressed: () => _syncTasks(accounts),
                                      child: const Text('同步任务'),
                                    ),
                                  ],
                                ),
                                if (_taskStatus.isNotEmpty)
                                  Text(
                                    _taskStatus,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                if (_tasks.isEmpty)
                                  Text(
                                    '开自动唤醒的账号同步后在这里运行/取消',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                                    ),
                                  )
                                else
                                  for (final task in _tasks)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${task['title'] ?? task['provider']} · ${task['status'] ?? 'idle'}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        TextButton(onPressed: () => _runTask(task, accounts), child: const Text('运行')),
                                        TextButton(
                                          onPressed: () => _cancelTask(task, accounts),
                                          child: const Text('取消'),
                                        ),
                                      ],
                                    ),
                              ],
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text('前台每小时执行，模型唤醒可能计费。Codex 使用额度查询唤醒。MFA 仅作备注，验证接口未报告。'),
                        ),
                        for (final a in accounts)
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    '${a.provider} · ${a.label}',
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  if ((a.autoWakeup || a.autoRefresh) && a.nextAutomationAt != null)
                                    Text(
                                      '下次执行 ${a.nextAutomationAt.toString().substring(0, 16)}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  if (a.lastStatus.isNotEmpty) Text(a.lastStatus),
                                  Wrap(
                                    spacing: 6,
                                    children: [
                                      FilterChip(
                                        label: const Text('自动唤醒'),
                                        selected: a.autoWakeup,
                                        onSelected: (v) =>
                                            ref.read(workAccountsProvider.notifier).toggleAutomation(a.id, wakeup: v),
                                      ),
                                      FilterChip(
                                        label: const Text('自动刷新'),
                                        selected: a.autoRefresh,
                                        onSelected: (v) =>
                                            ref.read(workAccountsProvider.notifier).toggleAutomation(a.id, refresh: v),
                                      ),
                                      FilterChip(
                                        label: const Text('MFA 备注'),
                                        selected: a.mfaEnabled,
                                        onSelected: (v) =>
                                            ref.read(workAccountsProvider.notifier).toggleAutomation(a.id, mfa: v),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// 号池路由(cockpit pool 并入网关二级页):策略/配额下限/优先级一份配置,
/// 本机网关与 bridge 路由共用;测试路由连着 bridge 走 bridge,没连走本机选号。
class _PoolConfigCard extends ConsumerWidget {
  const _PoolConfigCard({required this.accounts, required this.config});
  final List<WorkAccount> accounts;
  final WorkPoolConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pool = accounts.where((a) => a.inApiPool).toList();
    final priority = [for (final id in config.priorityAccountIds) ...pool.where((a) => a.id == id)];
    final rest = [
      for (final a in pool)
        if (!config.priorityAccountIds.contains(a.id)) a,
    ];
    Future<void> save(WorkPoolConfig next) => ref.read(workPoolConfigProvider.notifier).save(next);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('号池路由', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            Row(
              children: [
                const Text('策略'),
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: kWorkPoolStrategies.any((s) => s.$1 == config.routingStrategy)
                      ? config.routingStrategy
                      : 'auto',
                  items: [for (final s in kWorkPoolStrategies) DropdownMenuItem(value: s.$1, child: Text(s.$2))],
                  onChanged: (value) => save(config.copyWith(routingStrategy: value ?? 'auto')),
                ),
                const Spacer(),
                FilledButton.tonal(onPressed: () => _testRoute(context, ref), child: const Text('测试路由')),
              ],
            ),
            Row(
              children: [
                const Text('配额下限'),
                Expanded(
                  child: Slider(
                    value: config.quotaFloor,
                    min: 0,
                    max: 90,
                    divisions: 18,
                    label: '${config.quotaFloor.round()}%',
                    onChanged: (value) => save(config.copyWith(quotaFloor: value)),
                  ),
                ),
                Text('${config.quotaFloor.round()}%'),
              ],
            ),
            if (pool.isEmpty)
              Text(
                '池里还没有账号,去账号额度页打开入池',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
              )
            else ...[
              Text('优先级(上移排前)', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              for (final a in [...priority, ...rest])
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${a.provider} · ${a.label}${accountRemaining(a) == null ? '' : ' · 剩 ${accountRemaining(a)}%'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.arrow_upward, size: 16),
                      tooltip: '优先级上移',
                      onPressed: () {
                        final ids = [
                          for (final x in [...priority, ...rest]) x.id,
                        ];
                        final i = ids.indexOf(a.id);
                        if (i <= 0) return;
                        ids.removeAt(i);
                        ids.insert(i - 1, a.id);
                        save(config.copyWith(priorityAccountIds: ids));
                      },
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _testRoute(BuildContext context, WidgetRef ref) async {
    final bridge = ref.read(workBridgeProvider);
    try {
      final String message;
      if (bridge != null) {
        message = await routeViaBridge(bridge, accounts, config);
      } else {
        final candidates = selectPoolCandidates(accounts.where(canForward).toList(), config);
        message = candidates.isEmpty
            ? '本机选号:池为空或额度低于下限'
            : '本机选中 ${candidates.first.provider} · ${candidates.first.label}';
      }
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('测试路由失败:$e')));
    }
  }
}
